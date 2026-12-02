---
status: accepted
date: 2026-12-02
---

# Four payment statuses, a documented reason set, and a match check before success

Amended 2026-12-02 (PR #5 review): `final_check_at` is set on every `failed` result where Execute was sent (ADR-0001), not only on `not_completed_in_window`.

Gateways use different status names, and bKash documents only two values for Query (U15, C9). So the gem reports four gateway-neutral statuses. Each one corresponds to one action in the host app, and each comes with a documented `reason`.

Anything undocumented, missing or mismatched becomes `unknown`. It never becomes `failed`, and never `succeeded`:
- A wrong `failed` makes the payment inactive, so another payment for the same payable can be executed while this one might still complete (ADR-0002). That's a double charge.
- A wrong `succeeded` means goods ship unpaid.

## Statuses

| Status | Meaning | What the host does | Active? |
|---|---|---|---|
| `pending` | Created but not executed; the customer may still approve it | Wait; it may expire | No |
| `succeeded` | Money moved, confirmed server-side, and the match check passed | Fulfil the purchase | Yes |
| `failed` | Money didn't move | Let the customer try again. If `final_check_at` is set, schedule the final check (ADR-0001) | No |
| `unknown` | We can't tell whether money moved | Verify again at `recheck_at`; don't execute another payment for the payable | Yes |

The status set is closed. Adding a status is a breaking change. The docs tell hosts to treat any status they don't recognise as `unknown`.

## Reasons

- `pending` and `succeeded` have no reason.
- Each reason belongs to exactly one status.
- The list is documented. New reasons may be added before 1.0, but an existing reason never changes meaning.
- A host that meets a reason it doesn't know treats it as the general case of that status.
- Every result carries `gateway_code` whenever the gateway sent one.
- **Every `failed` result where Execute was sent carries `final_check_at`**, whatever its reason, until the final-check time has passed (ADR-0001). A `failed` result for a payment that was never executed has none.

| Reason | Status | Meaning |
|---|---|---|
| `cancelled` | `failed` | The gateway reports the payment as cancelled. bKash's `Cancelled` covers the initiator stopping the payment, a rejection, bad parameters or a third-party failure ([Transactions › Transaction Status](https://developer.bka.sh/docs/transactions)). So it doesn't say *who* cancelled. |
| `declined` | `failed` | The gateway refused the payment, for example because of limits or account checks. |
| `insufficient_balance` | `failed` | The payer's balance was too low (bKash `2023`). |
| `expired` | `failed` | Payment expiry passed without an Execute. |
| `not_completed_in_window` | `failed` | Execute's outcome was ambiguous, and the payment still wasn't completed when the settling window ended. A final check is owed. |
| `other` | `failed` | A definite refusal with no specific reason. `gateway_code` holds the raw code. |
| `ambiguous_execute` | `unknown` | Execute's outcome is ambiguous, and the settling window hasn't ended (ADR-0001). |
| `mismatch` | `unknown` | The gateway reports the payment as completed, but the match check failed. |
| `unexpected_status` | `unknown` | The gateway returned a status the mapping doesn't cover, or no status at all. |
| `verification_failed` | `unknown` | The Query itself failed or timed out (U16). |
| `api_version_mismatch` | `unknown` | The gateway answered in another API version's format: v1.2.0-beta keys in a response to a v2 call (ADR-0005). Money may have moved, and a human has to fix the configuration. |

ADR-0006 maps each Execute error code to one of these reasons.

## Match check

`succeeded` requires every one of these in the confirming response, whether it comes from Execute or from Query:
- `transactionStatus` is `Completed`;
- the payment ID equals the one we asked about;
- a transaction ID (`trxId`) is present;
- the amount equals the expected amount. Amounts are compared as BigDecimal, because the samples format them differently: `"20"`, `"20.00"`, `"16.0"`;
- the currency equals the expected currency;
- the merchant reference equals the expected reference. Query returns it as `merchantInvoice`, Execute as `merchantInvoiceNumber` ([Query Payment › Success Response](https://developer.bka.sh/docs/query-payment)).

If any of these is missing or different, the result is `unknown` with reason `mismatch`. That's why `execute` and `verify` take the expected amount, currency and merchant reference as required arguments. `verify` also requires `execute_attempted_at` (nil means "never sent") and `expires_at`. None of these arguments has a default. ADR-0009 fixes the exact signature.

**Risk (C13, U29).** It's unclear whether bKash reports the pre-coupon or post-coupon amount. If it reports the post-coupon amount, a paid coupon payment comes back `unknown`/`mismatch` and needs a human to sort it out. That fails closed. The choice of which amount field to compare lives in one place.

## bKash mapping

This table in the bKash adapter is the only place U15 lives:

| Query `transactionStatus` | Execute never sent | Ambiguous Execute, inside the window | Ambiguous Execute, after the window |
|---|---|---|---|
| `Completed` | `succeeded`, if the match check passes | `succeeded`, if the match check passes | `succeeded`, if the match check passes |
| `Initiated` | `pending`, or `failed`/`expired` once past `expires_at` | `unknown`/`ambiguous_execute` | `failed`/`not_completed_in_window` |
| `Cancelled`, `Declined`, `Expired`. Listed only on the generic Transactions page (C9). | `failed`/`cancelled`, `declined`, `expired` | `unknown`/`ambiguous_execute` | `failed`/`not_completed_in_window` |
| `Pending Authorized`, any other value, or the field is missing | `unknown`/`unexpected_status` | `unknown`/`unexpected_status` | `unknown`/`unexpected_status` |

## Hints are not statuses

- **The callback's status is only a hint.** Its `status=success/failure/cancel` is exposed as `reported_status`. It never sets a payment status, not even a negative one, because Query can't confirm a cancel (U15).
- **A cancel hint doesn't block the payable.**
  - The old payment stays `pending` until it expires.
  - A pending payment isn't active (ADR-0002), so the host can create a new payment straight away.
  - If the old payment later receives a success callback, it's executed only if no other payment for the payable is active.
- **IPN is not a status source in v0.1** (U28).

## Considered options

- **Six top-level statuses, adding `cancelled` and `expired`.** Rejected. Every extra status is another branch each host must get right, and they all lead to the same action. bKash also can't confirm a cancel server-side.
- **"Fail closed" meaning `failed`.** Rejected because it risks the double charge described above.
- **Pass bKash's raw statuses through.** Rejected. It breaks the adapter rule, and every host would have to reimplement the settling-window logic.

Depends on: U14, U15, U16, U11, U28, U29, C9, C13.
