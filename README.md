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
    # The client's fields are stored now, so even a row whose Create fails says
    # which account and environment it was for.
    row = order.bkash_payments.create!(
      reference:, amount: order.total, currency: "BDT", status: "creating",
      gateway: BKASH.gateway, api_version: BKASH.api_version, environment: BKASH.environment,
      credential_fingerprint: BKASH.credential_fingerprint
    )

    begin
      created = BKASH.create(reference:, amount: order.total, currency: "BDT",
                             callback_url: bkash_callback_url(reference:), payer_reference: order.id.to_s)
    rescue ArgumentError
      mark_create_failed!(row)
      raise # a programmer error: let it surface
    rescue BdPayments::Error
      mark_create_failed!(row)
      return redirect_to(order_path(order), alert: t(".unavailable"))
    end

    # Conditional: a sweeper may already have marked a slow row create_failed.
    # The columns are named one by one: a field added to BdPayments::Payment in
    # a later release must not turn into an unknown-column error here.
    # Everything else was stored above, from the same client, and Create checked
    # that bKash echoed reference, amount and currency back unchanged (ADR-0004).
    won = BkashPayment.where(id: row.id, status: "creating").update_all(
      status: "pending", payment_id: created.payment.payment_id, expires_at: created.payment.expires_at
    )
    return redirect_to(order_path(order), alert: t(".too_slow")) unless won == 1

    redirect_to created.redirect_url, allow_other_host: true
  end

  private

  # Never leave a row "creating". Conditional, like every state change: a
  # sweeper may already have moved it.
  def mark_create_failed!(row)
    BkashPayment.where(id: row.id, status: "creating").update_all(status: "create_failed")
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

  # Per IP, before anything else (ADR-0010). Needs the right
  # client IP and a shared cache: see "Set up the rate limits" in the rules below.
  rate_limit to: 60, within: 1.minute, only: :show,
             with: -> { render plain: t(".too_many_requests"), status: :too_many_requests }

  # Public by necessity: the customer may come back with an expired session.
  before_action :bd_payments_authorize_guest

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
        redirect_to order_path(row.order), notice: t(".already_being_paid")
      in :not_executable   # failed, expired, or too late to execute
        redirect_to order_path(row.order), notice: t(".not_completed")
      end
    else
      redirect_to order_path(row.order), notice: t(".not_completed")
    end
  end

  private

  # Tell your authorization layer this action is public, instead of switching it off.
  # Empty is fine if you have none. CanCanCan (check_authorization):
  #   authorize! :bd_payments_callback, BkashPayment
  #   # Ability, outside any signed-in-only branch: can :bd_payments_callback, BkashPayment
  # Pundit (verify_authorized):
  #   authorize BkashPayment, :bd_payments_callback?
  #   # BkashPaymentPolicy: def bd_payments_callback? = true
  def bd_payments_authorize_guest
  end
end
```

**`rate_limit` needs Rails 7.2 or later,** as the Rails helper does (ADR-0013). On older Rails, limit these two actions with Rack::Attack or your proxy instead. The limits are starting points; change them to suit your traffic.

**Messages** come from your locale files, under Rails' lazy keys (`t(".unavailable")` in `BkashCheckoutsController#create` reads `bkash_checkouts.create.unavailable`). The multi-tenant controllers below use the same keys. Developer-facing exception messages and logs stay in English.

```yaml
# config/locales/bd_payments.en.yml
en:
  bkash_checkouts:
    create:
      unavailable: "bKash is unavailable right now. Please try again."
      too_slow: "That took too long. Please try again."
  bkash_callbacks:
    show:
      already_being_paid: "This order is already being paid."
      not_completed: "Payment not completed. You can try again."
      too_many_requests: "Too many requests. Wait a minute, then refresh this page."
```

