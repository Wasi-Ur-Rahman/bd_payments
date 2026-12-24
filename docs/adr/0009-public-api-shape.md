---
status: accepted
date: 2026-12-02
---

# Public API: cheap immutable clients, a `Payment` value object, a required execute block

Amended 2026-12-02 (PR #5 review): the near-expiry guard raises `BdPayments::PaymentExpiredError`, not `ArgumentError`.
Amended 2026-12-19 (#69, migration): the client exposes `gateway`, `api_version`, `environment` and `credential_fingerprint`, so a host can store them before Create (ADR-0010).
Amended 2026-12-24 (#70, numbers): every number now has its reason, its constant and whether hosts can change it. See Numbers.

The API has to serve single-merchant and multi-tenant apps alike, with no global configuration (CLAUDE.md). It also has to make the safety rules of ADR-0001 to ADR-0008 hard to skip. So:
- clients are immutable and cheap to build, and token state lives in a process-wide registry;
- `execute` and `verify` take one value object, `BdPayments::Payment`, in which every field is required;
- `execute` requires a block that commits the attempt before anything is sent.

## API surface

```ruby
creds  = BdPayments::Bkash::Credentials.new(username:, password:, app_key:, app_secret:)  # inspect/to_s redacted; #fingerprint
client = BdPayments.client(:bkash, api_version: :v2, environment: :production, credentials: creds,
  token_store: Rails.cache,                    # optional; default: in-memory store + warning (ADR-0007)
  timeouts: { open: 5, write: 5, read: 35 },   # defaults; read >= bKash's 30 s
  faraday_adapter: :net_http,                  # adapter only, no middleware hook
  label: "shop:42",                            # optional, non-secret, appears in events
  instrumenter: nil, settling_window: nil, final_check_margin: nil,   # nil = default
  authorization_header: nil, redirect_hosts: nil, base_url: nil)      # narrow overrides (ADR-0005, ADR-0008)
client.gateway; client.api_version; client.environment; client.credential_fingerprint   # non-secret; stored before Create (ADR-0010)

created = client.create(reference:, amount:, currency: "BDT", callback_url:, payer_reference:)
created.redirect_url   # has passed the redirect-host check (ADR-0004)
created.payment        # a BdPayments::Payment with execute_attempted_at: nil

result = client.execute(payment) { |attempted_at| ... }   # block required: it commits the attempt
result = client.verify(payment)                          # exactly one Query
cb     = client.parse_callback(params)                    # Callback(payment_id:, reported_status:)
BdPayments.generate_reference(prefix: "ord")
```

**`BdPayments::Payment`** holds:
- `gateway`, `api_version`, `environment`, `credential_fingerprint`;
- `payment_id`, `reference`;
- `amount`, `currency`;
- `expires_at`, `execute_attempted_at`.

It's built with `Data.define`, so every field is required. A forgotten field raises an error instead of quietly becoming `nil`. That's how ADR-0003's "no defaults" rule is enforced.

## `execute` checks before sending

Before anything is sent, `execute` raises **`ArgumentError`** for programmer errors:
- no block was given;
- `payment.execute_attempted_at` is already set, because a payment is never executed twice;
- the payment's `api_version`, environment or credential fingerprint differs from the client's (ADR-0008).

It raises **`BdPayments::PaymentExpiredError`** when less than the client's maximum request duration remains before `expires_at`.
- This is a condition that can happen at runtime, not a programmer error, so it gets its own class. The host handles it by expiring the payment (ADR-0010).
- Our `expires_at` is measured when the Create response arrives (ADR-0001), so it's slightly later than bKash's own.

The order of steps is ADR-0006's: validate, get a token, yield to the block, send.

## The execute block commits outside any transaction

The block's update must be **committed** before Execute is sent. If it runs inside an open transaction, a crash after sending rolls the update back, and the record of the attempt is lost.

- **Rails.** The Railtie installs a check that runs just before yielding. It looks only at connections already leased to the current thread, so the check never checks out a connection. If any of them has an open transaction that is **joinable**, it raises `BdPayments::ConfigurationError`.
  - Rails' test-fixture transaction isn't joinable, so transactional tests still work.
  - A host's own `transaction do`, including a savepoint inside a test, is joinable, so it's caught.
  - A spec covers both cases. The check relies on Rails' connection API, so it's tested across Rails versions with Appraisal.
- **Plain Ruby.** The README states the rule: the host has to keep the block outside any transaction itself.

## Clients and the token registry

- **Clients are frozen and do no I/O when built.** Building one per request or per tenant is fine, and so is sharing one across threads.
- **Decrypted tokens live in one process-wide registry keyed by credential set,** not on the client. Building clients repeatedly therefore never causes extra Grants.
- **The registry is a bounded LRU.** It holds 1,000 credential sets by default, configurable for the whole process. Expired entries are evicted first, then the least recently used.
  - An evicted credential set is reloaded and decrypted from the token store, so it needs no Grant unless the store holds no valid token.
- **The token store itself is not size-bounded.** It also holds the budget records and locks (ADR-0007), and evicting those early would reset the budget.
  - The in-memory default evicts only on expiry.
  - The README warns that a shared store with an eviction policy such as Redis `allkeys-lru` can evict budget or lock entries under memory pressure.

## `parse_callback`

- It accepts `ActionController::Parameters` or a Hash with string or symbol keys.
- It reads only the payment ID (`paymentID`, or `paymentId` as a fallback, per ADR-0005) and `status`.
- A value counts only if it's a String of a bounded length. Anything else is treated as missing: an array (parameter pollution), a hash, or an oversized string.
- It never raises on input from outside. A missing or invalid payment ID gives `payment_id: nil`, and an unknown `status` gives `reported_status: :unrecognised`.

## Options deliberately left out of v0.1

- **No Faraday middleware hook.** A host that added `faraday-retry` would silently re-send Execute, and a logging middleware would leak tokens. A narrow `proxy:` option can be added later, without breaking anything.
- **No global default client.** For a single merchant, a constant in an initializer is enough. A convenience layer can be added later on top (CLAUDE.md).

## README

The README carries the single-merchant and multi-tenant examples, written against this API. They include:
- **Checkout:** rescuing Create's exceptions so a row never stays `creating`;
- **Callbacks:** a `nil` payment ID is rejected before any lookup;
- **acts_as_tenant with `require_tenant`:** jobs load the record inside `ActsAsTenant.without_tenant`, then do the work inside `ActsAsTenant.with_tenant(row.shop)`.

The README also states three rules:
- commit the execute block outside any transaction;
- keep old credentials until the payments created with them have settled (ADR-0008);
- avoid token stores that evict entries early.

## Numbers

| Number | Constant or setting | Why this value | Host can change it? |
|---|---|---|---|
| Open timeout: 5 s | `DEFAULT_TIMEOUTS` | Connecting normally takes well under a second. 5 s leaves time for a lost packet or two to be re-sent, and still fails quickly when bKash is unreachable. | Yes, per client: `timeouts:` |
| Write timeout: 5 s | `DEFAULT_TIMEOUTS` | Request bodies are tiny, so a write that takes longer means a broken connection. | Yes, per client: `timeouts:` |
| Read timeout: 35 s | `DEFAULT_TIMEOUTS` | bKash's own timeout is 30 s. Waiting 5 s longer lets its answer arrive, where a shorter wait would turn that answer into an ambiguous outcome. | Yes, per client: `timeouts:` |
| Token registry: 1,000 credential sets | `DEFAULT_TOKEN_REGISTRY_CAPACITY` | An entry is two short strings, a few KB at most, so a full registry is a few MB per process. Beyond that, an evicted set costs one read from the store, not a Grant. | Yes, per process: `BdPayments.token_registry_capacity` |
| Callback values: at most 255 characters | `CALLBACK_VALUE_MAX_LENGTH` | The longest string a default Rails column holds on MySQL, so a real payment ID, which the host has stored, always fits. Anything longer is hostile or broken. | No |

## Considered options

- **Separate keyword arguments for `verify`.** Rejected: just as explicit but more verbose, and the fields that tie a payment to its client would have to be passed every time, or could be skipped.
- **Global configuration as the main API.** Rejected: it breaks CLAUDE.md's multi-tenant rule.
- **A Faraday middleware hook.** Rejected: it makes retry and token-logging middleware easy to add.
- **Clients memoised inside the gem.** Rejected: hidden global state, and not needed with the token registry.
- **An optional `execute` block.** Rejected: the commit-before-send step (ADR-0001) would become skippable without anyone noticing.

Depends on: ADR-0001 to ADR-0008, U11, U18, U20.
