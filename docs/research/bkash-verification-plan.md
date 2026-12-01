# bKash Tokenized Checkout: verification plan

- **Date:** 2026-12-01
- **Based on:** [`bkash-tokenized-checkout.md`](bkash-tokenized-checkout.md) (the research, v2). IDs like U13 and C1 refer to its [open questions](bkash-tokenized-checkout.md#unverified--open-questions) and [contradictions](bkash-tokenized-checkout.md#contradictions); "§4" means section 4 of that file.
- **Goal:** settle the unknowns that would change how the bKash adapter is designed, before writing it.
- **Constraint:** we will **not** contact bKash support. All verification is done by us.

**Kinds of evidence, strongest first**
1. **Official docs:** developer.bka.sh, plus the local copies in `docs/gateways/bkash/` (gitignored).
2. **Our own sandbox observations:** [Part 2](#part-2-sandbox-experiments).
3. **Community evidence:** open-source libraries and issue trackers ([Part 3](#part-3-community-evidence)). This shows what other developers *chose*, not what bKash *does*. It never settles an unknown on its own.

**Limit of sandbox evidence.** bKash describes its sandbox as a staging environment with **mocked APIs on the back end** ([Product Overview › Steps for Using bKash Payment Gateway ("Set Up Sandbox")](https://developer.bka.sh/docs/product-overview)).
- The sandbox is good evidence for **request and response shapes**.
- It is weak evidence for **timing, races and rate limits**.
  - If the sandbox shows a problem, the problem is possible.
  - If it doesn't, that proves nothing about production.

Without bKash support, the production-only questions (U14, C4, which version production merchants get) can't be fully settled. For those, this plan names the **conservative design we ship permanently** unless better evidence turns up.

**Ground rules** (the same as the research):
- bKash docs are paraphrased and cited, never quoted at length.
- Community code is described and linked, never copied.
- Raw sandbox output and all credentials, shared or not, stay out of committed files.

---

## Part 1: Blocking unknowns

### Ranking

Ranked by **risk to correctness and money**, worst first.

| Rank | Unknown | Worst case if we guess wrong | Settled by | If it stays unsettled |
|---|---|---|---|---|
| 1 | **U13 / U14**: Execute timeout, possible double charge | Customer charged twice for one order | [E6](#e6-execute-timeout-simulation), sandbox only | Ship the conservative timeout design permanently (below) |
| 2 | **U8**: telling success from failure | Order marked paid with no money received, or a paid order marked failed (so the customer pays again) | [E2](#e2-authorization-header-and-create-response-shape)–[E5](#e5-deliberate-errors) | Fully settleable in sandbox. Re-check on the first production payments. |
| 3 | **U15**: full status list | Orders stuck as "pending", or a live payment treated as dead and re-created | [E4](#e4-cancelled-failed-and-abandoned-payments) | Unknown values map to `unknown`, never final |
| 4 | **U19**: invoice-number uniqueness (added: it decides how #1 is recovered) | Lose the only bKash-side duplicate guard, or recovery Creates get rejected | [E7](#e7-invoice-number-reuse) | Fresh invoice number per attempt |
| 5 | **C4 / U5**: token rate limits | Merchant locked out of **all** payments for an hour | [E8](#e8-token-rate-limit-optional-own-credentials-only) (own credentials only, sandbox only) | Assume the strictest reading |
| 6 | **API version** for new merchant accounts (U1) | Adapter built for the wrong version, with fields silently missing because of key casing | [E1](#e1-grant-token) (sandbox only), plus the first real production onboarding | Build v2, with version-specific code kept in one module |
| 7 | **C1 / U4**: `Authorization` header format | Every call rejected, possibly only at go-live if the sandbox accepts both forms | [E2](#e2-authorization-header-and-create-response-shape) | Production smoke check before go-live |
| 8 | **C2 / U10**: `bkashURL` vs `bKashURL` | Customer can't be redirected to bKash | [E2](#e2-authorization-header-and-create-response-shape) | Accept both keys and raise if neither |

**Order to work through them:**
1. **Sort out credentials** ([Sandbox credentials](#sandbox-credentials)).
2. **Run E1 and E2.** They're cheap and unblock everything else.
3. **Run E3 to E7.**
4. **Run E8 last**, only with your own credentials, because it locks the account for an hour.

Ranks 6–8 fail loudly and are cheap to settle. They rank low on money risk, but everything depends on them.

### 1. U13 / U14: Execute timeout and possible double charge

**What the docs say** (§4):
- A `paymentId` can be executed once and can't be reused after an execute attempt, "regardless of the result".
- If Execute doesn't answer within 30 s, call Query Payment.
  - If the status is `Initiated`, start again with a new Create Payment.
  - If it's `Completed`, treat the payment as successful.

**Unknown:**
- **U14:** can a timed-out Execute still complete on bKash's side *after* Query has returned `Initiated`?
- **U13:** does the timed-out call use up the `paymentId`, and what does a second Execute return?

**Why it matters for the adapter.** If the late completion can happen, following bKash's own advice charges the customer twice:
1. The first payment completes late.
2. The new payment also completes.

The adapter's timeout path is the single most money-sensitive piece of code in the gem.

| If the answer is… | …we design it like this |
|---|---|
| Query is authoritative: once it says `Initiated` after a timeout, the old Execute can never complete | Follow bKash's flow. The adapter returns `pending` with the query outcome, and the host app may create a new payment for the order. |
| A late completion is possible, within a settling window (N minutes) | After a timeout the adapter returns `unknown`, never `failed`. Document that the host must re-query after N minutes before creating a new payment for the same order. Ship a `reconcile(payment_id)` helper. |
| A late completion is possible with no bound | Never re-create automatically. A payment stays `unknown` until Query, Search, IPN or a manual check confirms or refutes it. Document refunding the duplicate as the recovery path. |
| A timed-out Execute does **not** use up the `paymentId`, and a second Execute is safe | Prefer re-executing the **same** `paymentId` over creating a new one. That avoids a second payment entirely. |
| A second Execute returns `2062`/`2117` ("already completed") | Map those codes to "completed, fetch details with Query". Don't treat them as declined. |

**What we ship if it stays unsettled (likely, since only production can prove a negative):**
- **After a timeout:** an Execute timeout or network error produces an `unknown` result, never `failed`.
- **No automatic retries:** the adapter never retries Execute or Create by itself.
- **Re-querying:** the adapter offers a helper to re-query over time. The docs give the host app `Initiated` as permission to re-create, but we tell the host app to treat that as "probably safe", not "safe".
- **Community evidence** ([Part 3 §1](#1-execute-timeouts)):
  - The two v2 libraries query **once**, immediately, and stop there.
  - One Rust library **re-sends Execute automatically** on timeouts, which is the pattern to avoid.
  - Nobody waits and re-queries.

### 2. U8: telling success from failure

**What the docs say** (§2.6, §8.1):
- No HTTP status codes are documented.
- v2 success bodies for Create and Execute have no `statusCode`.
- v2 errors carry `externalCode` / `errorMessageEn`.
- Token calls use `statusCode` / `statusMessage` instead.
- v1.2.0-beta uses `errorCode` / `errorMessage`.

**Why it matters.** This rule decides every result the adapter returns:
- A false "success" ships goods unpaid.
- A false "failure" on Execute leaves the customer charged while the order shows as failed, so they pay again.

| If the answer is… | …we design it like this |
|---|---|
| Errors come with non-2xx HTTP statuses | Branch on HTTP status first, then read the body for the code. |
| Errors come with HTTP 200 and an `externalCode` body | Ignore HTTP status for classification. Every body is parsed and checked for error fields. |
| Some failures return non-JSON (HTML error pages, empty bodies, 5xx from a proxy) | For state-changing calls, map these to `unknown` and the query path, not to `failed`. |

**Safe default.** Success is an **allow-list**. It requires **all** of:
- HTTP 2xx;
- a JSON body;
- no `externalCode` or `errorCode`;
- `transactionStatus` equal to the expected value.

Anything else:
- If it's a recognised error code, it's a gateway error.
- On a state-changing call, anything unrecognised is `unknown`.

**Community evidence** ([Part 3 §2](#2-statuses-and-success-detection)):
- Both v2 libraries use nearly the same allow-list.
- One v1.2.0-beta package uses a **deny-list** of error codes and never checks `transactionStatus`. That's the pattern to avoid.

### 3. U15: the full status list

**What the docs say** (§2.5, C9):
- Query Payment documents only `Completed` and `Initiated`. `Initiated` also covers cancelled or failed customer verification.
- A generic Transactions page lists six statuses: `Initiated`, `Completed`, `Pending Authorized`, `Expired`, `Cancelled`, `Declined`.
- It isn't stated which of them this flow can return, or what Execute returns when a payment is declined.

**Why it matters.** The adapter's result types (`succeeded`, `pending`, `failed`, `cancelled`, `expired`) have to map from real values. A wrong mapping either:
- leaves orders stuck, or
- treats a payment that can still complete as dead, which feeds straight into risk #1.

| If the answer is… | …we design it like this |
|---|---|
| Query only ever returns `Initiated` / `Completed` | We can't tell "customer still on the bKash page" from "cancelled" or "failed" through Query. The adapter reports `pending`, adds `verificationStatus` as a hint, and relies on the 24-hour `paymentId` expiry. The host app decides when to give up. |
| Query can return `Cancelled` / `Declined` / `Expired` | Map them to final states. Final states make it safe to create a new payment for the order. |
| Execute returns a decline as an error code, not a status | Decline handling lives in the error-code mapping (§8 groups), not the status mapping. |

**Safe default:**
- Only `Completed` counts as success.
- `Initiated` is `pending`.
- Any other or unexpected value is `unknown`, logged with secrets redacted, and never success and never final.

**Community evidence:** no library documents an *observed* status list. The one library that models all six statuses took them from the docs' table ([Part 3 §2](#2-statuses-and-success-detection)), so it adds no new information.

### 4. U19: invoice-number uniqueness

**What the docs say** (§6): `merchantInvoiceNumber` is required, at most 255 characters, and must not contain `<`, `>` or `&`. It isn't documented whether bKash rejects a reused one. Code `2029` ("duplicate for all transactions") exists, but its meaning isn't explained.

**Why it matters:**
- `CLAUDE.md` treats invoice numbers as our idempotency keys.
- Whether bKash enforces them decides how we recover from risk #1.

| If the answer is… | …we design it like this |
|---|---|
| bKash rejects any reuse, forever | A re-created payment needs a **new** invoice number. Use one invoice number per attempt (e.g. order reference plus attempt suffix) and keep the attempt-to-order mapping in the host app. |
| bKash rejects reuse only while an earlier payment with that number is `Initiated`/`Completed` | Reuse the **same** invoice number when re-creating after a timeout. If the first payment completed late, bKash rejects the second Create, which gives us a server-side double-charge guard. This is the best case. |
| bKash doesn't enforce uniqueness | There's no bKash-side protection. Duplicate prevention is entirely the host app's job, and the adapter documents that clearly. |

**Safe default:** a fresh invoice number for each Create attempt, mapped to the order by the host app.

### 5. C4 / U5: token rate limits

**What the docs say** (§1.4, C4):
- **Token Management page:** Grant **or** Refresh may be called at most twice per hour. Going over blocks refresh calls for an hour.
- **Grant and Refresh pages:** each says "this" API is limited, and going over blocks the **whole app**.
- **v1.2.0-beta:** applies the limit to Refresh only.

**Why it matters:**
- Several Puma workers, Sidekiq processes or hosts that each fetch their own token could use up the budget within minutes. The result is a one-hour outage of **all** payments for that merchant.
- In a multi-tenant app the budget is per credential set, so each tenant has its own.

| If the answer is… | …we design it like this |
|---|---|
| One shared limit (Grant + Refresh), and the whole app is blocked | Treat a shared token store (Redis / `Rails.cache`) as required for any multi-process deployment. An in-memory store is acceptable only for single-process use, with a loud warning. Add single-flight refresh behind a lock, and a local call-budget counter that refuses a third call in the hour instead of triggering the block. |
| A separate limit for each endpoint, with only refresh blocked | Same token store design. If Refresh is blocked, the adapter may fall back to Grant. |
| Any limit | Hitting it raises a dedicated non-retryable error that carries the earliest retry time. Never retry a token call automatically. |

**What we ship if it stays unsettled:** the strictest reading, permanently.
- at most 2 Grant + Refresh calls per rolling hour per credential set, combined;
- going over blocks everything for that hour.

E8 can show how the **sandbox** behaves. Because the sandbox is mocked, that's a hint about production, not proof.

**Community evidence** ([Part 3 §5](#5-token-handling)): both v2 libraries share tokens behind a lock. They fall back to Grant when Refresh fails, which could make three token calls in an hour under the strict reading.

### 6. API version for new merchant accounts (U1)

**What the docs say** (§1.6, §2.7): the portal documents **v2** (the default, marked stable) and **v1.2.0-beta**. Between the two, these differ:
- paths and base URL;
- JSON key casing: `paymentId`/`trxId` vs `paymentID`/`trxID`;
- error body shape: `externalCode` vs `errorCode`;
- whether success bodies carry a `statusCode`.

**Why it matters.** Key casing can fail silently. A parser reading `paymentId` from a v1.2.0-beta body gets `nil`, not an error.

| If the answer is… | …we design it like this |
|---|---|
| New merchants get v2, and v1.2.0-beta is being retired | Build v2 only and document that v1.2.0-beta isn't supported. |
| Both versions are live for different merchants | Add a version option on the client. Each version gets its own paths, key names and error parsing, kept in one module, and the shared contract suite runs once per version. That doubles the fixture work. |

**How we settle it without support.** The sandbox only shows which version *our sandbox credentials* work against (E1). The real answer arrives at the first production onboarding, ours or a gem user's: the issued production base URL shows the version. Record it in the research file when that happens.

**What we ship meanwhile:**
- Build v2.
- Keep everything that varies by version in one place.
- Parse responses strictly: a missing required key raises an error instead of returning `nil`.

**Community evidence** ([Part 3 §6](#6-api-versions-in-the-wild)):
- The two newest libraries (October–November 2026) target v2, with a production base URL of `tokenized.pay.bka.sh/v2`. bKash's docs don't state that production URL (U2).
- Most older libraries target v1.2.0-beta.
- This weakly suggests both versions are live.

### 7. C1 / U4: `Authorization` header format

**What the docs say** (§1.5, C1):
- The parameter tables and the Authentication page say `Bearer <token>`.
- Every v2 curl sample sends the raw `id_token`.
- v1.2.0-beta says the raw `id_token`.

**Why it matters.** A wrong format rejects every call, which is easy to spot. The real risk is a sandbox that accepts both forms while production accepts only one: the first live payment would fail at go-live.

| If the answer is… | …we design it like this |
|---|---|
| Only one form works | Use that form, as a version-specific constant. |
| Both forms work in the sandbox | Use the raw token, as the samples and most libraries do. Add a production smoke check to the go-live checklist (one Query call) before taking real payments. |

**Community evidence** ([Part 3 §3](#3-authorization-header)): eight of ten libraries send the raw token, including both v2 libraries. Two send `Bearer <token>` against v1.2.0-beta. If all of them work, the v1.2.0-beta endpoints may accept both forms, but none of the ten says it has tested this.

### 8. C2 / U10: `bkashURL` vs `bKashURL`

**What the docs say** (§2.2, C2): the Create Payment table says `bKashURL`, but its sample and the with-agreement table say `bkashURL`.

**Why it matters:**
- Reading the wrong key gives `nil`, so the customer can't be redirected.
- It fails loudly and is cheap to defend against.

**Default:**
- Read `bkashURL`, and fall back to `bKashURL`.
- Raise a gateway error if neither is present. Never redirect to `nil` or an empty string.
- E2 pins down the observed key for the contract-suite fixture.

**Community evidence** ([Part 3 §4](#4-redirect-url-key)): every library we checked that reads the field uses `bkashURL`. Both v2 libraries also fall back to `bKashURL`.

### Not blocking (noted so they aren't forgotten)

- **U12, U28 (callback signature, IPN):** these don't change correctness. Per `CLAUDE.md`, callbacks and notifications are never trusted as confirmation, and success always comes from Execute or Query.
- **Settled during the experiments below:** U6, U7, U9, U11, U16, U18, U20, U32.
- **Need settling before refunds are built, not before payments:** U21–U25.

---

## Part 2: Sandbox experiments

These are for the maintainer to run by hand.

### Sandbox credentials

**What bKash publishes.** We checked the saved copies in `docs/gateways/bkash/` (47 v2 pages, 13 v1.2.0-beta pages and both indexes) and the live portal on 2026-12-01.
- **API credentials:** the developer docs publish **no shared sandbox credentials** (`username`, `password`, `app_key`, `app_secret`).
  - Every sample uses placeholder values such as `app_key` and `username`.
  - The phone-number-like values in the samples are example `payerAccount` values in responses. No page calls them test wallets.
  - Product Overview says the sandbox is open to everyone, before onboarding too, but doesn't say how to get credentials ([Product Overview › Steps for Using bKash Payment Gateway](https://developer.bka.sh/docs/product-overview)).
- **Test wallet:** a **bKash-hosted demo page**, https://merchantdemo.sandbox.bka.sh/tokenized-checkout/version/v2 (titled "Tokenized Checkout (v2)"), shows one default test wallet, OTP and PIN. It describes them as values that pass with every request.
  - The page is on a bKash domain but isn't part of the developer docs.
  - It publishes no API credentials.
  - Read the values from the page. They aren't copied here.

**What the community publishes (community evidence, not official):**
- **API credentials:** a set of sandbox API credentials circulates in third-party sources, always with a v1.2.0-beta base URL. For example:
  - a maintainer's comment on [codeboxrcodehub/flutter-bkash#7](https://github.com/codeboxrcodehub/flutter-bkash/issues/7);
  - the READMEs of [anbuinfosec/bkash-pgw](https://github.com/anbuinfosec/bkash-pgw) and [creativehabib/bKash-Payment-Gateway-Checkout-URL-Laravel](https://github.com/creativehabib/bKash-Payment-Gateway-Checkout-URL-Laravel);
  - blogs such as [arman.bd](https://arman.bd/bkash-sandbox-api/) and [onecodesoft.com](https://onecodesoft.com/blogs/bkash-sandbox-credentials-for-payment-gateway-testing).

  None of them cites an official bKash source.
- **Failing test wallets:** a third-party blog lists extra wallets, including two meant to fail (insufficient balance, debit block). It says only that bKash provides test wallets, and gives no official source ([onecodesoft.com](https://onecodesoft.com/blogs/bkash-sandbox-number-for-testing-payment-gateway)). Useful for the optional "declined" case in E4, but unverified.
- **Sandbox validation for onboarding:** [codeboxrcodehub/flutter-bkash#7](https://github.com/codeboxrcodehub/flutter-bkash/issues/7) suggests merchants submit sandbox Create and Execute responses to get production credentials. If that's true, your **own** sandbox credentials are needed anyway.

**Which credentials to use:**

| | Your own sandbox credentials (preferred) | Community-shared credentials |
|---|---|---|
| Source | Issued to your merchant account. How to get them isn't documented. | Third-party sources only |
| Version | Whatever bKash issued | Every source pairs them with v1.2.0-beta. Whether they work on v2 is unknown, and E1 checks. |
| Token budget | Yours alone, so E8 is meaningful | **Shared with every other developer.** Token errors may be caused by others, and E8 must **never** be run on them: it could block other people. |
| Invoice numbers (E7) | Your own namespace | Shared namespace. Always use unique prefixes; the `inv` helper below adds a timestamp and a random number. |
| Fit for v2 experiments | Yes, if issued for v2 | Only if E1 shows they work on v2. Otherwise use them just to try the flow, and don't record results as v2 evidence. |

**In committed files:**
- Never put any credentials in them, shared ones included. Secret scanners flag them, and `CLAUDE.md` forbids logging credentials.
- Keep shared credentials in the same private env file as your own.

### Before you start

1. **Tools:** `curl`, `jq`, Ruby ≥ 3.2 (standard library only), and a browser with developer tools.
2. **Keep secrets out of the repo and shell history.**
   - Put them in a file outside the repo, e.g. `~/.config/bd_payments/bkash-sandbox.env` (`chmod 600`):
     ```sh
     BKASH_USERNAME=...
     BKASH_PASSWORD=...
     BKASH_APP_KEY=...
     BKASH_APP_SECRET=...
     ```
   - Then, in each terminal session:
     ```sh
     set -a; source ~/.config/bd_payments/bkash-sandbox.env; set +a
     export BKASH_BASE="https://tokenized.sandbox.bka.sh/v2/tokenized-checkout"
     export CALLBACK_URL="https://example.com/bkash/callback"   # browser redirect only; read it in devtools
     export RUN_DIR="docs/gateways/bkash/sandbox-runs/$(date +%Y-%m-%d)"   # gitignored by docs/gateways/*/
     mkdir -p "$RUN_DIR"; BK_N=0
     ```
3. **Token budget. This is the most important rule.**
   - Allow at most **2 Grant + Refresh calls per rolling hour**, using the strictest reading of C4.
   - Grant **once** at the start of a session and note the time.
   - Finish within about 50 minutes. If you need longer, do **one** Refresh between minutes 50 and 55, which is the second and last call that hour.
   - Never put a token call in a loop.
   - If a token call fails, record it and **don't retry within the hour**.
4. **Helpers.** Paste these into the same terminal. They work in zsh and bash.
   - Each call writes its request, response headers, body and timing to a numbered file set in `$RUN_DIR`.
   - The variable is named `api_path` on purpose: in zsh, `path` is tied to `$PATH`.
   ```sh
   bk() {  # usage: bk <label> <api-path> <json-body> [extra curl args]
     local label=$1 api_path=$2 body=$3; shift 3
     BK_N=$((BK_N + 1))
     local out="$RUN_DIR/$(printf '%03d' "$BK_N")-$label"
     printf '%s\n' "$body" > "$out.request.json"
     curl -sS -X POST "$BKASH_BASE$api_path" \
       -H 'Content-Type: application/json' -H 'Accept: application/json' \
       -H "Authorization: $BKASH_AUTH" -H "X-App-Key: $BKASH_APP_KEY" \
       --data @"$out.request.json" --max-time 60 \
       -D "$out.headers.txt" -o "$out.body.json" \
       -w "http_status=%{http_code} content_type=%{content_type} time_total=%{time_total}s\n" \
       "$@" | tee "$out.meta.txt"
     date -u +%FT%TZ >> "$out.meta.txt"
     BK_LAST="$out.body.json"
     jq . "$BK_LAST" 2>/dev/null || cat "$BK_LAST"
   }
   inv()         { echo "bdp-$(date +%Y%m%d-%H%M%S)-$RANDOM-$1"; }   # unique even on shared credentials
   create_body() { jq -n --arg inv "$1" --arg amt "${2:-10.00}" --arg cb "$CALLBACK_URL" \
                     '{payerReference: "bdp-test", callbackURL: $cb, amount: $amt,
                       currency: "BDT", intent: "sale", merchantInvoiceNumber: $inv}'; }
   pid_body()    { jq -n --arg p "$1" '{paymentId: $p}'; }
   last_pid()    { jq -r '.paymentId // .paymentID' "$BK_LAST"; }
   ```
   - The Create body uses only the documented required fields ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)).
   - It sends `amount` as a string, as the sample does (§6).
5. **Recording.**
   - Raw files stay in `$RUN_DIR` and are never committed.
   - After each experiment, write a one-line outcome in the [results log](#results-log).
   - Later, VCR fixtures will be made from these runs, with every token, secret and payer number filtered out, as `CLAUDE.md` requires.

### E1. Grant token

**Resolves:**
- U1, sandbox side: which version these credentials work against.
- U7: whether `expires_in` is a string or a number.
- The shape of the token-call response.

**Steps:**
```sh
jq -n --arg k "$BKASH_APP_KEY" --arg s "$BKASH_APP_SECRET" '{app_key: $k, app_secret: $s}' |
  curl -sS -X POST "$BKASH_BASE/auth/grant-token" \
    -H 'Content-Type: application/json' -H 'Accept: application/json' \
    -H "username: $BKASH_USERNAME" -H "password: $BKASH_PASSWORD" \
    --data @- --max-time 60 \
    -D "$RUN_DIR/000-grant.headers.txt" -o "$RUN_DIR/000-grant.body.json" \
    -w "http_status=%{http_code} time_total=%{time_total}s\n"
date    # note the time: refresh window is minutes 50–55
jq 'with_entries(if (.key | test("token")) then .value = "[REDACTED]" else . end)' "$RUN_DIR/000-grant.body.json"
jq '.expires_in | type' "$RUN_DIR/000-grant.body.json"
export BKASH_TOKEN="$(jq -r .id_token "$RUN_DIR/000-grant.body.json")"
```
The output is redacted on screen so tokens don't leak in screen-shares. The raw file keeps them.

**Record:**
- HTTP status;
- the body keys;
- whether `statusCode`/`statusMessage` are present;
- the `expires_in` type;
- `token_type`.

**Reading the result:**
- If it succeeds, these credentials work on v2 in the sandbox. That says nothing about which version production merchants get (Part 1 §6).
- If it fails with a credentials error **while using community-shared credentials**, they're probably v1.2.0-beta-only, which matches every community source.
  - Record that and stop: the v2 experiments need v2 credentials.
  - Don't spend a second token call trying v1.2.0-beta paths for this plan.
- If it fails with your own credentials:
  - Record the code and stop.
  - Don't retry this hour.
  - Check the onboarding material for a different base URL.

### E2. Authorization header and Create response shape

**Resolves:**
- C1/U4: the `Authorization` format.
- C2/U10: the redirect-URL key.
- U8: what a success looks like.
- U32: timestamp format.

**Steps:**
```sh
BKASH_AUTH="$BKASH_TOKEN";        bk e2-create-raw    /payment/create "$(create_body "$(inv raw)")"
BKASH_AUTH="Bearer $BKASH_TOKEN"; bk e2-create-bearer /payment/create "$(create_body "$(inv bearer)")"
```
1. Export the form that worked for the rest of the session. The E6 script reads it from the environment.
   ```sh
   export BKASH_AUTH="$BKASH_TOKEN"   # or: export BKASH_AUTH="Bearer $BKASH_TOKEN" if only that worked
   ```
2. Then run, on the successful response:
   ```sh
   jq 'keys' "$BK_LAST"                 # exact key names and casing
   jq 'map_values(type)' "$BK_LAST"     # string vs number for amount, etc.
   ```

**Record, for each call:**
- HTTP status and `Content-Type`;
- success or error, and the error code if any.

**Record, for the successful Create:**
- the redirect key: exactly `bkashURL` or `bKashURL`;
- `paymentId` vs `paymentID`;
- whether `statusCode`/`statusMessage` are present;
- `transactionStatus`;
- the `paymentCreateTime` format;
- the `amount` type in the response.

**Reading the result:**

| Observation | Resolves |
|---|---|
| Only one form works | C1 for the sandbox. Note the error code returned for the rejected form; it also hints at U9. |
| Both forms work | Sandbox is lenient. Use the raw form and keep the production smoke check (Part 1 §7). |
| The key casing seen | Settles C2/U10 for v2 and pins the fixture. |

These two Create calls are never executed. Leave them; they expire after 24 hours, and you can query one again tomorrow for U16.

### E3. Happy path and second Execute

**Resolves:**
- U8: what a successful Execute looks like.
- U13, partly: what a second Execute on a *completed* payment returns.
- U11: callback mechanics.
- Execute's normal response time, which E6 needs.

**Steps:**
1. Create a payment:
   ```sh
   bk e3-create /payment/create "$(create_body "$(inv e3)")"
   PID=$(last_pid)
   jq -r '.bkashURL // .bKashURL' "$BK_LAST"
   ```
2. Open that URL in a browser with devtools open: Network tab, "Preserve log" on. Complete the payment with the test wallet, OTP and PIN from the [bKash demo page](#sandbox-credentials).
3. In devtools, find the request to `example.com/bkash/callback`. Record:
   - the HTTP method;
   - the full query string: `paymentID`, `status`, `signature`, and anything else;
   - any form body.
4. Execute, then query and search:
   ```sh
   bk e3-execute /payment/execute "$(pid_body "$PID")"     # note time_total
   TRX=$(jq -r '.trxId // .trxID' "$BK_LAST")
   bk e3-query /query/payment "$(pid_body "$PID")"
   bk e3-search /general/search-transaction "$(jq -n --arg t "$TRX" '{trxId: $t}')"
   ```
5. Execute again on the same, now completed, payment:
   ```sh
   bk e3-execute-again /payment/execute "$(pid_body "$PID")"
   ```

**Record:**
- **Execute:**
  - HTTP status;
  - `time_total`, used in E6;
  - all body keys, including `statusCode`;
  - `transactionStatus`;
  - the `trxId` format.
- **Query:** `transactionStatus`, `verificationStatus`, and `merchantInvoice` vs `merchantInvoiceNumber`.
- **Second Execute:**
  - HTTP status;
  - the error code and message, *or* whether it replayed the original success body.

**Reading the result:**

| Observation | What it means |
|---|---|
| Second Execute returns `2062`/`2117` | "Already completed" is a code. Map it to "completed, confirm with Query". |
| Second Execute returns the original success body | Execute replays its result, which helps the U13 design. |
| Second Execute returns some other error | Record the code and add it to the §8 groups. |

### E4. Cancelled, failed and abandoned payments

**Resolves:**
- U15: the status values on unhappy paths.
- U8: error shapes.
- U16: Query after expiry.

For each case below:
1. Create a new payment: `bk e4-<case>-create /payment/create "$(create_body "$(inv <case>)")"`, then `PID=$(last_pid)`.
2. Open the URL and run the case.

| Case | What you do on the bKash page |
|---|---|
| `cancel` | Press cancel. |
| `wrong-otp` | Enter a wrong OTP until the page gives up. The number of attempts isn't documented (U17). |
| `wrong-pin` | Enter a wrong PIN until the page gives up. |
| `abandon` | Close the tab without doing anything. |
| `declined` (optional) | Use one of the community-listed failing wallets (insufficient balance, debit block; [Sandbox credentials](#sandbox-credentials)). If they don't behave as described, record that. Either way it's unverified data. |

3. Then, for each case:
   - Record the callback query string from devtools. The `abandon` case may not produce one: record that too.
   - `bk e4-<case>-query /query/payment "$(pid_body "$PID")"`
   - `bk e4-<case>-execute /payment/execute "$(pid_body "$PID")"`. Execute shouldn't be called after a non-success callback in real code; here it's called deliberately, to see what it returns.
   - `bk e4-<case>-query-after /query/payment "$(pid_body "$PID")"`
4. For `abandon`, query again after about 1 hour and again the next day, after the 24-hour expiry (U16).

**Record, per case:**
- the callback `status` and any reason or code;
- Query `transactionStatus` and `verificationStatus`, before and after the Execute attempt;
- Execute's HTTP status, error code and message.

**Reading the result:**

| Observation | What it means |
|---|---|
| Query shows only `Initiated` for every case | Design branch 1 of Part 1 §3: `pending` plus expiry. |
| Query shows `Cancelled` / `Declined` / `Expired` | Map these as final states. |
| Execute error codes | Fill in the "declined" and "user-cancelled" groups of the error mapping with observed codes, replacing the inferred ones from §8. |

### E5. Deliberate errors

**Resolves:**
- U8: HTTP status vs body on errors.
- U9: the expired or invalid token error.

No money moves in any of these.

```sh
bk e5-bad-currency /payment/create "$(create_body "$(inv cur)" | jq '.currency = "USD"')"
bk e5-bad-amount   /payment/create "$(create_body "$(inv amt)" abc)"
bk e5-unknown-pid  /query/payment  "$(pid_body TR0000000000000000000)"
BKASH_AUTH="not-a-real-token" bk e5-bad-token /payment/create "$(create_body "$(inv tok)")"
BKASH_APP_KEY="not-a-real-key" bk e5-bad-appkey /payment/create "$(create_body "$(inv key)")"
```
The docs' own sample shows `2007` for an invalid currency (§2.2).

**Record, per call:**
- HTTP status and `Content-Type`;
- the body keys;
- the code fields: `externalCode`, `internalCode`, `errorCode`, `statusCode`;
- the messages.

**Reading the result.** Put the HTTP statuses from E2–E5 in one table:

| Pattern | Design branch (Part 1 §2) |
|---|---|
| All errors are HTTP 200 with an `externalCode` | Parse the body only. |
| Errors are 4xx/5xx | Branch on HTTP status first. |
| Mixed | Use both, and treat unrecognised responses as `unknown`. |

The bad-token code settles U9. It also shows whether a "retry once on HTTP 401" rule, as one v2 library uses, would ever fire ([Part 3 §5](#5-token-handling)).

### E6. Execute timeout simulation

**Resolves:**
- **U14:** can Query say `Initiated` while a timed-out Execute later completes?
- **U13:** does a timed-out Execute use up the `paymentId`?

**Read this first:**
- This runs against a mocked sandbox. A flip from `Initiated` to `Completed` here proves the race is possible in bKash's design.
- No flip **doesn't** prove production is safe, and there's no support channel to ask. Whatever E6 shows, Part 1 §1's conservative design stays unless E6 shows something *worse*.

**The script.** Save it as `$RUN_DIR/../execute_with_timeout.rb`, which is gitignored.
- It opens the connection first and starts the timer only after the request has been sent, so bKash definitely receives the request and only the wait for the reply is cut short.
- `Net::HTTP` never retries a POST automatically, so exactly one Execute is sent.
```ruby
# Usage: READ_TIMEOUT=0.05 ruby execute_with_timeout.rb <paymentId>
require "json"
require "net/http"
require "time"

uri  = URI("#{ENV.fetch("BKASH_BASE")}/payment/execute")
http = Net::HTTP.new(uri.host, uri.port)
http.use_ssl      = true # certificate verification is on by default
http.open_timeout = 10
http.read_timeout = Float(ENV.fetch("READ_TIMEOUT", "0.05"))
http.start # connect + TLS before the clock starts

req = Net::HTTP::Post.new(uri)
req["Content-Type"]  = "application/json"
req["Accept"]        = "application/json"
req["Authorization"] = ENV.fetch("BKASH_AUTH")
req["X-App-Key"]     = ENV.fetch("BKASH_APP_KEY")
req.body = JSON.generate(paymentId: ARGV.fetch(0))

sent_at = Time.now.utc
begin
  res = http.request(req)
  puts "NO TIMEOUT: HTTP #{res.code} after #{(Time.now.utc - sent_at).round(3)}s. Run doesn't count; use a new payment."
  puts res.body
rescue Net::ReadTimeout
  puts "TIMED OUT: sent #{sent_at.iso8601(3)}, gave up after #{http.read_timeout}s"
ensure
  http.finish if http.started?
end
```

**Polling helper.** It sends 14 queries over about 10 minutes: fast at first to catch a quick flip, then slower.
- It prints one line per query and appends it to `$RUN_DIR/<label>-poll.tsv`.
- Call it directly, never through a pipe. A pipe runs it in a subshell and loses the call counter.
```sh
poll_query() {  # usage: poll_query <paymentId> <label>
  local d
  for d in 0 2 2 2 2 5 5 10 15 30 60 60 120 300; do
    sleep "$d"
    bk "$2-query" /query/payment "$(pid_body "$1")" > /dev/null
    jq -r --arg t "$(date -u +%T)" \
      '[$t, .transactionStatus, .verificationStatus, (.trxId // .trxID // "-"), (.externalCode // "-")] | @tsv' \
      "$BK_LAST" | tee -a "$RUN_DIR/$2-poll.tsv"
  done
}
```

**Steps.** Each run needs a fresh payment and enough of the token hour left. Check the time against your Grant before each run.
1. Create a payment and open its URL:
   ```sh
   bk e6-run1-create /payment/create "$(create_body "$(inv e6r1)")"; PID=$(last_pid)
   jq -r '.bkashURL // .bKashURL' "$BK_LAST"
   ```
   Complete the payment in the browser with the test wallet. Wait for the **success** callback in devtools, and check its `paymentID` matches `$PID`.
2. **Immediately** run, without a normal Execute first:
   ```sh
   READ_TIMEOUT=0.05 ruby "$RUN_DIR/../execute_with_timeout.rb" "$PID" | tee "$RUN_DIR/e6-run1-execute.txt"
   poll_query "$PID" e6-run1
   ```
   If the script prints `NO TIMEOUT`, the run is void. Start again with a new payment and a smaller `READ_TIMEOUT`.
3. After polling ends, send one normal Execute on the same payment, then a final Query:
   ```sh
   bk e6-run1-execute-again /payment/execute "$(pid_body "$PID")"
   bk e6-run1-query-final   /query/payment   "$(pid_body "$PID")"
   ```
4. Repeat steps 1–3 for:
   - **Run 2:** `READ_TIMEOUT=0.05` again, to check the result repeats.
   - **Run 3:** `READ_TIMEOUT` = 0.8 × Execute's `time_total` from E3. This cuts off near the end of bKash's processing, where a race is most likely. If it prints `NO TIMEOUT`, lower it and retry with a new payment.

   Runs take about 12 minutes each plus the browser steps. If the token's 50-minute mark gets close, do run 3 in a new hour with a new Grant.

**Record, per run:**
- `READ_TIMEOUT` and when the request was sent;
- the full poll TSV: each timestamp with its `transactionStatus`, `verificationStatus`, `trxId` and code;
- the time of any status change;
- the second Execute's HTTP status, code and body;
- the final Query.

**Reading the result:**

| Observation | What it means | Design branch (Part 1 §1) |
|---|---|---|
| First query already `Completed` | The timed-out Execute was processed. A timeout is never evidence of failure. | Timeout means `unknown`, which confirms the default. |
| `Initiated` at first, **later `Completed`** | **The race exists**, at least in the sandbox. bKash's "Initiated, so re-create" advice can double-charge. The time of the flip gives a lower bound for the settling window. | "Late completion possible". Re-query over time before any re-create, and document it prominently. |
| `Initiated` throughout, and the second Execute **succeeds** | The timed-out call didn't use up the `paymentId`. | "Re-execute the same `paymentId`". The safest recovery. |
| `Initiated` throughout, and the second Execute **fails** | The timed-out call used up the `paymentId`. Record the code. | "Re-create", and U19 then decides invoice handling. |
| Different runs disagree | The behaviour is timing-dependent. | Treat as "late completion possible, no known bound". |

### E7. Invoice-number reuse

**Resolves:** U19, whether and when bKash rejects a reused `merchantInvoiceNumber`.

**Steps** (`X=$(inv e7)`, then reuse `$X` throughout):
1. **While pending:**
   ```sh
   bk e7-p1 /payment/create "$(create_body "$X")"; P1=$(last_pid)
   bk e7-p2 /payment/create "$(create_body "$X")"
   ```
   The second Create reuses `$X` while P1 is still `Initiated`.
2. **After completion:** complete P1 in the browser, then `bk e7-p1-execute /payment/execute "$(pid_body "$P1")"`. Then:
   ```sh
   bk e7-p3 /payment/create "$(create_body "$X")"
   ```
3. **Second success:** if P3 was accepted, complete it in the browser and Execute it. This shows whether bKash allows two `Completed` payments with one invoice number. Sandbox money isn't real.
4. **After a cancelled payment:** reuse an invoice number from an E4 `cancel` payment for a new Create.

**Record:** for each Create, whether it was accepted, or the HTTP status, code and message (watch for `2029` and `2031`).

**Reading the result:** it maps directly to the three rows of the Part 1 §4 table:
- **rejected always:** new invoice per attempt;
- **rejected only while pending or completed:** reuse the same invoice on re-create, as a bKash-side guard;
- **never rejected:** no bKash guard.

### E8. Token rate limit (optional, own credentials only)

**Resolves:** C4/U5 **for the sandbox**: what gets blocked, for how long, and which error signals it.

**Read this first:**
- **Never run this on community-shared credentials.** It could block other developers, and their calls would muddle the result.
- It deliberately locks your sandbox account for up to an hour, so run it **last** in a session.
- The result is a hint about production, not proof (mocked sandbox). Part 1 §5's strict default stays regardless.

**Steps:**
1. Note every Grant and Refresh call made in the last hour; the E1 log has them. Make Refresh calls one at a time until one fails. Each call looks like this:
   ```sh
   jq -n --arg k "$BKASH_APP_KEY" --arg s "$BKASH_APP_SECRET" --arg r "$(jq -r .refresh_token "$RUN_DIR/000-grant.body.json")" \
     '{app_key: $k, app_secret: $s, refresh_token: $r}' |
     curl -sS -X POST "$BKASH_BASE/auth/refresh-token" \
       -H 'Content-Type: application/json' -H 'Accept: application/json' \
       -H "username: $BKASH_USERNAME" -H "password: $BKASH_PASSWORD" \
       --data @- --max-time 60 -o "$RUN_DIR/e8-refresh-$(date +%H%M%S).json" \
       -w "http_status=%{http_code}\n"
   ```
   Stop at the first failure. Never loop this.
2. Straight after the failure:
   - run one Grant (the E1 command, with a different output file name);
   - run one `bk e8-query /query/payment "$(pid_body "$PID")"` with the still-valid `id_token`.

   This shows whether Grant is blocked too, and whether payment APIs are blocked.
3. Try one Grant again after 30 minutes, and again after 61 minutes.

**Record:**
- the number of the call that failed (third? fourth?), and whether Grant and Refresh calls counted together;
- the error HTTP status, code and message;
- whether Grant was blocked;
- whether Query worked with the existing token;
- when access came back.

**Reading the result:**
- It picks a row of the Part 1 §5 table for the sandbox.
- If even the sandbox blocks the whole app, treat that as confirmation of the strict design.

### Optional, if a session has spare time

Each of these is one or two calls, recorded the same way:
- **Amount formats (U18):** `amount` as a JSON number (`10`), and as `"10.5"`, `"10.123"`, `"0.5"`.
- **Refunds (U22–U24):**
  - A partial refund on the E3 payment.
  - Then Refund Status with the **original** `trxId`, and again with the refund's `trxId`.
  - Endpoints and fields are in §5.
- **Callback URL rules (U20):** a `callbackURL` with an existing query string, and a plain `http://` one.

### Results log

| Exp | Date | Credentials (own / shared) | Base URL / version | Outcome (one line) | Resolves | Raw files |
|---|---|---|---|---|---|---|
| E1 | | | | | U1 (sandbox), U7 | |
| E2 | | | | | C1, C2, U8, U10, U32 | |
| E3 | | | | | U8, U11, U13 (partly) | |
| E4 | | | | | U15, U16 | |
| E5 | | | | | U8, U9 | |
| E6 | | | | | U13, U14 (sandbox) | |
| E7 | | | | | U19 | |
| E8 | | | | | C4, U5 (sandbox) | |

When a row is filled in, update the matching U or C entry in the research file. Mark it resolved and cite "sandbox observation, <date>, own/shared credentials".

---

## Part 3: Community evidence

> **Community evidence, not official behaviour.** Everything below shows how other open-source developers handle bKash. It may reflect untested assumptions, older API versions or a different bKash product. It doesn't settle any unknown. It shows what has been tried, and which designs to copy or avoid.

**Method:**
- **Code:** shallow clones of each repository on 2026-12-01, read but never executed. Links point at the exact commit read, so line numbers stay valid.
- **Issues:** GitHub issue search, plus a scan of each library's own issue tracker for timeouts, statuses, auth, the redirect URL, tokens and versions.
- **Copying:** no code is copied. Behaviour is described in our own words.

### Libraries reviewed

| Library | Language | Product / API version | Last commit |
|---|---|---|---|
| [msilabs/bkash-js](https://github.com/msilabs/bkash-js/tree/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2) | TypeScript | Tokenized, **v2** | 2026-10-29 |
| [msilabs/bkash](https://github.com/msilabs/bkash/tree/e15fe6dae6adaa28afd6d63682cc1dc07132cc2e) | PHP (Laravel) | Tokenized, **v2** | 2026-11-06 |
| [dibakarsutradhar/bkash-rs](https://github.com/dibakarsutradhar/bkash-rs/tree/d680a766ac829a129b55b304c1ea4f31e51ec890) | Rust | Tokenized, v1.2.0-beta | 2026-06-26 |
| [dreygur/bkashgo](https://github.com/dreygur/bkashgo/tree/decaac512a673e0cec32403cf553ed02d4f158e1) | Go | Tokenized, v1.2.0-beta | 2025-08-13 |
| [Irfan-Chowdhury/bkash-tokenized-checkout](https://github.com/Irfan-Chowdhury/bkash-tokenized-checkout/tree/fe285fa1f80259a013638c7ef34cb91cd71b0eb8) | PHP (Laravel) | Tokenized, v1.2.0-beta | 2024-07-06 |
| [codeboxrcodehub/flutter-bkash](https://github.com/codeboxrcodehub/flutter-bkash/tree/94d9031f662a8c028fcce0d59b7a2f2fe157bc72) | Dart (Flutter) | Tokenized, v1.2.0-beta | 2026-09-02 |
| [anbuinfosec/bkash-pgw](https://github.com/anbuinfosec/bkash-pgw/tree/04785be913a664015ab932881a39d7ae21be55dd) | TypeScript (Next.js demo app) | Tokenized, v1.2.0-beta | 2026-01-18 |
| [shahriar-shojib/bkash-payment-gateway](https://github.com/shahriar-shojib/bkash-payment-gateway/tree/717576cd8725b63b7298463e3ea38e5db128b843) | TypeScript (Node) | **Older non-tokenized Checkout**, v1.2.0-beta | 2023-08-05 |
| [MunifTanjim/node-bkash](https://github.com/MunifTanjim/node-bkash/tree/cfefd8a0f77715e81e07aeb60480317e4dc755fa) | JavaScript (Node) | Older Checkout, v1.1.0-beta | 2020-08-21 |
| [AbdullahValley/bkash](https://github.com/AbdullahValley/bkash/tree/ec552cefd0edcc142f40d3d82e5070e1666137e7) | PHP | Older Checkout, v1.2.0-beta | 2021-05-02 |

**Issue trackers are nearly empty.**
- Across these libraries and a GitHub-wide search, we found **no public report** of a timed-out Execute completing late, a status other than `Initiated`/`Completed` in Query, or a rate-limit lockout.
- That absence isn't evidence of safety: few of these libraries have many users.

### 1. Execute timeouts

| Library | What happens when Execute times out or fails |
|---|---|
| msilabs/bkash-js (v2) | A `confirmPayment` helper runs Execute. If that fails, times out or isn't `Completed`, it **queries once, immediately**. It returns the query result if that's `Completed`, and otherwise the original Execute error (or the query result). No waiting, no re-query, no re-create. The default timeout is 30 s. ([client.ts L21](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/client.ts#L21), [L74–L76](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/client.ts#L74-L76), [L156–L176](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/client.ts#L156-L176)) |
| msilabs/bkash (v2, PHP) | Plain `executePayment`, with no query fallback helper in this version ([BkashClient.php L74](https://github.com/msilabs/bkash/blob/e15fe6dae6adaa28afd6d63682cc1dc07132cc2e/src/BkashClient.php#L74)). |
| dreygur/bkashgo | Has a 30 s client deadline. On a deadline error it **queries once**. If the query says `Completed` it reports success; otherwise it returns a timeout error, not a failure. ([request.go L43–L52](https://github.com/dreygur/bkashgo/blob/decaac512a673e0cec32403cf553ed02d4f158e1/hooks/request.go#L43-L52), [payment.go L62–L91](https://github.com/dreygur/bkashgo/blob/decaac512a673e0cec32403cf553ed02d4f158e1/methods/payment.go#L62-L91)) |
| dibakarsutradhar/bkash-rs | **Re-sends Execute automatically.** Every request, Execute included, goes through a retry loop: up to 2 retries by default on any HTTP-client error (timeouts included) or HTTP ≥ 500. The per-request "skip retry" option exists but no caller sets it. ([tokenized.rs L247–L257](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/tokenized.rs#L247-L257), [transport.rs L206–L210](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/transport.rs#L206-L210), [L247](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/transport.rs#L247), [error.rs L60–L65](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/error.rs#L60-L65), [config.rs L202–L203](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/config.rs#L202-L203)) |
| Irfan-Chowdhury/bkash-tokenized-checkout | Sets **no timeout** on the Execute request (curl's default is to wait indefinitely), and has no query fallback ([BkashPayment.php L178–L208](https://github.com/Irfan-Chowdhury/bkash-tokenized-checkout/blob/fe285fa1f80259a013638c7ef34cb91cd71b0eb8/src/Payment/BkashPayment.php#L178-L208)). |
| codeboxrcodehub/flutter-bkash | No query fallback after Execute ([pay_without_agreement_api.dart L75–L90](https://github.com/codeboxrcodehub/flutter-bkash/blob/94d9031f662a8c028fcce0d59b7a2f2fe157bc72/lib/src/apis/pay_without_agreement_api.dart#L75-L90)). |
| shahriar-shojib/bkash-payment-gateway (older Checkout) | Turns **any** non-bKash error during Execute into the message "Timeout of 30 Seconds Exceeded While Executing Payment, Please Query the Payment" ([index.ts L113–L126](https://github.com/shahriar-shojib/bkash-payment-gateway/blob/717576cd8725b63b7298463e3ea38e5db128b843/src/index.ts#L113-L126)). |

**About issue [shahriar-shojib/bkash-payment-gateway#128](https://github.com/shahriar-shojib/bkash-payment-gateway/issues/128).**
- That issue reports exactly that message after calling Execute. It looks like a bKash timeout response, but the text is the **library's own** catch-all.
- So it isn't evidence of bKash behaviour, and it concerns the older Checkout product.

**Takeaways for us:**
- **Agreement:** where libraries handle timeouts at all, they follow bKash's query-first advice.
- **Nobody handles the late-completion case (U14).** None of them waits and re-queries, and none prevents a re-create while the outcome is uncertain. Our design (Part 1 §1) goes further than any of them.
- **Copy:** report a timeout as "unknown, query", never "failed" (bkashgo, msilabs).
- **Avoid:** an automatic retry loop that covers Execute (bkash-rs). It's exactly what bKash says not to do (§4).
- **Avoid:** a catch-all that labels every error a timeout (shahriar-shojib). It hides real errors such as wrong URLs or bad JSON.

### 2. Statuses and success detection

| Library | How it decides success |
|---|---|
| msilabs/bkash-js (v2) | **Allow-list:**<br>• "successful" means HTTP 2xx, no `externalCode` or `errorCode`, and `statusCode` absent or `0000`;<br>• "completed" additionally needs `transactionStatus` (or the agreement or refund equivalent) to be `Completed`.<br>([response.ts L12–L42](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/response.ts#L12-L42)) |
| msilabs/bkash (v2, PHP) | Same allow-list ([BkashResponse.php L27–L41](https://github.com/msilabs/bkash/blob/e15fe6dae6adaa28afd6d63682cc1dc07132cc2e/src/BkashResponse.php#L27-L41), [L52](https://github.com/msilabs/bkash/blob/e15fe6dae6adaa28afd6d63682cc1dc07132cc2e/src/BkashResponse.php#L52)). |
| dreygur/bkashgo | After a timeout, success means `statusCode` `0000` **and** `transactionStatus` `Completed` ([payment.go L72](https://github.com/dreygur/bkashgo/blob/decaac512a673e0cec32403cf553ed02d4f158e1/methods/payment.go#L72)). |
| codeboxrcodehub/flutter-bkash, anbuinfosec/bkash-pgw | Success is `statusCode == "0000"` on Execute. `transactionStatus` isn't checked. This fits v1.2.0-beta, where success bodies carry `statusCode` (§2.7). ([flutter_bkash.dart L93–L98](https://github.com/codeboxrcodehub/flutter-bkash/blob/94d9031f662a8c028fcce0d59b7a2f2fe157bc72/lib/src/flutter_bkash.dart#L93-L98), [callback/route.ts L31](https://github.com/anbuinfosec/bkash-pgw/blob/04785be913a664015ab932881a39d7ae21be55dd/app/api/callback/route.ts#L31)) |
| Irfan-Chowdhury/bkash-tokenized-checkout | **Deny-list.** Execute counts as successful unless its `statusCode` is in a fixed list of error codes, and `transactionStatus` is never checked. ([BkashPayment.php L14](https://github.com/Irfan-Chowdhury/bkash-tokenized-checkout/blob/fe285fa1f80259a013638c7ef34cb91cd71b0eb8/src/Payment/BkashPayment.php#L14), [L160–L176](https://github.com/Irfan-Chowdhury/bkash-tokenized-checkout/blob/fe285fa1f80259a013638c7ef34cb91cd71b0eb8/src/Payment/BkashPayment.php#L160-L176)) The v1.2.0-beta docs say Execute errors carry `errorCode`, not `statusCode` (§2.7). *If that's accurate*, an Execute error would pass this check as a success. We haven't tested it. |
| dibakarsutradhar/bkash-rs | Models seven statuses (`Initiated`, `Completed`, `PendingAuthorized`, `Authorized`, `Expired`, `Cancelled`, `Declined`) ([common.rs L120–L146](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/models/common.rs#L120-L146)). The list matches the docs' generic Transactions table plus `Authorized`, and its comments point to the author's plan, not to observations. Its live sandbox tests are skeletons that stop before the customer approves a payment ([tests/live/sandbox.rs L1–L14](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/tests/live/sandbox.rs#L1-L14)). |

**Takeaways for us:**
- The v2 libraries' allow-list matches our safe default (Part 1 §2), which is independent agreement.
- No library shows an observed status list, so U15 rests on E4.
- **Avoid deny-lists.** An error code we don't know about must never mean success.

### 3. Authorization header

| Form sent | Libraries |
|---|---|
| Raw `id_token` | msilabs/bkash-js ([client.ts L317](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/client.ts#L317)), msilabs/bkash ([BkashClient.php L311](https://github.com/msilabs/bkash/blob/e15fe6dae6adaa28afd6d63682cc1dc07132cc2e/src/BkashClient.php#L311)), Irfan-Chowdhury ([L141](https://github.com/Irfan-Chowdhury/bkash-tokenized-checkout/blob/fe285fa1f80259a013638c7ef34cb91cd71b0eb8/src/Payment/BkashPayment.php#L141), [L191](https://github.com/Irfan-Chowdhury/bkash-tokenized-checkout/blob/fe285fa1f80259a013638c7ef34cb91cd71b0eb8/src/Payment/BkashPayment.php#L191)), flutter-bkash ([L35](https://github.com/codeboxrcodehub/flutter-bkash/blob/94d9031f662a8c028fcce0d59b7a2f2fe157bc72/lib/src/apis/pay_without_agreement_api.dart#L35)), anbuinfosec ([route.ts L21](https://github.com/anbuinfosec/bkash-pgw/blob/04785be913a664015ab932881a39d7ae21be55dd/app/api/callback/route.ts#L21)), and the three older-Checkout libraries |
| `Bearer <id_token>` | dibakarsutradhar/bkash-rs ([transport.rs L37](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/transport.rs#L37), [L278](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/transport.rs#L278)), dreygur/bkashgo ([request.go L51](https://github.com/dreygur/bkashgo/blob/decaac512a673e0cec32403cf553ed02d4f158e1/hooks/request.go#L51)) |

**Takeaways for us:**
- Both v2 libraries send the raw token, and the v2 samples do too. The raw form is the better-supported choice.
- The two `Bearer` libraries both target v1.2.0-beta. If they work, that version may accept both forms, but neither shows evidence of a completed sandbox payment.
- E2 settles C1 for the sandbox. The production smoke check stays.

### 4. Redirect URL key

| Behaviour | Libraries |
|---|---|
| Reads `bkashURL`, falls back to `bKashURL`, and returns null if neither | msilabs/bkash-js ([response.ts L71–L73](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/response.ts#L71-L73)), msilabs/bkash ([BkashResponse.php L100–L103](https://github.com/msilabs/bkash/blob/e15fe6dae6adaa28afd6d63682cc1dc07132cc2e/src/BkashResponse.php#L100-L103)) |
| Reads `bkashURL` only, and uses an **empty string** if it's missing | dibakarsutradhar/bkash-rs ([models/tokenized/payment.rs L120–L121](https://github.com/dibakarsutradhar/bkash-rs/blob/d680a766ac829a129b55b304c1ea4f31e51ec890/src/models/tokenized/payment.rs#L120-L121)), flutter-bkash ([pay_without_agreement_response.dart L95](https://github.com/codeboxrcodehub/flutter-bkash/blob/94d9031f662a8c028fcce0d59b7a2f2fe157bc72/lib/src/apis/models/pay_without_agreement/pay_without_agreement_response.dart#L95)) |
| Reads `bkashURL` only | Irfan-Chowdhury ([BkashPayment.php L73](https://github.com/Irfan-Chowdhury/bkash-tokenized-checkout/blob/fe285fa1f80259a013638c7ef34cb91cd71b0eb8/src/Payment/BkashPayment.php#L73)) |

**Takeaways for us:**
- Nobody reads `bKashURL` alone. Combined with the docs' own sample, `bkashURL` is very likely the real key.
- Our default (both keys, and raise if neither) matches the v2 libraries, and is stricter than an empty-string fallback.
- A v1.2.0-beta Create response quoted in [flutter-bkash#7](https://github.com/codeboxrcodehub/flutter-bkash/issues/7) also shows `bkashURL`, along with `paymentID` and `statusCode` `0000` in a success body. That matches the research's v1.2.0-beta notes (§2.7).

### 5. Token handling

- **Both v2 libraries:**
  - Cache tokens in a store and refresh behind a lock, so concurrent processes don't each fetch a token.
  - If Refresh fails with a network error or a failed response, fall back to a **new Grant** ([client.ts L237–L250](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/client.ts#L237-L250)).
  - Under the strict reading of C4, a failed Refresh followed by a Grant spends two of the hour's calls at once.
- **msilabs/bkash-js only:** retries a whole request once with a fresh token on HTTP 401 ([client.ts L304–L320](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/client.ts#L304-L320)). For Execute, that's a second Execute attempt. It's safe only if a 401 guarantees the first request was never processed, which nobody documents.

**Takeaways for us:**
- **Copy:** the shared store plus lock.
- **Change:** count token calls against the hourly budget before falling back to Grant.
- **Never** auto-retry a state-changing call, even on 401. Re-query instead.

### 6. API versions in the wild

- **The two v2 libraries** (released October–November 2026):
  - sandbox base `https://tokenized.sandbox.bka.sh/v2`;
  - production base `https://tokenized.pay.bka.sh/v2` ([client.ts L17–L18](https://github.com/msilabs/bkash-js/blob/cdef3c483b819f3c3dfeff6c32ea1531acd9b6f2/src/client.ts#L17-L18), [config/bkash.php L27–L28](https://github.com/msilabs/bkash/blob/e15fe6dae6adaa28afd6d63682cc1dc07132cc2e/config/bkash.php#L27-L28)).
  - The production URL is community evidence for U2. The official docs give only the host pattern.
- **Tokenized libraries from 2024–2026:** all use `tokenized.{sandbox,pay}.bka.sh/v1.2.0-beta`.
- **What it suggests:** v1.2.0-beta is still widely used, and v2 is newer. It doesn't tell us which version a new merchant account gets (Part 1 §6).

### What this changes in Part 1

- **Nothing is resolved by this evidence.**
- **It confirms** the safe defaults for U8, C1 and C2: the v2 libraries independently made the same choices.
- **It adds three "don't" rules** for the adapter:
  - no automatic retry around Execute;
  - no deny-list success checks;
  - no catch-all "timeout" errors.
- **It adds one "change" rule:** budget-aware token fallback.
- **It shows the gap:** no one handles the U14 late-completion case, so E6 and our conservative default are the only protection.
