# bKash Tokenized Checkout: API research for the `bd_payments` adapter

- **Research date:** 2026-12-01
- **API version researched:** **v2** (the portal labels it "Tokenized V2"). The default docs at `https://developer.bka.sh/docs/<slug>` serve v2, and the same pages are also under `https://developer.bka.sh/v2/docs/<slug>`. **Which version the maintainer's sandbox account uses is not confirmed** (see U1). The older **v1.2.0-beta** docs were spot-checked only for high-stakes items.
- **Main flow:** Tokenized Checkout **without Agreement**. With Agreement and Auth & Capture appear only where they change an answer.
- **Freshness:** the v2 pages carry `updatedAt` stamps from 2026-09-29 to 2026-10-06. The v1.2.0-beta pages are from 2025-02.

**Scope note.** The only source of truth is the official bKash developer portal (https://developer.bka.sh). Raw Markdown copies of every cited page are saved locally under `docs/gateways/bkash/`, which is gitignored and never committed. This file summarises those pages in our own words. It quotes only short literal tokens: endpoint paths, header and field names, status strings and error codes, with a short paraphrase of each code. Every factual claim cites the page and the section heading it comes from. For callout boxes or badges, the box title appears in quotes. Anything the docs don't clearly state is marked **UNVERIFIED** with an ID (U1, U2, …) that points into the [open-questions list](#unverified--open-questions). Base URLs, endpoint paths and header names are always marked **UNVERIFIED (version-dependent)**. Statements marked *(inference)* or *(adapter recommendation)* are our own reasoning. They are not bKash statements.

---

## 1. Authentication

### 1.1 Token model

- Before any payment API call, get a token from **Grant Token**. Send it in the `Authorization` header on every later call, and rotate it with **Refresh Token** before it expires ([Token Managment › How It Works](https://developer.bka.sh/docs/token-managment-v2)).
- The default token lifetime is **3600 seconds (60 minutes)** ([Token Managment › Token Lifetime and Refresh Rules](https://developer.bka.sh/docs/token-managment-v2); [Grant Token › Success Response](https://developer.bka.sh/docs/grant-token)).
- bKash recommends refreshing **between the 50th and 55th minute** and using the new token from then on ([Token Managment › Token Lifetime and Refresh Rules](https://developer.bka.sh/docs/token-managment-v2); [Grant Token › "Token lifecycle"](https://developer.bka.sh/docs/grant-token)).
- Reuse the token until it expires. Don't call Grant Token before every request. Keep `app_secret` and `refresh_token` server-side only, and call the token endpoints over HTTPS ([Token Managment › "Security considerations"](https://developer.bka.sh/docs/token-managment-v2)).
- The refresh token **expires after 30 days** ([Grant Token › Success Response](https://developer.bka.sh/docs/grant-token); [Refresh Token › Success Response](https://developer.bka.sh/docs/refresh-token)).

### 1.2 Grant Token

- **Endpoint:** `POST https://tokenized.sandbox.bka.sh/v2/tokenized-checkout/auth/grant-token` (sandbox) ([Grant Token › page header](https://developer.bka.sh/docs/grant-token)). **UNVERIFIED (version-dependent)**, U2.
- **Headers** ([Grant Token › Header Parameters](https://developer.bka.sh/docs/grant-token)). Header names are **UNVERIFIED (version-dependent)**, U3.

  | Header | Required | Meaning (paraphrased) |
  |---|---|---|
  | `Content-Type` | yes | `application/json` |
  | `Accept` | no | `application/json` |
  | `username` | yes | merchant username issued by bKash |
  | `password` | yes | merchant password issued by bKash |

- **Body** ([Grant Token › Body Parameters](https://developer.bka.sh/docs/grant-token)): `app_key` and `app_secret`, both required strings issued by bKash.
- **Success response** ([Grant Token › Success Response](https://developer.bka.sh/docs/grant-token)):
  - `id_token`: the access token.
  - `refresh_token`: valid for 30 days.
  - `expires_in`: lifetime in seconds, default 3600. The table types it as a string, but the sample returns the number `3600` (C3, U7).
  - `token_type`: default `Bearer`.
  - The success sample also contains `statusCode` `"0000"` and `statusMessage` `"Successful"`, which the table doesn't list ([Grant Token › Request Response Sample](https://developer.bka.sh/docs/grant-token)).
- **Error response** uses `statusCode` / `statusMessage` ([Grant Token › Error Response](https://developer.bka.sh/docs/grant-token)). That is a **different shape** from the payment APIs, which use `externalCode` / `errorMessageEn` (§8.1). The failure sample returns `statusCode` `9999` with an invalid-credentials message ([Grant Token › Request Response Sample](https://developer.bka.sh/docs/grant-token)). Code 9999 is not on the official Error Codes pages (C11).
- Page badges show a **30 s timeout** and **max 2 calls / hour** ([Grant Token › page header badges](https://developer.bka.sh/docs/grant-token)).

### 1.3 Refresh Token

- **Endpoint:** `POST https://tokenized.sandbox.bka.sh/v2/tokenized-checkout/auth/refresh-token` ([Refresh Token › page header](https://developer.bka.sh/docs/refresh-token)). **UNVERIFIED (version-dependent)**, U2.
- **Headers:** the same as Grant Token. `username` and `password` are still required ([Refresh Token › Header Parameters](https://developer.bka.sh/docs/refresh-token)).
- **Body:** `app_key`, `app_secret` and `refresh_token`, all required. The refresh token is the one returned by the most recent Grant or Refresh call ([Refresh Token › Body Parameters](https://developer.bka.sh/docs/refresh-token)).
- **Response:** the same fields as Grant Token. The returned `refresh_token` is described as an updated token with a 30-day expiry ([Refresh Token › Success Response](https://developer.bka.sh/docs/refresh-token)). The docs don't say whether the old refresh token stops working once a new one is issued: **UNVERIFIED** (U6).
- The failure sample also uses `statusCode` `9999`, this time with a generic system-error message ([Refresh Token › Request Response Sample](https://developer.bka.sh/docs/refresh-token)). Grant Token uses the same code for bad credentials (C11).

### 1.4 Rate limit on token calls

- Token Managment says not to call Grant **or** Refresh Token more than twice per hour. Going over returns an error and **blocks refresh calls** for one hour ([Token Managment › Token Lifetime and Refresh Rules](https://developer.bka.sh/docs/token-managment-v2)).
- The Grant and Refresh pages each say not to call "this" more than twice within an hour, and that going over **blocks the app** for one hour ([Grant Token › "Token lifecycle"](https://developer.bka.sh/docs/grant-token); [Refresh Token › "Token lifecycle"](https://developer.bka.sh/docs/refresh-token)).
- Is the limit shared between Grant and Refresh or separate for each? What exactly gets blocked? Which error code signals the block? **UNVERIFIED** (U5, C4).
- *(inference)* Several workers or hosts that each call Grant on their own could hit this limit quickly and lock the merchant out for an hour. Tokens should be cached and shared per credential set, which matches the token-store rule in `CLAUDE.md`.

### 1.5 Headers on every other API call

| Header | Documented value | Source |
|---|---|---|
| `Authorization` | the token from Grant Token (see the Bearer-prefix question below) | [Create Payment › Header Parameters](https://developer.bka.sh/docs/create-payment-3) |
| `X-App-Key` | the app key issued by bKash. Spelled `X-APP-Key` on the Query, Search and Refund pages. | [Create Payment › Header Parameters](https://developer.bka.sh/docs/create-payment-3); [Query Payment › Header Parameters](https://developer.bka.sh/docs/query-payment) |
| `Content-Type` | `application/json` | [Create Payment › Header Parameters](https://developer.bka.sh/docs/create-payment-3) |

All header names are **UNVERIFIED (version-dependent)** (U3). The two spellings of the app-key header shouldn't matter, because HTTP header names are case-insensitive under the HTTP spec. That point is general HTTP knowledge, not something bKash states.

**Bearer prefix or raw token: UNVERIFIED (U4, C1).**
- The parameter tables describe the value as a "Bearer token from Grant Token API" ([Create Payment › Header Parameters](https://developer.bka.sh/docs/create-payment-3)).
- The Authentication page shows `Authorization: Bearer <token>` ([Authentication › Bearer Token](https://developer.bka.sh/docs/token-authentication)).
- But every v2 curl sample sends the raw token with no prefix (`authorization: id_token`) ([Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3); [Execute Payment › Request Response Sample](https://developer.bka.sh/docs/execute-payment-4); [Query Payment › Request Response Sample](https://developer.bka.sh/docs/query-payment)).

### 1.6 v1.2.0-beta spot check (authentication)

- **Same:** v1.2.0-beta also sends `username` and `password` as headers and `app_key` / `app_secret` in the body. Refresh adds `refresh_token` ([v1.2.0-beta Grant Token › Request Headers, Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/grant-token-3); [v1.2.0-beta Refresh Token › Request Headers, Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/refresh-token-3)).
- **Different paths:** in v1.2.0-beta the base URL is given at onboarding. The grant path is written as `{base_URL}/checkout/token/grant` in the text but as `/tokenized/checkout/token/grant` in the sample (C20). Refresh is `{base_URL}/tokenized/checkout/token/refresh` ([v1.2.0-beta Grant Token › Sample Request](https://developer.bka.sh/v1.2.0-beta/docs/grant-token-3); [v1.2.0-beta Refresh Token › intro](https://developer.bka.sh/v1.2.0-beta/docs/refresh-token-3)).
- **Authorization value:** v1.2.0-beta describes it as the `id_token` value and doesn't mention a Bearer prefix ([v1.2.0-beta Create Payment › Request Headers](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1)).
- **Rate limit:** the v1.2.0-beta two-per-hour warning is attached to the **Refresh Token** API only, with a one-hour block ([v1.2.0-beta Token Management Overview › Token Management Steps](https://developer.bka.sh/v1.2.0-beta/docs/token-management-overview-3)). The 30-day refresh-token lifetime doesn't appear in the v1.2.0-beta grant page ([v1.2.0-beta Grant Token › Response Parameters](https://developer.bka.sh/v1.2.0-beta/docs/grant-token-3)).

---

## 2. Payment lifecycle (create → redirect → callback → execute)

### 2.1 Steps

([Tokenized Without Agreement › Payment Flow](https://developer.bka.sh/docs/tokenized-without-agreement))

1. Your server calls **Create Payment**.
2. If that succeeds, send the customer to the returned bKash URL. Use that URL exactly as returned: don't build, modify or hardcode it ([Tokenized Without Agreement › Important Implementation Notes ("Use the returned bKash URL")](https://developer.bka.sh/docs/tokenized-without-agreement)).
3. On the bKash page the customer enters their wallet number, then a 6-digit OTP, then their wallet PIN. The merchant never collects these ([Tokenized Without Agreement › Important Implementation Notes ("Don't collect customer credentials")](https://developer.bka.sh/docs/tokenized-without-agreement)).
4. bKash sends the customer back through the success, failure or cancelled callback URL.
5. After a **success** callback, your server calls **Execute Payment**.
6. A successful Execute response means the payment is complete.

### 2.2 Create Payment

- **Endpoint:** `POST https://tokenized.sandbox.bka.sh/v2/tokenized-checkout/payment/create` ([Create Payment › page header](https://developer.bka.sh/docs/create-payment-3)). **UNVERIFIED (version-dependent)**, U2.
- **Body** ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)). Formats are covered in §6.

  | Field | Required | Notes (paraphrased) |
  |---|---|---|
  | `payerReference` | yes | Max 255 characters, regex `^[^<>&]*$`. If it holds a wallet number, the bKash page pre-fills it. |
  | `callbackURL` | yes | Base URL that bKash appends the result to |
  | `amount` | yes | Typed `BigDecimal` |
  | `currency` | yes | Only `BDT` |
  | `intent` | yes | `sale` |
  | `merchantInvoiceNumber` | yes | Max 255 characters, regex `^[^<>&]*$` |
  | `subMerchantName` | no | Aggregators only. Max 80 characters. |
  | `merchantAssociationInfo` | no | Aggregators only. TLV format, max 255 characters. |

- **Success response** ([Create Payment › Success Response](https://developer.bka.sh/docs/create-payment-3)):
  - Identifiers and status: `paymentId`, `paymentCreateTime`, and `transactionStatus` (`Initiated` on creation).
  - Echoed request values: `amount`, `currency`, `intent`, `merchantInvoiceNumber`, `callbackURL`.
  - The redirect URL. The table calls it `bKashURL`, but the sample JSON key is `bkashURL` (C2, U10). In every v2 Create sample the URL's host is `sandbox.payment.bkash.com`. That's a `bkash.com` host, not the `bka.sh` domain the API uses ([Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3); [Create Agreement › Request Response Sample](https://developer.bka.sh/docs/create-agreement-1)). No page gives the production host (U35).
  - Callback URLs: `successCallbackURL`, `failureCallbackURL`, `cancelledCallbackURL`.
  - `signature`: described only as a unique value used for validation.
- **The v2 success sample has no `statusCode`/`statusMessage`** ([Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3)).
- **Error response** ([Create Payment › Error Response](https://developer.bka.sh/docs/create-payment-3)):
  - Documented fields: `externalCode` and `errorMessageEn`.
  - The sample also includes `internalCode` and `errorMessageBn`. It shows external code `2007` for an invalid currency ([Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3)).

### 2.3 Execute Payment

- **Endpoint:** `POST https://tokenized.sandbox.bka.sh/v2/tokenized-checkout/payment/execute` ([Execute Payment › page header](https://developer.bka.sh/docs/execute-payment-4)). **UNVERIFIED (version-dependent)**, U2.
- Call it only after the customer's verification succeeded **and** the success callback arrived ([Execute Payment › intro](https://developer.bka.sh/docs/execute-payment-4)).
- **Body:** `paymentId` only ([Execute Payment › Body Parameters](https://developer.bka.sh/docs/execute-payment-4)).
- **Success response** ([Execute Payment › Success Response](https://developer.bka.sh/docs/execute-payment-4)):
  - Status and IDs: `paymentId`, `trxId` (created when the payment completes successfully), and `transactionStatus` (`Completed` on success).
  - Payer details: `payerAccount`, `payerReference`, `payerType`.
  - Echoed details: `merchantInvoiceNumber`, `subMerchantName`, `amount`, `currency`, `intent`, plus `paymentExecuteTime`.
  - Coupon-related amounts: `creditedAmount`, `couponAmount`, `maxRefundableAmount`.
  - As with Create, the v2 success sample has no `statusCode` ([Execute Payment › Request Response Sample](https://developer.bka.sh/docs/execute-payment-4)).
- **Error response:** `externalCode` / `errorMessageEn`. The failure sample shows `2062`, "payment already completed" ([Execute Payment › Error Response, Request Response Sample](https://developer.bka.sh/docs/execute-payment-4)).

### 2.4 Query Payment (status check)

- **Endpoint:** `POST https://tokenized.sandbox.bka.sh/v2/tokenized-checkout/query/payment`, with body `paymentId` ([Query Payment › page header, Body Parameters](https://developer.bka.sh/docs/query-payment)). **UNVERIFIED (version-dependent)**, U2.
- The page summary describes it as the standard fallback when Execute times out ([Query Payment › intro](https://developer.bka.sh/docs/query-payment)).
- **Response:**
  - `transactionStatus` and `verificationStatus` (values in §2.5).
  - `trxId`, which appears once the payment completes.
  - Amounts and fees: `amount`, `currency`, `serviceFee`, and the coupon fields.
  - Timestamps: `paymentCreateTime`, `paymentExecuteTime`, `paymentUpdateTime`.
  - The invoice comes back as **`merchantInvoice`**, not `merchantInvoiceNumber`.

  ([Query Payment › Success Response](https://developer.bka.sh/docs/query-payment))
- **Search Transaction** (`POST .../v2/tokenized-checkout/general/search-transaction`, body `trxId`) looks up a completed transaction by `trxId`. Its `transactionStatus` is described as the final state ([Search Transaction › page header, Body Parameters, Success Response](https://developer.bka.sh/docs/search-transaction)).

### 2.5 Every documented status value

| Step / API | Field | Values | Meaning (paraphrased) | Source |
|---|---|---|---|---|
| Create Payment | `transactionStatus` | `Initiated` | Returned when the payment is created | [Create Payment › Success Response](https://developer.bka.sh/docs/create-payment-3) |
| Callback (redirect) | query param `status` | `success`, `failure`, `cancel` | Which callback URL bKash used. The value is `cancel`, not `cancelled`. | [Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3) |
| Execute Payment | `transactionStatus` | `Completed` | Payment succeeded. `trxId` is created. | [Execute Payment › Success Response](https://developer.bka.sh/docs/execute-payment-4) |
| Query Payment | `transactionStatus` | `Completed`, `Initiated` | `Completed` means success. `Initiated` also covers cases where the customer's verification was **cancelled or failed**. | [Query Payment › Success Response](https://developer.bka.sh/docs/query-payment) |
| Query Payment | `verificationStatus` | `Incomplete`, `Complete` | Whether the customer finished verification on the bKash page | [Query Payment › Success Response](https://developer.bka.sh/docs/query-payment) |
| Search Transaction | `transactionStatus` | `Completed` (only value seen in samples) | Final state of the transaction | [Search Transaction › Success Response, Request Response Sample](https://developer.bka.sh/docs/search-transaction) |
| Any transaction (generic page) | "Trx Status" | `Initiated`, `Completed`, `Pending Authorized`, `Expired`, `Cancelled`, `Declined` | `Initiated`: newly created, pending checks. `Completed`: money moved. `Pending Authorized`: waiting for manual approval. `Expired`: a pending-authorized transaction that was rejected or ran out of time. `Cancelled`: stopped by the initiator, rejected, bad mandatory parameters, or a bad third-party response. `Declined`: failed a limit rule, insufficient balance, or failed account verification. | [Transactions › Transaction Status](https://developer.bka.sh/docs/transactions) |
| All payment APIs | `payerType` | `Customer`, `Agent`, `Merchant`, `Corporate Merchant` | Type of payer | [Execute Payment › Success Response](https://developer.bka.sh/docs/execute-payment-4) |
| Token APIs only (v2) | `statusCode` / `statusMessage` | `0000` / `Successful` on success. `9999` in both failure samples. | Token-call outcome | [Grant Token › Request Response Sample](https://developer.bka.sh/docs/grant-token); [Refresh Token › Request Response Sample](https://developer.bka.sh/docs/refresh-token) |
| Refund, Refund Status | `refundTransactionStatus` | `Completed` | Refund succeeded (§5) | [Refund › Success Response](https://developer.bka.sh/docs/refund) |

The Transactions page is generic. It doesn't say which of its statuses Query Payment can actually return for a tokenized payment, and Query Payment documents only two. **UNVERIFIED** (U15, C9).

**Only where other flows change the answer:**
- **Auth & Capture:**
  - Create uses `intent` `authorization` ([Create Payment (Auth & Capture) › Body Parameters](https://developer.bka.sh/docs/create-payment-woa-auth-cap)).
  - Execute returns `transactionStatus` `Authorized` ([Execute Payment (Auth & Capture) › Success Response](https://developer.bka.sh/docs/execute-payment-woa-auth-cap)).
  - Capture returns `Completed` ([Capture Payment without Agreement › Success Response](https://developer.bka.sh/docs/capture-payment-woa-agreement)).
  - Void returns `Cancelled` ([Void Payment without Agreement › Success Response](https://developer.bka.sh/docs/void-payment-woa-agreement)).
  - The overview pages instead name the states "Captured", "Voided" and "Expired" (C9) ([Tokenized Auth & Capture › Void Payment](https://developer.bka.sh/docs/tokenized-auth-capture); [Without Agreement (Auth & Capture) › Important Implementation Notes](https://developer.bka.sh/docs/without-agreement-auth-cap)).
- **With Agreement:** `agreementStatus` moves through `Initiated` (Create Agreement), `Completed` (Execute Agreement) and `Cancelled` (Cancel Agreement) ([Create Agreement › Success Response](https://developer.bka.sh/docs/create-agreement-1); [Execute Agreement › Success Response](https://developer.bka.sh/docs/execute-agreement-1); [Cancel Agreement › Success Response](https://developer.bka.sh/docs/cancel-agreement-1)). Callback URLs for payments with an agreement also carry `agreementId` ([Create Payment with Agreement › Request Response Sample](https://developer.bka.sh/docs/create-payment-with-agreement)).

### 2.6 Telling success from error: UNVERIFIED (U8)

- **No v2 page documents HTTP status codes** for success or error responses (searched every saved page).
- v2 payment-API errors carry `internalCode`, `externalCode`, `errorMessageEn` and `errorMessageBn`. Merchants should identify the error by `externalCode` and show `errorMessageEn` to the customer ([Error Codes › Error Response](https://developer.bka.sh/docs/error-codes)).
- v2 success bodies for Create and Execute have no status code field (§2.2, §2.3).
- *(adapter recommendation)* Until the sandbox has been observed, treat a response as successful only when it has no `externalCode` **and** `transactionStatus` matches the expected value. Treat anything else as an error or unknown.

### 2.7 v1.2.0-beta spot check (lifecycle)

- **Paths:** `{base_URL}/tokenized/checkout/create` and `{base_URL}/tokenized/checkout/execute`, with the base URL given at onboarding ([v1.2.0-beta Create Payment › intro](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1); [v1.2.0-beta Execute Payment › intro](https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1)).
- **JSON key casing:** `paymentID`, `trxID` and `agreementID` in v1.2.0-beta, against `paymentId`, `trxId` and `agreementId` in v2 ([v1.2.0-beta Execute Payment › Request Parameters, Success Response Parameters](https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1)).
- **Success bodies:** v1.2.0-beta Create and Execute success bodies **include `statusCode` `0000` and `statusMessage` `Successful`** ([v1.2.0-beta Execute Payment › Sample Response](https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1); [v1.2.0-beta Create Payment › Sample Response](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1)).
- **Error bodies:** v1.2.0-beta Create and Execute errors use `errorCode` / `errorMessage` instead of `externalCode` / `errorMessageEn` ([v1.2.0-beta Execute Payment › Error Response Parameters](https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1)).
- **Status values that match v2:** `transactionStatus` is `Initiated` after Create and `Completed` on a successful Execute. The callback `status` values are the same: `success`, `failure`, `cancel` ([v1.2.0-beta Create Payment › Success Response Parameters, Sample Response](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1); [v1.2.0-beta Execute Payment › Success Response Parameters](https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1)).
- **Scope caveat:** the v1.2.0-beta "Tokenized Checkout" pages describe the **with-agreement** flow. Create requires `agreementID` and `mode` `0001` ([v1.2.0-beta Create Payment › Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1)). The v1.2.0-beta without-agreement equivalent sits under a separate "Checkout (URL Based)" section that wasn't researched (U33).

---

## 3. Callback / redirect

**What it contains**
- `callbackURL` is required on Create Payment and is the base URL that bKash appends the result to ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)).
- The with-agreement pages describe the same field as the URL bKash **redirects the customer** to when verification completes, is cancelled or fails ([Create Agreement › Body Parameters](https://developer.bka.sh/docs/create-agreement-1); [Create Payment with Agreement › Body Parameters](https://developer.bka.sh/docs/create-payment-with-agreement)). So it's a browser redirect. **The HTTP method isn't documented** (U11).
- Create Payment returns three ready-made URLs: `successCallbackURL`, `failureCallbackURL` and `cancelledCallbackURL` ([Create Payment › Success Response](https://developer.bka.sh/docs/create-payment-3)). In the sample, each one is the `callbackURL` plus three query parameters ([Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3)):
  - `paymentID`, with a capital `ID`. JSON bodies use `paymentId`.
  - `status`: `success`, `failure` or `cancel`.
  - `signature`
- *(v1.2.0-beta evidence only)* When the `callbackURL` already has a query string, bKash appends these parameters with `&` ([v1.2.0-beta Create Payment › Sample Response](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1)).
- **`signature`:** documented only as a unique value used for validation. No algorithm or verification steps are given ([Create Payment › Success Response](https://developer.bka.sh/docs/create-payment-3)). In the sample, the callback URLs carry the same value as the Create response's `signature` field. Whether merchants are meant to compare the two is **UNVERIFIED** (U12). Either way it doesn't replace server-side confirmation.
- Whether the failure callback includes a reason or error code isn't documented (U11).

**What must be confirmed server-side before the payment counts as successful**
- A callback is **not** final confirmation. A success callback only means it's time to call Execute. Mark an order paid only after a **successful Execute Payment response** or a **`Completed` status from Query Payment** ([Tokenized Without Agreement › Important Implementation Notes ("Callback isn't final confirmation")](https://developer.bka.sh/docs/tokenized-without-agreement)).
- The confirming fields are:
  - from Execute: `transactionStatus` = `Completed`, plus the `trxId` that is created on success ([Execute Payment › Success Response](https://developer.bka.sh/docs/execute-payment-4));
  - from Query: `transactionStatus` = `Completed`, with `trxId` present once complete ([Query Payment › Success Response](https://developer.bka.sh/docs/query-payment)).
- Keep a clear link between the internal order reference and the bKash payment, so callbacks and Execute or Query responses update the right order ([Tokenized Without Agreement › Important Implementation Notes ("Order and transaction mapping")](https://developer.bka.sh/docs/tokenized-without-agreement)).
- *(adapter recommendation, not a bKash requirement)* Also check that `paymentId`, `amount`, `currency` and the invoice number in the confirming response match the stored order. Remember Query returns the invoice as `merchantInvoice`.
- For a `failure` or `cancel` callback, the docs only say to handle each outcome accordingly ([Tokenized Without Agreement › Important Implementation Notes ("Configure your callback URLs")](https://developer.bka.sh/docs/tokenized-without-agreement)). Query Payment will report `Initiated` for cancelled or failed verification ([Query Payment › Success Response](https://developer.bka.sh/docs/query-payment)).

**Instant Payment Notification (IPN, webhook)**
- bKash can POST notifications to a merchant listener URL, which bKash technical support provisions during onboarding. The listener must acknowledge a one-time subscription confirmation first ([Instant Payment Notification › Configure Your Webhook Listener, Subscribing to Events](https://developer.bka.sh/page/instant-payment-notification)).
- The sample payloads are Amazon SNS messages ([Instant Payment Notification › Subscription Confirmation Payload](https://developer.bka.sh/page/instant-payment-notification)).
- Notifications are sent **only for successfully completed payments** ([Instant Payment Notification › "Successful transactions only"](https://developer.bka.sh/page/instant-payment-notification)).
- The payload carries `trxID`, `transactionStatus`, `amount`, `currency`, and in some samples `merchantInvoiceNumber`. It has **no `paymentId`** ([Instant Payment Notification › Regular Payment Payload](https://developer.bka.sh/page/instant-payment-notification)).
- The page says every notification is signed, but gives no verification steps ([Instant Payment Notification › intro](https://developer.bka.sh/page/instant-payment-notification)). The docs never say an IPN can replace Execute or Query as payment confirmation. **UNVERIFIED** (U28).

---

## 4. Execute timeouts, idempotency and time windows

**Documented behaviour**
- bKash APIs use a default **30-second timeout**. A missing response doesn't mean the payment failed ([Tokenized Without Agreement › Payment Flow ("Timeout")](https://developer.bka.sh/docs/tokenized-without-agreement); [Tokenized Without Agreement › Important Implementation Notes ("A timeout isn't a failure")](https://developer.bka.sh/docs/tokenized-without-agreement)).
- **If Execute doesn't respond within 30 s,** call **Query Payment** ([Execute Payment › "Pending payments"](https://developer.bka.sh/docs/execute-payment-4); [Tokenized Without Agreement › Payment Flow ("If Execute Payment doesn't respond")](https://developer.bka.sh/docs/tokenized-without-agreement)):
  - `Initiated`: start again from **Create Payment**, which means a new payment and a new `paymentId`;
  - `Completed`: confirm success and don't retry.
- **Don't retry Execute directly.** Query first ([Tokenized Without Agreement › Important Implementation Notes ("Handling pending payments")](https://developer.bka.sh/docs/tokenized-without-agreement)). Build in duplicate protection so a retry after a timeout can't create a second payment ([Tokenized Without Agreement › Important Implementation Notes ("Guard against duplicates")](https://developer.bka.sh/docs/tokenized-without-agreement)).
- **`paymentId` rules** ([Create Payment › Success Response](https://developer.bka.sh/docs/create-payment-3); [Execute Payment › Body Parameters](https://developer.bka.sh/docs/execute-payment-4)):
  - valid for **24 hours from creation**;
  - can be used to execute **only once**;
  - **can't be reused after an execute attempt, whatever the result**;
  - still usable afterwards for query and search.
- v1.2.0-beta states the 24-hour expiry and the single-execution rule too, with two differences ([v1.2.0-beta Execute Payment › Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1)):
  - It says the ID can't be executed again once the merchant has **received a success or failure response**. v2 says "regardless of the result". Neither version covers the case where no response arrived (U13).
  - It adds that an expired payment ID returns a "session of this payment has timed out" error message, with no code given.

**Not documented: UNVERIFIED**
- **Is Execute idempotent? UNVERIFIED (U13).** The docs say a `paymentId` can be executed once, but not what a second call returns: an error, or the original result replayed.
  - The error list has `2062` (payment already completed) and `2117` (payment execution already completed). The Execute failure sample shows `2062`. But that sample isn't labelled as the reply to a repeated call ([Execute Payment › Request Response Sample](https://developer.bka.sh/docs/execute-payment-4)).
  - The docs also don't say whether an Execute call that **timed out on our side** counts as an "attempt" that uses up the `paymentId`.
  - Don't build the adapter on idempotent replay.
- **Can the status change after Query? UNVERIFIED (U14).** After an Execute timeout, could Query return `Initiated` and the in-flight Execute still complete later? The docs give no settling delay.
- **Other Query results after a timeout: UNVERIFIED (U15).** The docs don't say what to do if Query returns anything other than `Initiated` or `Completed`.
- **Query itself timing out: UNVERIFIED (U16).** The docs don't cover this.
- **Customer-side time windows: UNVERIFIED (U17).** Codes `2018` and `2019` show that OTP and PIN entry have expiry windows, but their length isn't documented ([Error Codes › Payment](https://developer.bka.sh/docs/payment-error-codes)). The only documented window for executing a created payment is the 24-hour `paymentId` validity.

**Other flows (only where the answer changes)**
- **With Agreement:** same query-then-decide rule ([Tokenized With Agreement › Payment Flow ("If Execute Payment doesn't respond")](https://developer.bka.sh/docs/tokenized-with-agreement)).
- **Auth & Capture, after Execute:** the success state to check for is `Authorized` instead of `Completed` ([Without Agreement (Auth & Capture) › Authorize Payment ("If Execute Payment doesn't respond")](https://developer.bka.sh/docs/without-agreement-auth-cap)).
- **Auth & Capture, Capture and Void:** for these two calls bKash's guidance is the opposite: retry the same call until it succeeds, with duplicate protection ([Without Agreement (Auth & Capture) › Important Implementation Notes ("Capture and Void retry")](https://developer.bka.sh/docs/without-agreement-auth-cap)).
- **Auth & Capture, hold expiry:** the authorization expires automatically if not captured or voided ([Tokenized Auth & Capture › Authorize Payment](https://developer.bka.sh/docs/tokenized-auth-capture)). The void pages' badges disagree on how long that takes (C17).

---

## 5. Refunds

- **Endpoint:** `POST https://tokenized.sandbox.bka.sh/v2/tokenized-checkout/refund/payment/transaction` ([Refund › page header](https://developer.bka.sh/docs/refund)). **UNVERIFIED (version-dependent)**, U2. The v1.2.0-beta refund page documents the same `/v2/tokenized-checkout/refund/...` paths ([v1.2.0-beta Refund Transaction › intro](https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4)).
- **Headers:** `X-APP-Key`, `Authorization`, `Content-Type` ([Refund › Header Parameters](https://developer.bka.sh/docs/refund)).
- **Body** (all fields required) ([Refund › Body Parameters](https://developer.bka.sh/docs/refund)):

  | Field | Notes (paraphrased) |
  |---|---|
  | `paymentId` | From the original Create Payment |
  | `trxId` | The original payment's transaction ID |
  | `refundAmount` | Typed `BigDecimal`. At most two decimal places, and no more than `maxRefundableAmount`. |
  | `sku` | Product tag. Max 255 characters. |
  | `reason` | Refund reason. Max 255 characters. |

- **Success response:**
  - Fields: `originalTrxId`, `refundTrxId`, `refundTransactionStatus` (`Completed` on success), `originalTrxAmount`, `refundAmount`, `currency`, `completedTime`, `sku`, `reason` ([Refund › Success Response](https://developer.bka.sh/docs/refund)).
  - Errors use `externalCode` / `errorMessageEn` ([Refund › Error Response](https://developer.bka.sh/docs/refund)).
  - Other `refundTransactionStatus` values aren't documented in v2 (U23). v1.2.0-beta says any status other than `Completed` should be treated as a failed refund ([v1.2.0-beta Refund Transaction › System Interaction](https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4)).
- **Full vs partial:** both are supported ([Refund Transaction › Key Points](https://developer.bka.sh/docs/refund-transaction)). There is **no field that marks a refund as full or partial**. You only set `refundAmount` ([Refund › Body Parameters](https://developer.bka.sh/docs/refund)). *(inference)* A full refund is a refund of the whole `maxRefundableAmount`.
- **Limits** ([Refund Transaction › Key Points](https://developer.bka.sh/docs/refund-transaction); [Refund › "Multiple partial refunds" banner, page header badges](https://developer.bka.sh/docs/refund)):
  - **Count:** up to **10 refunds** per transaction.
  - **Amount:** the total of all refunds can never exceed **`maxRefundableAmount`**. For coupon payments this is lower than the original amount ([Refund Transaction › Coupon Associated Payment Refund](https://developer.bka.sh/docs/refund-transaction)). The FAQ instead caps refunds at the original payment value (C7).
  - **Time window:** within **60 days** of the transaction date ([FAQ › "What is the refund timeline and policy?"](https://developer.bka.sh/docs/faq) agrees). Code `2071`'s message leaves the number of days as a placeholder ([Error Codes › Refund](https://developer.bka.sh/docs/refund-error-codes)). So whether 60 days applies to every merchant is **UNVERIFIED** (U34).
  - **Duplicates:** a duplicate refund isn't allowed **within 10 minutes**. What counts as a duplicate (same amount? same `trxId`?) and which error code it returns are **UNVERIFIED** (U21).
  - **Minimum refund amount:** not documented (U24).
  - **Funding:** refunds are paid from the merchant's current collection balance ([Refund Transaction › intro](https://developer.bka.sh/docs/refund-transaction)).
- **Checking refund status:**
  - **Endpoint:** `POST https://tokenized.sandbox.bka.sh/v2/tokenized-checkout/refund/payment/status`, with body `paymentId` + `trxId` ([Refund Status › page header, Body Parameters](https://developer.bka.sh/docs/refund-status)).
  - **Response:** `originalTrxId`, `originalTrxAmount`, `originalTrxCompletedTime`, and a list `refundTransactions[]`. Each entry has `refundTrxId`, `refundTransactionStatus`, `refundAmount` and `completedTime`. The list is the full refund history for the transaction ([Refund Status › Success Response](https://developer.bka.sh/docs/refund-status)).
  - **Which `trxId` to send is ambiguous (C5, U22).** The table describes it as a unique refund-request ID per payment, but the sample sends the **original payment's** `trxId`. The v1.2.0-beta page says it's the `trxId` from Execute ([v1.2.0-beta Refund Status › Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/refund-status-3)).
  - The Refund Transaction overview also says status can be checked "using the same API" with `paymentID` and `trxID` (C6).
- **Refund timeout:** if Refund doesn't respond within 30 s, call Refund Status. If no successful refund matches that time and amount, call Refund again. If it is already `Completed`, confirm success ([Refund › "Pending refund"](https://developer.bka.sh/docs/refund)). How this squares with the 10-minute duplicate rule is **UNVERIFIED** (U21).
- **Refund-specific error codes** are listed in §8. `2127` means the transaction isn't completed yet, and `2071` means it's past the refund window ([Error Codes › Refund](https://developer.bka.sh/docs/refund-error-codes)).
- **Sample bug:** the v2 request sample has malformed JSON for `refundAmount` ([Refund › Request Response Sample](https://developer.bka.sh/docs/refund)), C14. The v1.2.0-beta sample sends it as a string such as `"1"`, and the v1.2.0-beta table types it as a string with an example like 25.20 ([v1.2.0-beta Refund Transaction › Request Parameters, Sample Request](https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4)).

---

## 6. Formats and identifiers

**Amount**
- **Type:** Create Payment types `amount` as `BigDecimal`, but the sample sends it as a **JSON string** (`"2.90"`) ([Create Payment › Body Parameters, Request Response Sample](https://developer.bka.sh/docs/create-payment-3)). v1.2.0-beta types it as a string ([v1.2.0-beta Create Payment › Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1)). Whether v2 also accepts a JSON number is **UNVERIFIED** (U18).
- **Responses:** amounts come back as strings, and the formatting varies between samples: `"2.90"`, `"20"`, `"20.00"`, `"16.0"` ([Execute Payment › Request Response Sample](https://developer.bka.sh/docs/execute-payment-4); [Query Payment › Request Response Sample](https://developer.bka.sh/docs/query-payment); [Search Transaction › Request Response Sample](https://developer.bka.sh/docs/search-transaction)). *(adapter recommendation)* Parse amounts to BigDecimal and compare them as numbers, never as strings.
- **Decimals and limits:** the allowed decimal places for a **payment** amount aren't documented in v2. Refunds allow at most two ([Refund › Body Parameters](https://developer.bka.sh/docs/refund)). No minimum or maximum amount is documented. Code `2006` (invalid amount) exists. **UNVERIFIED** (U18).
- **Coupons:** the meaning of `creditedAmount`, `couponAmount` and `maxRefundableAmount` is ambiguous on coupon payments (C13, U29) ([Execute Payment › Success Response, Request Response Sample ("Coupon Payment Response")](https://developer.bka.sh/docs/execute-payment-4); [Instant Payment Notification › Amount Calculation](https://developer.bka.sh/page/instant-payment-notification)).

**Currency and intent**
- **Currency:** only `BDT` is supported ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)).
- **Intent:** `sale` for this flow ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)). The v1.2.0-beta table says "Sale" but its sample sends `sale` ([v1.2.0-beta Create Payment › Request Parameters, Sample Request](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1)).

**`merchantInvoiceNumber`**
- **Constraints:** required string, **max length 255**, must match regex `^[^<>&]*$`, so no `<`, `>` or `&` ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)).
- **Uniqueness:** v2 calls it only "your invoice ID for this payment". v1.2.0-beta calls it a unique merchant-side invoice number for this specific payment ([v1.2.0-beta Create Payment › Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1)). Whether **bKash enforces** uniqueness, over what scope (per merchant account, per time window), and which error a reuse returns are **UNVERIFIED** (U19). The list has `2031` (invalid merchant invoice number) and `2029` ("duplicate for all transactions", meaning unexplained).
- **Field name:** echoed as `merchantInvoiceNumber` by Create and Execute but as **`merchantInvoice`** by Query Payment ([Query Payment › Success Response](https://developer.bka.sh/docs/query-payment)). IPN payloads use `merchantInvoiceNumber` ([Instant Payment Notification › Regular Payment Payload](https://developer.bka.sh/page/instant-payment-notification)).

**Other request fields**
- `payerReference`: required, max 255, same regex. A wallet number placed here is pre-filled on the bKash page ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)).
- `subMerchantName` (max 80) and `merchantAssociationInfo` (max 255, TLV using the tags `MI`, `MW`, `RF`): for aggregators only ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)).
- `callbackURL`: required. No format rules are documented (HTTPS? length? existing query string?), but code `2049` (invalid merchant callback URL) exists (U20).

**Identifiers**
- `paymentId` and `trxId` are bKash-generated strings. No format or length is documented. *(inference)* Treat them as opaque strings.
- **Key casing differs** between v2 JSON bodies, the callback query and v1.2.0-beta (§2.7, U10):
  - `paymentId` in v2 bodies; `paymentID` in the callback query and in v1.2.0-beta;
  - `trxId` in v2 bodies; `trxID` in v1.2.0-beta and in IPN payloads.

**Timestamps**
- Documented pattern: `yyyy-MM-dd'T'HH:mm:ss'GMT'Z`. Some pages put a space before `'GMT'` ([Create Payment › Success Response](https://developer.bka.sh/docs/create-payment-3); [Execute Payment › Success Response](https://developer.bka.sh/docs/execute-payment-4)).
- The samples look different. They have milliseconds after a colon and a space before the zone, e.g. `2026-09-20T12:31:28:970 GMT+0600` ([Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3)). The Refund Status sample drops the zone altogether ([Refund Status › Request Response Sample](https://developer.bka.sh/docs/refund-status)). C8, U32.

**Payer account format**
- `payerAccount` appears as `017…` in the Execute sample but `88017…` in the Search sample ([Execute Payment › Request Response Sample](https://developer.bka.sh/docs/execute-payment-4); [Search Transaction › Request Response Sample](https://developer.bka.sh/docs/search-transaction)).

---

## 7. Client timeouts and rate limits

**Timeouts**
- **Server timeout:** bKash's documented default for **every** API call is **30 seconds** ([Tokenized Without Agreement › Payment Flow ("Timeout")](https://developer.bka.sh/docs/tokenized-without-agreement)). Each API page shows a "30s timeout" badge, for example [Create Payment](https://developer.bka.sh/docs/create-payment-3), [Execute Payment](https://developer.bka.sh/docs/execute-payment-4), [Query Payment](https://developer.bka.sh/docs/query-payment), [Refund](https://developer.bka.sh/docs/refund), [Refund Status](https://developer.bka.sh/docs/refund-status), [Grant Token](https://developer.bka.sh/docs/grant-token) and [Refresh Token](https://developer.bka.sh/docs/refresh-token).
- v1.2.0-beta likewise tells merchants to use 30 s as the default timeout ([v1.2.0-beta Refund Transaction › System Interaction](https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4)).
- **Our client timeouts:** no separate connect or read timeouts are recommended (U27). *(adapter recommendation)* Use a read timeout of at least 30 s, so we don't give up on a call bKash is still within its own window to answer. Every timeout on a state-changing call goes through the Query path (§4).
- **TLS:** the gateway supports **TLS 1.2 or higher** only ([Product Overview › "bKash now supports TLS 1.2 or upper versions only"](https://developer.bka.sh/docs/product-overview)).

**Rate limits**
- **Token calls:** at most 2 Grant/Refresh calls per hour, with a one-hour block if exceeded (§1.4, U5).
- **Refunds:** no duplicate refund within 10 minutes ([Refund Transaction › Key Points](https://developer.bka.sh/docs/refund-transaction)), U21.
- **Everything else:** **no rate limit is documented** for Create, Execute, Query, Search, Refund or Refund Status (U26).
- The FAQ's 2-minute duplicate rule covers **B2B Payout** only, not tokenized checkout ([FAQ › "Is there a restriction to prevent duplicate transactions?"](https://developer.bka.sh/docs/faq)).
- The v1.2.0-beta "Usage Plan" page has a title and no content ([v1.2.0-beta Usage Plan](https://developer.bka.sh/v1.2.0-beta/page/usage-plan)).

**Endpoints**
- The sandbox host pattern is `https://<service-name>.sandbox.bka.sh` and the production pattern is `https://<service-name>.pay.bka.sh` ([Product Overview › Steps for Using bKash Payment Gateway ("Sandbox endpoint", "Production endpoint")](https://developer.bka.sh/docs/product-overview)).
- The exact v2 production base URL for tokenized checkout isn't stated. **UNVERIFIED (version-dependent)** (U2).

---

## 8. Error codes

### 8.1 Error response shapes

- **v2 payment, query and refund APIs:** `internalCode` (bKash-internal), `externalCode` (the code merchants should act on), `errorMessageEn` (show this to the customer) and `errorMessageBn` ([Error Codes › Error Response](https://developer.bka.sh/docs/error-codes)).
- **v2 token APIs:** `statusCode` / `statusMessage` (§1.2).
- **v1.2.0-beta:** Create and Execute use `errorCode` / `errorMessage` ([v1.2.0-beta Execute Payment › Error Response Parameters](https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1)). The v1.2.0-beta refund pages use `externalCode` / `errorMessageEn` ([v1.2.0-beta Refund Transaction › Error Response](https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4)).
- **Where errors are shown:** some errors are displayed on the bKash payment page itself (frontend errors). Others come back through the API (backend errors) ([Error Codes › Payment ("How errors are handled")](https://developer.bka.sh/docs/payment-error-codes)). The docs don't say which codes fall into which group, so some codes below may never reach our API client (U30).

### 8.2 Count check

- The **Payment** error page lists **74** codes ([Error Codes › Payment](https://developer.bka.sh/docs/payment-error-codes)).
- The **Refund** error page lists **14** rows ([Error Codes › Refund](https://developer.bka.sh/docs/refund-error-codes)). One of them, `2023`, is also on the Payment page, so there are 13 refund-only codes.
- Altogether that's **88 rows and 87 distinct codes**. The counts were checked by script against the local copies, and every row appears below. 2023 appears once per page.
- **v1.2.0-beta check:**
  - The v1.2.0-beta Error Codes page has the **same 74 codes with identical descriptions** (diffed) ([v1.2.0-beta Error Codes](https://developer.bka.sh/v1.2.0-beta/docs/error-codes)).
  - The v1.2.0-beta Refund Transaction page lists the same 14 refund rows ([v1.2.0-beta Refund Transaction › Error codes specific to Refund](https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4)).
  - The v1.2.0-beta Refund Status page lists only 12, leaving out `2127` and `2023` ([v1.2.0-beta Refund Status › Error codes specific to Refund](https://developer.bka.sh/v1.2.0-beta/docs/refund-status-3)).
- **Codes seen in samples but missing from the official list** (not counted above), C11:
  - `9999`: Grant and Refresh failures, with two different meanings;
  - `3045`: the Refund Status failure sample, whose message matches what the list assigns to `2077`;
  - `0000`: the token success `statusCode`.
- There is no `2070` in the list.

### 8.3 Groups

**What the groups mean (adapter terms):**
- **Retryable:** a later attempt may succeed with no change on the merchant side. For Execute, retrying never means re-executing the same `paymentId`. It means Query, then possibly a new Create (§4).
- **User-cancelled:** the customer stopped or abandoned the flow. A plain cancel arrives as the callback `status=cancel` and has no error code on the list ([Create Payment › Request Response Sample](https://developer.bka.sh/docs/create-payment-3)).
- **Declined:** the customer's account or the business rules refused the transaction.
- **Configuration/credential:** the merchant has to fix something. This group includes request-validation errors.
- **Unclassified / unclear:** the code alone doesn't tell us. The safe default is to **Query** the payment before deciding.

**Basis:** the docs say nothing about retryability for any code. The one exception is `503`, whose own description says to try again later. Every other grouping below is **inferred from the code's description: (grouping inferred — UNVERIFIED)**. "P" means the Payment error page ([Error Codes › Payment](https://developer.bka.sh/docs/payment-error-codes)) and "R" means the Refund error page ([Error Codes › Refund](https://developer.bka.sh/docs/refund-error-codes)).

#### Retryable (1)

| Code | Page | Meaning (paraphrased) | Basis |
|---|---|---|---|
| 503 | P | System is down for maintenance; try later | Stated in the code's own description ([Error Codes › Payment](https://developer.bka.sh/docs/payment-error-codes)) |

#### User-cancelled / abandoned (2)

| Code | Page | Meaning (paraphrased) | Basis |
|---|---|---|---|
| 2018 | P | OTP entry window ran out | (grouping inferred — UNVERIFIED): customer didn't finish in time |
| 2019 | P | PIN entry window ran out | (grouping inferred — UNVERIFIED): customer didn't finish in time |

#### Declined (17)

All entries are **(grouping inferred — UNVERIFIED)**. Where noted, the grouping fits the `Declined` definition (failed limit rule, insufficient balance, or failed account verification) on [Transactions › Transaction Status](https://developer.bka.sh/docs/transactions). That page doesn't link any error code to that status.

| Code | Page | Meaning (paraphrased) | Note |
|---|---|---|---|
| 2009 | P | Wallet not valid | Account verification |
| 2010 | P | OTP not valid | Customer verification |
| 2011 | P | PIN not valid | Customer verification |
| 2013 | P | Resend limit reached | Customer verification |
| 2014 | P | Wrong PIN | Customer verification |
| 2015 | P | Too many wrong PIN attempts | Customer verification |
| 2016 | P | Wrong verification code | Customer verification |
| 2017 | P | Too many wrong verification attempts | Customer verification |
| 2023 | P | Insufficient balance | Fits the Declined definition |
| 2037 | P | Debit party's account state forbids the transaction | Fits the Declined definition (account verification) |
| 2038 | P | Debit party's identity tag forbids the transaction | Same as above |
| 2045 | P | Customer's mobile number (MSISDN) doesn't exist | Account verification |
| 2057 | P | Not a bKash account | Account verification |
| 2058 | P | Not a customer wallet | Account verification |
| 2059 | P | Repeated OTP request in one session refused | Customer verification |
| 2071 | R | Refund past the allowed number of days | Refund refused by the 60-day rule |
| 2023 | R | Insufficient balance | Refund context. *(inference)* Probably the **merchant's** collection balance, since refunds are paid from it ([Refund Transaction › intro](https://developer.bka.sh/docs/refund-transaction)). The merchant might fix it by topping up (U25). |

#### Configuration / credential, including request validation (30)

All entries are **(grouping inferred — UNVERIFIED)**.

| Code | Page | Meaning (paraphrased) | Sub-group |
|---|---|---|---|
| 2001 | P | App key not valid | Credential |
| 2035 | P | Reversal failed: initiator lacks permission | Merchant permission |
| 2042 | P | Same as 2035 (duplicate wording) | Merchant permission |
| 2061 | P | Only the party that started the agreement or payment may do this | *(inference)* Wrong credential set for this `paymentId`. Relevant for multi-tenant setups. |
| 2063 | P | Mode doesn't match the request data | Product configuration |
| 2067 | P | Permission not valid | Merchant permission |
| 2079 | R | App token not valid | Credential. Could also mean an expired token (U9). |
| 2080 | R | Identity not permitted to initiate this | Merchant permission |
| 2082 | R | Merchant not permitted to initiate this | Merchant permission |
| 2002 | P | Payment ID not valid | Request validation |
| 2004 | P | `firstPaymentDate` not valid | Request validation. Recurring-only field, not used by this flow. |
| 2005 | P | Frequency not valid | Request validation. Recurring-only field. |
| 2006 | P | Amount not valid | Request validation |
| 2007 | P | Currency not valid | Request validation |
| 2008 | P | Intent not valid | Request validation |
| 2025 | P | Request body not valid | Request validation |
| 2026 | P | Reversal amount exceeds the original | Request validation (refund) |
| 2028 | P | Reversal failed: transaction serial number not found | Request validation (refund) |
| 2031 | P | Merchant invoice number not valid | Request validation |
| 2047 | P | TLV data badly formatted | Request validation (`merchantAssociationInfo`) |
| 2048 | P | Payer reference not valid | Request validation |
| 2049 | P | Merchant callback URL not valid | Request validation |
| 2065 | P | Mandatory field missing | Request validation |
| 2118 | P | Platform value not valid | Request validation. No "platform" field appears in the v2 Create Payment docs. |
| 2072 | R | Refund amount not valid | Request validation |
| 2073 | R | SKU not valid | Request validation |
| 2075 | R | SKU too long | Request validation |
| 2076 | R | Reason too long | Request validation |
| 2077 | R | Transaction ID not valid | Request validation |
| 2078 | R | Reason not valid | Request validation |

#### Unclassified / unclear (38)

All entries are **(grouping inferred — UNVERIFIED)**. Safe default: query the payment or refund state before deciding anything.

| Code | Page | Meaning (paraphrased) | Why it's unclear |
|---|---|---|---|
| 2003 | P | Processing failed | No detail. Might be transient. |
| 2020 | P | Exception occurred | No detail. Might be transient. |
| 2024 | P | Exception occurred (same wording as 2020) | No detail. Might be transient. |
| 2033 | P | Transaction not found | Bad input, or a not-yet-visible state? |
| 2034 | P | Can't reverse: already reversed | State conflict |
| 2056 | P | Payment state not valid | State conflict. Query to resolve. |
| 2060 | P | Prerequisite for executing the payment not met | *(inference)* Possibly Execute called before verification finished. Query to resolve. |
| 2062 | P | Payment already completed | State conflict. **Could mean an earlier Execute succeeded.** Query; don't treat as a decline. |
| 2068 | P | Transaction already completed | Same as above |
| 2069 | P | Transaction already cancelled | State conflict |
| 2117 | P | Payment execution already completed | Same as 2062 |
| 2119 | P | Authorized payment already processed | Auth & Capture state conflict |
| 2127 | R | Transaction not completed yet | Refund attempted too early, or the payment never completed |
| 2074 | R | Transaction can't be reversed | No reason given |
| 2012 | P | Receiver mobile number not valid | Unclear whose number ("receiver") is meant |
| 2039 | P | Credit party's account state forbids the transaction | The credit party is the merchant for a payment but the customer for a refund |
| 2040 | P | Credit party's identity tag forbids the transaction | Same as above |
| 2041 | P | Credit party's identity state doesn't support the service | Same as above |
| 2043 | P | Subscriber's security credential incorrect | Customer PIN, or merchant credentials? |
| 2044 | P | Identity not subscribed to a product with this service, or not active | Customer or merchant side? |
| 2046 | P | Identity not subscribed to a product with the requested service | Customer or merchant side? |
| 2081 | R | Debit or credit party's identity state forbids the transaction | Either side |
| 2029 | P | "Duplicate for all transactions" | Meaning not explained. Maybe duplicate detection (U19). |
| 2032 | P | Transfer type not valid | No such field in this flow |
| 2064 | P | Product mode currently unavailable | Configuration, or temporary? |
| 2021 | P | Mandate ID not valid | Mandate/direct-debit only. Not expected in this flow. |
| 2022 | P | Mandate doesn't exist | Mandate only |
| 2027 | P | Mandate already exists for this payer reference | Mandate only |
| 2030 | P | Mandate request type not valid | Mandate only |
| 2036 | P | Direct-debit mandate not active | Mandate only |
| 2050 | P | Agreement already exists between payer and merchant | Agreement flow only |
| 2051 | P | Agreement ID not valid | Agreement flow only |
| 2052 | P | Agreement incomplete | Agreement flow only |
| 2053 | P | Agreement already cancelled | Agreement flow only |
| 2054 | P | Prerequisite for executing the agreement not met | Agreement flow only |
| 2055 | P | Agreement state not valid | Agreement flow only |
| 2066 | P | Agreement not shared with another merchant | Agreement flow only |
| 2116 | P | Agreement execution already completed | Agreement flow only |

**Tally:** 1 + 2 + 17 + 30 + 38 = **88 rows**. That's 74 rows from the Payment page and 14 from the Refund page, or 87 distinct codes, which matches the source pages.

---

## UNVERIFIED / open questions

Each item says how it can be settled **without contacting bKash support** (the verification plan rules that out). Where nothing can settle it, the item names the cautious design that ships permanently. Items marked ★ are the most important for a safe adapter.

| ID | Open question | How to resolve |
|---|---|---|
| U1 ★ | Which API version (v2 or v1.2.0-beta) the maintainer's sandbox credentials are for. Paths, JSON key casing (`paymentId`/`paymentID`) and error shapes all depend on it. | Sandbox E1 shows which version our credentials work with. The first production onboarding settles it for production: the issued base URL shows the version. Meanwhile: v2 only, with an explicit `api_version` ([ADR-0008](../adr/0008-api-version-strategy.md)). |
| U2 | Base URLs and endpoint paths (version-dependent). The v2 production base URL isn't stated; only the pattern `https://<service-name>.pay.bka.sh` is. | The first production onboarding and the go-live smoke check. Meanwhile: an inferred default, overridable only to a `*.pay.bka.sh` host ([ADR-0008](../adr/0008-api-version-strategy.md)). |
| U3 | Header names (version-dependent). They're documented the same way in both versions, but marked per scope rules. | Observe in sandbox. |
| U4 ★ | Whether `Authorization` takes the raw `id_token` or `Bearer <id_token>`. The docs contradict each other (C1). | Sandbox E2 tries both forms. If the sandbox accepts both, the go-live smoke check decides. Meanwhile: the raw token, with a per-client override ([ADR-0005](../adr/0005-wire-format-and-contradictions.md)). |
| U5 | Scope of the 2-calls/hour token limit (shared Grant+Refresh, or per endpoint), what gets blocked (refresh only, or the whole app), and which error signals it | Sandbox E8, with our own credentials only and run last. It can block the account for an hour. A mocked sandbox only hints at production, so the strictest reading ships permanently ([ADR-0007](../adr/0007-token-management.md)). |
| U6 | Whether Refresh invalidates the previous `refresh_token`, and how the 30-day lifetime counts | In the sandbox: refresh, then try the old refresh token. That spends one of the hour's token calls. Meanwhile: always store the new refresh token ([ADR-0007](../adr/0007-token-management.md)). |
| U7 | Whether `expires_in` is a string or a number | Observe in sandbox. Parse both. |
| U8 ★ | How to tell success from error: HTTP status codes are undocumented, v2 success bodies have no `statusCode`, and errors carry `externalCode` | Observe in sandbox (record fixtures for success, each error type and timeouts). |
| U9 | Which error an expired or invalid `id_token` returns on payment APIs (maybe `2079` on refunds?) | Observe in sandbox. |
| U10 | JSON key casing of the redirect URL (`bkashURL` or `bKashURL`) and of other fields | Observe in sandbox. Accept both until then. |
| U11 | Callback mechanics: HTTP method, whether it's always a browser redirect, whether `failure` carries a reason or code, and whether a callback ever comes for an abandoned session | Sandbox E3 and E4, recorded in devtools. Meanwhile: accept GET and POST. Callbacks are hints only ([ADR-0010](../adr/0010-rails-integration-and-callbacks.md)). |
| U12 | How (or whether) to validate the callback `signature`. Is comparing it with the Create response's `signature` the intended check? | Can't be settled without bKash support. Callbacks are never trusted, so v0.1 doesn't verify the signature ([ADR-0003](../adr/0003-payment-status-model.md), [ADR-0010](../adr/0010-rails-integration-and-callbacks.md)). |
| U13 ★ | Whether Execute is idempotent: what a second Execute on the same `paymentId` returns (the original body, `2062`, `2117`, something else?), and whether a timed-out Execute counts as the one allowed attempt | Sandbox E3 (a second Execute on a completed payment) and E6 (after a timeout). Meanwhile: Execute is never re-sent, and `2062`/`2068`/`2117` mean an ambiguous outcome ([ADR-0001](../adr/0001-ambiguous-execute-outcomes.md)). |
| U14 ★ | After an Execute timeout, can Query show `Initiated` while the Execute still completes later? Is there a safe wait before acting on `Initiated`? | Sandbox E6 can show the race exists, but never that it doesn't. Without support it stays open, so the settling window and the final check ship permanently ([ADR-0001](../adr/0001-ambiguous-execute-outcomes.md)). |
| U15 ★ | Every `transactionStatus` Query Payment can return for this flow: does a failed, declined or expired payment show `Initiated` or one of the generic statuses (`Cancelled`, `Declined`, `Expired`, …)? What does Execute return when it fails for a declined reason? | Sandbox E4 (declined, cancelled and abandoned payments). Meanwhile: undocumented values map to `unknown` ([ADR-0003](../adr/0003-payment-status-model.md)). |
| U16 | Query behaviour after the 24-hour `paymentId` expiry, and what to do when Query itself times out | Sandbox E4, including a Query after expiry. Meanwhile: a failed Query gives `unknown`/`verification_failed`. The final check is capped and then handed to a person ([ADR-0010](../adr/0010-rails-integration-and-callbacks.md)). |
| U17 | How long the OTP and PIN verification windows last (codes 2018/2019) | Sandbox E4 (wrong OTP or PIN until the page gives up) shows only the sandbox's windows. It doesn't affect the design: an unexecuted payment never moves money. |
| U18 | Amount: string or number, allowed decimal places, minimum and maximum (maybe per merchant) | Sandbox E2, plus the plan's optional amount runs. Meanwhile: a two-decimal string on requests, strict parsing on responses ([ADR-0004](../adr/0004-success-detection-classifier.md), [ADR-0005](../adr/0005-wire-format-and-contradictions.md)). |
| U19 ★ | Whether bKash enforces uniqueness of `merchantInvoiceNumber`, over what scope and time window, and with which error (maybe `2029`?) | Sandbox E7 (create twice with the same invoice number). It doesn't affect the design: every payment gets a fresh reference, and only one error-table row depends on it ([ADR-0002](../adr/0002-merchant-reference-and-one-active-payment.md)). |
| U20 | Constraints on `callbackURL` (HTTPS only? length? existing query strings?) | Observe in sandbox. |
| U21 | What counts as a "duplicate refund" in the 10-minute rule, its error code, and how the "refund again if no matching refund" timeout advice fits with it | The plan's optional refund runs, before v0.2. v0.1 has no refund API ([ADR-0014](../adr/0014-no-refund-api-in-v0-1.md)). |
| U22 | Which `trxId` Refund Status expects (original payment or refund). The sample and v1.2.0-beta suggest the original (C5). | Observe in sandbox. |
| U23 | `refundTransactionStatus` values other than `Completed` in v2 | The plan's optional refund runs, before v0.2 ([ADR-0014](../adr/0014-no-refund-api-in-v0-1.md)). |
| U24 | Minimum refund amount, string vs number for `refundAmount`, and how a full refund is signalled (no flag is documented) | Observe in sandbox. |
| U25 | Whether `2023` on refunds refers to the merchant's collection balance | Hard to provoke in the sandbox. Revisit with the refund work in v0.2 ([ADR-0014](../adr/0014-no-refund-api-in-v0-1.md)). |
| U26 | Rate limits on non-token APIs (none documented) | Can't be settled without bKash support. No rate limit is assumed. The gem never retries on its own, so it can't cause a burst of requests ([ADR-0001](../adr/0001-ambiguous-execute-outcomes.md), [ADR-0006](../adr/0006-errors-raise-or-return.md)). |
| U27 | Recommended client connect and read timeouts beyond "30 s default" | Can't be settled without bKash support. Defaults: read 35 s (at least bKash's 30 s), open 5 s, write 5 s ([ADR-0009](../adr/0009-public-api-shape.md)). The total also delays the start of the settling window ([ADR-0001](../adr/0001-ambiguous-execute-outcomes.md)). |
| U28 | IPN: how to verify signatures, whether an IPN may count as payment confirmation for tokenized checkout, and how to match an IPN to a payment. There's no `paymentId` field. One sample's `transactionReference` contains a `TR…` string that looks like a payment ID, but the page says `transactionReference` is only present for Checkout iFrame and customer-app payments ([Instant Payment Notification › M2M via PGW Payment Payload, Regular Payment Payload](https://developer.bka.sh/page/instant-payment-notification)). | Can't be settled without bKash support. v0.1 doesn't use IPN ([ADR-0003](../adr/0003-payment-status-model.md)). |
| U29 | Coupon semantics: is `amount` the pre-coupon or post-coupon value in Execute/Query, and what does `creditedAmount` mean? (C13) | The sandbox only helps if a coupon payment can be produced, and none is documented. Meanwhile: a coupon mismatch fails closed to `unknown`/`mismatch` ([ADR-0003](../adr/0003-payment-status-model.md)). |
| U30 | Which error codes are "frontend" (shown only on the bKash page) and which can come back through the API | Sandbox E4 and E5 show which codes reach the API there. Every code is in the error table either way ([ADR-0006](../adr/0006-errors-raise-or-return.md)). |
| U31 | A complete error list, including codes seen in samples but not listed (`9999`, `3045`) | Collected over time from sandbox runs (E1–E8) and production reports. Meanwhile: an unknown code is `unrecognised`, which makes Execute `unknown` ([ADR-0006](../adr/0006-errors-raise-or-return.md)). |
| U32 | Exact timestamp formats (the documented pattern doesn't match the samples) | Observe in sandbox. Parse leniently. |
| U33 | The v1.2.0-beta *without-agreement* flow (its Tokenized pages cover the with-agreement flow; the "Checkout (URL Based)" section wasn't researched) | Research it only if U1 shows the sandbox is v1.2.0-beta. |
| U34 | Whether the 60-day refund window is the same for every merchant: `2071`'s message has a placeholder for the number of days ([Error Codes › Refund](https://developer.bka.sh/docs/refund-error-codes)). Also unknown: whether the window starts at payment creation or completion. This matters for late completions found by the final check ([ADR-0001](../adr/0001-ambiguous-execute-outcomes.md)). | Check the merchant agreement or onboarding pack at the first production onboarding. Can't be observed in the sandbox without waiting out the window. |
| U35 | The production host of the redirect URL (`bkashURL`). The v2 samples show only the sandbox host, `sandbox.payment.bkash.com` (§2.2). The adapter checks redirect hosts against an allow-list ([ADR-0004](../adr/0004-success-detection-classifier.md)). | The first production Create (go-live smoke check). |
| U36 | Whether a Refresh or a new Grant invalidates the previous `id_token` before its expiry. The docs only say to use the new token from then on ([Token Managment › Token Lifetime and Refresh Rules](https://developer.bka.sh/docs/token-managment-v2)). This decides whether processes may keep using an old token after another process has refreshed ([ADR-0007](../adr/0007-token-management.md)). | Observe in the sandbox: refresh, then call Query with the old `id_token`. That spends one of the hour's two token calls. |
| U37 | How `app_secret` rotation works: who can trigger it, whether the old secret keeps working for a while, and whether `id_token`s and refresh tokens issued under it stay valid. The docs only say to rotate credentials immediately if a token or secret is exposed ([Token Managment › Security considerations](https://developer.bka.sh/docs/token-managment-v2)). This decides whether any rotation could avoid a full restart ([ADR-0007](../adr/0007-token-management.md)). | Ask bKash merchant support in writing at the first production onboarding. No sandbox experiment is planned: we know of no way to trigger a rotation ourselves. |

---

## Contradictions

| ID | Contradiction | Sources |
|---|---|---|
| C1 | `Authorization`: the tables say "Bearer token" and the Authentication page shows `Bearer <token>`, but every v2 sample sends the raw `id_token`, and v1.2.0-beta says the `id_token` value | [Create Payment › Header Parameters, Request Response Sample](https://developer.bka.sh/docs/create-payment-3); [Authentication › Bearer Token](https://developer.bka.sh/docs/token-authentication); [v1.2.0-beta Create Payment › Request Headers](https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1) |
| C2 | Redirect URL key: `bKashURL` in the Create Payment table vs `bkashURL` in its sample and in the Create Payment with Agreement table | [Create Payment › Success Response, Request Response Sample](https://developer.bka.sh/docs/create-payment-3); [Create Payment with Agreement › Success Response](https://developer.bka.sh/docs/create-payment-with-agreement) |
| C3 | `expires_in` typed as a string, but the sample returns the number 3600 | [Grant Token › Success Response, Request Response Sample](https://developer.bka.sh/docs/grant-token) |
| C4 | Token limit: "Grant or Refresh" with refresh calls blocked, vs "this" API with the app blocked, vs (v1.2.0-beta) the Refresh API only | [Token Managment › Token Lifetime and Refresh Rules](https://developer.bka.sh/docs/token-managment-v2); [Grant Token › "Token lifecycle"](https://developer.bka.sh/docs/grant-token); [v1.2.0-beta Token Management Overview › Token Management Steps](https://developer.bka.sh/v1.2.0-beta/docs/token-management-overview-3) |
| C5 | Refund Status `trxId`: described as a unique refund-request ID per payment, but the sample uses the original payment `trxId`, and v1.2.0-beta says it's the `trxId` from Execute | [Refund Status › Body Parameters, Request Response Sample](https://developer.bka.sh/docs/refund-status); [v1.2.0-beta Refund Status › Request Parameters](https://developer.bka.sh/v1.2.0-beta/docs/refund-status-3) |
| C6 | The Refund Transaction overview says status is checked with "the same API" (passing `paymentID` and `trxID`), but Refund Status has its own endpoint `/refund/payment/status` | [Refund Transaction › intro](https://developer.bka.sh/docs/refund-transaction); [Refund Status › page header](https://developer.bka.sh/docs/refund-status) |
| C7 | Refund cap: the FAQ says total refunds can't exceed the original payment value; the Refund pages say they can't exceed `maxRefundableAmount`, which is lower for coupon payments | [FAQ › "What is the refund timeline and policy?"](https://developer.bka.sh/docs/faq); [Refund Transaction › Coupon Associated Payment Refund](https://developer.bka.sh/docs/refund-transaction) |
| C8 | The documented timestamp pattern doesn't match the samples (milliseconds after a colon, a space before the zone). The Refund Status sample has no zone at all. | [Create Payment › Success Response, Request Response Sample](https://developer.bka.sh/docs/create-payment-3); [Refund Status › Success Response, Request Response Sample](https://developer.bka.sh/docs/refund-status) |
| C9 | Status sets: Query Payment documents only `Completed`/`Initiated`, but the Transactions page lists six statuses. Auth & Capture overviews say Captured/Voided/Expired, but the Capture/Void APIs return `Completed`/`Cancelled`. | [Query Payment › Success Response](https://developer.bka.sh/docs/query-payment); [Transactions › Transaction Status](https://developer.bka.sh/docs/transactions); [Without Agreement (Auth & Capture) › Important Implementation Notes](https://developer.bka.sh/docs/without-agreement-auth-cap); [Capture Payment without Agreement › Success Response](https://developer.bka.sh/docs/capture-payment-woa-agreement); [Void Payment without Agreement › Success Response](https://developer.bka.sh/docs/void-payment-woa-agreement) |
| C10 | Common Features says Query Payment uses the transaction ID and Search Transaction accepts merchant reference, date range or status. The API pages take only `paymentId` (Query) and only `trxId` (Search). | [Common Features › Query Payment, Search Transaction](https://developer.bka.sh/docs/common-features); [Query Payment › Body Parameters](https://developer.bka.sh/docs/query-payment); [Search Transaction › Body Parameters](https://developer.bka.sh/docs/search-transaction) |
| C11 | Codes in samples that aren't on the Error Codes pages: `9999` (used for both bad credentials and a system error), `3045` (whose message the list assigns to `2077`). The `2119` sample message also differs from the list's wording. | [Grant Token › Request Response Sample](https://developer.bka.sh/docs/grant-token); [Refresh Token › Request Response Sample](https://developer.bka.sh/docs/refresh-token); [Refund Status › Request Response Sample](https://developer.bka.sh/docs/refund-status); [Execute Payment (Auth & Capture) › Request Response Sample](https://developer.bka.sh/docs/execute-payment-woa-auth-cap); [Error Codes › Payment](https://developer.bka.sh/docs/payment-error-codes); [Error Codes › Refund](https://developer.bka.sh/docs/refund-error-codes) |
| C12 | IPN: the text says `Message` is a JSON string, but the samples show a JSON object. The sample `transactionType` `1003` isn't in the reference table. | [Instant Payment Notification › Regular Payment Payload, Transaction Type Reference](https://developer.bka.sh/page/instant-payment-notification) |
| C13 | Coupon amounts: the Execute coupon sample shows `amount` 20, `couponAmount` 4.00, `creditedAmount` 20.00 (described as the amount *after* the coupon) and `maxRefundableAmount` 16. The IPN page defines `amount` as the post-coupon amount the customer paid, with `saleAmount` as the original. | [Execute Payment › Success Response, Request Response Sample](https://developer.bka.sh/docs/execute-payment-4); [Instant Payment Notification › Amount Calculation](https://developer.bka.sh/page/instant-payment-notification) |
| C14 | The Refund request sample has malformed JSON for `refundAmount` | [Refund › Request Response Sample](https://developer.bka.sh/docs/refund) |
| C15 | The Capture (without agreement) header shows `/payment/capture`, but its curl sample calls `/payment-with-agreement/capture` (Auth & Capture only) | [Capture Payment without Agreement › page header, Request Response Sample](https://developer.bka.sh/docs/capture-payment-woa-agreement) |
| C16 | The Auth & Capture overview says capture can be for less than the authorized amount, but the Capture API body has only `paymentId`, no amount (Auth & Capture only) | [Tokenized Auth & Capture › Capture Payment](https://developer.bka.sh/docs/tokenized-auth-capture); [Capture Payment without Agreement › Body Parameters](https://developer.bka.sh/docs/capture-payment-woa-agreement) |
| C17 | Auto-void window: "3-5 days" on the without-agreement Void page vs "30s" on the with-agreement Void page (Auth & Capture only) | [Void Payment without Agreement › page header badges](https://developer.bka.sh/docs/void-payment-woa-agreement); [Void Payment with Agreement › page header badges](https://developer.bka.sh/docs/void-payment-with-agreement) |
| C18 | Create Payment with Agreement sample: the request amount is "20" but the response echoes "210" | [Create Payment with Agreement › Request Response Sample](https://developer.bka.sh/docs/create-payment-with-agreement) |
| C19 | Header spelled `X-App-Key` (Create/Execute) vs `X-APP-Key` (Query/Search/Refund). Probably harmless, since HTTP header names are case-insensitive. | [Create Payment › Header Parameters](https://developer.bka.sh/docs/create-payment-3); [Query Payment › Header Parameters](https://developer.bka.sh/docs/query-payment) |
| C20 | v1.2.0-beta Grant Token: the text path `/checkout/token/grant` vs the sample path `/tokenized/checkout/token/grant` | [v1.2.0-beta Grant Token › intro, Sample Request](https://developer.bka.sh/v1.2.0-beta/docs/grant-token-3) |
| C21 | v1.2.0-beta refunds: the overview says a payment can be refunded only once **and** that multiple refunds are allowed. Refund Transaction says up to 10. | [v1.2.0-beta Refund API Overview › intro](https://developer.bka.sh/v1.2.0-beta/docs/refund-api-overview); [v1.2.0-beta Refund Transaction › intro](https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4) |

---

## Sources

The v2 pages are cited by their default URL `https://developer.bka.sh/docs/<slug>`, which serves v2 (verified from the rendered page's version metadata: version "2", stable). Local copies live under `docs/gateways/bkash/`, which is gitignored. All of them were fetched as raw Markdown from `<url>.md`. No page needed a WebFetch fallback.

### v2: cited

| Page | URL | Local copy |
|---|---|---|
| Token Managment | https://developer.bka.sh/docs/token-managment-v2 | `docs/gateways/bkash/token-managment-v2.md` |
| Grant Token | https://developer.bka.sh/docs/grant-token | `docs/gateways/bkash/grant-token.md` |
| Refresh Token | https://developer.bka.sh/docs/refresh-token | `docs/gateways/bkash/refresh-token.md` |
| Authentication | https://developer.bka.sh/docs/token-authentication | `docs/gateways/bkash/token-authentication.md` |
| Tokenized Without Agreement | https://developer.bka.sh/docs/tokenized-without-agreement | `docs/gateways/bkash/tokenized-without-agreement.md` |
| Create Payment | https://developer.bka.sh/docs/create-payment-3 | `docs/gateways/bkash/create-payment-3.md` |
| Execute Payment | https://developer.bka.sh/docs/execute-payment-4 | `docs/gateways/bkash/execute-payment-4.md` |
| Query Payment | https://developer.bka.sh/docs/query-payment | `docs/gateways/bkash/query-payment.md` |
| Search Transaction | https://developer.bka.sh/docs/search-transaction | `docs/gateways/bkash/search-transaction.md` |
| Refund Transaction | https://developer.bka.sh/docs/refund-transaction | `docs/gateways/bkash/refund-transaction.md` |
| Refund | https://developer.bka.sh/docs/refund | `docs/gateways/bkash/refund.md` |
| Refund Status | https://developer.bka.sh/docs/refund-status | `docs/gateways/bkash/refund-status.md` |
| Error Codes | https://developer.bka.sh/docs/error-codes | `docs/gateways/bkash/error-codes.md` |
| Error Codes › Payment | https://developer.bka.sh/docs/payment-error-codes | `docs/gateways/bkash/payment-error-codes.md` |
| Error Codes › Refund | https://developer.bka.sh/docs/refund-error-codes | `docs/gateways/bkash/refund-error-codes.md` |
| Transactions | https://developer.bka.sh/docs/transactions | `docs/gateways/bkash/transactions.md` |
| Product Overview | https://developer.bka.sh/docs/product-overview | `docs/gateways/bkash/product-overview.md` |
| Common Features | https://developer.bka.sh/docs/common-features | `docs/gateways/bkash/common-features.md` |
| FAQ | https://developer.bka.sh/docs/faq | `docs/gateways/bkash/faq.md` |
| Instant Payment Notification | https://developer.bka.sh/page/instant-payment-notification | `docs/gateways/bkash/instant-payment-notification.md` |
| Tokenized With Agreement | https://developer.bka.sh/docs/tokenized-with-agreement | `docs/gateways/bkash/tokenized-with-agreement.md` |
| Create Agreement | https://developer.bka.sh/docs/create-agreement-1 | `docs/gateways/bkash/create-agreement-1.md` |
| Execute Agreement | https://developer.bka.sh/docs/execute-agreement-1 | `docs/gateways/bkash/execute-agreement-1.md` |
| Cancel Agreement | https://developer.bka.sh/docs/cancel-agreement-1 | `docs/gateways/bkash/cancel-agreement-1.md` |
| Create Payment with Agreement | https://developer.bka.sh/docs/create-payment-with-agreement | `docs/gateways/bkash/create-payment-with-agreement.md` |
| Tokenized Auth & Capture | https://developer.bka.sh/docs/tokenized-auth-capture | `docs/gateways/bkash/tokenized-auth-capture.md` |
| Without Agreement (Auth & Capture) | https://developer.bka.sh/docs/without-agreement-auth-cap | `docs/gateways/bkash/without-agreement-auth-cap.md` |
| Create Payment (Auth & Capture, without agreement) | https://developer.bka.sh/docs/create-payment-woa-auth-cap | `docs/gateways/bkash/create-payment-woa-auth-cap.md` |
| Execute Payment (Auth & Capture, without agreement) | https://developer.bka.sh/docs/execute-payment-woa-auth-cap | `docs/gateways/bkash/execute-payment-woa-auth-cap.md` |
| Capture Payment without Agreement | https://developer.bka.sh/docs/capture-payment-woa-agreement | `docs/gateways/bkash/capture-payment-woa-agreement.md` |
| Void Payment without Agreement | https://developer.bka.sh/docs/void-payment-woa-agreement | `docs/gateways/bkash/void-payment-woa-agreement.md` |
| Void Payment with Agreement | https://developer.bka.sh/docs/void-payment-with-agreement | `docs/gateways/bkash/void-payment-with-agreement.md` |

### v2: saved and read, not cited

These are the portal index files (`docs/gateways/bkash/_llms.txt`, `_index_docs.md`) and these pages:
- Query & Search APIs (`query-search-apis.md`)
- Query Agreement (`query-agreement-1.md`)
- Execute Payment with Agreement (`execute-payment-with-agreement.md`)
- With Agreement (Auth & Capture) (`with-agreement-auth-cap.md`)
- Tokenized Payment (`tokenized.md`)
- Short Introduction (`short-introduction.md`)
- Capture Payment with Agreement (`capture-payment-with-agreement.md`)
- the with-agreement Auth & Capture variants (`create-agreement-auth-cap.md`, `execute-agreement-auth-cap.md`, `cancel-agreement-auth-cap.md`, `create-payment-with-agreement-auth-cap.md`, `execute-payment-with-agreement-auth-cap.md`)

The with-agreement Auth & Capture variants were diffed against their counterparts. Apart from `intent` and status values, their only differences are in sample data.

### v1.2.0-beta: spot checks

| Page | URL | Local copy |
|---|---|---|
| Token Management Overview | https://developer.bka.sh/v1.2.0-beta/docs/token-management-overview-3 | `docs/gateways/bkash/v1.2.0-beta/token-management-overview-3.md` |
| Grant Token | https://developer.bka.sh/v1.2.0-beta/docs/grant-token-3 | `docs/gateways/bkash/v1.2.0-beta/grant-token-3.md` |
| Refresh Token | https://developer.bka.sh/v1.2.0-beta/docs/refresh-token-3 | `docs/gateways/bkash/v1.2.0-beta/refresh-token-3.md` |
| Create Payment (tokenized) | https://developer.bka.sh/v1.2.0-beta/docs/create-payment-1 | `docs/gateways/bkash/v1.2.0-beta/create-payment-1.md` |
| Execute Payment (tokenized) | https://developer.bka.sh/v1.2.0-beta/docs/execute-payment-1 | `docs/gateways/bkash/v1.2.0-beta/execute-payment-1.md` |
| Refund API Overview | https://developer.bka.sh/v1.2.0-beta/docs/refund-api-overview | `docs/gateways/bkash/v1.2.0-beta/refund-api-overview.md` |
| Refund Transaction | https://developer.bka.sh/v1.2.0-beta/docs/refund-transaction-4 | `docs/gateways/bkash/v1.2.0-beta/refund-transaction-4.md` |
| Refund Status | https://developer.bka.sh/v1.2.0-beta/docs/refund-status-3 | `docs/gateways/bkash/v1.2.0-beta/refund-status-3.md` |
| Error Codes | https://developer.bka.sh/v1.2.0-beta/docs/error-codes | `docs/gateways/bkash/v1.2.0-beta/error-codes.md` |
| Usage Plan | https://developer.bka.sh/v1.2.0-beta/page/usage-plan | `docs/gateways/bkash/v1.2.0-beta/usage-plan.md` |

The v1.2.0-beta index (`v1.2.0-beta/_llms.txt`) and the Create Agreement and Execute Agreement pages (`create-agreement.md`, `execute-agreement.md`) were also saved but not used.