**The processing page** polls a status action that reads only your database and never calls bKash, so polling customers can't cause a storm of Query and token requests (ADR-0010).
- The action answers with a coarse state only: processing, succeeded, couldn't complete, or not completed.
- It checks that the current session owns the payable. "Not found" and "not yours" both return 404.
- It lives in its own controller, with `rate_limit to: 120, within: 1.minute` and the same guest-access hook (`bd_payments_status`). On Rails 7.2 two limits in one controller would share one counter.
- The page polls every 3 seconds. On a 429 it doubles the wait, up to 30 seconds, and keeps showing "processing".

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
  # A Query after expiry is undocumented (U16) and might never get an answer. So an
  # unknown result is checked again hourly, this many times in all, and then a person
  # checks the payment by hand.
  MAX_ATTEMPTS = 24

  def perform(row_id)
    row = BkashPayment.find(row_id)
    # The attempt count lives on the row, not in the job system, so a sweeper that
    # enqueues this job again can't restart it (ADR-0010).
    owed = BkashPayment.where(id: row.id, status: "failed", final_check_abandoned_at: nil)
                       .where.not(final_check_at: nil)
    return unless owed.exists?   # already checked, or given up on

    result = BKASH.verify(row.to_bd_payment)

    case result
    in { status: :succeeded }
      # late_completed is deliberately outside the one-active-payment index (ADR-0002)
      won = owed.update_all(status: "late_completed", trx_id: result.trx_id, final_check_at: nil) == 1
      row.reload.resolve_late_completion! if won
    in { status: :failed }
      owed.update_all(final_check_at: nil)   # check done: it was never paid
    else
      still_unknown(owed, row)
    end
  end

  private

  def still_unknown(owed, row)
    attempts = row.final_check_attempts + 1
    # Conditional on the count we read, so a duplicate job can't count the same round twice.
    this_round = owed.where(final_check_attempts: row.final_check_attempts)

    if attempts >= MAX_ATTEMPTS
      gave_up = this_round.update_all(final_check_attempts: attempts, final_check_abandoned_at: Time.current) == 1
      FinalCheckAlert.gave_up(row) if gave_up
    else
      # final_check_at moves too, so a sweeper sees the row as overdue only if this job is lost.
      next_at = 1.hour.from_now
      won = this_round.update_all(final_check_attempts: attempts, final_check_at: next_at) == 1
      self.class.set(wait_until: next_at).perform_later(row.id) if won
    end
  end
end

# The table. ADR-0010 has the exact migration; the Rails helper's generator writes it,
# with a polymorphic payable in place of order_id.
# - null: false: order_id, status, gateway, api_version, environment, credential_fingerprint,
#   reference, currency (strings), amount (decimal, precision 12, scale 2);
# - final_check_attempts and fulfilment_attempts: integer, null: false, default: 0;
# - nullable strings: reason, payment_id, gateway_code, trx_id;
# - nullable datetimes: expires_at, execute_attempted_at, recheck_at, final_check_at,
#   final_check_abandoned_at, fulfilled_at.
# Indexes: a global unique index on reference; the one-active-payment index (ADR-0002);
# [status, fulfilled_at] and [status, final_check_at] for the sweeper.
# The sweeper measures time in execute_queued and succeeded from updated_at, so the moves
# into those states set it, and so does a failed fulfilment.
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
      # A payment queued in its last moments is still safe: execute raises
      # PaymentExpiredError before sending, and the job expires it.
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
      if transition!("failed", reason: result.reason.to_s, gateway_code: result.gateway_code, final_check_at: at)
        FinalCheckBkashPaymentJob.set(wait_until: at).perform_later(id)
      end
    in { status: :failed }
      transition!("failed", reason: result.reason.to_s, gateway_code: result.gateway_code)
    in { status: :unknown, recheck_at: }
      if transition!("ambiguous", reason: result.reason.to_s, gateway_code: result.gateway_code, recheck_at:)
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

      promoted = BkashPayment.where(id:, status: "late_completed").update_all(status: "succeeded", updated_at: Time.current) == 1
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
    # Alert when the count keeps rising. touch: moves updated_at, so the sweeper waits before
    # it retries. update_counters doesn't do that by itself.
    BkashPayment.update_counters(id, fulfilment_attempts: 1, touch: true)
    Rails.error.report(e, handled: true, context: { bkash_payment_id: id })
  end

  private

  def transition!(to, **attrs)
    BkashPayment.where(id:, status: %w[executing ambiguous]).update_all(status: to, updated_at: Time.current, **attrs) == 1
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
  # rate_limit and bd_payments_authorize_guest as in the single-merchant callback above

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
- **Use unguessable references.** Use `BdPayments.generate_reference`, or another value with at least 128 bits from `SecureRandom`. The reference is in the callback URL, and a guessable one, such as an order number, lets anyone find out which payments exist (ADR-0010).
- **Set up the rate limits.** They count requests per IP in `Rails.cache`, so two settings must be right (ADR-0010):
  - **The client IP.** Behind a CDN, or any proxy with a public IP, list its addresses in `config.action_dispatch.trusted_proxies`. Otherwise many customers look like one IP and share one limit. Rails already trusts proxies on private IPs, but your list replaces that default, so add yours to it: `ActionDispatch::RemoteIp::TRUSTED_PROXIES + [IPAddr.new("203.0.113.0/24")]`.
  - **A shared cache.** With more than one process, `Rails.cache` must be a shared store such as Redis or Solid Cache. An in-memory store counts separately in each process, so the real limit is higher. If the cache is down, requests are let through, so a cache outage never blocks a payment callback.
  - The limits only control load. Payments are kept safe by unguessable references and by confirming each payment with bKash.
