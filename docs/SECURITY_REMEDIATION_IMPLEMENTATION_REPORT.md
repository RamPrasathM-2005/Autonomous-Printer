# Security remediation implementation report

Date: 2026-11-28. Baseline: approved `SECURITY_REMEDIATION_PLAN_2026-11-27.md` and the user's additional eight requirements. Scope: local source, tests, build and release preparation. No commit, push, rebase, deployment, production database access or live configuration change was performed. Existing UI changes remain uncommitted.

This report supersedes `SECURITY_FIXES_2026-11-27.md`. Its earlier ZIP predates the independent keys, encrypted backups, storage reservations and Linux sandbox. Do not deploy that older ZIP as the completed remediation.

## Evidence and limits

The backend tests use isolated SQLite, synthetic documents, captured email delivery and a mocked payment transport while exercising signature and state validation. They do not establish MySQL locking behavior, real payment-provider behavior or physical printing success. Windows parser tests verify functional behavior; a separate non-root WSL Linux probe verifies OS restrictions. Exact final test/build results are recorded below after completion.

The application architecture remains Apache with `/achuppori/`, host MySQL, Docker API/worker on loopback port 8010, private host configuration, persistent storage, versioned frontend releases and the existing APK path. New private key files and Linux kernel/library requirements are mandatory upgrade prerequisites. See [SECURITY_OPERATIONS.md](SECURITY_OPERATIONS.md) for commands, key rotation/recovery, retention and rollback.

## Finding register

### VULN-01: Browser credentials, headers and checkout script

**Root cause:** browser JWTs were readable from local storage and the frontend deployment lacked an explicit response policy. The official Razorpay checkout script is mutable vendor code.

**Files and implementation:** `backend/app/api/browser_session.py`, `api/routes/auth.py`, `api/routes/sessions.py`, `app/main.py`, `frontend/lib/services/session_store.dart`, `admin_auth_service.dart`, `deploy/apache/achuppori-subpath.conf`, `scripts/serve_frontend.py`. Web authentication now uses scoped HttpOnly cookies with production Secure/SameSite=Strict and explicit allowed-Origin checks for writes. JavaScript receives non-authorizing cookie references and expiry metadata. API and frontend headers restrict framing, content types, permissions and script sources.

**Migration/compatibility:** no destructive schema change; existing browser account JWTs are removed and require one sign-in. Valid migrated guests retain ownership. Native bearer clients remain supported. Camera permission and local renderer resources are retained. The mutable official checkout script remains an explicit vendor trust dependency; no unsupported fixed SRI hash was invented.

**Tests:** cookie/reference authentication, missing-cookie rejection and hostile-Origin rejection in `test_security_remediation.py`; previous Chromium sign-in/reload under enforced CSP passed. Flutter regression tests/build cover the current client changes. **Deployment/rollback:** test all enabled checkout methods, camera access, API cookies and origin/Cloudflare headers. HSTS is host-wide and requires college HTTPS review. Keep the existing vhost; roll back only to a compatible authenticated client. **Status: Pending production verification.**

### VULN-02: Guest minting and disk exhaustion

**Root cause:** arbitrary syntactically valid guest capabilities could reach ownership paths, and per-process/request limits did not reserve durable capacity.

**Files and implementation:** `api/customer_access.py`, `api/routes/sessions.py`, `api/routes/documents.py`, `api/body_limit.py`, `db/models/security_state.py`, `services/storage_budget.py`, `document_service.py`, `order_service.py`, `cleanup_service.py`, `worker.py`, `config/settings.py`. Server-issued random capabilities are stored as hashes with expiry/revocation. Conditional SQL updates reserve bytes and document counts for owners and global storage before writes. Combined output is also reserved and settled to actual size. Shared byte/request counters, streamed body bounds, disk reserve, parser input/output limits and expired-reservation cleanup bound resource use.

**Migration/compatibility:** additive guest/budget/reservation tables; known guest capabilities are backfilled only from existing ownership records. Existing live documents populate storage usage. No arbitrary presented token can enroll or transfer ownership. Campus IP limits are coarse, with independent account/guest budgets; capacity defaults require workload review.

