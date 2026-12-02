---
status: accepted
date: 2026-12-02
---

# No refund API in v0.1; late completions are detected and handed to the host

A late completion ends with refunding the duplicate (ADR-0001, ADR-0002). The refund behaviours that would decide our money-safety rules are all unverified:
- what counts as a "duplicate refund" under the 10-minute rule, and which error code signals it. This decides whether re-sending a refund that timed out is safe (U21);
- which `trxId` Refund Status expects (C5, U22);
- `refundTransactionStatus` values other than `Completed` (U23);
- the minimum refund amount and its format (U24);
- whether code `2023` refers to the merchant's balance (U25);
- the contradictions C6, C7 and C14.

Under worst-case assumptions, a refund that times out is as ambiguous as an Execute that times out. It needs its own design for unknown outcomes, verification and settling, which would be another ADR-0001. So v0.1 detects late completions and gives the host everything it needs to refund one by hand. Refunds come in v0.2, once there's evidence.

## Decision

1. **No API.** v0.1 has neither `refund` nor `refund_status`.
2. **Detection stays in v0.1.**
   - The final check finds a late completion (ADR-0001), and the Rails layer records it as `late_completed` (ADR-0002, ADR-0010).
   - The `late_completion.bd_payments` event (ADR-0011) carries everything a manual refund needs:
     - `gateway`, `environment`, `label`;
     - the late payment's `payment_id`, `trx_id`, `amount`, `currency` and `reference`;
     - `other_payment_id` and `other_payment_status`: the record ID and state of the payable's other active payment.
       - If there's no other active payment (both fields are `nil`), the late completion is promoted to `succeeded` and nothing is refunded.
       - If the other payment is still `executing` or `ambiguous`, the host waits for it to settle before choosing which payment to refund.
   - The README's recommended alert carries the same fields. Wallet numbers are never included: `payerAccount` stays masked (ADR-0011).
3. **The host refunds outside the gem,** using the tools bKash provides for its merchant account. There's time: the refund window is 60 days, and the final check runs about 25 h after Create (U34 notes the window might differ for some merchants).
4. **Refunds come in v0.2.** That means `refund` and `refund_status` on the same pattern as payments: an ambiguous outcome is `unknown`, nothing is re-sent automatically, the status is checked first, and U21 gets its own settling rule. An optional late-completion refund job may follow. This happens only after the verification plan's refund experiments have settled U21–U24.
5. **The error table already holds the 14 refund rows** (ADR-0006). They're unused until v0.2.

## Considered options

- **Ship refunds in v0.1 with the most cautious design.** Every outcome after sending would be `unknown` until Refund Status confirmed it, and nothing would be re-sent automatically. Rejected: it needs a full extra design round (statuses, reasons, error rows, pins) built entirely on unverified behaviour, and it would delay v0.1.

Depends on: U21, U22, U23, U24, U25, U34, C5, C6, C7, C14, ADR-0001, ADR-0002, ADR-0010, ADR-0011.
