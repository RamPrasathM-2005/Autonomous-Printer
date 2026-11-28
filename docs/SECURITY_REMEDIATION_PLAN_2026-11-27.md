# Security remediation plan

Status: approved implementation baseline. Current evidence and outstanding release gates are recorded in SECURITY_REMEDIATION_IMPLEMENTATION_REPORT.md.

Scope: the 14 findings in the supplied `VULNERABILITY_WEB_SECURITY_REPORT_2026-11-27.md`, checked against relevant repository sources. Existing UI audit changes remain uncommitted for review. Do not commit, push, rebase, change live configuration, or deploy as part of this planning step.

## Hosting requirements

Preserve `https://nec.edu.in/achuppori/`, the existing `nec.edu.in` Apache vhost, `/achuppori/` frontend alias and `current` release symlink, versioned Flutter assets, and `downloads/achuppori.apk`. Keep API and health proxies to `127.0.0.1:8010`, host MySQL, private `/etc/achuppori/backend.env`, and persistent `/var/lib/achuppori/storage` mounted at `/data/storage` for API and worker. Retain UID/GID 10001 storage ownership and private backups.

These are the established deployment requirements, not a fresh inspection of the live server. Before deployment, verify the active release, Apache configuration, image tags, volume mounts, proxy headers, and both origin and Cloudflare responses. Never copy the laptop environment file to production or replace the college vhost with a generic Nginx template.

## Assessment corrections

- Guest identity currently accepts syntactically valid, unrevoked caller-generated session tokens. Session mint throttling alone will not fix this.
- Printer-specific codes are stored in plaintext JSON. OTP lookup also has a broad fallback query; fixing only the JSON values leaves the contention issue unresolved.
- Refresh tokens are reused and logout does not immediately revoke existing access JWTs.
- `/active` scans at most 25 orders. The issue is incorrect recovery and avoidable scanning, rather than an unlimited result set.
- `backend/Dockerfile` already specifies one worker, proxy headers, port 8010, and loopback proxy trust. Actual trust depends on the deployed container network and Apache/Cloudflare chain.
- Public printer schemas already omit device URIs and IPs. Keep anonymous station selection available while minimizing unnecessary telemetry.
- CORS wildcard methods/headers with an explicit origin allowlist are not proof of an arbitrary-origin bypass. Tighten the configuration and test actual origins and headers.
- The spreadsheet guard already catches whitespace followed by a formula prefix through `lstrip()`. Expand regression coverage for control characters and spreadsheet formats before claiming the specific bypass in the report.
- Local development mock flags and database credentials do not establish production configuration. Inspect production settings without exposing secrets.
- `scripts/package_deployment.py` references missing `deploy/docker` and `deploy/apache` inputs. Restore packaging compatibility from the established deployment layout before declaring a release deployable.
- Package versions, CVE identifiers, affected ranges, and severity scores in the external report remain unverified. Resolve them against primary advisories and fresh dependency audit output before choosing versions. Installed unused libraries do not establish a reachable application exploit.

## Implementation sequence and acceptance criteria

### 1. Establish the review and release baseline

Record the existing UI diff and test results without modifying or committing it. Inventory application entry points, deployed Python/platform versions, current dependency trees, CUPS queues and URI types, auth clients, request headers, and migration mechanisms. Prepare isolated test data containing paid guest orders, expired codes, completed orders, student accounts, and current admin sessions. Never run migration rehearsal or payment/refund workers against the live database.

Produce a finding register with evidence, affected files, proposed fix, test, compatibility impact, and completion status for every VULN ID. A finding closes only with evidence or a documented, justified disposition.

### 2. Guest sessions, throttling, and recovery: VULN-02, VULN-07, VULN-13

- Add server-issued guest-session records with token hashes, issue/expiry/revocation timestamps, and bounded cleanup. Reject unknown tokens on every guest-authenticated route, including logout.
- Add independent limits for issuance, upload requests, uploaded bytes, and outstanding stored documents. Count bytes while reading; do not rely solely on Content-Length or per-token limits. Enforce storage high-water thresholds and bounded parser resources.
- Use shared MySQL-backed atomic counters initially to fit existing hosting. Include bounded retention and indexes. Persist email OTP state and attempt limits. Separate user/session/station limits from coarse IP safeguards so campus NAT users do not lock each other out.
- Backfill known legacy guest capabilities only from existing document/order ownership records. Do not enroll arbitrary presented tokens. Preserve access to already-paid orders for their supported recovery window; separate permission to create new uploads from permission to retrieve an existing paid order.
- Add indexed ownership lookup for active orders and pass the authenticated cancelling user into audit context. Keep payment reconciliation, cancellation/refund idempotency, and document retention behavior intact.
- Verify the Apache-to-container peer before changing forwarded-header trust. Strip untrusted incoming forwarding headers at the trusted boundary; test Cloudflare and direct-origin paths. Never accept arbitrary forwarded IPs.

