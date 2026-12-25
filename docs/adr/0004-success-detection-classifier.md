---
status: accepted
date: 2026-12-02
---

# Success is an allow-list, decided by one pure classifier per adapter

Amended 2026-12-02 (PR #5 review): spelled out which signature and marker lists apply to payment APIs and which to token APIs.
Amended 2026-12-02 (PR #5 review): a failed redirect check on Create raises a non-retryable `ConfigurationError`, not a retryable error.
Amended 2026-12-25 (#72, amounts): an amount in a response has at most 15 digits on each side of the decimal point.

No v2 page documents HTTP status codes. v2 success bodies carry no status code, and errors carry `externalCode` (U8). So each adapter has one pure function that sorts a response into one of three outcomes: success, gateway error or ambiguous. The function takes `(operation, http_status, raw_body, exception)`, makes no HTTP calls and keeps no state.

Four principles guide it:
- Success is an allow-list.
- HTTP 2xx is necessary but never sufficient.
- If a body contains an error marker, it's treated as an error even if it also has success fields.
- What "not success" means depends on the operation. That way every unexpected response fails toward whatever is safe for that operation.

## The rule

A response is a success only if all of these hold:
1. **No transport exception** was raised: no timeout, reset or TLS error.
2. **The HTTP status is 2xx.**
3. **The body parses as a JSON object.** Numbers are parsed as BigDecimal, never Float.
4. **The body has no v1.2.0-beta signature** (ADR-0005). This applies only to payment APIs (see the next table). It runs before the error-marker check, so on Execute or Query a v1.2 error body becomes `api_version_mismatch`, not a decline.
5. **No error marker is present.** Which keys count depends on the kind of response (next table).
   - A marker counts as **absent** when the key is missing, null or an empty string.
   - Any other value counts, including whitespace and `0`.

   | Response kind | Step 4: v1.2.0-beta signature | Step 5: error markers |
   |---|---|---|
   | **Payment APIs:** Create, Execute, Query | Checked. The signature keys are `paymentID`, `trxID`, `errorCode` and `errorMessage` (ADR-0005). | `externalCode`, `internalCode`, `errorMessageEn`, and a `statusCode` other than `"0000"`. `errorCode` and `errorMessage` never get this far, because step 4 catches them as signatures. |
   | **Token APIs:** Grant, Refresh | **Not checked.** The research found no key that marks a v1.2.0-beta token response (§1.6), and every token failure is already a token error that isn't retried. | A `statusCode` other than `"0000"`, which is the documented token error shape (`9999`, C11). `externalCode`, `internalCode`, `errorCode`, `errorMessageEn` and `errorMessage` also count, as a safety net. |
6. **The body has the shape the operation expects** (next table).
   - Unknown extra fields are ignored.
   - An unexpected value in a known field fails the check.

| Operation | Required for success |
|---|---|
| Grant / Refresh | Non-empty `id_token` and `refresh_token`. `expires_in` is an integer, or a string matching `\A[0-9]+\z` (C3, U7). |
| Create | All of these:<br>• a non-empty `paymentId`;<br>• `transactionStatus` is `Initiated`;<br>• the redirect URL passes the redirect check (below);<br>• `amount`, `currency` and `merchantInvoiceNumber` are present and equal to what we sent. |
| Execute | `Completed`, and the match check passes (ADR-0003). |
| Query | `transactionStatus` is present. The mapping table in ADR-0003 decides the rest, and the match check applies to `Completed`. |

### Create's echo check is strict

The Create Payment success-response table lists `amount`, `currency` and `merchantInvoiceNumber`, each described as echoed from the request. The sample includes all three ([Create Payment › Success Response, Request Response Sample](https://developer.bka.sh/docs/create-payment-3)). Like every v2 response table, it doesn't mark fields as required or optional. That's the same evidence the strict Execute and Query checks rely on, so Create requires these fields too.

If E2 (in the verification plan) shows one of them missing, Create switches to "if present, it must match; if absent, allowed". That's a one-line change, recorded as UNVERIFIED.

### Redirect URL check

Create succeeds only if the redirect URL passes every one of these:
- it parses as a URL;
- its scheme is `https`;
- it has no userinfo;
- it uses the default port;
- its host **exactly equals** one of the allowed hosts for the client's environment.

Otherwise Create raises a **non-retryable `ConfigurationError`**, and the URL is **never** returned to the host app.
- A redirect host that isn't allowed means the client points at the wrong environment, or bKash has changed its domain. Retrying can't fix either.
- A redirect URL that's missing altogether is different: that's a shape failure, which stays retryable (table below).

| Environment | Allowed hosts | Source |
|---|---|---|
| sandbox | `sandbox.payment.bkash.com` | Every v2 Create sample. Note this is a `bkash.com` host, not the API's `bka.sh` domain. |
| production | `payment.bkash.com` | **UNVERIFIED (U35).** Inferred from the sandbox name; no page documents it. |

- The production list can be overridden per client.
- If the default is wrong, the first production Create fails loudly. The go-live smoke check catches that before real customers are affected.
- The check also catches a production client receiving a sandbox URL, which means sandbox credentials or a sandbox base URL were used in production. Without the check, sandbox Execute calls would return `Completed` and pass the match check. That would be a false success, with no money moving.

### Amount parsing

- An amount field in a response must be a string matching `\A[0-9]{1,15}(\.[0-9]{1,15})?\z`. That means digits with an optional fractional part (ADR-0005 explains the 15), and no sign, commas, exponent, whitespace or empty value. It's then converted to BigDecimal.
- A JSON number in an amount field also fails, because every v2 response table types amounts as strings (U18). If the sandbox disagrees, this is one switch.
- A malformed amount fails the shape check:
  - on Execute and Query, the match check fails, so the result is `unknown`/`mismatch`;
  - on Create, it's a Create error.

## What "not success" means

| Operation | Transport error, non-2xx, non-JSON or empty body, wrong shape, or unrecognised code | v1.2.0-beta signature (ADR-0005) | Recognised error code |
|---|---|---|---|
| Execute | `unknown`/`ambiguous_execute` (ADR-0001) | `unknown`/`api_version_mismatch` | Looked up in the error table |
| Query (`verify`) | `unknown`/`verification_failed`. A read is safe to recheck. | `unknown`/`api_version_mismatch` | Error table |
| Create | A retryable error. The exception is a failed redirect check, which raises a non-retryable `ConfigurationError`. The host app is never sent to a URL from a body that failed. | A non-retryable configuration error | Error table |
| Grant / Refresh | A token error that is never retried automatically, because each call may count against the 2-per-hour limit (C4, U5) | Not checked for token APIs (step 4) | Error table, including the off-list `9999` (C11) |

**No Content-Type check.** The JSON parse and the shape check already provide the safety. Requiring `application/json` would only turn a mislabelled but valid response into an outage.

## Fixtures

Every row above has a fixture spec. They include at least these cases:

- **Error markers**
  - These bodies are successes: `externalCode` set to `null`, or to `""`.
  - These bodies are not: `externalCode` set to `" "`, or to `"2062"`.
  - `statusCode` `"0000"` is not a marker.
  - Bodies with both a marker and success fields are errors.
- **Redirect URLs**
  - A production client rejects the sandbox host with a non-retryable `ConfigurationError`.
  - These URLs are rejected: `http://`, a userinfo trick (`https://payment.bkash.com@evil.example`), a lookalike host (`payment.bkash.com.evil.example`) and a non-default port.
- **Amounts**
  - Accepted: `"20"`, `"20.00"`, `"16.0"`.
  - Rejected: `"1,000.00"`, `"2e1"`, `""`, `" 20"`, `"-5"`, and the JSON number `20`.
- **Bodies**
  - These are not successes: an empty body, an HTML error page with HTTP 200, a JSON array, and a body with a missing required field.
- **API version**
  - The v1.2.0-beta fixtures listed in ADR-0005. A `Completed` body with `paymentID` must never be a success.

## Considered options

- **Branch on HTTP status first.** Rejected as the main signal: nothing documents it, and if errors come back with HTTP 200 we'd report false successes. It's kept as a necessary condition.
- **A deny-list (success unless the code is a known error).** Rejected: an error code we've never seen would become a success.
- **Trust `statusCode == "0000"`, as v1.2.0-beta does.** Rejected: v2 Create and Execute success bodies don't include it, so this falls back to a deny-list.
- **Require a JSON Content-Type.** Rejected: brittle, and it adds no safety.
- **Allow any `*.bkash.com` redirect host.** Rejected: it wouldn't catch a sandbox URL reaching a production client.

Depends on: U7, U8, U9, U18, U30, U35, C2, C3, C11, C13.
