> Historical progress note. Superseded by [SECURITY_REMEDIATION_IMPLEMENTATION_REPORT.md](SECURITY_REMEDIATION_IMPLEMENTATION_REPORT.md). The 20261127 ZIP is stale and must not be deployed as the final remediation.

# Security fixes ? 2026-11-27

Changes remain local and uncommitted. No production server, production database, credentials, Git commits or remotes were changed. Earlier UI fixes remain in the working tree.

## Report coverage

| Report item | Implemented change |
| --- | --- |
| VULN-01 | Browser account/guest capabilities use HttpOnly cookies; production Secure, SameSite=Strict and scoped paths. Origin checks protect writes. Local storage contains cookie references. CSP/HSTS/permissions/framing headers added to Apache and API; checkout host allowlisted. |
| VULN-02 | Persisted issued guest sessions with expiry/revocation; forged sessions rejected. Shared issuance, upload-count and byte budgets, streamed request cap, disk reserve and rejected-upload cleanup. |
| VULN-03 | Encrypted printer code JSON, keyed lookup hashes and indexed secondary-code lookup. Idempotent migration preserves paid orders and guest capabilities. Unrelated-order locking scan removed. |
| VULN-04 | Printer scheme/port/address and queue validation at backend and agent boundaries; resolved-address checks and bounded CUPS subprocesses. LAN and USB printing retained. |
| VULN-05 | Hashed transitive dependency locks for backend/agent; passlib replaced with argon2-cffi and bcrypt verification compatibility. PyMuPDF 2.2, pypdf 7.2.0 and Pillow 13.0.0. Disposable upload/preview parsers with deadlines and Linux resource limits. |
| VULN-06 | Single-use refresh rotation, family revocation on reuse, logout access revocation, frontend storage of rotated refresh tokens. |
| VULN-07 | SQL email challenge digests/expiry/attempts/consumption and security request counters; explicit loopback proxy trust retained. |
| VULN-08 | Explicit CORS methods and request headers. |
| VULN-09 | Active PDF actions/embedded content rejected. Spreadsheet formulas neutralized after control-character cleanup. |
| VULN-10 | Restored reviewed deployment templates; production rejects root DB identities and mock email. Existing private server environment retained. |
| VULN-11 | XLSX expansion/entry/row/column limits, bounded reads, strict admin input constraints, email/role/numeric validation. |
| VULN-12 | Public station catalog kept for pre-login readiness; heartbeat/paper telemetry removed and enumeration throttled. |
| VULN-13 | Structured request logs with generated request IDs and sanitized errors; session-indexed recovery query; cancellation retains authenticated user ID. |
| VULN-14 | Security and deployment documentation updated to reflect the implementation and verification limits. |

## Local validation

- Backend: 199 tests passed on isolated SQLite using a fresh Python 3.12 environment and the locked dependencies.
- Print agent: 55 tests passed, including printer availability and subprocess behavior.
- Flutter: 128 tests passed; analysis clean; release web build passed for `/achuppori/` with local web renderer resources.
- Backend and agent pip-audit runs reported no known vulnerabilities in the resolved locks. Audit results are time-specific and are not a guarantee against undisclosed issues.
- Chromium: real admin sign-in and reload passed under enforced CSP on `/achuppori/`; local storage contained cookie references and `document.cookie` exposed no authentication cookie. No browser console errors observed in that flow.
- Packaging: `release-artifacts/achuppori-security-review-20261127.zip` built successfully. All 214 manifest entries and required deployment files verified; private runtime files excluded. Compose configuration and Bash syntax checks passed. Archive SHA-256: `cbe2a2ef6746d88a45c502deb09a394e9bfd6e520e3273e71e84090e9d7d2aab`. This is a source/web review bundle, without a Linux image or new signed APK.
- Regression tests include forged guest rejection, refresh reuse/logout, cookie Origin protection, durable counters/challenges, malicious PDF rejection and cleanup, unsafe printer targets, roster ZIP bombs, formula exports, streamed-body limits and migration preserving paid guest orders.

## Hosting and upgrade

The deployment retains Apache's existing virtual host, `/achuppori/`, the frontend release symlink, loopback API/health port 8010, host MySQL, UID/GID 10001 and persistent `/var/lib/achuppori/storage`. The API and worker use the same release image. The signed APK download directory is mounted read-only into the API; the upgrade script preserves the previous signed APK if no new APK is supplied.

Stop the old API/worker after draining physical jobs and take a verified backup before startup migration. Keep the existing JWT secret. The migration adds security tables and an index, backfills guest capabilities, encrypts printer-code JSON and records its version. A regression test runs it twice and verifies existing owner access and code values. Do not start an old binary against migrated code data or restore a stale database over new payments.

Existing browser account sessions require one sign-in after upgrade. Guest capabilities are exchanged for cookies after validation. Native clients must save every rotated refresh token; the current Flutter source does so. Newly uploaded PDFs containing active actions must be exported as flattened PDFs by the customer. Private LAN printer addresses and USB devices remain supported.

## Checks that require the deployment environment

- Docker Desktop's Linux engine was unavailable locally, so the Linux image was not built or run. Container and MySQL migration/concurrency checks remain staging gates.
- The existing Android release signing files are absent locally. No unsigned replacement APK was produced; preserve the existing signed APK until the signed update can be built.
- Test real Razorpay checkout methods/webhooks, SMTP delivery, camera scanning, physical CUPS printing and public/origin responses behind Apache/Cloudflare before production acceptance.
- HSTS affects the entire `nec.edu.in` host; review the existing college HTTPS policy before applying that header. Do not replace the college vhost. The CSP must pass the enabled Razorpay payment flows before cutover.
- Razorpay's mutable official checkout script remains a provider trust dependency. CSP limits its source; an arbitrary fixed integrity hash is not presented as a supported provider integration.
- Parser subprocesses have resource/deadline controls, but are not a separate network/filesystem security boundary. The shared API container needs database/network access. Strong OS sandbox isolation, host patching, encryption, backups and secret rotation remain deployment responsibilities.

## Advisory verification

- [pypdf upstream advisories](https://github.com/py-pdf/pypdf/security/advisories)
- [PyMuPDF package releases](https://pypi.org/project/pymupdf/)
- [PyMuPDF buffer-overflow advisory](https://osv.dev/vulnerability/CVE-2026-120752)

The external report's assertion that a clean audit proves complete security is not used as an acceptance criterion. Repository fixes and local checks are complete only within the tested scope above; production verification is separate.
