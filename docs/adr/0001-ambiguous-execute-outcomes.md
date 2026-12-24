---
status: accepted
date: 2026-12-01
---

# Ambiguous Execute outcomes: report unknown, never retry or recreate

Amended 2026-12-02 (PR #5 review): the Rails flow lists `PaymentExpiredError` among the pre-send failures.
Amended 2026-12-02 (PR #5 review): the final check now covers every executed payment reported `failed`, including Execute declines, not only settled ambiguous ones.
Amended 2026-12-24 (#70, numbers): every number now has its reason, its constant and whether hosts can change it, and the recheck schedule has values. See Numbers.

bKash's advice: if Execute doesn't answer within 30 s, call Query, and if Query says `Initiated`, create a new payment ([Execute Payment › "Pending payments"](https://developer.bka.sh/docs/execute-payment-4); [Tokenized Without Agreement › Payment Flow](https://developer.bka.sh/docs/tokenized-without-agreement)). The docs don't say whether a timed-out Execute can still complete after that Query (U14). If it can, following the advice charges the customer twice.

So the gem:
- treats every **ambiguous outcome** of Execute as unknown;
- never retries Execute or creates a new payment on its own;
- doesn't trust `Initiated` until a **settling window** has passed;
- supports a **final check** after **payment expiry**, so a **late completion** is caught and refunded instead of missed.

## Decision

1. **What counts as ambiguous.** Execute reports an ambiguous outcome whenever money may have moved and no confirming body came back. That covers:
   - read timeouts and open timeouts;
   - a connection reset or EOF;
   - HTTP 5xx;
   - an empty or non-JSON body;
   - a 2xx JSON body without the expected `transactionStatus`;
   - any unrecognised code;
   - the "already completed" codes `2062`, `2068` and `2117`;
   - the unclear codes `2003`, `2020`, `2024`, `2056` and `2060`.

   We don't try to tell "never sent" from "sent, reply lost". Faraday adapters are injectable and connections are reused, so the distinction isn't reliable, and getting it wrong double-charges.
2. **No automatic retry of a state-changing call, for any reason,** including a 401 or an expired token.
3. **Create timeouts are the one exception.** Create raises a retryable error. There's no `paymentId` to query (C10), but the customer never received the `bkashURL`, so the orphaned payment can't be paid.
4. **The host records the attempt before sending.** Safety can't depend on the gem returning a value, because a request timeout can kill the thread in the middle of Execute.
   - The host saves `execute_attempted_at`, and commits it, before Execute is sent.
   - Any payment that has this field but no confirmed final status is treated as ambiguous.
   - The core gem can't enforce this, because it has no persistence. The Rails helper does.
5. **`verify` makes exactly one Query.** Its result carries `recheck_at`, taken from a fixed backoff schedule kept in one constant. The gem never sleeps; the host's job system reschedules.
6. **Settling window.**
   - After an ambiguous Execute, `Initiated` is reported as unknown until `execute_attempted_at`, plus the client's **maximum request duration** (open + write + read timeouts), plus the window.
   - Default: **10 minutes**, about the length of the verification plan's E6 polling run. It's one constant, configurable per client, and **UNVERIFIED** (U14).
   - The window may only start at or after the real send time, because an earlier start shortens it.
     - `execute_attempted_at` is committed just *before* sending, so it's always slightly earlier than the real send.
     - Adding the maximum request duration moves the start to or past the last moment the request could still have been in flight.
     - A host that doesn't know the exact time may pass any later time.
   - After the window, `Initiated` is reported as `failed` with reason `not_completed_in_window` (ADR-0003). The payment is then no longer active, so another payment for the same payable may be executed (ADR-0002).
7. **Final check.**
   - It applies to **every payment that Execute was sent for and that was reported `failed`**. That covers an ambiguous Execute settled after the window, and an Execute that returned a decline code (ADR-0006).
     - Decline rows are inferred until the sandbox confirms them.
     - Even a confirmed row doesn't switch the check off: a mocked sandbox can't prove that production never completes late. The cost is one Query per failed payment.
   - Payments that were never executed don't need a final check, because no money moves before Execute.
   - `final_check_at` is set on such a `failed` result only while the final-check time is still in the future. The final check's own result therefore carries none, so it can't schedule itself again.
   - The check is one verification at **payment expiry** plus a margin. Expiry is 24 h after Create, measured from **our** clock when the Create response arrived. That time is never earlier than bKash's, and it avoids parsing bKash's timestamps (C8, U32).
   - Default margin: **1 hour**, one constant, **UNVERIFIED** (U16).
   - `Completed` at the final check is a late completion. The host refunds the duplicate.

## Recommended Rails pattern

Execute runs in a background job, not in the web request, so Rack::Timeout, Heroku's router or nginx can't kill it in the middle of a call.
1. **The callback action** makes the payment active as execute-queued (the atomic step from ADR-0002). It then enqueues the execute job and renders a "processing" page.
2. **The job calls `execute` with a block.**
   - The gem first validates the arguments and gets a valid token. Only then does it yield (ADR-0006).
   - Inside the block, the job makes the conditional update execute-queued → executing, setting `execute_attempted_at`, and commits.
   - If the update loses, the block raises and nothing is sent. Once the block returns, the gem sends Execute.
   - The **job**, not the callback action, writes `execute_attempted_at`. A timestamp written by the callback action would be far too early whenever the queue is slow.
3. **A failure before the block raises.** That covers bad arguments, configuration errors, token errors and `PaymentExpiredError` (ADR-0006). The payment stays execute-queued because nothing was sent, so the job can safely run again.
   - For `PaymentExpiredError`, the job instead makes the conditional update `execute_queued → expired` (ADR-0010). A token error carries `retry_after`.
4. **A job that finds the payment already executing calls `verify` instead of re-sending Execute.** This covers a job-system retry and a crash after the commit.
5. **Expiry frees the payable.** A payment still execute-queued at its payment expiry is moved to failed/expired by the same kind of conditional update.
6. **An execute-queued payment counts as active** (ADR-0002).

Plain-Ruby hosts follow the same order, using the same block. ADR-0010 gives the details.

## Scope

- **v0.1 ships:**
  - the ambiguous-outcome result;
  - a single-query `verify` that returns `recheck_at`;
  - the settling-window constant;
  - `expires_at` and `final_check_at` on payment results.

  That's everything a host needs to schedule the final check itself.
- **v0.2 may add** ready-made reconciliation helpers, such as a late-completion job. They will be built only on the v0.1 primitives above.

## Numbers

| Number | Constant or setting | Why this value | Host can change it? |
|---|---|---|---|
| Settling window: 10 minutes | `SETTLING_WINDOW` | A judgement, not a measurement (U14). It's 20 times bKash's own 30 s timeout, so a request that is merely slow has long finished, and it's short enough that a customer may still be there to try again. The final check catches whatever it misses. | Yes, per client: `settling_window:` |
| Recheck schedule: every 30 s until 2 minutes after the attempt, every 2 minutes until 15, every 15 minutes until 2 hours, then hourly | `RECHECK_SCHEDULE` | Dense while the customer is watching the processing page, sparse once only a job is waiting. It costs about 8 Queries in the settling window. `recheck_at` never goes past the end of the window, so the window's end is checked on time. | No |
| Payment expiry: 24 hours after Create | `PAYMENT_LIFETIME` | bKash's documented lifetime. | No: it's bKash's rule |
| Final-check margin: 1 hour | `FINAL_CHECK_MARGIN` | Room for clock differences and for bKash expiring payments in batches (U16). Nobody is waiting for this check, and an hour is nothing next to the 60-day refund window, so it errs long. | Yes, per client: `final_check_margin:` |

## Considered options

- **Follow bKash literally:** an immediate Query, and `Initiated` means failed. This is the fastest experience and matches the docs and both community v2 libraries. It was rejected because it double-charges if the U14 race exists.
- **Report unknown until payment expiry:** the safest option short of never allowing a new payment. It was rejected because customers couldn't retry for a day.
- **Unknown plus a blocking backoff helper, with no window:** rejected for two reasons. It blocks Puma and Sidekiq threads. And every host would pick its own window, most likely zero.

## Risks

- **U14 may have no time limit.** No window proves a payment won't complete late. The window reduces the risk, and the final check catches what's left.
- **Refund window (U34).** The documented 60 days ([Refund Transaction › Key Points](https://developer.bka.sh/docs/refund-transaction); [Refund › page badges](https://developer.bka.sh/docs/refund)) is far longer than expiry plus margin (about 25 h). But `2071`'s message has a placeholder for the number of days. If some merchant's window were shorter than about 25 h, the final check could find a duplicate that can no longer be refunded through the API.
- **Refunds are paid from the merchant's collection balance** ([Refund Transaction › intro](https://developer.bka.sh/docs/refund-transaction)). A low balance could make refunding the duplicate fail (U25).
- **v0.1 ships no refund API (ADR-0014).** Duplicates are refunded outside the gem, using the details the `late_completion` event carries.
- **Query after expiry is undocumented (U16).** If it errors, the final check stays unknown and needs a human.

Depends on: U8, U9, U13, U14, U16, U19, U25, U34.
