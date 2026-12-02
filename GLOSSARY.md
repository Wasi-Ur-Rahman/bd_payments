# bd_payments

One provider-agnostic Ruby API for Bangladeshi payment gateways. The gem, its docs and its ADRs use these terms.

## Payments

**Payable**:
The thing in the host app that a payment pays for, such as an order, an invoice or a booking. It can have several payments, but at most one active payment.
_Avoid_: order (just one example), cart, invoice

**Payment**:
One payment request on the gateway's side, identified by the gateway's payment ID (bKash `paymentId`). A payable may have several payments. Each one is separate.
_Avoid_: transaction, attempt, order

**Merchant reference**:
The host's own identifier for one payment, sent to the gateway (bKash `merchantInvoiceNumber`). It is unique per payment and never reused.
_Avoid_: invoice number, order ID, idempotency key

**Active payment**:
A payment that has been executed, or may yet be, and hasn't been settled as not paid: queued for Execute, executing, ambiguous, or succeeded. A payable has at most one.
_Avoid_: open payment, pending payment

**Transaction**:
The money movement a gateway records when a payment completes. It is identified by the gateway's transaction ID (bKash `trxId`).
_Avoid_: payment

**Execute**:
The merchant's server-side step that completes a payment after the customer has approved it. No money moves before it.
_Avoid_: capture (a different step in bKash Auth & Capture), confirm

**Redirect URL**:
The gateway's page where the customer approves a payment. Create returns it.
_Avoid_: payment URL, bKash URL, callback URL

**Callback URL**:
The host's URL that the gateway sends the customer back to after they approve, cancel or fail a payment.
_Avoid_: return URL, redirect URL, webhook

**Fulfilment**:
The host's work of delivering what a payable was paid for. Only a succeeded payment triggers it, and running it twice has no extra effect.
_Avoid_: delivery, completion, capture

**Payment expiry**:
The moment after which a payment can no longer be executed.

## Credentials

**Credential set**:
The credentials of one merchant account with one gateway, in one environment. Tokens and the token budget belong to a credential set. A multi-tenant app has one credential set per tenant.
_Avoid_: account, config, keys

**Credential fingerprint**:
A non-secret identifier of a credential set. It's stored with each payment, so that payment is only ever checked or executed with the same credential set.
_Avoid_: merchant ID, account ID

**Token budget**:
How many token requests a credential set may still make in the current rolling hour.
_Avoid_: rate limit (that's the gateway's rule; the budget is how we stay under it)

## Payment status

**Pending**:
A payment that has been created but not executed. The customer may still approve it.

**Succeeded**:
Money moved, the gateway confirmed it server-side, and the match check passed.
_Avoid_: paid, completed (bKash's own word)

**Failed**:
Money didn't move. This covers cancelled, declined and expired payments.
_Avoid_: cancelled, declined (these are reasons, not statuses)

**Unknown**:
We can't tell whether money moved.
_Avoid_: pending, error

**Reason**:
Why a payment is failed or unknown, taken from a documented list.

**Reported status**:
What a callback claims happened. It is a hint and never sets a payment status.
_Avoid_: callback status

**Match check**:
Comparing the amount, currency and merchant reference in a gateway's confirmation with what the host expected.

## Outcomes and checking

**Ambiguous outcome**:
The result of a state-changing call when the response can't tell us whether money moved.
_Avoid_: timeout, failure

**Verification**:
Asking the gateway, server-side, for a payment's current status.
_Avoid_: polling, callback check

**Settling window**:
The period after an ambiguous Execute during which a "not completed" status from the gateway isn't trusted as final.

**Final check**:
The last verification of a payment whose ambiguous Execute was settled as not paid. It runs after the payment's expiry.

**Late completion**:
A payment that was reported as not paid but that the gateway later shows as completed.
_Avoid_: duplicate payment (that's the consequence, not the event)
