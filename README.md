# bd_payments

> **Status: design phase. Nothing here is implemented yet.** This README shows the *planned* v0.1 API. The decisions behind it are in [`docs/adr/`](docs/adr/), and the terms are defined in [`GLOSSARY.md`](GLOSSARY.md).

> **Unofficial.** Not affiliated with, endorsed by or supported by bKash Limited. bKash is a trademark of its owner. Use at your own risk: check behaviour against your merchant agreement and bKash's official documentation, and run the go-live checklist before taking real payments.

One provider-agnostic Ruby API for Bangladeshi payment gateways. v0.1 covers **bKash tokenized checkout, API v2** only.

The examples below use the core API directly. The planned Rails helper will wrap most of this.

## Single merchant

```ruby
# config/initializers/bkash.rb
BKASH = BdPayments.client(
  :bkash,
  api_version: :v2,
  environment: ENV.fetch("BKASH_ENVIRONMENT").to_sym,   # :sandbox or :production; never inferred from Rails.env
  credentials: BdPayments::Bkash::Credentials.new(
    **Rails.application.credentials.bkash.slice(:username, :password, :app_key, :app_secret)
  ),
  token_store: Rails.cache
)
```

### Checkout: store first, then Create, then redirect

```ruby
class BkashCheckoutsController < ApplicationController
  def create
    order = current_user.orders.find(params[:order_id])
    reference = BdPayments.generate_reference(prefix: "ord")
    row = order.bkash_payments.create!(reference:, amount: order.total, currency: "BDT", status: "creating")

    begin
      created = BKASH.create(reference:, amount: order.total, currency: "BDT",
                             callback_url: bkash_callback_url(reference:), payer_reference: order.id.to_s)
    rescue BdPayments::Error, ArgumentError => e
      # Never leave a row "creating". Conditional, like every state change.
      BkashPayment.where(id: row.id, status: "creating").update_all(status: "create_failed")
      raise if e.is_a?(ArgumentError)        # a programmer error: let it surface
      return redirect_to(order_path(order), alert: "bKash is unavailable right now. Please try again.")
    end

    # Conditional: a sweeper may already have marked a slow row create_failed.
    won = BkashPayment.where(id: row.id, status: "creating")
                      .update_all(**created.payment.to_h, status: "pending")
    return redirect_to(order_path(order), alert: "That took too long. Please try again.") unless won == 1

    redirect_to created.redirect_url, allow_other_host: true
  end
end
```

### Callback: a hint, never a confirmation

The callback URL carries the merchant reference in its path (ADR-0010). bKash appends its own query parameters, and whether it copes with an existing query string is unverified (U20).

```ruby
# config/routes.rb: bKash may redirect with GET or POST (U11)
match "/bd_payments/bkash/callback/:reference", to: "bkash_callbacks#show",
      via: %i[get post], as: :bkash_callback

class BkashCallbacksController < ApplicationController
  skip_forgery_protection only: :show   # nothing here trusts the parameters

  def show
    row = BkashPayment.find_by(reference: params[:reference])   # global unique index on reference
    return head(:not_found) unless row

    callback = BKASH.parse_callback(params)   # reads only the payment ID and status
    # A missing or swapped payment ID can't touch this record or any other one.
    return head(:bad_request) if callback.payment_id.nil? || callback.payment_id != row.payment_id

    if callback.reported_status == :success
      case row.queue_execute!   # commits before it returns
      in :queued
        ExecuteBkashPaymentJob.perform_later(row.id)   # only now, after the commit
        redirect_to processing_order_path(row.order)
      in :already_queued   # a refresh or a repeated callback
        redirect_to processing_order_path(row.order)
      in :already_active   # another payment for this order is being executed or has succeeded
        redirect_to order_path(row.order), notice: "This order is already being paid."
      in :not_executable   # failed, expired, or too late to execute
        redirect_to order_path(row.order), notice: "Payment not completed. You can try again."
      end
    else
      redirect_to order_path(row.order), notice: "Payment not completed. You can try again."
    end
  end
end
```

### Execute, verify and the final check

These jobs show the minimum. The Rails helper's versions (ADR-0010) also do two more things:
- **`discard_on LostRace`:** a duplicate job ends quietly.
- **Token limits:** they handle `TokenRateLimitedError` by retrying at `retry_after`, or by expiring the payment if that would be too late.

