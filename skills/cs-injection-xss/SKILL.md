---
name: cs-injection-xss
description: "Invoke when testing injection or output-encoding issues on the CycleSoftware application (Dealer, Warehouse, BackOffice, ConsumerPortal/Payment, and the Handheld /app/handheld, SupplierPortal /app/supplier, QRScanner /app/qr portals): SQL injection, stored/reflected XSS, file upload, open redirect, deserialization, command execution. Gives the app's own query builder and escaping helpers, which patterns are safe vs dangerous, and the concrete sink locations to verify first."
---

# CycleSoftware — injection and output encoding

Read [[cs-context]] first. Confirm every candidate on the live target with a test account; the
code locations below are leads, not findings.

## SQL — own query builder, escaping (NOT bound parameters)
Queries go through a custom builder that escapes values (`QueryStatement.php:552,1069,1145`), not
through prepared statements. Two danger shapes:
- **`order_by()` strongest SQLi candidate**: it only quotes identifiers when the string contains a
  comma (`QueryStatement.php:1675-1698`). Raw request input reaches it:
  `ActivityController.php:92` → `ActivityLogModel.php:75`;
  `Inbound/OrderController.php:183` → `InboundOrderModel.php:460`;
  `ItemsController.php:233`; `AssortmentController.php:650`. Most are Warehouse — needs a Warehouse
  login. Test with an `order_by` value that breaks out without a comma.
- **String concatenation into SQL**: `HourLogModel.php:83`, `DstModel.php:1433`,
  `SmsModel.php:118`, Warehouse `WorkshopModel.php:123`, `DealerStockModel.php:700`. Trace each
  with `code_taint_slice` from the request value to the builder call; a value that is numeric-cast
  or whitelisted before the query is safe.

The deep models live in the `cs-bundles-*` trees, the controllers in the app trees — switch `dir`
accordingly when a slice crosses the boundary.

## XSS — escaping helpers
- `e()` (`CoreHelpers.php:1091`) is the escape function (no double-encoding). `xss()` (`:1055`).
  `unsafe()` (`:1119`, ~947 uses) prints RAW — every `unsafe()` is a candidate; check whether its
  argument can carry attacker input. JS context uses `JavascriptHelper::json_encode_for_javascript`
  (`src/Helpers/JavascriptHelper.php`), NOT `json_encode()`.
- HTML helpers (e.g. `HtmlHrefHelper`) escape themselves and return ready HTML — their output must
  NOT be wrapped in `e()`; that is not a finding.
- Views are in the `cs-views` tree (~1410 Plates files). Raw-output leads:
  Warehouse `CatalogueController.php:346`, `ArticleJsController.php:62-106`; Dealer
  `ScanBarcodeController.php:351`; views `lineplot_highcharts.php:107`, `alert.php:1`; ~597
  `v-html` sites in Vue.
- **CSP is weak** (`ApplicationKernelRequest.php:340-379` adds `*` with `unsafe-inline`/`eval`), so
  a working injection is not mitigated by CSP — do not downgrade an XSS for "CSP blocks it".
- Reflected XSS "findings" that rely only on the missing-CSRF/dev state are not valid; prove script
  execution with a stored or reflected payload against the live app.

## File upload
- `is_upload_allowed` (`FileSystemHelper.php:241`) trusts the client-supplied MIME and **passes
  files without an extension** (`:264`). Storage: `USER_DOCS/<h>/<h>/<h>/name` (`:53`).
- `Security::sanitize_filename` (`Security.php:999`) is a single-pass blacklist followed by
  `stripslashes` — test for a bypass that reintroduces a separator or traversal after the pass.
- Upload endpoints: `CommentsJsonController.php:191`, `ImageUploadController.php:43`,
  `UserSettingsController.php:396`, `ProductsController.php:441`,
  `ImportPackingListJsonController.php:103`. Downloads/serve: Dealer `FileController.php:102`,
  public `ImageController.php:33-232`, BackOffice `FileController.php:57` (path from a header, API
  key required). Chase upload → storage → serve for a stored-XSS or content-type confusion.

## Open redirect / deserialization / exec
- Open redirect: `UrlController.php:28-43`, `OauthController.php:147`, `CreateController.php:122`.
- `unserialize` on request data uses `allowed_classes=false` (e.g. `Outbound/OrderController.php:554`);
  the gap is session data (`SessionManager.php:345`) — see [[cs-authz]].
- Exec sinks exist (`MailQueueRepository.php:84`, `ProcessExecutorService.php:28`,
  `ExecuteServerCommandHandler.php:250`) but no direct request→shell path was found; if you find
  one, trace it fully. `eval` is only in test helpers.

## Secondary portals — their own injection sinks (see [[cs-context]]; source in the `cs-consumer` tree)
- **QRScanner** `/app/qr/upload/{any}.json` (`UploadMediaByQRCode`): a media **upload** reached with
  only a session (kernel falls back to `klantID`). Run it through the same upload chain above
  (`is_upload_allowed` MIME-trust, `sanitize_filename` bypass, storage → serve) for stored-XSS /
  content-type confusion, and check whether `{any}` is a client-chosen storage target.
- **QRScanner** `/scan` and `/qr/{any}` (`ShortUrlRedirectController`, no auth): short-URL redirect —
  **open-redirect / SSRF** candidate; verify the resolved destination is an allowlisted path, not
  `{any}`-driven (this is a per-sink lead beyond the generic open-redirect list above).
- **SupplierPortal** `/app/supplier/order/{account_id}/{token}/download/{any}/`: token-gated file
  **download** with `{any}` in the path — path-traversal / arbitrary-file-serve candidate; chase the
  path construction and reuse `Security::sanitize_filename` bypass testing.
- **Handheld** `HandheldSoapApiService` (SOAP) + `/app/handheld/setup/link.json`: XML/SOAP input
  (XXE / injection) and the unauthenticated pairing JSON — trace any request value into a query/parse.

Report via [[cs-reporting]] with a replayable request/response and the sink `file:line`.