**Tests:** invented guest rejection, owner recovery, oversized streamed bodies, failed-upload cleanup, concurrent file-SQLite quota admission, idempotent release and abandoned reservation cleanup (`test_security_remediation.py`, `test_storage_reservations.py`). Existing upload/order/recovery tests exercise the functional path. **Deployment/rollback:** reconcile backfill counts and disk capacity on a MySQL copy before opening traffic; retain additive tables on rollback. **Status: Pending production verification** for MySQL concurrency and campus load.

### VULN-03: Plaintext codes and broad locking

**Root cause:** printer-specific codes were recoverable plaintext in JSON; fallback lookup scanned/locked unrelated orders.

**Files and implementation:** `services/otp_service.py`, `security_migration.py`, `utils/crypto.py`, `db/models/security_state.py`, `scripts/initialize_security_keys.py`. CSPRNG codes use independent-key authenticated encryption and station-scoped HMAC lookup. Primary-key insertion reserves code uniqueness atomically; indexed lookup locks the matching order. Conditional consumption prevents concurrent reuse. Persistent station and station/client counters throttle guesses without mutating unrelated paid orders. Migration refuses ambiguous cross-order collisions.

**Migration/compatibility:** versioned `20261128_scoped_keys_v2` backfill preserves paid code values/expiry and replaces plaintext JSON. External versioned keys preserve historical decryption/HMAC lookup; legacy decryption is explicit. Missing required keys fail closed. Printer selection/renewal behavior remains covered by department/recovery suites.

**Tests:** migration run twice with paid-code recovery; station ownership, invalid-guess isolation, renewal and replay tests; two independent concurrent SQLite sessions consume one code once and retain one print job (`test_release_concurrency.py`); key rotation, JWT independence and missing/reused-key rejection (`test_security_keys.py`). **Deployment/rollback:** stage MySQL query/lock behavior, preserve all keys and reconcile collision failures. An old binary cannot safely read migrated data; use a compatible forward fix. **Status: Pending production verification.**

### VULN-04: Printer destination and CLI inputs

**Root cause:** queue and URI inputs could reach probes/CUPS with insufficient syntax and destination restrictions.

**Files and implementation:** backend `utils/printer_security.py`, admin schemas/service; agent `services/printer_security.py`, `cups_service.py`, `printer_discovery.py`, `printer_health.py`. Protocol/port allowlists, queue validation, all-address DNS checks, resolved-address connections, subprocess argument arrays and deadlines restrict probes and CLI behavior. Loopback, metadata/link-local, multicast and unspecified network destinations are rejected.

**Migration/compatibility:** no database migration. Private LAN IPP/IPPS/socket/LPD printers and USB discovery remain supported; previously unsupported or unsafe URI/queue formats now fail validation. **Tests:** malicious URI/queue rejection and valid LAN/USB fixtures in backend/agent suites. **Deployment/rollback:** inventory actual campus queues/DNS and perform physical print tests; do not disable validation to accommodate an unreviewed destination. **Status: Pending production verification.**

### VULN-05: Dependency reproducibility and parser runtime

**Root cause:** open dependency ranges and legacy authentication packages produced an unreproducible attack surface. Parsing inherited application process privileges.

**Files and implementation:** backend/agent `requirements.in`, hashed `requirements.txt`, `backend/Dockerfile`, `config/security.py`, `auth_service.py`, mirrored `document_inspector.py`/`parser_sandbox.py`, Pi `scripts/deploy.sh`. Maintained direct Argon2/bcrypt verification preserves existing password hashes and rehashes successful legacy logins. Locked parser versions include pypdf 7.2.0, PyMuPDF 2.2 and Pillow 13.0.0. Upload inspection, preview, order merging and agent preparation all use a disposable non-root Linux worker with Landlock, seccomp, no network/process creation, private workspace, CPU/memory/time/output limits and bounded concurrency.

**Migration/compatibility:** no password reset; successful rehash updates session version. Linux requires Landlock and libseccomp2; unsupported systems fail closed. Image/document processing limits may reject oversized files. Windows development has functional limits but lacks Linux isolation.