```ruby
class ExecuteBkashPaymentJob < ApplicationJob
  def perform(row_id)
    row = BkashPayment.find(row_id)
    return VerifyBkashPaymentJob.perform_later(row.id) if row.status == "executing"   # retried after the commit: verify, never re-send
    return unless row.status == "execute_queued"

    # Must run OUTSIDE any transaction: the block's UPDATE has to be committed before Execute is sent.
    result = BKASH.execute(row.to_bd_payment) do |attempted_at|
      won = BkashPayment.where(id: row.id, status: "execute_queued")
                        .update_all(status: "executing", execute_attempted_at: attempted_at)
      raise BkashPayment::LostRace unless won == 1
    end

    row.reload.apply_result!(result)
  rescue BdPayments::PaymentExpiredError   # nothing was sent: too close to expiry
    BkashPayment.where(id: row.id, status: "execute_queued").update_all(status: "expired")
  end
end

class VerifyBkashPaymentJob < ApplicationJob
  def perform(row_id)
    row = BkashPayment.find(row_id)
    return unless row.status.in?(%w[executing ambiguous])

    row.apply_result!(BKASH.verify(row.to_bd_payment))
  end
end

class FinalCheckBkashPaymentJob < ApplicationJob
  class StillUnknown < StandardError; end

  # A Query after expiry is undocumented (U16) and might never get an answer.
  # Retry hourly, then give up loudly so a person checks the payment by hand.
  retry_on StillUnknown, wait: 1.hour, attempts: 24 do |job, _error|
    row = BkashPayment.find(job.arguments.first)
    row.update_columns(final_check_abandoned_at: Time.current)
    FinalCheckAlert.gave_up(row)
  end

  def perform(row_id)
    row = BkashPayment.find(row_id)
    owed = BkashPayment.where(id: row.id, status: "failed").where.not(final_check_at: nil)
    result = BKASH.verify(row.to_bd_payment)

    case result
    in { status: :succeeded }
      # late_completed is deliberately outside the one-active-payment index (ADR-0002)
      won = owed.update_all(status: "late_completed", trx_id: result.trx_id, final_check_at: nil) == 1
      row.reload.resolve_late_completion! if won
    in { status: :failed }
      owed.update_all(final_check_at: nil)   # check done: it was never paid
    else
      raise StillUnknown                      # retried hourly, up to 24 times
    end
  end
end

class BkashPayment < ApplicationRecord
  belongs_to :order
  class LostRace < StandardError; end
  ACTIVE = %w[execute_queued executing ambiguous succeeded].freeze

  # The atomic "one active payment per payable" step (ADR-0002). It returns
  # :queued, :already_queued, :already_active or :not_executable, and never raises for them.
  def queue_execute!
    BkashPayment.transaction do
      order.lock!   # one decision per order at a time
      reload
      next :already_queued if status.in?(ACTIVE)
      next :not_executable unless status == "pending" && expires_at > Time.current
      next :already_active if order.bkash_payments.where(status: ACTIVE).where.not(id:).exists?

      update!(status: "execute_queued")
      :queued
    end
  rescue ActiveRecord::RecordNotUnique   # the one-active-payment index, as a backstop
    :already_active
  end

  def to_bd_payment
    BdPayments::Payment.new(
      gateway: gateway.to_sym, api_version: api_version.to_sym, environment: environment.to_sym,
      credential_fingerprint:, payment_id:, reference:, amount:, currency:,
      expires_at:, execute_attempted_at:
    )
  end

  # Moves only out of executing/ambiguous, and only if nobody else moved first.
  # A slow job can never overwrite a final state.
  def apply_result!(result)
    case result
    in { status: :succeeded }
      # Record the outcome first, on its own. A failing fulfilment can't undo it.
      fulfil! if transition!("succeeded", trx_id: result.trx_id)
    in { status: :failed, final_check_at: Time => at }
      if transition!("failed", reason: result.reason.to_s, final_check_at: at)
        FinalCheckBkashPaymentJob.set(wait_until: at).perform_later(id)
      end
    in { status: :failed }
      transition!("failed", reason: result.reason.to_s)
    in { status: :unknown, recheck_at: }
      if transition!("ambiguous", reason: result.reason.to_s, recheck_at:)
        VerifyBkashPaymentJob.set(wait_until: recheck_at).perform_later(id)
      end
    else
      # :pending can't follow an Execute attempt, and a status added in a later
      # version is one we don't know. Treat both as unknown.
      VerifyBkashPaymentJob.set(wait: 5.minutes).perform_later(id) if transition!("ambiguous")
    end
  end

  # ADR-0014: if the order has no other active payment, promote the late completion to
  # succeeded and fulfil it. Otherwise alert, so a person refunds one of the two by hand.
  def resolve_late_completion!
    other = nil
    outcome = BkashPayment.transaction do
      order.lock!
      other = order.bkash_payments.where(status: ACTIVE).where.not(id:).first
      next :other_active if other

      promoted = BkashPayment.where(id:, status: "late_completed").update_all(status: "succeeded") == 1
      promoted ? :promoted : :handled_elsewhere
    end

    case outcome
    when :promoted     then fulfil!
    when :other_active then LateCompletionAlert.deliver(self, other_payment: other)   # refund details: ADR-0014
    end
  rescue ActiveRecord::RecordNotUnique   # another payment became active at the same moment
    LateCompletionAlert.deliver(self, other_payment: order.bkash_payments.where(status: ACTIVE).where.not(id:).first)
  end

  # Runs after success has been committed, in its own transaction. If it fails, the payment
  # stays succeeded with fulfilled_at empty, and your sweeper retries it. Keep mark_paid!
  # idempotent and limited to database writes; send emails after the commit.
  def fulfil!
    BkashPayment.transaction do
      claimed = BkashPayment.where(id:, status: "succeeded", fulfilled_at: nil)
                            .update_all(fulfilled_at: Time.current) == 1
      order.mark_paid! if claimed
    end
  rescue => e
    BkashPayment.update_counters(id, fulfilment_attempts: 1)   # alert when this keeps rising
    Rails.error.report(e, handled: true, context: { bkash_payment_id: id })
  end

  private

  def transition!(to, **attrs)
    BkashPayment.where(id:, status: %w[executing ambiguous]).update_all(status: to, **attrs) == 1
  end
end
```

