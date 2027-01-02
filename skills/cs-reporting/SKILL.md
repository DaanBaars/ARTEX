---
name: cs-reporting
description: "Invoke when recording or proving a finding on the CycleSoftware application. Defines the evidence bar, the fix format that matches the project's own conventions (AGENTS.md), and the failing-PHPUnit-test suggestion the owner expects, so each finding is directly actionable."
---

# CycleSoftware — how to report a finding

Read [[cs-context]] for the dev false-positive rules before you write anything up. Pair this with
the built-in `finding-evidence` skill for binding evidence to captured traffic.

## Gate (all three, or it is a hardening note, not a finding)
1. **Reachable** in a real configuration (not only reachable because of the LOCAL dev state —
   CSRF-off, open IP gate, verbose errors are dev artifacts; see [[cs-context]]).
2. **Attacker-controlled** data reaches the sink (a value only the server writes does not count).
3. **New capability**: another tenant's/customer's data, a privilege the account lacks, code
   execution, or a state change beyond the account's rights. For access control, proven with a
   **second account/role** on the live target.

## Evidence (required on every finding)
- The exact **request and response** that prove it, captured through the recording proxy / traffic
  store and bound to the finding (`finding-evidence`). One record you are authorized to touch, or
  your own second test account, is enough — never bulk-exfiltrate real-looking data.
- The **cause** as `file:line` in the source tree (controller entry → sink), with the vuln class.
- Never paste a secret value; cite `file:line`. Known secrets are already `__REDACTED__` in the copy.

## Fix proposal (match the project's own rules in AGENTS.md)
Write the fix the way this codebase is written, so the owner can apply it directly:
- snake_case names; typed properties; early returns (happy path last); `void` return types.
- Output: wrap dynamic view output in `e()`; JS context via
  `JavascriptHelper::json_encode_for_javascript`; never wrap self-escaping HTML helpers in `e()`.
- Authorization: route the tenant check through the existing guard
  (`ResourceAuthorizationService` for consumer; the app's own account/branch scoping for
  Dealer/Warehouse/BackOffice) — do not invent a new ad-hoc check.
- SQL: for an `order_by`/identifier sink, whitelist the column/direction against a fixed set; do
  not hand-escape.
- Secrets handling: read with a literal-key `secret('…')` at the call site; mark sensitive params
  `#[\SensitiveParameter]`.

## Failing test (the owner expects this)
Suggest a **failing PHPUnit test** that reproduces the issue and passes after the fix, in the style
of `tests/unit/.../*BolaTest.php`: run the real guard/sink, stub only the infra boundary, assert
the secure outcome (e.g. 404 + no foreign data for a non-owned id, plus a positive control for the
owned id). Name the exact test path so a developer can drop it in.

## Do not report
- CSRF, open IP gates, verbose errors, missing rate limits — LOCAL dev artifacts ([[cs-context]]).
- An access-control candidate not confirmed with a second account.
- Anything found only by reading code without a live confirmation, unless execution was genuinely
  impossible — then label it `potential`, basis static-analysis-unexecuted, with the full trace.
