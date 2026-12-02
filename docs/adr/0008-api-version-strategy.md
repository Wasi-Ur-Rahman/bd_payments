---
status: accepted
date: 2026-12-02
---

# The API version is explicit for each client and recorded on each payment

bKash runs two versions of tokenized checkout, v2 and v1.2.0-beta. They differ in paths, key casing and error shape (research §1.6, §2.7). The docs don't say which one a given merchant gets (U1). If we guess wrong, fields come back as `nil` without any error.

So:
- the host states the version;
- each version gets its own adapter class, with no branching on version inside shared code;
- every payment records the version, environment and credential set that created it. A payment is only ever checked or executed through that same combination.

## Decision

1. **Required arguments.** The client is built with `BdPayments.client(:bkash, api_version:, environment:, credentials:, …)`. Neither `api_version` nor `environment` has a default.
   - v0.1 accepts only `api_version: :v2`.
   - `environment` is `:sandbox` or `:production`. A default of sandbox would let a production app run against the sandbox; a default of production would let development move real money.
2. **One adapter class per version.**

   | Shared by all bKash versions | Specific to each version |
   |---|---|
   | Status mapping (ADR-0003) | Wire table (ADR-0005): paths, key casing, error fields, header forms, rejected spellings |
   | Match check | Base URLs and token endpoint paths |
   | Classifier skeleton (ADR-0004) | An optional overlay on the error table |
   | Token manager (ADR-0007) | |
   | The base error table (ADR-0006) | |

   There are no `if api_version == …` branches anywhere.
3. **Error table: a shared base plus an optional overlay per version.**
   - An overlay row replaces the base row for that version only.
   - Overlay rows obey the same spec rules as the base, for example that `retryable: true` needs a `source`.
   - A difference between versions is therefore one overlay row, never a copy of the table and never a branch. The research found identical code lists in both versions (§8.2), so v2 has no overlay.
4. **Each payment records where it came from.**
   - Results carry `gateway`, `api_version`, `environment` and `credential_fingerprint`.
   - The fingerprint is a SHA-256 over a domain-separated encoding of `app_key` and `username`. It's the same value used in the token store's keys (ADR-0007), and it isn't secret.
   - `execute` and `verify` raise `ArgumentError` before sending if any of these differs from the client's. That catches three mistakes:
     - in a multi-tenant app, using another tenant's client;
     - mixing up sandbox and production;
     - checking an old v1.2 payment through a v2 client.
5. **Base URLs.**

   | v2 environment | Default | Source |
   |---|---|---|
   | sandbox | `https://tokenized.sandbox.bka.sh/v2/tokenized-checkout` | Every v2 page header. Still marked version-dependent (U2). |
   | production | `https://tokenized.pay.bka.sh/v2/tokenized-checkout` | **UNVERIFIED (U2).** The docs give only the host pattern `<service>.pay.bka.sh` ([Product Overview › Steps for Using bKash Payment Gateway](https://developer.bka.sh/docs/product-overview)). The path mirrors the sandbox's. The two community v2 libraries are the only evidence. |

   The `base_url:` override is checked on the **parsed** URI. The base URL receives the username, password and `app_secret`, so:
   - the scheme must be `https`;
   - the port must be 443;
   - there must be no userinfo, query or fragment;
   - the host is lowercased and must end with `.pay.bka.sh` for production or `.sandbox.bka.sh` for sandbox. The leading dot is part of the check, and there must be at least one label before it.
   - Like the other overrides, it's logged once per process (ADR-0005).
6. **The token budget belongs to the credential set**, regardless of version (ADR-0007). If the same credentials were ever used against both versions, they would share one budget. That's the conservative choice.
7. **Adding v1.2.0-beta later** is additive: a new adapter class, its Wire table, its base URLs, perhaps an overlay, and the shared contract suite run once per version. Host code depends only on the contract and the result types, so it's a minor release. U33 must be researched first.

## Specs

- **Rejected `base_url`s:**
  - `https://tokenized.pay.bka.sh.evil.example/…`
  - `https://evilpay.bka.sh/…` (no dot before `pay`)
  - `https://pay.bka.sh/…` (no service label)
  - `https://tokenized.pay.bka.sh./…` (trailing dot)
  - `https://tokenized.pay.bka.sh:8443/…`
  - `https://user@tokenized.pay.bka.sh/…`
  - `https://tokenized.pay.bka.sh@evil.example/…`
  - `http://tokenized.pay.bka.sh/…`
  - a URL with a query or fragment
  - an IP address
  - a sandbox host on a production client, and the reverse
- **Accepted:** an upper-case host, which is normalised to lower case.
- **Fingerprint mismatch:** `execute` and `verify` raise before sending, and no HTTP request is made, when the client's `api_version`, environment or fingerprint differs from the payment's.

## Consequences

- **Rotating `app_key` or `username` changes the fingerprint.** Payments created before the rotation can't be checked through the new client. Keep the old credential set until they've settled. Rotating `password` or `app_secret` doesn't change the fingerprint.

## Considered options

- **One adapter with version branches.** Rejected: version logic gets scattered, and mixed casing slips through as `nil`.
- **A separate gateway key, e.g. `:bkash_v1_2`.** Rejected: "bKash" would stop being one gateway in stored data and reports.
- **Defaults for `api_version` or `environment`.** Rejected: silent assumptions, and changing a default later breaks things.
- **Detecting the version automatically.** Rejected: it spends token calls from a budget of two an hour, and the version becomes a runtime guess.

Depends on: U1, U2, U3, U33, C20, ADR-0005.