## Multi-tenant (acts_as_tenant)

The only difference is where the client comes from. Every tenant has its own credential set, its own tokens and its own token budget.

```ruby
class Shop < ApplicationRecord   # the tenant
  encrypts :bkash_password, :bkash_app_secret

  def bkash_client
    BdPayments.client(
      :bkash,
      api_version: bkash_api_version.to_sym,
      environment: bkash_environment.to_sym,
      credentials: BdPayments::Bkash::Credentials.new(
        username: bkash_username, password: bkash_password,
        app_key: bkash_app_key, app_secret: bkash_app_secret
      ),
      token_store: Rails.cache,
      label: "shop:#{id}"
    )
  end
end

class BkashPayment < ApplicationRecord
  acts_as_tenant :shop
  def client = shop.bkash_client   # always the payment's own tenant, never ActsAsTenant.current_tenant
end

# Callback: find the record without a tenant (the reference index is global), then work inside its tenant.
class BkashCallbacksController < ApplicationController
  skip_forgery_protection only: :show

  def show
    row = ActsAsTenant.without_tenant { BkashPayment.find_by(reference: params[:reference]) }
    return head(:not_found) unless row

    ActsAsTenant.with_tenant(row.shop) do
      callback = row.client.parse_callback(params)
      # ...the rest is the same as the single-merchant callback above.
    end
  end
end

# Jobs (this works with ActsAsTenant.configure { |c| c.require_tenant = true }):
class VerifyBkashPaymentJob < ApplicationJob
  def perform(row_id)
    row = ActsAsTenant.without_tenant { BkashPayment.find(row_id) }
    ActsAsTenant.with_tenant(row.shop) do
      next unless row.status.in?(%w[executing ambiguous])

      row.apply_result!(row.client.verify(row.to_bd_payment))
    end
  end
end
```

- **The callback URL can use a shared host or one host per tenant.** Either way, the record is found through the global unique index on `reference`.
- **Building a client per request is cheap.** Tokens live in a process-wide registry keyed by credential set, so it never causes extra token requests.
- **If a job uses another tenant's client by mistake,** `execute` and `verify` raise before sending, because the payment's credential fingerprint doesn't match.

## Rules your app must follow

- **Never mark a payment paid because of callback parameters.** Only a `succeeded` result counts.
- **Execute at most one payment per payable.** A second approved payment simply expires unexecuted.
- **Record success before you fulfil.** Run a sweeper that calls `fulfil!` on `succeeded` rows whose `fulfilled_at` is still empty, and alert when `fulfilment_attempts` keeps rising.
- **Commit the `execute` block outside any database transaction.** The Rails helper checks this; in plain Ruby it's up to you.
- **Keep old credentials until the payments created with them have settled.** Rotating `app_key` or `username` changes the credential fingerprint, and payments created before the rotation can't be checked with the new client. Rotating `password` or `app_secret` doesn't change it.
- **Use a token store that doesn't evict entries early.** A Redis configured with `allkeys-lru` can drop token-budget or lock entries under memory pressure. That could break bKash's limit of two token calls an hour and lock the merchant out for an hour.

## Refunds

- **v0.1 has no refund API** ([ADR-0014](docs/adr/0014-no-refund-api-in-v0-1.md)).
- **Late completions are still caught.** The gem detects them, and the `late_completion` event carries everything you need to refund the duplicate yourself:
  - the late payment's payment ID, transaction ID, amount, currency and reference;
  - the payable's other payment, and its state.
- **Refund it with bKash's own tools**, whatever bKash provides for your merchant account. This gem doesn't cover them.
- **Refunds are planned for v0.2,** once the refund behaviours have been verified in the sandbox.

## License

MIT. See [`LICENSE`](LICENSE).
