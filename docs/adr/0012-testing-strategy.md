---
status: accepted
date: 2026-12-02
---

# Testing: invariants through scenario kits, fixtures with provenance, one pin per unverified behaviour

Many gateway behaviours are unverified, and the sandbox is a mock (verification plan, "Limit of sandbox evidence"). So the tests check the **invariants** that keep money safe, not only sample responses. Every unverified assumption lives in one place that a test pins, and the tests fail when the research and the code drift apart.

## Contract suite

- **Shape.** `it_behaves_like "a payment gateway adapter", kit:`. The kit stubs HTTP for named scenarios such as `:execute_success`, `:execute_timeout` and `:execute_html_200`.
- **What it asserts:**
  - `execute` and `verify` never raise after sending, under any scenario.
  - Each pre-send guard (ADR-0009) raises with **no HTTP request made**, checked with WebMock.
  - A block that raises means no Execute request is sent.
  - Exactly one HTTP request per `execute` and per `verify`, in every failure scenario.
  - `succeeded` appears only when the match check passes.
  - The settling window's edges are exact on the fake clock.
  - `parse_callback` handles hostile input without raising.
  - The canary spec (ADR-0011) passes.
- **Reuse.** A new adapter (v1.2.0-beta, another gateway) brings a new kit, not new tests.

## Fixtures

- **Step 1: written by hand from the documented field lists, with our own values.** We never copy bKash's sample JSON: CLAUDE.md forbids quoting vendor content, and the samples contradict one another (C8, C13, C18). Each fixture file has a header such as `source: docs-shape (Create Payment › Success Response)`.
- **Step 2: sandbox recordings.** After E1–E7, `script/fixturize` turns the verification plan's raw `bk` files into fixtures. It does three things:
  - runs every body through ADR-0011's allow-list redactor;
  - replaces credentials, tokens, `hash` and `signature` with fixed placeholders;
  - writes a header such as `source: sandbox E3 2026-12-xx, own credentials`.
- **VCR for automated live specs.**
  - `filter_sensitive_data` covers every secret held in environment variables.
  - Tokens obtained at runtime aren't known in advance, so a `before_record` hook also runs the redactor over headers and bodies.
  - Cassettes are recorded only when `RECORD=1`.
- **Fixture scanner spec.** It checks every committed fixture and cassette, as a backstop behind the allow-list. It fails on:
  - any canary value;
  - an `Authorization` value that isn't a placeholder;
  - a token shaped like a JWT;
  - an `id_token` or `refresh_token` value that isn't a placeholder;
  - a `hash=` or `signature=` value that isn't a placeholder;
  - an unmasked Bangladeshi mobile number (`01[3-9]\d{8}`, `8801…`).

## Pins for unverified behaviour

- **One pin per item.** Each U or C item the code depends on has exactly one spec tagged `unverified: "<ID>"`. The pin asserts today's worst-case behaviour, and it sits next to the one constant or table row it fixes:

  | Pin | What it fixes |
  |---|---|
  | U14 | The settling-window constant |
  | U15 | The status map |
  | U8 | Classifier rows |
  | U13 | `2062`/`2117` → `ambiguous_execute` |
  | U19 | The `2029` row |
  | C1/U4 | The `Authorization` form |
  | C2/U10 | The redirect key |
  | U7/C3 | `expires_in` |
  | U18 | Amount format |
  | U2, U35 | Production base URL and redirect host |
  | C4/U5 | The budget constant |
  | U6, U36 | Token replacement |
  | U9 | `credential` rows |
  | U29 | The amount field used by the match check |
  | U32 | Lenient timestamps |
  | U12 | The signature isn't verified |
  | U16 | Query timeout → `verification_failed` |

- **Consistency spec.** It reads the U/C table in `docs/research/bkash-tokenized-checkout.md` and checks two things:
  - every pin refers to an ID that exists there;
  - once an item is marked resolved in the research, no `unverified:` pin for it remains. The pin becomes `verified: "<experiment> <date>"`.
- **`rake unverified`** lists the pins grouped by experiment. That's the to-do list for E1–E8.
- **Settling an item** from a sandbox result means changing one constant or row, flipping one pin, and editing one research line.

## Time, fuzzing and concurrency

- **Time.** Every client takes `clock:`, defaulting to the real clock. Windows, expiry, token refresh points and the budget all read from it. No spec sleeps.
- **Seeded fuzz spec.** It's a plain-Ruby `Random` loop over generated responses:
  - **Inputs:** JSON mixing known keys with wrong types, v1.2 keys, extra keys and duplicate spellings; empty bodies; HTML; random HTTP statuses; transport exceptions.
  - **Assertions:** nothing raises after sending; `succeeded` only on a fully valid match; exactly one request per call; no canary leaks.
  - **Reproducible:** the seed is printed on failure so it can be replayed.
- **Concurrency:**
  - single-flight token fetching across N threads, with exactly one Grant sent;
  - two registries sharing one store, simulating two processes;
  - a store whose `read` returns nil and `write` returns false, simulating Redis being down, makes zero token requests;
  - hammering the token manager never sends more than 2 token calls an hour.

## Rails layer

- **Databases.** A dummy app runs on **PostgreSQL, MySQL and SQLite**. It covers the one-active-payment constraint in both forms (ADR-0002): the partial index, and MySQL's generated column.
- **What it covers:**
  - the transaction check, with transactional fixtures on and off;
  - the whole callback flow;
  - `SweepJob` running concurrently with itself, including the fulfilment rule;
  - the job-argument canary;
  - the `filter_parameters` and `filter_redirect` log lines.

## Live sandbox suite

- **When it runs.** Only with `BD_PAYMENTS_LIVE=1` and sandbox credentials. Never in CI.
- **Token budget.**
  - The token store and the budget live in a JSON file under `tmp/` (test support only), so repeated runs within an hour reuse one token. The suite refuses to start if the budget is spent.
  - Token entries in that file use the same AES-256-GCM encryption as ADR-0007, with a key derived from the sandbox `app_secret`.
  - A spec fails unless `git check-ignore` confirms the file's path is ignored.
- **Automated:** E1, E2, E5, and a Query on an unapproved payment. These assert shape snapshots (the key set of each response).
- **Manual:** E3, E4, E6 and E7 need a browser to approve payments, so they stay manual with the plan's scripts. E8 is never automated.

## Considered options

- **Recording everything automatically with VCR.** Rejected: Execute needs a browser to approve the payment, and recorded token responses risk getting committed.
- **Hand-written fixtures only.** Rejected as the end state: they drift from reality. Kept as step 1.
- **Copying the docs' sample JSON.** Rejected: it's vendor content, and the samples contradict one another.
- **Automating browser approval against the bKash sandbox page.** Rejected: brittle, may break the sandbox's terms, and drives real OTP and PIN flows.
- **A property-testing gem instead of the seeded loop.** Rejected for now to keep dev dependencies down. It's an acceptable swap later.

Depends on: E1–E8, every pinned U/C item, ADR-0002, ADR-0004, ADR-0005, ADR-0006, ADR-0007, ADR-0010, ADR-0011.
