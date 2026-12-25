---
status: accepted
date: 2026-12-02
---

# `execute` and `verify` return outcomes; only pre-send failures raise

Amended 2026-12-02 (PR #5 review): added `PaymentExpiredError` for an `execute` refused near expiry. It used to be an `ArgumentError`.
Amended 2026-12-02 (PR #5 review): a `failed` result from an Execute decline code also carries `final_check_at` (ADR-0001).
Amended 2026-12-25 (#71, review of the decline codes): only `2023`, `2037` and `2038` give a `failed_reason`. Codes for steps the customer finishes before Execute give none.

Payment outcomes are never exceptions. If `execute` raised on a decline or a timeout, a generic `rescue => e; payment.failed!` would turn an ambiguous Execute into a false `failed`. That frees the payable (ADR-0002) and can lead to a double charge, and job systems also retry jobs that raise.

So:
- `execute` and `verify` raise **only when nothing was provably sent**. Everything that happens after sending is a returned result.
- Everything else raises, through a small hierarchy.
- The bKash error codes are classified in one data table.

## Raise or return

| Method | Returns | Raises |
|---|---|---|
| `execute`, `verify` | A `PaymentResult` for anything after the request is sent: declined, ambiguous, mismatch, wrong API version, a failed Query | Only **before** sending: `ArgumentError`, `ConfigurationError`, a token error, or `PaymentExpiredError` (`execute` only) |
| `create` | A `CreateResult` (payment ID, redirect URL, `expires_at`) | Any failure. There's no payment to describe, so an exception is the right tool. |
| Token calls (internal) | n/a | `AuthenticationError` and its subclasses |

There are **no bang variants** (`execute!`, `verify!`) that raise on `failed` or `unknown`.

## Order of steps in `execute`

1. Validate the arguments (ADR-0005).
2. Get a token that is still valid for longer than the client's maximum request duration (ADR-0007).
3. Yield to the host's block. The host makes the conditional update execute-queued → executing, setting `execute_attempted_at`, and commits (ADR-0001). If the update loses, the block raises and nothing is sent.
4. Send Execute.

Steps 1–3 may raise. Any failure there leaves the payment execute-queued, because nothing was sent. Step 1 includes the expiry guard: if less than the maximum request duration remains before `expires_at`, it raises `PaymentExpiredError`. From step 4 on, every outcome is a returned result.

`verify` follows steps 1, 2 and 4. ADR-0009 gives the exact block signature; this ADR fixes only the order.

## Hierarchy

```
::ArgumentError                    # bad arguments: a programmer error, deliberately not a BdPayments::Error
BdPayments::Error                  # operation, category, gateway_code, gateway_message, retryable?
├── ConfigurationError             # bad client setup or override, wrong API version on Create, configuration codes
├── PaymentExpiredError            # execute refused before sending: too close to payment expiry (not retryable)
├── AuthenticationError            # token grant/refresh failed, credential codes
│   └── TokenRateLimitedError      # token budget spent; carries retry_after (ADR-0007)
├── NetworkError                   # transport failure on Create or token calls
│   └── TimeoutError
└── GatewayError                   # bKash refused a Create (validation, unclear, transient)
```

- There's no `DeclinedError`. Declines are `failed`/`:declined` results, and nothing in v0.1 raises them.
- There's no `InvalidSignatureError` yet. Callback signatures can't be verified (U12), and adding a class later doesn't break anything.
- **`retryable?`** means the host may repeat the same operation now without checking anything first. For Create, that means with a new merchant reference (ADR-0002).
  - It's true for a `NetworkError` on Create (ADR-0001) and for a code whose row allows retries.
  - It's always false for token errors, because retrying risks a burst of token requests.

## Error-code table

The table lives in `lib/bd_payments/bkash/error_codes.rb`: a frozen Ruby hash with one row per code. It holds the 87 documented codes plus the off-list `9999` and `3045` (C11).

Each row has these fields:

| Field | Meaning |
|---|---|
| `category` | A closed set: `declined`, `customer_abandoned`, `credential`, `configuration`, `validation`, `state_conflict`, `transient`, `unclear`. A code that isn't in the table gets the category `unrecognised`. |
| `retryable` | Whether a Create that fails with this code may be repeated straight away |
| `failed_reason` | The ADR-0003 reason this code gives on Execute, or nil |
| `source` | The evidence for **this classification**: a docs URL with its section heading (where the docs state the behaviour), or a sandbox experiment ID. It is nil when the classification is inferred from the code's description. Every code appears on a docs page somewhere, so the *listing* doesn't count as a source. |
| `verified` | True only when we have observed the behaviour ourselves in the sandbox |

**How the table is used.** There are exactly three rules, written once:
- **Execute.** If the row has a `failed_reason`, the result is `failed` with that reason, and with `final_check_at` (ADR-0001). Any other row, and any unrecognised code, gives `unknown`/`ambiguous_execute`. ADR-0001's settling window then resolves it.
- **Query.** Every code gives `unknown`/`verification_failed`.
- **Create.** The category picks the exception class:
  - `credential` raises `AuthenticationError`;
  - `configuration` raises `ConfigurationError`;
  - every other category raises `GatewayError`.

**Rules the table spec enforces:**
- The table holds exactly the 87 documented codes plus `9999` and `3045`.
- A row with `retryable: true` and no `source` fails the spec. An inferred guess can never make anything retryable.
- `failed_reason` is set only on `declined` and `customer_abandoned` rows, and only to reasons listed in ADR-0003.
- `verified: true` requires a sandbox experiment ID as the `source`.

**One judgement call: three inferred rows set `failed`.** That frees the payable right away, so the bar is high. A code qualifies only if its description says **the money movement itself was refused**:

| Code | Meaning | `failed_reason` |
|---|---|---|
| `2023` | Insufficient balance | `insufficient_balance` |
| `2037` | The debit party's account state prohibits executing the transaction | `declined` |
| `2038` | The debit party's identity tag prohibits executing the transaction | `declined` |

- **Why these three.** They match bKash's own definition of a declined transaction: a failed limit rule, insufficient balance, or a failed account check ([Transactions › Transaction Status](https://developer.bka.sh/docs/transactions)). The customer can pay again at once, from another wallet for example, instead of waiting out the settling window.
- **Why not the wallet, OTP and PIN codes** (`2009`–`2011`, `2013`–`2019`, `2045`, `2057`–`2059`). Execute is called only after the customer has verified with their wallet, OTP and PIN ([Execute Payment](https://developer.bka.sh/docs/execute-payment-4)). A code for one of those earlier steps contradicts that, so it proves nothing about the money. They keep their category, but Execute reports `unknown`/`ambiguous_execute`.
- **What that costs.** If bKash does send one of them, the customer waits out the settling window, about 10 minutes, before paying again. A false `failed` could charge them twice.
- **What the final check adds.** It covers these three rows too (ADR-0001), but it only detects a double charge about a day later. It doesn't prevent one.
- **Adding a code later** needs a sandbox result showing Execute returning it, with Query confirming that the payment didn't complete (E4). It ships only in a minor release, because it's a less cautious change (ADR-0013).

## Results

- Results are `Data.define` value objects, so `deconstruct_keys` is built in and `case result in {status: :failed, reason:}` works.
- The docs show `case/in` with one branch for each of the four statuses, plus an `else` that handles the result as `unknown`. That `else` is the forward-compatibility rule from ADR-0003.
- **`succeeded?` is the only predicate.** A `failed?` would invite `ship unless result.failed?`, which also ships `unknown` and `pending` payments.

## Considered options

- **Exceptions for everything, as CLAUDE.md first said.** Rejected for `execute` and `verify`: generic rescue blocks and job-system retries turn ambiguous outcomes into false failures.
- **Results for everything, including Create.** Rejected: a host that forgets to check a failed Create carries on without a payment.
- **One exception class per code.** Rejected: 87 classes can't be corrected as data.
- **A YAML table.** Rejected: it's parsed at runtime, and typos are only caught by specs anyway.
- **Bang variants and a `failed?` predicate.** Rejected: both make it easy to treat `unknown` as an answer.

Depends on: U8, U9, U12, U13, U19, U30, U31, C4/U5, C11.
