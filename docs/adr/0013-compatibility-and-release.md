---
status: accepted
date: 2026-12-02
---

# Compatibility and release: test only what we support, version by money-safety direction, publish behind a gate

Amended 2026-12-02 (PR #5 review): `LICENSE` has been created, so the licence line no longer waits for confirmation.
Amended 2026-12-24 (#77): `bigdecimal` is a third runtime dependency, and the Faraday floor rises from 2.0 to 2.10. Ruby 3.4 and 4.0 no longer provide the libraries we and older Faraday versions relied on.

bd_payments is a payment library with a single maintainer, so three principles apply:
- every Ruby and Rails version we claim to support is tested in CI;
- the version number tells hosts which way a change moves money handling;
- nothing secret and no vendor document can reach RubyGems.

## Supported versions

- **Ruby `>= 3.3`.** CI runs 3.3, 3.4 and 4.0, plus `ruby-head`, which is allowed to fail. 4.1 is added when it ships.
- **Rails layer `>= 7.2`.** Appraisal runs 7.2, 8.0 and 8.1. The core gem doesn't depend on Rails, so apps on older Rails can still use the core API.
- **Grace rule.** A Ruby or Rails version is dropped in the first gem *minor* release that comes out at least **6 months after its upstream end of life**.

| Version | Upstream EOL | Source (checked 2026-12-02) | Dropped from the first minor on or after |
|---|---|---|---|
| Ruby 3.2 | 2026-04-01 | [Ruby Maintenance Branches](https://www.ruby-lang.org/en/downloads/branches/) (status "eol"). endoflife.date says 2026-03-31; we use the official date. | Already past its grace period: not supported |
| Ruby 3.3 | 2027-03-31 (expected) | [Ruby Maintenance Branches](https://www.ruby-lang.org/en/downloads/branches/) | 2027-10-01 |
| Ruby 3.4, 4.0 | TBD upstream | [Ruby Maintenance Branches](https://www.ruby-lang.org/en/downloads/branches/) | — |
| Rails 7.2 | 2026-08-09 | The [Rails Maintenance Policy](https://rubyonrails.org/maintenance) gives security fixes "for two years after the first release" of a series. 7.2.0 came out on 2024-08-09 ([endoflife.date/rails](https://endoflife.date/rails)). 7.2 no longer appears in the policy page's table. | 2027-02-09 |
| Rails 8.0 | 2026-11-07 | The [Rails Maintenance Policy](https://rubyonrails.org/maintenance) table | 2027-05-07 |
| Rails 8.1 | 2027-10-10 | The [Rails Maintenance Policy](https://rubyonrails.org/maintenance) table | 2028-04-10 |

**A reduced CI matrix:**
- core specs on every supported Ruby;
- the Rails layer through Appraisal on the newest Ruby;
- the newest Rails on every Ruby;
- PostgreSQL, MySQL and SQLite (ADR-0012) on the newest Rails and Ruby;
- acts_as_tenant in the dummy app.

## Runtime dependencies

There are exactly three runtime dependencies:
- **`faraday >= 2.10, < 3`.** Faraday 2 brings the `net_http` adapter with it. 2.10.0 is the first release that loads under Bundler on every Ruby we support:

  | Faraday | Ruby 3.3 | Ruby 3.4 | Ruby 4.0 |
  |---|---|---|---|
  | 2.7.10 | loads | `LoadError`: `base64` | `LoadError`: `base64` |
  | 2.7.11, 2.9.0 | loads | loads | `LoadError`: `logger` |
  | 2.10.0 and later | loads | loads | loads |

  Checked 2026-12-24 on Ruby 3.3.5, 3.4.7 and 4.0.5, with only Faraday in the Gemfile.
- **`bigdecimal >= 3.1, < 5`.** Money is BigDecimal (ADR-0004, ADR-0005), and the public API takes and returns it.
  - Since Ruby 3.4 it's a bundled gem, not a default one. Under Bundler, `require "bigdecimal"` raises `LoadError` unless something in the host's bundle depends on it, so we have to declare it.
  - It's maintained by the Ruby core team and has no dependencies of its own. ActiveSupport already depends on it, so a Rails app gains nothing new.
  - 3.1 is the series that ships with Ruby 3.3, our oldest Ruby. A new major version waits until our specs pass on it, because this gem does the money arithmetic.
- **`zeitwerk ~> 2.6`.** CLAUDE.md requires every extra runtime dependency to be justified in an ADR, so here is the justification:
  - Zeitwerk has no dependencies of its own;
  - it's maintained by a member of the Rails core team, and every Rails app already loads it;
  - CLAUDE.md chose it for loading.
  
  **How it's used:**
  - **Checked in CI.** A spec runs `loader.eager_load(force: true)`, so a file whose name doesn't match its constant fails the build.
  - **Rails code stays out of the core.** The core loader ignores `bd_payments/rails` and the generator templates. Rails code is loaded only when the host requires `bd_payments/rails`.

**Rejected: integer paisa everywhere, with no BigDecimal.** It would save the dependency, but hosts already hold amounts as BigDecimal (every Rails `decimal` column), and it would change the public API and ADR-0004 and ADR-0005.

**Rejected:** plain `require_relative`. It would mean one fewer dependency and an explicit load order, but a hand-written spec would be needed to catch naming mistakes.

## SemVer before 1.0

- `0.MINOR.0` may break things. `0.MINOR.PATCH` never breaks the public API.
- **The public API** is:
  - the documented methods;
  - result types and their fields;
  - statuses;
  - the meaning of each reason;
  - error classes;
  - event names and payload keys;
  - the generator's output;
  - the RBS signatures.
- **Breaking changes:**
  - removing or renaming anything public;
  - adding a status (ADR-0003);
  - changing what a reason means;
  - tightening input validation;
  - changing a money-safety default in the less cautious direction.
- **The direction of a change decides where it can ship:**
  - **More cautious** classification (a code moving to `unknown`, fewer retries, a longer window) may ship in a **patch**. It's marked **[money: stricter]** in the CHANGELOG.
  - **Less cautious** classification (a code moving to `failed` or becoming retryable, a shorter window, a bigger token budget) ships only in a **minor**. It needs an updated ADR and the evidence behind it: a sandbox experiment ID or a docs page.
- **Deprecations** get one minor release of notice where practical, as a warning through `BdPayments.logger`.

## 1.0 criteria

- E1–E7 have been run. Every pinned U item is either verified or deliberately left cautious, with a note saying so.
- At least one production go-live smoke check has been reported. That settles U2 (production base URL), U35 (redirect host) and C1 (`Authorization` header form).
- The public API hasn't changed across two minor releases in a row.
- RBS covers the whole public API, and Steep type-checks it in CI.
- The canary spec and the fixture scanner pass (ADR-0011, ADR-0012).

## Licence and disclaimer

- **Licence: MIT.** `LICENSE` reads "Copyright (c) 2026 Wasi Ur Rahman".
- **Disclaimer.** It goes at the top of the README and in the gemspec `description`:
  > **Unofficial.** Not affiliated with, endorsed by or supported by bKash Limited. bKash is a trademark of its owner. Use at your own risk: check behaviour against your merchant agreement and bKash's official documentation, and run the go-live checklist before taking real payments.
- **No bKash logos.** The gem's name doesn't include the brand.

## Gem name

- `bd_payments` was **free on RubyGems on 2026-12-02**: the RubyGems API returned 404 for it, and also for `bd-payments`, `bdpayments` and `bd_payment`.
- A name isn't reserved until the first push. We won't publish a placeholder gem just to hold it. The first real release claims it.

## Release

- **RubyGems trusted publishing** (OIDC) from GitHub Actions, so no long-lived API key is stored.
- **The trigger is a `vX.Y.Z` tag.** The publish job runs in a GitHub `release` environment that requires the maintainer's approval.
- **Gemspec metadata:** `rubygems_mfa_required: "true"`, `changelog_uri`, `source_code_uri`, `bug_tracker_uri`.
- **`spec.files` is an explicit allow-list:** `lib/**/*.rb`, the generator templates, `sig/**/*.rbs`, `LICENSE`, `README.md` and `CHANGELOG.md`. Never `docs/`, `spec/`, `tmp/`, fixtures or scripts.
- **A CI job builds the gem.** It fails if any file outside the allow-list is included, and it runs the canary and fixture scanners over the packaged files.
- **The CHANGELOG** follows Keep a Changelog, and release notes come from it.

## Supply chain

- **Every GitHub Action is pinned to a full commit SHA**, with its version in a trailing comment. No tag or branch references.
- **Least-privilege workflows.** Every workflow's default token permission is `contents: read`. Only the publish job gets `id-token: write`, which OIDC needs.
- **Dependabot** is enabled for the `bundler` and `github-actions` ecosystems, weekly. Its pull requests run the same CI, and it keeps the pinned SHAs up to date.
- **Branch protection on `main`**, documented in `docs/maintaining.md`:
  - changes arrive through pull requests;
  - required status checks: the CI matrix, the canary and fixture scanners, and the packaged-gem check;
  - no force pushes and no deletion.
  - No required approving review: a single maintainer can't approve their own pull requests.

## Supporting documents

- **`SECURITY.md`:** reports go through GitHub's private vulnerability reporting. Before 1.0, only the latest minor release is supported.
- **`docs/go-live.md`:**
  - the production smoke check: one Create, then a Query, without paying. It settles C1, U2 and U35 for that merchant;
  - a shared token store that doesn't evict entries early;
  - `SweepJob` scheduled;
  - the recommended alerts (ADR-0011);
  - credentials stored encrypted;
  - the README's "Rules your app must follow".
- **`docs/maintaining.md`:** branch protection and the release steps.

## Considered options

- **Ruby `>= 3.2`, as CLAUDE.md first said.** Rejected: we'd either test on a Ruby with no security fixes or claim support we don't test.
- **Rails 8.1 only.** Rejected: it shuts out the many apps still on 7.2 or 8.0 from the helper.
- **A full matrix** (every Ruby × Rails × database, about 27 jobs). Rejected: too slow and costly for a single maintainer.
- **Plain SemVer before 1.0** (anything goes in 0.x). Rejected: hosts couldn't tell a safety fix from a risky relaxation.
- **An API key in GitHub secrets for publishing.** Rejected: it's a long-lived secret that can leak.
- **Actions pinned by tag.** Rejected: a tag can be moved to malicious code.

Depends on: U2, U35, C1, E1–E7, ADR-0003, ADR-0011, ADR-0012.
