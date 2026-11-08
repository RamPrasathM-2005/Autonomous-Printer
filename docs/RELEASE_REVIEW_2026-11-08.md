# Release review: 8 November 2026

## Source baseline

- User-reported deployed baseline: `deployed` / `origin/deployed`, commit `b9a6289`, deployed on 23 October.
- Main initially checked out: `4a4223b`.
- Fetched all current origin refs and fast-forwarded main to `1440c66` as requested. This brings in `04e64b6` (mobile APK improvements), `63c6db8` (CI requirements fix), and `1440c66` (isolated CI agent tokens).
- Reviewed branch refs `main`, `deployed`, `origin/HMG`, `origin/master`, and `origin/original`. Main/deployed have divergent commit ancestry; the deployed release commit itself is not an ancestor of main. File comparison confirms the deployed Dockerfile, Compose production routing/port, payment-screen/order-summary fixes, and agent-pairing helper are retained. The older HMG-only commits are an initial mobile client history, not a newer feature series to merge automatically. No branch merge was performed.
- A safety stash named `codex deployment audit before main update 2026-11-08` was created before pulling; changes were reapplied successfully. It remains as a recovery copy.
- Corrections in this review are uncommitted local changes on main. No Git commit, push, rebase or registry upload was performed.

## Preserved features and corrections

The new admin dashboard, department/printer/user management, retry action, audit logs, analytics/report filters and PDF/Excel/CSV exports, encrypted notification outbox, institutional email policy and latest mobile changes remain included.

| Finding | Correction |
| --- | --- |
| Main deleted the deployment guide while packaging still required it | Restored the Docker guide, allowed tracked docs, added an existing-server upgrade guide and review document |
| README named wrapper subcommands that never existed | Replaced them with the actual upgrade script and verified Compose wrapper usage |
| No supported second-deployment flow | Added a locked maintenance-window upgrade script with preflight, active-job check, production DB/storage backup, versioned image activation and frontend-link switch |
| Multipart upload ownership middleware compared a proxy-prefixed URL to a root URL | Checks the matched API route; tested with `/achuppori` root path |
| Email resend could be repeatedly requested | Added per-order cooldown while preserving existing ownership checks |
| Retry could race refunds or accept unresolved refund outcomes | Serializes on order/job locks and blocks processing/failed refunds pending provider review; clears old status-event marker on approved retry |
| Plaintext release code stored in retry audit metadata | Stores a rotation marker; the authorized retry response still carries the new code |
| Startup could re-enable an existing disabled station or replace its rotated token | Default station creation is bootstrap-only; new stations start offline |
| Admin token lifetime check compared uppercase roles against lowercase strings | Uses the role enum for access/refresh issuance and refresh |
| Production email validation allowed test domains | Test-domain exception is restricted to nonproduction environments |
| Report recipients were guessed/hardcoded, and delivery failure was shown as success | Explicit configured recipients, accurate delivery counts/status and matching concise admin result UI |
| Scheduled-report SMTP did not explicitly use certificate validation context | Uses the default trusted TLS context |
| Spreadsheet text could execute formulas; report labels could be interpreted as PDF markup | Escapes formula-prefixed text and dynamic PDF labels/remarks |
| Malformed report dates silently removed filters | Returns validation errors instead of producing an unfiltered report |
| Failed-print emails claimed refunds were already processed | Refers to the actual order refund status |
| Settings audit was called with no DB session | Records the audit after persisted settings save using the authenticated admin |
| Backup wrapper did not load production settings; tools could guess a local SQLite DB/container storage path | Explicit private dotenv loading, host storage path and dedicated host tools environment |
| MySQL restore passed GzipFile's compressed file descriptor to mysql | Decompresses SQL into a private temporary file before invoking mysql |
| Unsafe/incorrect fallback MySQL dump/restore parsers | Uses the MySQL client, failing visibly if it cannot complete |
| Restore only checked hashes before changing DB | Also validates local manifest filenames, storage member paths/types and database type first |
| Backup could recurse into its own storage or invent a missing storage directory | Rejects overlapping/missing paths, validates retention and uses unique backup directories |

## Deployment contract

Public URL stays `https://nec.edu.in/achuppori/`. Apache and its existing TLS routing remain configured as they are on the working server. Production API remains `127.0.0.1:8010`; the background worker shares the same MySQL DB and private storage. No new live port is necessary. The smoke test uses a random loopback port and disposable data.

The server environment file, JWT secret, database, document storage and station tokens must be retained. JWT rotation also changes the key used to decrypt saved release codes and queued notifications. No local `.env` or private data is included in release artifacts.

The database change relative to deployed is additive: the notification table plus null-default repairs to existing printer fields. The migration is exercised twice against a disposable MySQL schema created from deployed code. Historical payment amount/status, an encrypted release code, device token and station disablement are checked for preservation; two concurrent claims must produce one successful claim. This test does not use the college DB.

## Validation and limits

Validation includes backend/tools regression suites, the printer-agent suite in explicit CUPS simulation, Flutter analyzer and tests including populated admin layouts, release build, Docker build/security smoke, disposable MySQL schema upgrade/report generation/concurrent claim checks, packaging exclusions and checksum verification. Exact final counts and artifact checksums are shipped in the release bundle's `VALIDATION.md` and checksum files.

The current public website was not accessible through this environment's web reader. The user's report that production is working is the deployment baseline; no production mutation or server login took place here. SMTP, Razorpay live transactions/webhooks, the actual college Apache/MySQL configuration and physical printer behavior require the acceptance checks in `UPGRADE.md`. Local tests do not certify all provider, network or hardware conditions.

Reporting amounts are recorded order/job values, not provider-settled or bank-verified revenue. Report delivery is an authenticated manual action; this release does not install a calendar scheduler. Restore overlays files and requires a separate current-data snapshot, a verified target, explicit confirmation and storage ownership checks before reopening service.
