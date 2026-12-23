> Security candidate prerequisite: read [SECURITY_OPERATIONS.md](SECURITY_OPERATIONS.md) before following deployment commands. Independent private keys, encrypted backups and Linux parser isolation are required. The current candidate has no verified Docker image or new signed APK; historical release artifacts below do not certify it.

# Security architecture and deployment

## Trust boundaries

The browser supplies document bytes and requested print options, never the authoritative amount, paid state, station credential, or file location. Guest capabilities are random and their hashes and 30-day expiries are stored in the database. Signed-in customers use signed access tokens and rotating refresh tokens. Browsers receive scoped HttpOnly cookies; native clients use platform secure storage. Creating an order or starting a payment requires a signed-in account; a guest session can only upload and preview. Every customer read/write is scoped to the session. Guessing an order/document ID does not grant access. Tokens grant access to their session, so HTTPS, XSS prevention, and kiosk session clearing remain necessary.

The database stores server-priced orders, an immutable rendered PDF hash, provider identifiers and minimal proof metadata, encrypted OTPs with independent keyed digests, hashed agent/claim tokens, a webhook inbox, refund outbox, shared rate counters, and audit events. Card numbers, CVV, banking credentials, and raw provider payment/customer payloads are not stored. Decimal rupees are converted exactly to integer paise at the gateway boundary.

Callback verification checks HMAC using the **stored** Razorpay order ID, then fetches current payment/order records over authenticated HTTPS. Full captured amount/currency/order/receipt must match. Authorized, failed, mismatched, replayed-on-another-order, or refunded payments cannot authorize a new print. Duplicate capture cannot issue another OTP/job. Webhooks require raw-body HMAC in all environments, deduplicate event IDs and payload hashes, persist before acknowledging, and are retried by a separate worker. Out-of-order failure events never roll back a later successful capture.

A payment intent is committed before a provider order POST. An ambiguous result is recovered by its unique receipt instead of issuing another POST. Refund dispatch is committed before POST and never blindly resubmitted after an uncertain result. Provider-side confirmation is required for refund completion. Payment capture and refund state are reconciled continuously; settlements and bank credits are reconciled on the Reconciliation page ([PAYMENTS.md](PAYMENTS.md)). Disputes are handled in the Razorpay dashboard.

MySQL READ COMMITTED, explicit row locks, unique constraints, idempotency keys, and a singleton worker coordinate concurrent requests. No browser override can mark an order paid or completed. Agent compromise or administrator/database access is outside the browser trust boundary; protect those credentials and hosts accordingly.

## Document handling


Uploads are bounded by actual streamed bytes, per-session quotas, magic/type checks, maximum pages/pixels, and processing deadlines. Upload inspection and PDF previews run in disposable subprocesses with a 20-second timeout. Linux inspection additionally has 512 MB address-space and 15-second CPU limits. Uploads with JavaScript, automatic actions, embedded files, XFA or external actions are rejected; originals are not silently flattened. Paths must stay under the configured storage root. The backend and agent verify hashes; the agent rechecks its spool copy. No missing file is replaced with a fabricated document.

Document bytes are retained for at most 24 hours from upload. Customer requests cannot authorize free reprints of completed orders. Recovery requires a system-recorded incident and reconciliation of the original submission. Cleanup also expires files referenced by active orders; expired documents cannot receive a new release code, be claimed, or be downloaded by an agent. Payment and order records remain available for support and reconciliation. Missing-file restoration requires the same SHA-256, MIME type and page count and preserves the original retention deadline. Unresolved submitted jobs require journal/CUPS reconciliation and cannot be automatically reprinted. Cleanup runs in the reconciliation worker and retries failed deletion. Old files from prior demo versions outside the current storage lifecycle need an explicit retention review; they are not silently removed by migration. MySQL metadata/audit and backups require a separately defined retention policy.

A subprocess is not a full security sandbox. Deploy PDF/image processing under an isolated low-privilege account/container with no network, read-only code, memory/CPU/process/disk limits, and access only to its document workspace. Linux workers have memory/CPU limits; Windows testing does not provide a hard memory sandbox. Keep PyMuPDF, Pillow, CUPS, Python and dependencies patched. Use encrypted volumes/backups, restrictive OS permissions and a least-privilege MySQL account; encryption-at-rest is an infrastructure setting, not provided by the local launcher.

## Public deployment and live mode