**Tests:** password compatibility, signature/document regressions, backend and agent suites; WSL Linux isolation/read-write-network-denial and inspect/preview/merge/prepare probe passed on kernel 6.6.87.2, Python 3.14.4. Production uses Python 3.12 and needs its own image/Pi checks. Earlier fresh locked dependency audits reported no known advisories. Upstream sources: [pypdf advisories](https://github.com/py-pdf/pypdf/security/advisories), [PyMuPDF releases](https://pypi.org/project/pymupdf/), [PyMuPDF advisory](https://osv.dev/vulnerability/CVE-2026-120752). These are dated checks, not proof against undisclosed vulnerabilities.

**Deployment/rollback:** build/install exact hashed locks on the actual server and Pi architecture, run the sandbox probe and physical workflow before activation. Docker engine was unavailable locally; no tested Linux image is supplied. **Status: Pending production verification.**

### VULN-06: Refresh replay and access revocation

**Root cause:** reusable refresh tokens and stateless access checks allowed continued sessions after logout.

**Files and implementation:** `auth_service.py`, `config/security.py`, `db/models/user.py`, auth dependencies/customer ownership helpers, frontend admin/customer auth services and `refresh_lock*.dart`. Atomic refresh rotation records consumed tokens; reuse revokes the session family. Logout and access checks share durable revocation. Password/role/activation updates increment `auth_version`, rejecting old sessions. Web Locks serialize browser tabs; in-process refresh calls coalesce. Admin absolute four-hour deadline remains enforced.

**Migration/compatibility:** additive nullable-compatible `users.auth_version`; existing rows behave as version zero. Clients must retain rotated refresh tokens. A lost successful refresh response requires sign-in; it does not re-enable a consumed credential. Browser upgrades require reauthentication and the deployed signed APK must be checked for rotated-token persistence.

**Tests:** refresh rotation/reuse/family revocation/logout, role-change revocation, admin expiry and Flutter session flows. **Deployment/rollback:** real two-tab/lost-response browser acceptance and distributed APK refresh acceptance remain release gates; do not deploy an older client that discards new refresh tokens. **Status: Pending production verification.**

### VULN-07: Volatile counters and proxy identity

**Root cause:** process-local abuse state disappeared on restart; coarse shared IP buckets could affect campus users.

**Files and implementation:** `utils/rate_limit.py`, `services/auth_service.py`, `otp_service.py`, guest/upload/catalog routes, `security_state.py`, Apache/Docker templates. SQL conditional counters and persisted hashed email challenges retain expiry/attempts/single-use behavior. Owner/station controls supplement higher campus IP budgets. Trusted proxy configuration remains explicit and loopback scoped.

**Migration/compatibility:** additive counters/email challenge tables with cleanup. Email purpose is checked; unrelated paid orders are unaffected by failed release guesses. **Tests:** limiter recreation and email-cache clearing retain enforcement; security/department suites exercise failure limits. **Deployment/rollback:** verify Apache/Cloudflare peer/forwarding identity and load with shared campus NAT on MySQL. Do not broaden forwarded-header trust. **Status: Pending production verification.**

### VULN-08: Broad CORS configuration

**Root cause:** wildcard method/header configuration was broader than required. An arbitrary-origin exploit was not established because an origin allowlist already existed.

**Files and implementation:** `backend/app/main.py`, browser session Origin enforcement; explicit application methods, headers and credentials policy. **Migration:** none. **Tests:** allowed preflight and rejected disallowed-origin tests; browser cookie mutation tests. Existing account/upload paths remain covered by functional suites. **Compatibility/risks:** newly introduced clients must declare any additional headers explicitly. **Deployment/rollback:** verify the same policy at the public proxy; retain allowed origin and CSRF checks during rollback. **Status: Fixed and verified** in application tests; public deployment behavior remains unverified.

### VULN-09: Active PDFs and spreadsheet formulas

**Root cause:** uploaded PDF object actions were not inspected. The report's exact whitespace formula bypass was overstated because `lstrip()` already existed; control-character handling still needed stronger coverage.

**Files and implementation:** `document_inspector.py`, `document_service.py`, `export_service.py`. Bounded PDF object traversal rejects executable actions, remote actions and embedded content while preserving benign destination OpenAction. Parsing runs inside the worker. Spreadsheet strings normalize relevant controls and escape formula prefixes; numeric cells remain numeric.

**Migration:** none; existing stored documents are not rewritten. **Tests:** active PDF rejection/cleanup, oversized page rejection and control-character CSV/XLSX cases; valid preview/merge/preparation passed the Linux probe. **Compatibility/risks:** customers must export flattened copies of rejected active documents; old retained documents remain subject to restricted parsing. **Deployment/rollback:** test representative campus documents and Excel exports; keep action rejection and parser isolation. **Status: Fixed and verified** for tested application behavior; actual Pi output fidelity remains a release gate.

### VULN-10: Production privilege and deployment inputs

**Root cause:** local development settings were incorrectly treated as proof of production state; required versioned deployment templates were missing.

**Files and implementation:** `deploy/docker/*`, `deploy/apache/*`, `backend/deployment_check.py`, `scripts/package_deployment.py`, configuration/security settings and upgrade docs. Restored Apache/Docker architecture, explicit mock/root-DB rejection, non-root/read-only container controls, persistent storage, read-only APK/key mounts and private env-file usage. No local or live secret was replaced.

**Migration/compatibility:** security tables/indexes/auth version require a migration-capable identity at startup. A dedicated runtime-only grant split needs staging rehearsal before restricting schema permissions. **Tests:** production configuration rejection and packaging/path regressions; Compose/Bash validation. **Deployment/rollback:** inspect actual DB grants, mocks, storage ownership, key mount, image health and Apache routes. First-time provisioning is never an existing-server upgrade. **Status: Pending production verification**; live least-privilege grants are not asserted.

### VULN-11: Roster decompression and admin validation

**Root cause:** workbook expansion and record counts lacked independent bounds; schemas accepted some invalid numeric/length values.

**Files and implementation:** `services/admin_service.py`, `schemas/admin.py`, admin routes. ZIP entries, individual/aggregate expansion, ratios and paths are bounded before workbook parsing; input bytes, rows, columns and fields are limited. Administrative payloads enforce supported ranges/formats without indiscriminately breaking existing clients.

**Migration:** none. **Tests:** compressed ZIP bomb and malformed schema cases, existing roster/admin CRUD regression suites. **Compatibility/risks:** oversized rosters must be split; existing valid payloads remain covered. **Deployment/rollback:** stage a representative valid roster and hostile archive; retain import limits in any rollback. **Status: Fixed and verified.**

### VULN-12: Public inventory exposure

**Root cause:** public readiness endpoints exposed more operational telemetry than station selection required. Anonymous catalog access is an existing customer feature.

**Files and implementation:** `api/routes/print_servers.py`, `schemas/print_server.py`, shared rate limits; unnecessary heartbeat/paper telemetry removed while selection/readiness remain. Device credentials and URI addresses are excluded from public schemas. **Migration:** none. **Tests:** endpoint protection and public schema regressions; student station selection fixtures. **Compatibility/risks:** public station names/readiness remain intentionally discoverable. **Deployment/rollback:** inspect real anonymous responses and avoid reintroducing private fields. **Status: Fixed and verified.**

### VULN-13: Diagnostics and recovery lookup

**Root cause:** ad-hoc diagnostics and lost cancellation identity reduced audit quality. The old active-order scan was capped at 25; it could miss recovery candidates rather than being literally unbounded.

**Files and implementation:** `app/main.py`, `utils/errors.py`, `security_events.py`, `api/routes/orders.py`, `db/models/document.py`, agent CUPS diagnostics, `scripts/security_monitor.py`. Structured redacted events/request IDs, ownership-indexed recovery, preserved cancellation user identity, and threshold alert aggregation replace the relevant weaknesses. Alert output contains only event counts/window and no credential/document payloads.

**Migration:** additive document ownership index. **Tests:** order recovery/cancellation, sanitized errors, alert thresholds/window/cooldown/redaction and existing state-machine regressions. **Compatibility/risks:** alerts are local output; institution monitoring ownership/routing is not configured. Aggregation resets on monitor restart, while enforcement state persists. **Deployment/rollback:** supervise the monitor, validate log retention and inject synthetic events; retain ownership indexes. **Status: Pending production verification.**

### VULN-14: Documentation drift

**Root cause:** deployment/security documents referenced absent files and overstated unverified behavior.

**Files and implementation:** this register, approved plan, `SECURITY_OPERATIONS.md`, `SECURITY.md`, deployment/upgrade guides, packaging. Current evidence distinguishes local tests from image/MySQL/provider/printer/host checks. Key initialization is an explicit prerequisite; older review artifacts are marked superseded. **Migration:** documentation only. **Tests:** artifact inventory/checksums and source/package path checks. **Compatibility/risks:** historical release guides remain historical; use the new operations prerequisites for this candidate. **Deployment/rollback:** record actual operator acceptance before changing any Pending status. **Status: Fixed and verified** for local documentation, subject to final artifact validation below.

## Additional payment, printing and backup requirements

Existing payment verification checks server-fetched captured payment/order/amount/currency and signatures. Order locks and persisted payment/refund states avoid replayed fulfillment. Refund attempts persist before provider I/O; uncertain outcomes require reconciliation/manual review rather than another refund. The agent's durable submission/recovery path preserves uncertainty after an interrupted CUPS submission instead of automatically printing again. Department flow, payment, refund, recovery and agent tests remain mandatory. Concurrent OTP release and storage reservation tests add real independent database sessions; actual MySQL/provider/CUPS outage testing remains pending.

`backup_crypto.py`, backup/restore/monthly utilities and key initialization provide streaming AES-256-GCM backups with an independent host-only key. Restore authenticates before database/storage mutation; tampered backups delete partial plaintext and preserve existing destinations. Backup/restore round trips and tamper tests use isolated SQLite/storage. Private staging directories are removed on normal exit; crash remnants require the documented operator cleanup. Historical plaintext backup inventory, encryption/expiration and a MySQL restore rehearsal remain production acceptance tasks. No historical backup was deleted here.

## Required release acceptance

1. Build the immutable Linux image from the hashed locks; verify non-root, read-only filesystem, key mounts and the sandbox on both server and actual Pi kernel/architecture.
2. Rehearse additive migrations, indexes, quota/code backfill, simultaneous release and quota/payment/refund contention against an isolated MySQL copy; verify paid-code recovery and key rotation.
3. Verify encrypted MySQL restore, historical backup retention, runtime DB grants, real proxy identity and redacted alert routing.
4. Exercise camera/upload/preview/page selection/copies/duplex/color, real Razorpay test checkout/webhooks/reconciliation and physical printing with restart/network-loss scenarios.
5. Verify multi-tab browser refresh, deliberate response loss, HTTPS cookie scope, CSP and origin/Cloudflare responses. Build/sign and test Android using the existing signing materials before distributing a replacement APK.
6. Drain jobs, take a verified backup, stop old schedulers, preserve symlinks/storage/APK, then activate only with explicit deployment approval. Reconcile payments before any data rollback.

No claim of complete production security is made until these gates have evidence.

## Final local verification

- Backend and operations: **220 passed**, 11 warnings, isolated Python 3.12/SQLite run.
- Print agent: **55 passed**.
- Flutter: **128 passed**; `flutter analyze` reported no issues.
- Release web build: passed for `https://nec.edu.in/achuppori/`, with local renderer assets.
- Non-root WSL Linux parser probe: filesystem/network denial, resource limits, inspection, preview, merging and preparation passed. Worker output links are rejected before parent-side copying.
- Backend and agent hashed requirement audits: no known vulnerabilities reported on this run.
- Python compilation, Bash syntax and `git diff --check`: passed.
- Review bundle: `release-artifacts/achuppori-security-review-20261128-final.zip`; SHA-256 is stored in its adjacent `.zip.sha256` file. This contains source and built web assets, not a verified Linux image or a new signed APK.
- Docker image execution could not run because the Docker Desktop Linux engine was unavailable. Live MySQL, Pi, Razorpay, SMTP and Apache/Cloudflare checks remain pending as listed above.

The full suite counts cover the implemented functional changes. An additional **44 focused backend/operations tests passed** after final hardening; the Linux probe also passed with a compromised-worker output-symlink rejection check. Changes remain local and uncommitted.
