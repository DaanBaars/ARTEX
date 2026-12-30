---
name: cs-authz
description: "Invoke when testing authorization, multi-tenant isolation, IDOR/BOLA/BFLA, missing auth, SSRF or webhook trust on the CycleSoftware application (Dealer, BackOffice, Warehouse, ConsumerPortal, ConsumerPayment, and the Handheld /app/handheld, SupplierPortal /app/supplier and QRScanner /app/qr portals). Gives the real auth mechanism (kernel option, manual tenant scoping), the known guards, the anti-patterns to hunt, SSRF sinks, and the exceptions that are NOT findings."
---

# CycleSoftware — authorization and tenant isolation

Read [[cs-context]] first for the dev false-positive rules. An access-control finding only
exists once a **second account or role** has proven the boundary is real on the live target;
reading code only produces a candidate.

## How authorization actually works
- **Auth from the `kernel` option, not `security_level`.** A route on `ApplicationKernel::class`
  gets no framework auth; the controller must check. Enumerate these with `code_auth_matrix`
  on each app tree and read the handler — a controller that reads an id and fetches without an
  ownership check is the target. ~214 Dealer / 42 BackOffice / 14 Warehouse such routes.
- **Permissions default open** for any logged-in user when `requires_any_permission` /
  `employee_auth` is absent (`BackOfficeAccountEntity.php:699`, kernel ~1382). A low-privilege
  employee reaching settings/finance/BackOffice functions is a BFLA candidate.
- **Tenant scoping is manual**: `where('…klantid', …)` ~1368×, no automatic filter. One missing
  clause = cross-tenant (cross-dealer / cross-branch / cross-customer) data. This class was
  **never audited for Dealer and BackOffice** — highest-value hunting ground.

## Anti-patterns to hunt (trace with code_taint_slice: request id → fetch/mutate)
1. A principal/object id taken from **route, `$_GET`, or body DTO** and used in a fetch/mutate
   without an ownership/tenant check. Known store-id-from-request sites:
   `Settings/MainController.php:1848`, `WorkshopJsonController.php:58`, `PlanningController.php:113`,
   `RepairTimesController.php:68`; account-id after a hash check `HealthController.php:282`.
2. **Write paths** (`POST/PUT/DELETE`) that validate the path-id but then use a different id from
   the body. Confirm the body id is pinned to the validated one.
3. `imitate()` (`CoreHelpers.php:650`), `unsafe_*` methods, `set_id()` — privilege/identity
   switches; verify they are not reachable with attacker input.
4. BackOffice: `RefactorController` reads/writes a POSTed path with no `employee_auth` — review by
   reading only, do NOT trigger.

## Consumer portal (already audited — treat as baseline, re-confirm only)
The central guard is `ResourceAuthorizationService::get_authenticated_request_for_customer_id`
(`:76`), which throws; list endpoints filter via resolved `customer_ids` (empty set = empty list,
NOT a finding). `docs/security/bola-audit-results.md` in the app repo found no remaining consumer
IDOR. **Not findings:** `client_credentials`+`global` scope (trusted integrations pin
`customer_ids=[$id]`), `is_internal_ip()`-gated support overrides, list endpoints returning an
empty list. Consumer OAuth2: `client_credentials` always gets `global` scope
(`AuthorizationService.php:78`, `ScopeRepository.php:58`); outside twsc hosts the API uses Basic
auth (`ResourceAuthorizationService.php:235`).

## Missing-auth / entry-point candidates
- `/app/cs/job/{any}.run` (`JobRunnerController.php:45`): no session, admin DB connection — review
  by reading, do NOT run (jobs send SMS/supplier pushes).
- Token logins: `SeleniumController.php:59`, `LearningboxController.php:34`.
- Webhooks with no signature check seen in the controller (handlers may still check — verify):
  Scrada, LeaseABike, MessageBird, PayNL, Mollie, FinanceExact; `AccountWebhooksController.php:119`
  is a state change with an explicit CSRF opt-out.

## Secondary portals (own kernels — auth does NOT follow Dealer login; see [[cs-context]])
Each has its own `build_app_kernel` baseline, so hunt per portal. Source is in the `cs-consumer`
tree (`./cs-consumer/src/{Handheld,SupplierPortal,QRScanner}Application`); shared logic in
`DevicesBundle`/`AccountsBundle` in `cs-bundles-*`.
- **SupplierPortal** (`SupplierPortalKernel`, 6 routes, **no kernel login**): access is a URL token
  `/app/supplier/order/{account_id}/{token}/`. Candidates: token predictability/entropy (how is
  `{token}` derived — `SupplierOrderToken`?), IDOR by swapping `{account_id}` with a valid token,
  path traversal / arbitrary-file on `/app/supplier/order/{account_id}/{token}/download/{any}/`, and
  whether `/app/supplier/import/template/download/` is reachable with no token at all.
- **QRScanner** (`QRScannerKernel`, 5 routes): kernel falls back to `$_SESSION['klantID']`, so a
  logged-in Dealer session silently authorizes QR actions. Candidates: `/app/qr/upload/{any}.json`
  (`UploadMediaByQRCode` — a **write**; confirm the `{any}` target is tenant-scoped and not attacker-
  chosen), `/app/qr/validate/{any}` and `/app/qr/d/{any}` object access. **No-auth** `/scan` and
  `/qr/{any}` (`ShortUrlRedirectController`, `ApplicationKernel::class`): open-redirect / SSRF on the
  resolved target — verify the redirect destination is an allowlisted internal path, not `{any}`-driven.
- **Handheld** (base `HandheldApplicationKernel`, 4 **non-secure** routes): `/app/handheld/setup/`,
  `/setup/afronden/`, `/setup/link.json`, `/android/menu.json` run with no employee login. Candidates:
  device pairing/token issuance without authentication (`HandheldTokenModel`) — can an unpaired client
  obtain a usable device token or enumerate pairings? The other 46 routes are on
  `SecureHandheldApplicationKernel` (employee login) — standard BFLA/tenant hunting applies there.

## SSRF (internal services share the app network — real impact here)
- `AccountWebhooksController.php:128` validates only https + URL syntax (`WebhooksService.php:254`).
- `ImageDownloadClient.php:52-100` follows redirects. **No private-range filter found.**
- The app container shares its network with MySQL (3306), KeyDB (6379), RabbitMQ (5672) and
  Manticore (9312). A working SSRF can reach those. Prove reachability with a callback you
  control inside scope; do not pivot into those services destructively.
- `unserialize` of session data at `SessionManager.php:345` does not set `allowed_classes=false`
  (request-data sinks elsewhere do) — object-injection candidate if session data is influenceable.

Record outcomes per [[cs-reporting]]. A candidate that fails reachable / attacker-controlled /
new-capability is a hardening note, not a finding.
