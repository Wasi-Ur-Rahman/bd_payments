---
status: accepted
date: 2026-12-02
---

# Observability: an allow-list for every payload, a fixed event catalogue, one canary spec

Amended 2026-12-02 (PR #5 review): added the `fulfilment_failed` and `final_check_abandoned` events (ADR-0010).
Amended 2026-12-24 (#70, numbers): every number now has its reason, its constant and whether hosts can change it. See Numbers.

Hosts need to see what the gem does, and to alert *before* payments fail. CLAUDE.md also forbids logging credentials, tokens or full wallet details. A deny-list fails open: the day bKash adds or renames a secret field, it leaks. So the gem uses an allow-list for every event payload and for `result.raw`, and one canary spec proves that nothing secret escapes by any route.

## Mechanism

- **`instrumenter:`** is any object that responds to `instrument(name, payload) { … }`, the same interface as ActiveSupport::Notifications.
  - The Railtie sets it to ActiveSupport::Notifications.
  - In plain Ruby it does nothing unless the host passes one in. There's no runtime dependency on ActiveSupport.
- **Warnings** go to **`BdPayments.logger`**: active overrides (ADR-0005), the in-memory store, and the NullStore fallback (ADR-0007).
  - It's process-wide. The default is `Logger.new($stderr)` at warn level, and the Railtie sets it to `Rails.logger`.
  - It's operational plumbing, not credential configuration, so a process-wide setting fits CLAUDE.md. Warnings must show up even when there's no instrumenter.
- **The Railtie adds a log subscriber** that writes from payloads that have already been redacted:
  - requests at debug level;
  - results at info;
  - warnings at warn.

## Event catalogue

Every event carries `gateway`, `api_version`, `environment`, `credential_fingerprint` (shortened) and `label`.

| Event | Extra payload |
|---|---|
| `request.bd_payments` (one per HTTP call) | `operation`, `http_status`, `duration`, `outcome` (`success`, `gateway_error` or `ambiguous`), `gateway_code` |
| `create.bd_payments`, `execute.bd_payments`, `verify.bd_payments` | `status`, `reason`, `gateway_code`, `payment_id`, `reference` |
| `match_check_failed.bd_payments` | The names of the fields that differ, plus the expected and actual amount, currency and reference |
| `api_version_mismatch.bd_payments` | `operation`, plus the names of the v1.2 keys we saw |
| `token_grant`, `token_refresh`, `token_lock_contention`, `token_store_unavailable`, `token_budget_exhausted` (all `.bd_payments`) | As described in ADR-0007 |
| `override_active.bd_payments` | Override names and values (ADR-0005) |
| Rails layer: `record_transition.bd_payments` | From and to states, plus reason |
| Rails layer: `late_completion.bd_payments` | Everything a manual refund needs (ADR-0014):<br>• the late payment's `payment_id`, `trx_id`, `amount`, `currency` and `reference`;<br>• `other_payment_id` and `other_payment_status` for the payable's other active payment, both `nil` if there isn't one |
| Rails layer: `sweep.bd_payments` | Counts for each sweep rule |
| Rails layer: `final_check_abandoned.bd_payments` | `payment_id`, `reference`, `final_check_attempts`. The final check stayed unknown, so a person must check the payment by hand (U16). |
| Rails layer: `fulfilment_failed.bd_payments` | `fulfilment_attempts` and the exception's class name (never its message) (ADR-0010) |

The README recommends alerting on:
- `match_check_failed`;
- `api_version_mismatch`;
- `late_completion`;
- `fulfilment_failed`, once the attempts reach the threshold;
- `final_check_abandoned`;
- `token_budget_exhausted`;
- `token_store_unavailable`;
- payments that stay `ambiguous` longer than 15 minutes (ADR-0010).

## Allow-list redaction

- **Payloads are built only from named fields.** Event payloads never contain HTTP bodies or headers.
- **`result.raw`** keeps the parsed body, with each key handled as follows:
  - keys documented in the Wire table are kept, masked or dropped according to their class;
  - **keys we don't know keep their name, but their value becomes `"[UNLISTED]"`**;
  - token responses never produce a `raw` at all.

| Class | Fields | Treatment |
|---|---|---|
| Never shown | `id_token`, `refresh_token`, `app_secret`, `password`, `username`, `Authorization`, `app_key`, and `signature` (what it's for is unknown, U12) | Removed. `app_key` is represented by the fingerprint. |
| Masked | `payerAccount`, `payerReference` (a wallet or phone number) | Only the last 3 characters are kept |
| Query string removed | `bkashURL` (it carries `hash=`), and `successCallbackURL`, `failureCallbackURL`, `cancelledCallbackURL` (they carry `signature=`) | `https://host/path?[REDACTED]` |
| Kept | IDs, statuses, amounts, currency, merchant reference, timestamps, error codes and messages | As received |

## Leaks closed elsewhere

- **`Credentials` is a plain frozen class, not `Data.define`.**
  - `Data#to_h` and `deconstruct_keys` would hand out secrets.
  - ActiveSupport's `Object#as_json` serialises instance variables.
  - So `inspect`, `to_s`, `pretty_print`, `as_json` and `to_json` all redact, on `Credentials` and on the client.
- **Transport exceptions are never kept as `cause`.**
  - Faraday errors can carry request data, including the headers with the token, and error trackers serialise the `cause` chain.
  - Our errors are raised with `cause: nil` and record only the Faraday class name.
  - Exception messages contain only the operation, code and category.
- **No Faraday logging middleware** can be added (ADR-0009).

## Rails request log

Rails' own request log would otherwise record callback secrets and the redirect URL's `hash`. The Railtie adds two filters:
- **`config.filter_parameters`** gets the callback's sensitive parameter names, as **anchored regexps that match the exact key name**. In v0.1 that's `/\Asignature\z/i`.
  - Rails treats string and symbol entries as *substring* matches, so a plain `:signature` would also hide host parameters such as `user_signature_url`.
  - Generic names such as `hash` are never added.
  - More names are added only when the research marks a callback parameter as sensitive. U11 may turn up a failure reason.
  - `paymentID` isn't secret and stays visible for debugging.
  - The "Started GET …" log line uses `filtered_path`, so this filter covers the query string there too.
- **`config.filter_redirect`** gets the default redirect hosts for every environment (ADR-0004). Otherwise Rails' `Redirected to <url>` line would log `hash=`. Over-filtering a log line is harmless.

## Job arguments

- **Gem jobs take only a model class name and a record ID.** Never clients, credentials or result objects. Queue backends and error trackers store job arguments.
- **No GlobalIDs.** ActiveJob resolves a GlobalID by calling `find` while it deserialises the arguments, before `perform` runs and before `bd_payments_find` can switch the tenant off (ADR-0010). With acts_as_tenant's `require_tenant`, every gem job would fail before it started.
- **The class name is checked** before it's turned into a class: it must be an ActiveRecord model that includes `BdPayments::Rails::PaymentRecord`. A tampered queue payload can't load an arbitrary class.

## The canary spec

- **Inputs:** every operation is run, for success, error and timeout fixtures, with canary values for the credentials, the tokens, the payer numbers, `signature` and `hash`.
- **What it collects:**
  - every event payload;
  - all `BdPayments.logger` output;
  - every exception message, including the `cause` chain;
  - the `inspect`, `to_s`, `pretty_inspect`, `as_json` and `to_json` output of every object;
  - every `result.raw`.
- **Rails layer:** it also drives a callback and a checkout redirect through a dummy app. It captures the request log, which covers the "Started" line, the "Parameters" line and the "Redirected to" line. It also serialises every enqueued gem job's arguments.
- **The assertion:** no canary appears in full anywhere. Masked forms are allowed.
- The committed VCR fixtures get the same scan (ADR-0012).

## Numbers

| Number | Constant or setting | Why this value | Host can change it? |
|---|---|---|---|
| Fingerprint in events: 12 hex characters | `EVENT_FINGERPRINT_LENGTH` | Short enough to read in a log line. With 1,000 credential sets, the chance that any two look the same is about 2 in a billion. Safety checks always compare the full fingerprint. | No |
| Masked numbers keep the last 3 characters | `MASK_VISIBLE_CHARACTERS` | Enough for support staff to confirm a number the customer reads out, and too little to identify or contact them. | No |

## Considered options

- **A deny-list (mask known secret keys, pass the rest).** Rejected: you'd see more when debugging, but a new or renamed secret field would leak.
- **Full bodies at debug level.** Rejected: tokens and wallet numbers would end up in log aggregators.
- **A hard dependency on ActiveSupport::Notifications.** Rejected: it isn't one of the runtime dependencies ADR-0013 allows.
- **Keeping Faraday exceptions as `cause`.** Rejected: headers can reach error trackers.
- **GlobalID job arguments.** Rejected: they break acts_as_tenant's `require_tenant`, as above.
- **A plain `:signature` or `:hash` in `filter_parameters`.** Rejected: substring matching hides unrelated host parameters.

Depends on: U11, U12, U28, ADR-0004, ADR-0005, ADR-0007, ADR-0010.
