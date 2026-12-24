---
status: accepted
date: 2026-12-02
---

# One merchant reference per payment; at most one active payment per payable

Amended 2026-12-24 (#70, numbers): every number now has its reason, its constant and whether hosts can change it. See Numbers.

The docs don't say whether bKash rejects a reused `merchantInvoiceNumber`, or for how long (U19). We don't depend on it. Instead:
- every payment gets its own **merchant reference**, never reused;
- double-charge protection comes from a rule we control: a **payable** has at most one **active payment**.

The rule works because no money moves until the merchant calls Execute ([Tokenized Without Agreement › Payment Flow](https://developer.bka.sh/docs/tokenized-without-agreement)). A payment the customer approved but that we never executed simply expires. "Payable" is the gem's neutral word for the thing being paid for. An order is one example; an invoice or a booking are others.

## Decision

1. **One merchant reference per payment, never reused.** That includes the new payment after:
   - a Create timeout;
   - a cancel;
   - an ambiguous Execute that was settled as not paid (ADR-0001).

   The gem takes the reference as an explicit argument and never makes one up. The bKash adapter checks the documented limits before sending: at most 255 characters, and none of `<`, `>`, `&` ([Create Payment › Body Parameters](https://developer.bka.sh/docs/create-payment-3)).
2. **References are not idempotency keys.**
   - No gateway is known to de-duplicate on them, and bKash can't look a payment up by one (C10).
   - Retrying Create uses a new reference.
3. **`BdPayments.generate_reference(prefix:)` is an explicit helper.** The host calls it and stores the value before calling Create.
   - **Output:** the prefix, a hyphen, and 22 random alphanumeric characters from `SecureRandom`. That's about 131 bits, above the minimum of **128 bits**, so references can't be guessed or enumerated (ADR-0010 uses them in URLs). It contains only letters, digits, `-` and `_`. It's short, so it should also fit gateways whose limits are stricter than bKash's.
   - **Prefix:** checked against the same character set and a length cap. An invalid prefix raises an error.
   - **Contract:** only these guarantees are public. The exact format may change.
   - **No customer data** such as phone numbers or emails in the prefix. The reference goes to the gateway and appears in its reports.
4. **At most one active payment per payable.**
   - An active payment is one that is execute-queued, executing, ambiguous or succeeded. These are the host's stored states, not the gem's result statuses.
   - Execute is sent only for a payment that became active through an atomic check of this rule.
   - If a success callback arrives for any other payment of the same payable, that payment is not executed and expires on its own. This also covers double clicks and a second open tab.

## Enforcement

**Rails helper.** It uses three layers, and all are required:
- **A row lock** on the payable while a payment becomes active.
- **A unique index on the payable's identity, limited to active states.** A constraint can't be bypassed by a code path that forgets the lock. In PostgreSQL:
  ```sql
  CREATE UNIQUE INDEX index_bd_payments_one_active_per_payable
    ON bd_payments_payments (payable_type, payable_id)
    WHERE status IN ('execute_queued', 'executing', 'ambiguous', 'succeeded');
  ```
- **A unique index on the merchant reference.** If a host bug reuses a reference, our own database rejects it before bKash's undocumented rule (U19) comes into play.

**Late completions are stored outside the constraint.** The constraint guards what we execute, not what the gateway reports.
- Suppose the final check (ADR-0001) finds a payment completed while another payment of the same payable is active. Recording the first as `succeeded` would break the index. The write would fail, and we would lose the very record that says a refund is owed.
- So a late completion gets its own state, `late_completed`, which the index doesn't cover.
- If the payable has no other active payment, the late completion is promoted to `succeeded`, under the same lock and constraint. Otherwise, one of the two payments is refunded.

**Database support.** On every database, the constraint is **derived from `status` by the database itself**, so no code path can forget to maintain it.
- **PostgreSQL and SQLite:** the partial unique index above.
- **MySQL:** MySQL has no partial indexes. Instead:
  - a **stored generated column**: `active_flag TINYINT GENERATED ALWAYS AS (CASE WHEN status IN ('execute_queued','executing','ambiguous','succeeded') THEN 1 ELSE NULL END) STORED`;
  - a unique index on `(payable_type, payable_id, active_flag)`. InnoDB allows any number of rows with `NULL` there, so inactive payments never collide.
- **Rejected: a nullable column the app sets while a payment is active.** Every transition would have to remember to set and clear it. One that forgot would either drop the protection or block the payable forever, which is the problem the constraint exists to remove.
- **Rejected: a generated column on every database.** The expression syntax differs between databases anyway, and it would add a column to PostgreSQL and SQLite for no gain.
- The install generator emits the right form for the app's database adapter. CI runs the Rails layer on all three databases (ADR-0012).

**Plain Ruby.** The docs state the rule like this:
- Before sending Execute, check in one atomic step that the payable has no other active payment, and mark this payment active.
- If your store can enforce uniqueness over active payments, enforce it there too.
- Never send Execute for a payment that didn't pass that step.
- Store a late completion so that the record can't be blocked by the rule.

## Numbers

| Number | Constant or setting | Why this value | Host can change it? |
|---|---|---|---|
| 22 random characters | `REFERENCE_RANDOM_LENGTH` | The shortest length that clears 128 bits with 62 possible characters: 22 gives 131 bits, 21 only 125. | No |
| Prefix: at most 32 characters | `REFERENCE_PREFIX_MAX_LENGTH` | Room for a readable prefix such as a shop's short name, while the whole reference stays within 55 characters. That's far below bKash's 255, and leaves room for gateways with stricter limits. | No. A host that needs more passes its own reference. |

## Considered options

- **Reuse the payable's reference for every payment, hoping bKash rejects duplicates.** If bKash rejects all reuse, every retry breaks. If it rejects reuse only while an earlier payment is `Initiated`, retries are blocked for up to 24 h after any cancel, because Query reports cancelled payments as `Initiated` too (U15). If it doesn't enforce at all, there's no protection.
- **Reuse, and fall back to a fresh reference on a duplicate error.** This depends on an unverified error code, and it falls back exactly when the guard would have mattered.
- **Let the gem generate a reference when none is given.** The host has to store it anyway, and an implicit value is easy to lose. Replaced by the explicit helper.
- **A row lock with no constraint.** Any code path that forgets the lock bypasses it.

## Consequences

- **A payable is paid by exactly one payment.** A host that needs split or instalment payments creates one payable per instalment.
- **We give up a possible safety net on bKash's side.** In return, retry behaviour doesn't depend on a rule nobody has verified.
- **U19 now affects only one thing:** the error code a reused reference returns, which is one row in the error table.

Depends on: U19, U15, U14, C10, ADR-0001.
