# bd_payments

Open source Ruby gem: one provider-agnostic API for Bangladeshi payment
gateways — bKash (tokenized checkout) first, then SSLCommerz and Nagad.
Plain-Ruby core; Rails integration is optional and lives behind a Railtie.

## Architecture principles
- **No global mutable config as the primary API.** Credentials are passed
  to a client instance:
  `BdPayments.client(:bkash, api_version:, environment:, credentials: ...)`.
  `api_version` and `environment` are required (docs/adr/0008).
  Multi-tenant apps (one merchant account per tenant) must work without
  hacks. A global default may exist only as a convenience layer on top.
- **Adapter pattern.** Each gateway is an adapter implementing one
  contract. In v0.1 the contract is `create`, `execute`, `verify` and
  `parse_callback` (docs/adr/0009). There's no refund until v0.2
  (docs/adr/0014), and no callback signature verification (U12): a
  callback only locates a payment. Gateway-specific terms stay inside the
  adapter.
- **Value objects for results** (`Data.define`), not raw hashes. Raw gateway
  payloads stay available on the result for debugging, with an allow-list
  redaction (docs/adr/0011). `Credentials` is a plain redacting class, not
  `Data`.
- **Core has no Rails dependency.** `bd_payments/rails` adds a Railtie,
  an install generator, the record state machine, callback handling and
  jobs (docs/adr/0010).
- **Persistence is the host app's job.** The core gem defines no models
  or migrations.

## Payment correctness rules (non-negotiable)
- Never trust redirect/callback params. Always confirm status server-side
  (query/execute/validation API) before reporting success. Success also
  requires the match check: status, payment ID, `trxId`, amount, currency
  and reference (docs/adr/0003).
- Ambiguous outcomes (docs/adr/0001):
  - A state-changing call with no confirming response is `unknown`.
  - The gem never retries Execute and never creates a new payment by
    itself.
  - `Initiated` isn't trusted until the settling window has passed.
  - Every executed payment reported `failed` gets a final check after
    payment expiry, so a late completion is detected.
- Merchant references (bKash `merchantInvoiceNumber`) are unique per
  payment and never reused, not even for a retry. They are not idempotency
  keys. Double-charge protection is "at most one active payment per
  payable" (docs/adr/0002).
- Money: BigDecimal (or integer paisa) internally; format to the gateway's
  required string at the adapter boundary. Never Float.
- Currency is explicit (BDT), never assumed silently.

## Security rules
- Never log credentials, tokens, app secrets, or full card/wallet details.
  Credential and token objects redact `#inspect`, `#to_s`, `#pretty_print`,
  `#as_json` and `#to_json`. Events, logs and `result.raw` are built from
  an allow-list (docs/adr/0011).
- TLS verification always on. Explicit open/read timeouts on every request.
- Signature/hash comparisons use constant-time comparison.
- Recorded HTTP fixtures must have every secret and token filtered.

## Token handling
- Tokens (docs/adr/0007):
  - Cached per credential set in a process-wide registry. Thread-safe,
    with one Mutex per credential set.
  - Refreshed ahead of expiry (minute 50), never in reaction to an error.
  - A token call needs a store lock confirmed by reading it back.
  - At most 2 Grant and Refresh calls per rolling hour per credential set,
    recorded before sending.
  - No token call when the store can't confirm the lock.
  - Token entries are encrypted at rest.
- Token store is pluggable: an in-memory default (single process only), or
  any `ActiveSupport::Cache`-compatible store. `NullStore` is refused for
  production bKash clients.

## Code conventions
- Ruby >= 3.3. Supported Ruby and Rails versions follow upstream EOL
  plus a 6-month grace period (docs/adr/0013). Zeitwerk for loading.
  `frozen_string_literal: true`.
- Dependencies: Faraday (adapter injectable), Zeitwerk and bigdecimal
  (docs/adr/0013) only. Nothing else at runtime unless an ADR justifies it.
- Errors (docs/adr/0006): `execute` and `verify` raise only when nothing
  was provably sent. Every outcome after sending (declined, ambiguous,
  mismatch) is a returned result, never an exception. There are no bang
  variants. Everything else raises. Root is `BdPayments::Error`, with
  `ConfigurationError`, `PaymentExpiredError`, `AuthenticationError`
  (`TokenRateLimitedError`), `NetworkError` (`TimeoutError`) and
  `GatewayError`. Bad arguments raise
  Ruby's `ArgumentError`. Every error carries operation, category, gateway
  code and message, and `retryable?`. Per-code classification is one data
  table, never scattered conditionals.
- Instrumentation (docs/adr/0011): an instrumenter compatible with
  ActiveSupport::Notifications (set by the Railtie, no-op otherwise), with
  a fixed event catalogue. Warnings go to `BdPayments.logger`.
- Public API documented with YARD; ship RBS signatures for public classes.
- standardrb for style.

## Testing
- RSpec. WebMock blocks real HTTP in every spec. Gateway responses come
  from hand-written fixtures built from the documented field lists, later
  joined by redacted sandbox recordings from `script/fixturize`
  (docs/adr/0012).
- VCR belongs to the opt-in live suite only. Cassettes are recorded only
  with `RECORD=1`, using `filter_sensitive_data` for every secret and a
  `before_record` redactor for tokens obtained at runtime.
- Every adapter must pass the shared contract suite:
  `it_behaves_like "a payment gateway adapter"`.
- Live sandbox tests exist but run only when `BD_PAYMENTS_LIVE=1` and
  sandbox credentials are set. Never in CI by default.
- Test unhappy paths first-class: timeouts, expired tokens, reused
  merchant references, declined/cancelled payments, malformed responses.
- Strategy (docs/adr/0012):
  - One pinned spec per unverified behaviour, tagged
    `unverified: "U<n>"`, checked against the research U/C table
    (`rake unverified`).
  - The canary spec (docs/adr/0011) proves that no secret reaches events,
    logs, exceptions, serialised objects, job arguments or `result.raw`.
  - A fixture scanner checks every committed fixture and cassette.
  - Fixtures record where they came from and never copy vendor sample
    JSON.

## Project hygiene
- Semantic versioning; CHANGELOG.md (Keep a Changelog format).
- CI: GitHub Actions matrix across supported CRuby versions; Rails
  integration tested with Appraisal across supported Rails versions.
- Releases via RubyGems trusted publishing from CI; MFA required.
- License: MIT.

## Gateway docs
- Sources of truth: the gateway's official developer site (bKash:
  https://developer.bka.sh) plus local copies of its pages in
  `docs/gateways/<gateway>/`. The local copies are gitignored
  (`docs/gateways/*/`) and must never be committed.
- Committed files (e.g. `docs/research/`) summarize vendor docs in our own
  words and cite the page URL and section heading. Never quote large
  passages of vendor docs into committed files.
- If something isn't documented in those sources, say so and mark it
  UNVERIFIED. Never invent endpoints, fields, or codes.

## About me
Solo maintainer, professional Rails backend developer (multi-tenant SaaS,
acts_as_tenant). Prefer small, reviewable PRs and explicit trade-offs.

## Agent skills

### Issue tracker

Issues are tracked in GitHub Issues through the `gh` CLI. See `docs/agents/issue-tracker.md`.

### Triage labels

Uses the five default triage labels (`needs-triage`, `needs-info`, `ready-for-agent`, `ready-for-human`, `wontfix`). See `docs/agents/triage-labels.md`.

### Domain docs

Single-context: one `GLOSSARY.md` and `docs/adr/` at the repo root. See `docs/agents/domain.md`.
