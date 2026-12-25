# Changelog

All notable changes to this project are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Before 1.0, `0.MINOR.PATCH` releases never break the public API, and a change
that makes money handling more cautious is marked **[money: stricter]**
([ADR-0013](https://github.com/Wasi-Ur-Rahman/bd_payments/blob/main/docs/adr/0013-compatibility-and-release.md)).

## [Unreleased]

### Added

- The error classes under `BdPayments::Error`: `ConfigurationError`, `PaymentExpiredError`,
  `AuthenticationError`, `TokenRateLimitedError` (with `retry_after`),
  `NetworkError`, `TimeoutError` and `GatewayError`. Each carries `operation`,
  `category`, `gateway_code`, `gateway_message` and `retryable?`.
- `BdPayments::Error`, the root of every error the gem raises.
- Runtime dependencies: `bigdecimal` (`>= 3.1, < 5`), `faraday` (`>= 2.10, < 3`) and
  `zeitwerk` (`~> 2.6`).
- Amount rules for bKash: a BigDecimal, an Integer or plain text such as `"10.50"`.
  A Float, zero, a negative, or an amount that would need rounding is refused.
- `BdPayments.generate_reference(prefix:)` makes a merchant reference that can't be
  guessed: the prefix, a hyphen and 22 random letters and digits.

[Unreleased]: https://github.com/Wasi-Ur-Rahman/bd_payments/commits/main
