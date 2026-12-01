# bd_payments

Open source Ruby gem: one provider-agnostic API for Bangladeshi payment
gateways — bKash (tokenized checkout) first, then SSLCommerz and Nagad.
Plain-Ruby core; Rails integration is optional and lives behind a Railtie.

## Architecture principles
- **No global mutable config as the primary API.** Credentials are passed
  to a client instance: `BdPayments.client(:bkash, credentials: ...)`.
  Multi-tenant apps (one merchant account per tenant) must work without
  hacks. A global default may exist only as a convenience layer on top.
- **Adapter pattern.** Each gateway is an adapter implementing one
  contract (create, execute/capture, query/verify, refund, callback
  verification). Gateway-specific terms stay inside the adapter.
- **Value objects for results** (`Data.define`), not raw hashes. Raw gateway
  payloads stay available on the result for debugging, with secrets removed.
- **Core has no Rails dependency.** `bd_payments/rails` adds a Railtie,
  an install generator, and optional callback controller helpers.
- **Persistence is the host app's job.** The core gem defines no models
  or migrations.

## Payment correctness rules (non-negotiable)
- Never trust redirect/callback params. Always confirm status server-side
  (query/execute/validation API) before reporting success.
- After a timeout or network error on a state-changing call, do NOT retry
  blindly. Query the payment status first; only then decide.
- Merchant invoice/reference numbers are idempotency keys; never reuse one
  across logically different payments.
- Money: BigDecimal (or integer paisa) internally; format to the gateway's
  required string at the adapter boundary. Never Float.
- Currency is explicit (BDT), never assumed silently.

## Security rules
- Never log credentials, tokens, app secrets, or full card/wallet details.
  Override `#inspect`/`#to_s` on credential and token objects to redact.
- TLS verification always on. Explicit open/read timeouts on every request.
- Signature/hash comparisons use constant-time comparison.
- Recorded HTTP fixtures must have every secret and token filtered.

## Token handling
- Auth tokens (e.g. bKash grant/refresh) are cached per credential set,
  thread-safe (Mutex), with refresh before expiry.
- Token store is pluggable: in-memory default, any `ActiveSupport::Cache`-
  compatible store (Rails.cache, Redis) via an adapter.

## Code conventions
- Ruby >= 3.2. Zeitwerk for loading. `frozen_string_literal: true`.
- Dependencies: Faraday (adapter injectable) and nothing else at runtime
  unless an ADR justifies it.
- Errors: `BdPayments::Error` root; subclasses for configuration,
  authentication, timeout/network, gateway-declined, invalid-signature.
  Every gateway error carries gateway code, message, and a `retryable?` flag.
- Optional instrumentation hook (e.g. ActiveSupport::Notifications when
  available) emitting redacted request/response events.
- Public API documented with YARD; ship RBS signatures for public classes.
- standardrb for style.

## Testing
- RSpec. WebMock blocks real HTTP. VCR (or recorded fixtures) for gateway
  responses, with `filter_sensitive_data` for every secret.
- Every adapter must pass the shared contract suite:
  `it_behaves_like "a payment gateway adapter"`.
- Live sandbox tests exist but run only when `BD_PAYMENTS_LIVE=1` and
  sandbox credentials are set. Never in CI by default.
- Test unhappy paths first-class: timeouts, expired tokens, duplicate
  invoices, declined/cancelled payments, malformed responses.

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