Tests: invented tokens rejected; valid guests upload and recover orders; rotating sessions cannot evade byte quotas; concurrent workers share limits; restart preserves lockouts; quota failures clean temporary files; large campus workloads remain usable; one user's guessed code cannot invalidate another user's paid order.

### 3. Release-code storage and lookup: VULN-03

Introduce indexed, station-scoped per-printer release-code records linked to the order and selected printer. Use keyed digests for lookup because six-digit codes have a small search space. Store authenticated ciphertext only where the existing customer code-display flow requires recovery of the code. Keep encryption keys outside the database and logs.

Migrate existing codes without changing their remaining validity or issuing duplicate jobs. Remove plaintext JSON after verified backfill. Replace broad locking queries with indexed lookup and row locks on the matched release/order. Handle collisions, expiry, printer lock, renewal, consumed codes, and simultaneous kiosk requests explicitly. Bound legacy fallback during migration and remove it before closure.

Tests: no plaintext in stored JSON/logs; query plan uses the lookup index; wrong codes do not lock unrelated orders; simultaneous release enqueues once; wrong-station codes fail; existing paid codes and renewable validity still work; key loss fails safely without silently regenerating paid-order codes.

### 4. Printer input and parser boundaries: VULN-04, VULN-09, VULN-11

- Validate queue names at API and agent boundaries and before every CUPS CLI fallback. Inventory existing names before enforcing a restrictive format. Use argument arrays, bounded timeouts, and controlled diagnostics.
- Parse URI types separately. Preserve real campus private-network printers and USB discovery. Restrict network protocols/ports and station printer destinations; block metadata, loopback, multicast and unspecified probe targets. Resolve and validate all DNS answers on the agent, including IPv6; connect to the validated address to avoid a DNS-rebinding gap. Do not apply network probing to USB/device discovery identifiers.
- Bound document parsing by bytes, pages, time, memory, recursion and output size. Isolate rendering in a restricted Linux subprocess or worker with no network. Preserve page order, selected ranges, orientation, duplex, color and output quality.
- Inspect PDF object actions with cycle/depth limits. Distinguish benign destination OpenAction entries from executable actions. Reject dangerous actions or sanitize through a tested path; do not reject every occurrence of a raw PDF keyword or rasterize all documents without fidelity tests.
- Apply spreadsheet-safe output consistently to CSV and XLSX. Test formula prefixes, tabs, carriage returns, line breaks and Unicode whitespace while retaining legitimate numeric values.
- Before XLSX parsing, validate ZIP entry count, total and per-entry expanded sizes, compression ratios, paths and unsupported/encrypted entries. Enforce row, column and cell limits using read-only parsing; apply corresponding CSV limits. Return bounded errors and avoid partial imports unless their semantics are explicit.
- Add numeric and length bounds to admin schemas. Compare real frontend/agent payloads before enabling unknown-field rejection so valid existing requests remain accepted.

Tests: supported IPP/socket/USB printers work; malicious names and targets fail at both boundaries; slow probes time out; archive bombs and expensive PDFs fail within resource limits; normal scan/upload/merge/print workflows retain output; exported strings cannot become formulas.

### 5. Reproducible dependencies and runtime isolation: VULN-05

Audit fresh isolated environments and deployed images. Verify advisory IDs against upstream sources; record reachable affected code separately from unused installed packages. Select compatible patched versions, then generate exact hashed dependency locks for backend Linux and supported Pi architectures, with a separate Windows development resolution where needed. Keep native CUPS/OS dependencies explicit.

Replace passlib through a migration-compatible password verifier that accepts existing Argon2 and bcrypt hashes and upgrades hashes on successful login. Do not force a database-wide password reset. Build clean runtime images from declared requirements rather than mutating shared local environments. Verify packaging installs the locks and that runtime dependency audits pass or have individually reviewed exceptions.

Tests: old passwords authenticate; failed credentials remain rejected; Linux image and Pi dependency installation succeed; parsing, payment signatures, PDF rendering and printing pass with the selected versions.

### 6. Web and mobile session lifecycle: VULN-01, VULN-06, VULN-08

Use HttpOnly, Secure, host-only cookies for web sessions scoped to the Achuppori API path, with SameSite policy and explicit CSRF tokens/origin validation for mutations. Keep Android bearer authentication and secure storage supported. Do not trust a client-supplied platform label to weaken authentication. Update CORS only after enumerating required headers, methods, origins, cookie credentials and preflight behavior.

