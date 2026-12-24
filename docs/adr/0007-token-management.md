---
status: accepted
date: 2026-12-02
---

# Tokens: proactive refresh, a confirmed lock, a shared budget, fail closed

Amended 2026-12-02 (PR #5 review): the entry's cache key is used as the AES-GCM associated data.

Amended 2026-12-19 (#67, `app_secret` rotation): every process switches to a new `app_secret` at once, and an in-process token is used only with the `app_secret` it was obtained with. See "Rotating `app_secret`". Also corrected: the budget has no spare call between minutes 50 and 60.
Amended 2026-12-24 (#70, numbers): every number now has its reason, its constant and whether hosts can change it. See Numbers.

bKash limits Grant and Refresh to two calls an hour. Going over blocks refresh calls, or the whole app, for an hour. The docs disagree about which, and about whether the limit is shared between the two calls (C4, U5). Several Puma workers, Sidekiq processes or hosts fetching tokens independently could exhaust the limit within minutes and stop all payments for that merchant.

So, for each **credential set**:
- tokens are refreshed only proactively;
- a token call is made only by the holder of a lock that has been confirmed by reading it back;
- every call is counted against a shared budget before it is sent;
- any doubt (a store we can't confirm, a spent budget) means no token call.

## Lifecycle

- **Lazy start.** The first call that needs a token Grants one.
- **Timing.** All times are on our clock, measured from when the token request was **sent**. That makes us think the token expires slightly sooner than it does, which is the safe direction.
- **`expires_in`** is capped at 3600.
- **Refresh point:** `issued_at + expires_in − 10 min`. With the default of 3600 s that's minute 50, the start of bKash's recommended window ([Token Managment › Token Lifetime and Refresh Rules](https://developer.bka.sh/docs/token-managment-v2)).
- **Hard floor.** A token is never handed out if its remaining life is shorter than the client's maximum request duration, so it can't expire in the middle of Execute (ADR-0006, step 2).
- **Refresh token.** It's used while it's younger than 29 days; after that we Grant instead. After a Refresh, the new refresh token always replaces the old one (U6).
- **After a `credential` error** (ADR-0006) on any call, the cached token is marked stale, and the next call refreshes within the budget. The failed call is never retried (ADR-0001).
- **Old `id_token`s may stop working immediately after a refresh** (U36). So once the refresh point has passed, calls use the refreshed token, waiting for the refresh in progress if necessary. They don't keep using the old one.

## Two-level cache

- **In-process.** Each process keeps a decrypted copy of the token in memory and uses it without touching the store until the refresh point.
  - The copy remembers which encryption key it belongs to (see Encryption at rest). A client whose `app_secret` gives a different key ignores the copy and reads the store.
- **Shared store.** The store is needed only to:
  - read a token another process refreshed;
  - take the lock;
  - record the budget.
- **When the store is down:**
  - no token call is made;
  - the process keeps using its in-memory copy until the hard floor. That's safe because nobody can refresh without the store, so nobody can have invalidated the token;
  - after the hard floor, calls raise `AuthenticationError` before sending.
  - So a store outage doesn't stop payments while a valid token exists.
- **Remaining risk: a partial partition.** If one process can reach the store and refreshes, a process that can't reach it may send an old `id_token` that bKash has already invalidated (U36). On Execute that gives an ambiguous outcome and the settling window resolves it. It never moves money.

## Threads

- There's one Mutex per credential set, kept in a Hash behind one global Mutex. We don't depend on concurrent-ruby.
- Threads wait only when there's no usable token: on a cold start, at the refresh point, or after expiry.
- Other credential sets are never blocked.

## Store and lock

- **Interface.** The store must respond to `read(key)`, `write(key, value, expires_in:, unless_exist:)` and `delete(key)`. ActiveSupport::Cache stores satisfy this unchanged. The gem stores only JSON strings it built itself, never Marshal-ed objects.
- **Lock.**
  - Taking it: `write(lock_key, nonce, unless_exist: true, expires_in: 2 × max request duration)`.
  - Then **read it back and compare the nonce.** Only a confirmed holder may send a token request.
  - Why: Rails' Redis and Memcache stores swallow connection errors by default, so `read` returns nil and `write` returns false. Without the read-back, "store down" looks like "no token yet", and every process would Grant.
- **Waiting.** A process that has no usable token and can't take the lock polls the store with **jitter** (a random 200–400 ms between polls). It stops when the lock expires and then raises `AuthenticationError` before sending.
- **Keys:** `bd_payments:bkash:<env>:<sha256(app_key, username)>`. No credentials appear in key names.

## Budget

- **The limit.** At most **2 Grant and Refresh calls combined, per rolling hour, per credential set**, shared through the store. This is the strictest reading of C4, kept permanently unless E8 and production evidence say otherwise. The number is one constant (U5).
- **Recorded first.** Each attempt is recorded under the lock **before** the request is sent, so a crash right after sending can't make us undercount. Failed calls count.
- **Fallback.** A failed Refresh falls back to Grant only if budget remains.
- **When it's spent.** The next call raises `TokenRateLimitedError`, with `retry_after` set to the oldest recorded call plus one hour. A third call is never sent.
- **Normal operation.** One Refresh every 50 minutes. That leaves one spare call for a recovery Grant, except in the 10 minutes after each Refresh: the call before it is then still less than an hour old, so both calls are spent.

## Encryption at rest

- Cached token entries are encrypted with AES-256-GCM. The key is derived from the credential set's `app_secret` using HKDF. Both come from Ruby's OpenSSL, so there's no new dependency.
- Anyone who can read the store but doesn't have the `app_secret` can't use the tokens. An `id_token` plus the non-secret app key would otherwise give an hour of API access.
- **The entry's cache key is the GCM associated data.** A ciphertext copied to a different key fails authentication: another environment's entry, or another credential set's slot. It's then treated as missing.
- **Each encryption uses a fresh random 96-bit nonce.** The nonce is stored alongside the ciphertext.
- A tampered or unreadable entry is treated as missing.
- Lock and budget entries aren't secret and are stored in plain text.

## Rotating `app_secret`

The encryption key comes from `app_secret`. A process with the new secret can't read an entry written with the old one, and the other way round. It treats the entry as missing, and Grants.

- **If old and new processes overlap,** each overwrites the other's entry and Grants again. The budget stops this after two calls, but then:
  - every process raises `TokenRateLimitedError` until the oldest call is an hour old;
  - a Grant may invalidate the `id_token` the other side is still using (U36). An Execute sent with it ends `unknown`, and the settling window resolves it.
  - No money moves wrongly, but that merchant can't take payments for up to an hour.
- **So every process switches at once.** No process uses the old `app_secret` after any process has used the new one.
  - **Secrets from the environment or a credentials file:** a full restart. Stop every process that uses the credential set (web, jobs, cron) before starting any with the new secret. A rolling or preboot deploy overlaps them.
  - **Per-tenant secrets read from the database whenever a client is built:** updating the row is enough, as long as the app doesn't keep clients across requests.
    - The first client built with the new secret Grants. In every other process, new clients ignore the in-process copy, because its key differs, and read the new entry from the store.
    - Without that rule, a process would keep using its old token until the refresh point, up to 50 minutes. If the Grant had invalidated that token (U36), each Execute sent with it would end `unknown`.
    - A request that built its client before the update still has the old secret. If it needs a token after the switch, it may Grant once more. That's the overlap above, limited to requests in flight.
- **The switch costs one Grant,** like a cold start: the first process finds the old entry unreadable and Grants.
- **The budget may be spent at that moment.** In the 10 minutes after a Refresh, both of the hour's calls are used (see Budget). A switch then raises `TokenRateLimitedError` until the older call is an hour old, so that merchant can't take payments for up to 10 minutes. For a planned rotation, switch between 10 and 50 minutes after the last `token_refresh` event. In an emergency, switch anyway.
- **Rotation is usually an emergency.** bKash advises rotating credentials immediately if a token or secret is exposed ([Token Managment › Security considerations](https://developer.bka.sh/docs/token-managment-v2)). Old processes should stop then anyway, since they hold the exposed secret.
- **How bKash rotates `app_secret` isn't documented** (U37). We don't know whether the old secret keeps working for a while, or whether tokens issued under it stay valid. If either stops at once, old processes fail whatever the gem does, and a full restart is the only clean rotation.

## Store defaults

- **Plain Ruby:** an in-memory store, with a warning. Each process gets its own budget, so several processes together can exceed the limit.
- **Railtie:** `Rails.cache`.
- **`NullStore`**, which can't hold a lock:
  - A client for the bKash **production** environment raises `ConfigurationError` when it's built.
  - Any other client falls back to the in-memory store, with a warning, so a fresh Rails app with caching turned off still works.
  - The decision is keyed on the bKash environment, not `Rails.env`: staging servers often run `RAILS_ENV=production` with sandbox credentials.

## Events

Events are emitted for:
- Grant;
- Refresh;
- lock contention;
- the store being unavailable;
- the budget running out.

What the events carry:
- **Grant and Refresh:** the outcome, the duration, and the budget remaining after the call.
- **Budget exhausted:** `retry_after`.
- **Every event:** the gateway, the environment and a credential fingerprint (a prefix of the key's SHA-256). Never tokens, secrets or usernames.

Hosts can then alert *before* payments fail, for example on "budget remaining is 0" or "store unavailable". ADR-0011 sets out the mechanism.

## Numbers

| Number | Constant or setting | Why this value | Host can change it? |
|---|---|---|---|
| Lock lifetime: 2 × the maximum request duration (90 s by default) | `LOCK_TTL_REQUESTS = 2` | One lock holder may send two requests: a Refresh, then a Grant if the Refresh fails. The lock has to outlive both. If it does lapse early, the budget still stops a third call. | No. It follows `timeouts:`. |
| Wait between polls: a random 200–400 ms | `LOCK_POLL_INTERVAL` | A waiting customer sees at most 0.4 s of extra delay once the token arrives, and each waiting process costs the store about 3 reads a second. The random part keeps processes that started waiting together from polling together. | No |
| Refresh 10 minutes before expiry | `REFRESH_LEAD` | The start of bKash's recommended window (see Lifecycle). | No |
| `expires_in` capped at 3600 s | `MAX_TOKEN_LIFETIME` | bKash's documented default. A larger value would be undocumented, and trusting it could mean using a dead token. | No |
| Refresh token used for 29 days | `REFRESH_TOKEN_MAX_AGE` | bKash documents 30 days. One day of margin covers clock differences and our not knowing exactly when the 30 days start (U6). | No |
| 2 token calls per rolling hour | `TOKEN_CALLS_PER_HOUR` | The strictest reading of bKash's limit (see Budget). | No. Raising it could block the merchant. |
| 96-bit nonce | None: it's AES-GCM's standard nonce size, and OpenSSL's default | The size GCM is designed around. | No |

## Considered options

- **An in-memory cache in each process only**, as most community libraries do. Rejected: N processes make N Grants, which trips the strict limit.
- **A shared store and a lock, but no budget**, as both community v2 libraries do. Rejected: it doesn't stop repeated failures (Refresh fails, Grant fails, and the next request Grants again).
- **Trusting `write` without reading the lock back.** Rejected: a store outage would let every process Grant at once.
- **Plain-text tokens in the store.** Rejected: anyone who can read the cache gets API access.
- **For `app_secret` rotation: a key ID stored with each entry, and both secrets accepted during a rotation window** (say `previous_app_secret:`). New processes could read the old entry and skip the Grant. Rejected for v0.1:
  - it adds a credential field;
  - the host has to open and close the window in two deploys;
  - the code path runs only during rotation, which is rare and usually an emergency;
  - it helps only if the old secret and its tokens keep working after rotation, which is U37.
  - Revisit if hosts need rotation without a restart and U37 says the old secret overlaps.
- **For `app_secret` rotation: a separate token-encryption key** that doesn't change with `app_secret`. Rejected:
  - every plain-Ruby host has to manage one more secret, and rotating that key brings back the same problem;
  - in a multi-tenant app, one key would protect every tenant's tokens, where today each tenant's `app_secret` protects only its own;
  - an old process can still take the lock and Refresh with a revoked secret (U37), which spends the budget.
- **Refreshing and retrying after a 401.** Rejected: ADR-0001 forbids retrying state-changing calls, and U9 means we don't know the code for an expired token.

## Risks

- **An hour with no tokens.** Under the strict reading, a failed Refresh plus a failed Grant means up to an hour without tokens for that merchant. Going over the limit could cost the same hour anyway, and less predictably.
- **The in-memory default** is unsafe for multi-process deployments. That's documented and warned about, but not enforced.

Depends on: C4/U5, U6, U7/C3, U9, U36, U37, E8.