1. Keep test mode until real end-to-end staging checks pass. Configure the real public HTTPS origin in backend `ALLOWED_ORIGINS` and hostname in `ALLOWED_HOSTS`. Set `ENVIRONMENT=production`, `ALLOW_MOCK_PRINTING=false`, agent `MOCK_CUPS=false`, independent strong secrets, and private shared storage. The local Windows launcher is not a production service supervisor.
2. Terminate TLS at a reverse proxy. Serve Flutter `build/web` and proxy `/api/` to loopback/private backend port 8000. Do not expose MySQL, storage directories, `.env`, the journal, agent port 5000, or local diagnostic files. Bound request sizes (51 MB upload maximum), connections, read timeouts and request rates at the proxy. Use HTTPS-only CSP and HSTS. Local security-header server in `scripts/serve_frontend.py` is a development reference, not a public host.
3. Supervise API, worker, and agent independently with restart-on-failure and protected environment files. Keep one reconciliation worker per database. Alert when `python -m app.ops` reports `workerHealthy=false`, pending webhook backlog, payment/refund review or stalled jobs. API health alone does not prove the worker or printer is healthy.
4. In the Razorpay dashboard configure **automatic capture**, register `https://YOUR_DOMAIN/api/payments/webhook`, and use a unique webhook secret matching `RAZORPAY_WEBHOOK_SECRET`. Subscribe to `payment.captured`, `payment.authorized`, `payment.failed`, `order.paid`, `payment.refunded`, `refund.created`, `refund.processed`, and `refund.failed` where available. Localhost cannot receive public delivery. Configure test and live separately and test real delivery/retries with the public HTTPS endpoint.
5. Complete the merchant dashboard/account/domain setup. Replace test credentials with live credentials only during a controlled cutover after outstanding test orders are reconciled. Payment records retain their gateway key ID; changing keys does not silently trust or process older-key payments. Use a separate staging database/storage for test mode. Key rotation with unsettled orders requires operator reconciliation using the appropriate old credentials.
6. Validate capture, cancellation, failed attempts, lost callbacks, webhook duplication/reordering, refund pending/processed/failure, worker/API restart, CUPS interruption and physical page output. Confirm the final price/tax/refund policy with the business. This implementation has no general accounting, tax invoice or dispute-management subsystem.

Authentication, guest issuance, upload count/bytes, public station enumeration, email challenges, and release attempts use database state shared across API processes. Limits use the resolved direct client address. The production Uvicorn command trusts forwarded headers only from 127.0.0.1, where Apache proxies requests. Keep port 8010 bound to loopback. Never add wildcard proxy trust. Other notification-specific cooldowns may remain process-local; they do not replace authentication limits.

## Recovery and operator review

Run `python -m app.ops` from `backend` for a credential-free report. Install the hashed backend lock with `pip install --require-hashes -r backend/requirements.txt`; the agent has its own hashed `print-agent/requirements.txt`. Regenerate from the corresponding `.in` file, audit, and retest before changing a lock. Review the reported order IDs against Razorpay and CUPS, preserving audit evidence.

- `ORDER_CREATION_REQUIRES_REVIEW`: a create response was lost and no unique receipt match was found. Keep the same order; do not create another charge to guess what happened.
- `SUBMISSION_UNKNOWN_OPERATOR_REVIEW`: refund may or may not have reached Razorpay. Check the payment's refund list and local refund receipt before any manual refund. Never reset its state to PENDING casually.
- Partial/external refund: fulfilment is blocked; review provider history and actual output before deciding next steps.
- Stalled PRINTING / PREPARED journal: check CUPS and physical output. A crash may occur after submission but before recording its ID. Do not clear the journal or requeue automatically. If uncertain, hold for a human decision.
- Late captured payment after expiry is queued for refund rather than issuing a fresh code. Provider outages leave uncertain operations pending.

Legacy demo records are preserved with no verified capture proof and cannot release a job. Existing default demo accounts were disabled in this installation. Remove historical credentials from published repositories and rotate any secret that was ever committed; editing the current file does not erase Git history. Keep environment, logs, backups and screenshots private.

## Scope of verification

Automated tests cover hostile settings/prices, session ownership, callback proof and provider mismatches, webhook verification/deduplication, release replay/station restrictions, file tampering/traversal, lost responses, refunds, and agent crash recovery. The current November 27 run used isolated SQLite. Concurrent MySQL transitions and the production migration still require staging verification. Browser and genuine Razorpay test-mode checks are separate from these fake-gateway unit tests. No test suite proves perfect security. External HTTPS webhook delivery, physical printer behavior, native mobile checkout, live charges, settlements and infrastructure isolation must be validated in their actual deployment environments.