Rotate refresh tokens atomically with token-family reuse detection. Bind access JWTs to revocable session state or unique IDs checked consistently by both normal auth dependencies and customer ownership helpers. Preserve the four-hour admin absolute session deadline. Specify retry and multi-tab concurrency behavior to avoid revoking legitimate users on simultaneous refreshes. Logout, password/role changes and account disablement must invalidate the appropriate sessions.

Migrate existing browser credentials through authenticated endpoints; clear old localStorage credentials only after successful conversion. Decide and document how existing Android releases transition to refresh rotation before enforcement. Keep guest paid-order recovery available through the same migration discipline.

Tests: web login/reload/refresh/logout, multi-tab refresh, lost refresh response, replay rejection, immediate logout revocation, cross-origin CSRF rejection, Android login and token refresh, account disablement and existing guest recovery. No auth tokens or release codes in URLs or logs.

### 7. Headers and operational deployment: VULN-01, VULN-10, VULN-12, VULN-14

Restore versioned Apache/Docker packaging inputs compatible with the current deployment. Apply document headers at Apache because production frontend assets may never reach FastAPI. Apply API headers in FastAPI as appropriate. Roll out CSP in report-only mode, measure real Flutter/PDF.js/camera/payment requests, then enforce the tested policy. Report-only is an intermediate state, not closure. Use exact required origins; do not assume dynamic Razorpay script content can be pinned with SRI.

Keep camera permission for Scan & Print and required PDF blob/worker capabilities. Test Razorpay frames, callbacks, cancellation, retries and reconciliation. Do not deploy a policy that blocks the kiosk's inline handlers without first adapting its scripts.

HSTS is host-wide even when emitted from a subpath. Review the college's existing HTTPS policy before changing HSTS, includeSubDomains or preload. Keep HTTP localhost and Pi loopback usable. Verify headers and caches at both Apache origin and Cloudflare; keep authenticated responses uncached and versioned assets cacheable.

Prepare a dedicated runtime MySQL identity with only required data privileges, and separate migration credentials. Validate production mock flags without overwriting private environment files. Keep public station readiness, trim unneeded telemetry after checking consumers, and add bounded enumeration limits.

Update SECURITY.md and deployment docs to describe implemented, tested behavior and actual artifact paths. Use structured, redacted logs with bounded correlation IDs. Never log cookies, tokens, OTPs, uploaded content, passwords or raw sensitive exception payloads.

## Migration and release gates

1. Use explicit versioned, repeatable migrations; `create_all()` is insufficient for altering existing tables. Rehearse on an isolated MySQL copy with representative data and measure lock duration/index creation.
2. Add tables/columns first, backfill and verify counts, then deploy compatible readers/writers. Document which old frontend/APK/agent versions remain supported and for how long. Remove unsafe legacy fallbacks at a defined cutover.
3. Run ownership/IDOR, auth/CSRF, OTP concurrency, quota, SSRF, import/parser and export security tests; run existing frontend/backend/agent suites and web/APK builds. Earlier UI test results do not certify future security changes.
4. Build and inspect the actual deployment bundle and Linux image. Verify all referenced templates, immutable release tags, shared API/worker image, storage mounts, permissions, health proxies, SPA routes, APK URL and asset prefixes. Signed APK creation still requires the existing release signing files.
5. In staging verify upload and camera scan, preview, ranges/copies, dynamic pricing, payment/webhook reconciliation, code selection/renewal, physical printing, history/invoices, admin exports/roster import and recovery across a restart. Use test payment credentials and designated printers.
6. Before production cutover: verified backups and restore procedure, finish active physical jobs, briefly stop new orders, account for webhook retries, stop old workers before migration, and check public/origin health and release markers after activation. Never run two schedulers/refund workers against the same production data during rehearsal.
7. Rollback requires schema compatibility as well as the old frontend symlink/image. Preserve additive schema and new session data; do not restore a stale DB over payments accepted after cutover. If an old binary would restore the guest/OTP vulnerability or cannot read migrated data, use a forward fix or maintenance mode instead of blind rollback.

## Completion evidence

Each finding needs a code reference, passing regression/security tests, migration result where applicable, packaging result, and staging evidence. Production-only claims remain pending until live checks. A passing static scan or an external report cannot establish that the application has no vulnerabilities.

The original planning stage made no source changes. Implementation followed user approval; the implementation report supersedes the earlier progress note.


Implementation and verification results are recorded in [SECURITY_FIXES_2026-11-27.md](SECURITY_FIXES_2026-11-27.md).
