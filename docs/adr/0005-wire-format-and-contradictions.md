---
status: accepted
date: 2026-12-02
---

# Wire format: one form per request, tolerate only v2-internal contradictions

Amended 2026-12-02 (PR #5 review): the v1.2.0-beta signature check applies to payment APIs only. Token responses aren't checked (ADR-0004).
Amended 2026-12-25 (#72, amounts): an amount has at most 15 digits before the decimal point.

The v2 docs contradict themselves in a few places: the `Authorization` form (C1), the redirect-URL key (C2), the field name of the merchant reference, and timestamps (C8). They also differ from v1.2.0-beta in key casing (U1, U10).

We handle this with three rules:
- **Requests:** send exactly one documented form, with no runtime fallback. Trying a second form after a rejection is a second request, and on Execute that's an automatic retry, which ADR-0001 forbids.
- **Responses:** accept two spellings only where the v2 docs disagree with each other.
- **Wrong version:** a v1.2.0-beta spelling means we're talking to the wrong API version, so it fails loudly.

Every choice is one row in a single `Bkash::Wire` table. Settling an unknown means changing one row.

## Wire table

| Item | Direction | Choice | Spec that fixes the choice |
|---|---|---|---|
| **C1** `Authorization` | Request | The raw `id_token`, with no `Bearer`. Every v2 curl sample and both community v2 libraries send it this way. It can be overridden per client (see Overrides). | E2: a live spec sends the raw form. If the sandbox accepts both forms, the go-live smoke check decides. |
| **C19** app-key header | Request | `X-App-Key`. Header names are case-insensitive. | None |
| **Amount** (U18) | Request | A string with exactly two decimals, e.g. `"10.00"` (see Amount input). | E2 |
| **Body keys** | Request | v2 camelCase exactly as documented, e.g. `paymentId`, `merchantInvoiceNumber`. | E2, E3 |
| **C2** redirect-URL key | Response | `bkashURL`, falling back to `bKashURL`. | E2: a live spec records the key that appeared. The fixture is fixed to it, and a unit spec keeps accepting both. |
| **Merchant reference** | Response | `merchantInvoiceNumber` (Create, Execute) or `merchantInvoice` (Query). Both are accepted on Execute and Query. | E3 records the key Query uses |
| **Payment ID in the callback** | Callback | `paymentID` (the documented sample). `paymentId` is also accepted, because it's only a hint that gets verified (ADR-0003). | E3: from devtools |
| **IDs in JSON bodies** | Response | `paymentId` and `trxId` only. The `…ID` spellings are v1.2.0-beta signatures (see below). | E2, E3: snapshot of the response's shape |
| **C3** `expires_in` | Response | An integer, or a string of digits (ADR-0004). | E1 |
| **C8, U32** timestamps | Response | Parsed leniently, for display only. If unparseable, they become nil, never an error. No decision depends on them: expiry uses our own clock (ADR-0001). | None |

**Conflicting values.** If both accepted spellings are present with different values, the field is treated as missing. Create then returns an error; Execute and Query return `unknown`/`mismatch`.

## v1.2.0-beta signatures

- **What counts.** A response to a **payment API** (Create, Execute, Query) that contains any of `paymentID`, `trxID`, `errorCode` or `errorMessage` has a v1.2.0-beta signature. The Wire table lists these as rejected spellings.
- **Token responses aren't checked.** The research found no key that marks a v1.2.0-beta token response. In token responses, `errorCode` and `errorMessage` are plain error markers (ADR-0004).
- **When it's checked.** The check runs **before** the error-marker check in ADR-0004.
  - So a v1.2 error body on Execute is a version mismatch, not a decline, even though both versions use the same error codes.
  - The reason is that a wrong API version is a configuration problem that needs a human.
- **What each operation does with it:**

| Operation | Result |
|---|---|
| Execute | `unknown`/`api_version_mismatch`. Money may have moved. |
| Query (`verify`) | `unknown`/`api_version_mismatch` |
| Create | A non-retryable configuration error |
| Grant / Refresh | Not checked. Any token failure is a token error that isn't retried (ADR-0004). |

## Amount input

These rules apply to the amount sent to Create and to the expected amount given to `execute` and `verify`:
- **Accepted:**
  - a BigDecimal;
  - an Integer;
  - a String matching `\A[0-9]{1,15}(\.[0-9]{1,15})?\z`.
- **Rejected with `ArgumentError`:**
  - Float, Rational or any other type;
  - NaN or Infinity;
  - zero;
  - negative values;
  - values that can't be written exactly with two decimals. `"10.005"` is rejected; `"10.500"` is fine;
  - values with more than 15 digits before the decimal point.
- **Why 15 digits.** bKash documents no maximum (U18), and this isn't a guess at one: it's 100,000 times what the payments table holds (ADR-0010). It's there because `BigDecimal("1e999999999")`, which a form field could contain, is tiny in memory but takes 1 GB to write out. One constant, `MAX_INTEGER_DIGITS`; hosts can't change it.
- **Output:** always a two-decimal string such as `"10.00"`, built from the BigDecimal without passing through Float. Amounts are never rounded. The code uses no arithmetic on them, because a host's `BigDecimal.limit` would round the result.
- **Currency** is a required, explicit argument. The bKash adapter accepts only `"BDT"` ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)). Anything else raises `ArgumentError`.

## Overrides

Overrides are deliberately narrow, and invalid values raise `BdPayments::ConfigurationError` when the client is built.

- **`authorization_header:`** must be `:raw_token` (the default) or `:bearer`. No free strings and no procs.
- **`redirect_hosts:`** must be a non-empty array of exact lowercase hostnames.
  - No scheme, path, port, userinfo, wildcard or IP address. The scheme is always HTTPS.
  - The list replaces the defaults for the client's environment (ADR-0004).
  - A production client's list may not include a sandbox default host. That would undo the protection against sandbox URLs reaching production.
- **Logging.** When a client is built with any override, a warning lists the override names and values. Credentials are never logged.
  - It's logged **once per process for each distinct set of overrides**. Multi-tenant apps that build a client on every request therefore don't flood the logs.
  - ADR-0011 sets out the logging mechanism.

## Specs

- Each Wire row has a unit spec tagged with its U or C ID, and a live spec that runs only when `BD_PAYMENTS_LIVE=1`.
- The fixtures include:
  - a v1.2 Execute success body (`Completed` with `paymentID`, `trxID` and `statusCode` `"0000"`). It must give `unknown`/`api_version_mismatch` and **never** `succeeded`;
  - a v1.2 Execute error body (`errorCode`), giving `unknown`/`api_version_mismatch`;
  - a Query body containing `paymentID`, giving `unknown`/`api_version_mismatch`;
  - a v1.2 Create body, giving a configuration error;
  - a v2 body that contains both `paymentId` and `paymentID`, giving a version mismatch;
  - both redirect keys present with different values, giving a Create error;
  - every rejected amount input, and every invalid override.

## Considered options

- **Case-insensitive key lookup everywhere.** Rejected because it would also accept v1.2 casing and hide a version mismatch.
- **One strict spelling in responses too.** Rejected: if the other documented form turned out to be the real one, production would be down until a release.
- **A runtime fallback for `Authorization`.** Rejected because it sends a second request, which ADR-0001 forbids.
- **No C1 override, fixed in a release instead.** Rejected: a merchant who hit a wrong choice would be down until the patch shipped.
- **Free-form overrides** (strings, procs, wildcard hosts). Rejected: too easy to misconfigure into something unsafe.

Depends on: C1/U4, C2/U10, C3/U7, C8/U32, C19/U3, U1, U11, U18, U35.