## Provider references

- [Mandatory server-side signature verification](https://razorpay.com/docs/payments/payment-gateway/react-native-integration/standard/integration-steps-android/)
- [Webhook signature verification and event deduplication](https://razorpay.com/docs/webhooks/validate-test/)
- [Fetch payment details](https://razorpay.com/docs/api/payments/fetch-with-id/)
- [Refund creation](https://razorpay.com/docs/api/refunds/create-normal/)

## Local validation recorded 2026-09-30

- Backend suite: 54 passed; isolated MySQL concurrency suite: 4 passed; agent suite: 16 passed; Flutter widget test: passed.
- Genuine Razorpay test checkout: upload, server-priced INR 2 order, mock-bank success, provider capture verification, OTP, browser refresh recovery, one release/claim, and one simulated completion. No physical printing or live charge occurred.
- Flutter static analysis: no issues; release web build succeeded.
- Signed local webhook injection against the real MySQL-backed API: accepted and processed by the worker, duplicate acknowledged, forged signature rejected. This does not test external Razorpay delivery to public HTTPS.
- Python installed-dependency audit after replacing python-jose/ecdsa with PyJWT and upgrading pip: no known vulnerabilities reported. Audits are time-specific, not a security guarantee.

Web checkout is implemented; native mobile checkout remains outside this verified path. See the deployment steps above before using live credentials.

Release codes remain hidden in customer order lists, recovery responses and OTP responses until the customer confirms the printer. Confirmation rotates existing codes and queues the release-code email. Station release requires the persisted printer lock and matching queue. The notification worker discards obsolete or unlocked release-code notifications before SMTP delivery.


## November 27 security update

Browser authentication uses HttpOnly, SameSite=Strict cookies scoped to `/achuppori/`; production adds Secure. JavaScript retains timing metadata and cookie references only. Mutating cookie-authenticated requests must have an explicitly allowed Origin. Native bearer authentication remains supported. Existing browser account tokens are removed on initialization and require sign-in once; an existing guest capability is exchanged for a cookie after server validation, preserving paid-order ownership. Refresh tokens rotate once, reuse revokes the family, and logout revokes access tokens from that family. Existing native clients must retain the new refresh token from each refresh response.

Email challenges store keyed digests, purpose, expiry, attempt count and consumption state in SQL. Printer release codes store Fernet ciphertext and keyed HMAC lookup digests. The secondary-code table has an indexed unique digest; verification does not scan unrelated orders. The versioned startup migration preserves existing guest sessions and encrypts existing printer code JSON. Back up and stop the previous API and worker before starting the new version. Preserve the existing JWT secret, which also derives the encryption key. Do not run an older binary against migrated codes without a reviewed reverse migration.

Uploads have shared per-owner and per-IP count and byte limits, an ASGI body limit before multipart parsing, disk reserve checks, page/pixel bounds and rejected-file cleanup. XLSX imports are limited to 5 MB compressed, 25 MB total expansion, 10 MB per entry, 200 entries, 100:1 expansion, 5000 users and 30 columns. CSV exports strip disallowed control characters and neutralize formulas. Printer validation permits private LAN IPP/IPPS/socket/LPD targets and local USB/DNS-SD devices, rejects dangerous IP ranges and service ports, validates queue names, and checks resolved addresses before diagnostic connections.

Apache headers are scoped to Achuppori in the supplied include; API/local preview responses also carry CSP, framing, MIME, referrer and permissions controls. HSTS applies to the entire host even when emitted on a subpath: review the college HTTPS policy before enabling that header. Camera permission remains available for scanning. Razorpay's provider-managed checkout URL remains a third-party trust dependency, restricted by CSP; pinning an invented SRI digest would break payments when the provider updates its script. All enabled checkout methods still need a staging browser test under the enforced policy.

See [SECURITY_FIXES_2026-11-27.md](SECURITY_FIXES_2026-11-27.md) for tested scope and remaining deployment checks.



The Pi parser selects Landlock when the running kernel exposes its ABI. Kernels without Landlock use Bubblewrap's empty mount namespace with read-only Python/system libraries, a single writable temporary document workspace, private network/PID/user namespaces and dropped capabilities. The worker still applies seccomp and CPU/address-space/file-size limits. No unconfined fallback is allowed. New installations and the parser repair command run a synthetic PDF preparation self-test as ExecStartPre under the service's actual restrictions. This check prints no page and makes no backend/payment requests. Bubblewrap requires working unprivileged user namespaces; startup fails if neither isolation mechanism works.