- **Execute at most one payment per payable.** A second approved payment simply expires unexecuted.
- **Record success before you fulfil.** If fulfilment fails, the payment stays `succeeded` with `fulfilled_at` empty, and the sweeper retries it. Alert once `fulfilment_attempts` reaches 3, or when a payment has stayed unfulfilled for longer than 15 minutes.
- **Run a sweeper from cron** (ADR-0010). Every state change is conditional, so it's safe to run alongside the jobs and alongside itself. It recovers rows a lost job or a crash left behind:
  - `creating` for longer than 5 minutes, and never less than three times the maximum request duration → `create_failed`;
  - `execute_queued` with no job running → enqueue the execute job again;
  - `execute_queued` past expiry → `expired`. An `execute_queued` payment is active, so a lost job would otherwise block the order;
  - `executing` for longer than the maximum request duration plus 60 seconds, or `ambiguous` past its `recheck_at` → enqueue the verify job;
  - `failed` past its `final_check_at`, with `final_check_abandoned_at` empty → enqueue the final-check job;
  - `succeeded` with `fulfilled_at` still empty → call `fulfil!`. This is the only retry path for fulfilment;
  - `pending` past expiry → `expired` (tidying up only).
- **Commit the `execute` block outside any database transaction.** The Rails helper checks this; in plain Ruby it's up to you.
- **Keep old credentials until the payments created with them have settled.** Rotating `app_key` or `username` changes the credential fingerprint, and payments created before the rotation can't be checked with the new client. Rotating `password` or `app_secret` doesn't change it.
- **Rotate `app_secret` with a full restart, not a rolling deploy.** Stop every process that uses it (web, jobs and cron) before starting any with the new one. Token entries are encrypted with a key derived from it, so processes on the old and new secret can't read each other's tokens. If they overlap, each Grants, and bKash's limit of two token calls an hour can stop payments for up to an hour (ADR-0007). If your app reads each tenant's secret from the database whenever it builds a client, updating the row is enough. Either way the switch needs one token call. For a planned rotation, avoid the 10 minutes after a token refresh, when the hour's two calls are already used and payments would stop until one frees up.
- **Use a token store that doesn't evict entries early.** A Redis configured with `allkeys-lru` can drop token-budget or lock entries under memory pressure. That could break bKash's limit of two token calls an hour and lock the merchant out for an hour.
- **Keep callback secrets out of your logs.** The Rails helper does this for you (ADR-0011). Without it, add the filters yourself, or Rails logs the callback's `signature` and the redirect URL's `hash`:
  ```ruby
  # config/initializers/filter_parameter_logging.rb
  # Anchored, so it hides exactly `signature` and not e.g. `user_signature_url`.
  Rails.application.config.filter_parameters += [/\Asignature\z/i]
  Rails.application.config.filter_redirect += %w[sandbox.payment.bkash.com payment.bkash.com]
  ```

## Alerts

The gem reports what it does through events (ADR-0011): `ActiveSupport::Notifications` with the Rails helper, or the `instrumenter:` you pass to the client in plain Ruby. Alert on:
- **`match_check_failed`:** bKash reports a payment completed, but the amount, currency or reference differs.
- **`api_version_mismatch`:** bKash answered in another API version's format, so the configuration needs a human.
- **`token_budget_exhausted` and `token_store_unavailable`:** payments are about to fail.
- **Payments that stay `ambiguous`** for longer than 15 minutes.
- **The Rails helper's events**, or your own alerts if you wrote the jobs yourself as above (`LateCompletionAlert`, `FinalCheckAlert`, the fulfilment error report):
  - `late_completion` (see Refunds);
  - `fulfilment_failed`, once `fulfilment_attempts` reaches 3;
  - `final_check_abandoned`: the final check stayed unknown, so a person must check the payment by hand.

## Refunds

- **v0.1 has no refund API** ([ADR-0014](docs/adr/0014-no-refund-api-in-v0-1.md)).
- **Late completions are still caught.** The gem detects them, and the `late_completion` event carries everything you need to refund the duplicate yourself:
  - the late payment's payment ID, transaction ID, amount, currency and reference;
  - the payable's other payment, and its state.
- **Refund it with bKash's own tools**, whatever bKash provides for your merchant account. This gem doesn't cover them.
- **Refunds are planned for v0.2,** once the refund behaviours have been verified in the sandbox.

## License

MIT. See [`LICENSE`](LICENSE).
