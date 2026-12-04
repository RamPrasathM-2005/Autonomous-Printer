# Achuppori security audit, 2026-12-04

Scope: commit `d034afc20635906a40e5a84f3a1d920f731a260a` on `main`, clean working tree at start. All checks are local, with synthetic data, in-memory SQLite, and the Razorpay test-mode fake in `backend/tests/conftest.py`. No external services were contacted.

Earlier reports in `docs/` and the Graphify graph (`graphify-out/`, built 2026-12-01) were used only as leads. Every result below comes from reading the current source or from a test run.

Standards: OWASP ASVS 5.0 (V1 encoding, V2 validation, V3 web frontend, V4 API, V5 files, V6 authentication, V7 sessions, V8 authorization, V11 cryptography, V13 configuration, V14 data protection, V16 logging) and OWASP MASVS 2 (STORAGE, NETWORK, PLATFORM, CODE, RESILIENCE).

## Findings, ordered by impact

### F1. High. A guest session on a shared browser reaches a signed-in student's orders after sign-out

- Actor and asset: anyone using the same browser after a student signs out. The student's paid order, release code, document preview, cancellation, and refund.
- Preconditions: student signs in on a browser that already holds a guest session (the normal web flow), creates an order, signs out. The next person uses that browser as a guest.
- Cause: every customer request sends both the account token and the browser's guest session (`frontend/lib/services/api_service.dart:117`). Orders and documents store that guest session even when an account owns them (`backend/app/services/order_service.py:174`, `backend/app/api/routes/documents.py:44`). Sign-out clears only the account cookies (`backend/app/api/routes/auth.py:141`). `check_owner` then accepted the guest session for an account-owned record whenever no account token was present (`backend/app/api/customer_access.py:67` before the fix).
- Impact: the next person can read the release code (`GET /api/orders/{id}/otp`), collect the student's printout at the station, preview the document, or cancel the order and trigger a refund to the student's card. The order ID is still in the browser's recovery slot, so no guessing is needed.
- Fix: `check_owner` now accepts a guest session only for records no account owns (`backend/app/api/customer_access.py:62`). Account-owned records always need that account's token or an administrator. The sign-out button also clears the order recovery slot (`frontend/lib/widgets/user_action.dart`). Sibling paths checked: list (`GET /api/orders`) already filtered on `user_id IS NULL`; `/active` session lookup already did the same; every other order, document, payment, and restore path goes through `customer_access`, which uses the fixed `check_owner`.
- Kept working: guest printing on its own session, and a guest upload ordered after signing in on the same browser.
- Tests: `test_guest_session_cannot_reach_student_order_after_logout`, `test_second_student_on_shared_browser_cannot_reach_first_students_order`, `test_guest_printing_and_guest_to_student_upload_still_work`.

### F2. High. Any administrator can take over, demote, or delete a super administrator

- Actor and asset: any `ADMIN` account. `SUPER_ADMIN` accounts and the role itself.
- Cause: user create, update, delete, and roster import checked only "is an administrator" (`backend/app/api/routes/admin.py:253-288`, `backend/app/services/admin_service.py:926`, `:1014`, `:1091`). The schemas accept `SUPER_ADMIN` as a role value.
- Impact: an `ADMIN` could set a super administrator's password and email (account takeover, subject to the Cloudflare Access email check in production), demote or deactivate them, delete them, or grant `SUPER_ADMIN` to any account.
- Fix: `AdminService.require_role_authority` refuses with 403 `SUPER_ADMIN_REQUIRED` unless the actor is a super administrator whenever the target's current or requested role is `SUPER_ADMIN`. The check runs before any field changes, so a refused request modifies nothing.
- Super administrators promote or demote any administrator or super administrator. `require_super_admin_remains` refuses with 409 `LAST_SUPER_ADMIN` any change that would leave no active super administrator.
- Super administrator accounts are hidden from regular administrators: the user list leaves them out, direct reads and changes return 404, and audit entries by or about them are filtered out. No super administrator email appears in code or configuration; `scripts/provision_super_admin.py` creates one from an environment variable or prompt.
- Kept working: administrators manage students and other administrators; super administrators manage everyone.
- Tests: `test_admin_cannot_manage_super_admin_accounts`, `test_super_admin_promotes_and_demotes_admins_and_super_admins`, `test_last_active_super_admin_cannot_be_removed`, `test_super_admin_accounts_are_hidden_from_regular_admins`.

### F3. Medium. Roster import silently demotes existing staff

- Cause: a blank or missing `role` column defaulted to `USER` and was applied to existing accounts (`backend/app/services/admin_service.py:1290` and `:1332` before the fix).
- Impact: importing a student roster that contains a staff email removed that person's administrator access, including a super administrator's.
- Fix: a blank role keeps the existing role. An import never changes a super administrator's role, and a non-super administrator's row for a super administrator account is rejected with a row error. New accounts still default to `USER`.
- Test: `test_roster_import_does_not_change_existing_staff_roles`.

### F4. Medium. Printing or cancelling one order deletes a file another paid order still needs

- Actor and asset: a customer who creates two orders from one upload (allowed by `create_order`). The second paid order's document.
- Cause: completion (`release_after_print`) and cancellation (`_flag_documents_cleanup`) dropped the document's retention hold without checking other orders. Cleanup deletes any expired document even with an active order (`backend/app/services/cleanup_service.py:47`).
- Impact: after the post-print window, the second order hits `DOCUMENT_MISSING` and the customer must upload again or take a refund.
- Fix: `document_retention.release_hold` keeps the hold when another order in a held state (paid, queued, waiting, released, printing) uses the document. Completion and cancellation both use it. Cancelling an unpaid order also leaves the file alone while another unpaid order still references it.
- Tests: `test_shared_document_keeps_hold_for_remaining_paid_order[print|cancel]`, `test_printed_single_use_document_is_still_released`, `test_unpaid_cancel_keeps_document_for_other_unpaid_order`.

### F5. Medium. User changes had no acting administrator in the audit log

- Cause: `USER_CREATED` and `USER_UPDATED` entries were written without `user_id` (`backend/app/services/admin_service.py:980`, `:1047` before the fix).
- Fix: both entries now record the acting administrator. `USER_DELETED` already did.
- Test: `test_user_changes_record_the_acting_administrator`.

### F6. Low. Two email resend limits were per process

- Cause: `order-email` and `report-email` throttles used the in-memory limiter (`backend/app/api/routes/orders.py:561`, `backend/app/api/routes/reports.py:348`), so each API process had its own budget.
- Fix: both use the shared database counter like every other boundary limit. The current deployment runs one API process, so the practical effect is small.
- Tests: `test_order_email_resend_limit_holds_across_processes`, `test_report_email_trigger_limit_holds_across_processes`. Both fail when the limiter is switched back to per-process memory.

### F7. Medium. Staff with a non-institutional email could not sign in

- Cause: `LoginRequest` applied the student domain rule (`ALLOWED_STUDENT_EMAIL_DOMAINS`) to the staff password login (`backend/app/schemas/auth.py`).
- Impact: an administrator account on any other domain was locked out; a recovery or provisioned account could never be used.
- Fix: the password login validates email format only. Student OTP, signup, and registration keep the institutional rule. Staff login still requires the Cloudflare Access assertion where configured.
- Test: `test_staff_password_login_accepts_non_institutional_email`.

### F8. Low. Guest session outlived sign-out on a shared browser

- Cause: signing out ended the account session but kept the browser's guest session.
- Fix: sign-out clears the recovery slot and ends the guest session unless it still owns an order in progress (paid, queued, waiting, released, printing), so paid-order recovery keeps working (`frontend/lib/services/api_service.dart` `endGuestSessionIfIdle`). F1 already blocks the session from account-owned records.
- Tests: `frontend/test/guest_session_signout_test.dart` (idle session ended; kept for each in-progress status; kept when orders cannot be checked; no requests without a session).

### Withdrawn during verification

Credential and role changes ending other sessions: already enforced. `User` bumps `auth_version` on password, role, or active-status changes (`backend/app/db/models/user.py:30`), and every token check compares it. `test_credential_and_role_changes_end_existing_sessions` now guards it.

## Coverage

Status key: **V** verified, **F** fixed and verified, **O** open, **S** requires staging or hardware, **N/A** not applicable.

| Component | Entry point | Permitted actor | Sensitive data or action | Enforcing control | Result |
|---|---|---|---|---|---|
| Guest session | `POST /api/sessions`, `DELETE /api/sessions/current` | Anyone | Bearer for guest records | Hashed `GuestSession`, 30-day expiry, revocation list, HttpOnly SameSite=Strict cookie, origin check | V |
| Email OTP | `/api/auth/send-otp`, `/verify-otp`, `/student/signup`, `/student/login`, `/register` | Anyone with the mailbox | Account creation and sign-in | HMAC-hashed challenge, 5-minute expiry, 3 attempts, single use, per-email and per-IP DB throttles | V |
| Staff login | `POST /api/auth/login`, `/api/auth/admin/login` | Staff | Admin session | Argon2, Cloudflare Access JWT (issuer, audience, RS256, email match) when required, 4-hour absolute deadline | F (F7); S (MFA) |
| Token refresh and logout | `/api/auth/refresh`, `/api/auth/logout` | Session holder | Session continuation | Rotation with reuse detection that revokes the family, `sid` revocation, `auth_version` check | V |
| Role change and deactivation | `PATCH /api/admin/users/{id}` | Admin; super admin for super admin accounts | Privilege | `require_role_authority`, last-super-admin guard, `auth_version` bump, refresh revocation | F (F2) |
| Super admin visibility | `GET /api/admin/users`, `/audit-logs`, user by id | Super admin | Super admin identities | Filtered for regular admins, 404 on direct access | F (F2) |
| Super admin provisioning | `scripts/provision_super_admin.py` | Operator on the server | Highest privilege | Credentials from environment or prompt only, audit entry `SUPER_ADMIN_PROVISIONED` | F |
| Object ownership | All `/api/orders/*`, `/api/documents/*`, `/api/payments/create`, `/verify`, `/reconcile`, restore | Owner or admin | Orders, release codes, files | `customer_access` checks every path, query, body, and nested `items[].documentId` | F (F1) |
| Shared-browser sequence | Guest upload, student A in and out, student B in | Each owner only | Release codes, refunds | F1 fix plus recovery slot cleared on sign-out | F |
| Upload and scan | `POST /api/documents/upload`, web camera scan | Session holder | Untrusted files | Size limits (middleware, Apache, per-owner and per-IP byte budgets), magic and active-content checks, sandboxed parser, storage reservations | V |
| Preview | `GET /api/documents/{id}/preview` | Owner | Document content | Ownership, retention check, sandboxed render, DPI clamp | V |
| Merge | `POST /api/orders` with `items` | Owner of every item | Combined PDF | Per-item ownership, sandboxed merge, reserved output budget, 1000-page cap | V |
| Retention and cleanup | Worker cleanup, cancel, completion | System | Paid files | Paid hold, shared-document hold, post-print window | F (F4) |
| Quote and checkout | `POST /api/orders`, `/api/payments/create` | Owner | Price | Server-side rates, integer paise, same gateway order on retry, receipt bound to order | V |
| Capture | `/api/payments/verify`, `/webhook`, `/reconcile`, worker | Gateway, owner | Money state | HMAC signature checks, gateway fetch, order, amount, currency, and ID checks, reuse check, row locks, late-capture refund | V |
| Refund | Cancel, failure, auto-refund, worker | Owner, system | Money | Intent committed before I/O, idempotency header, uncertain outcome stays FAILED+UNCERTAIN for review, gateway match on recovery | V |
| Station pairing and rotation | `/api/admin/print-agents*` | Admin | Device token | SHA-256 token hash, rotation, disablement checked per request, `X-Station-ID` match | V |
| Heartbeat | `POST /api/agent/heartbeat` | Station | Printer inventory | Station-scoped updates only | V |
| Release code | Pi `/local/release` to `POST /api/agent/release` | Station on loopback | Physical print | HMAC per station, row lock, conditional consume, DB throttle per station and IP | V |
| Job claim and file | `/api/agent/jobs`, `/claim`, `/file/{key}` | Own station | Document bytes | Server and status scoped, conditional RELEASED to PRINTING, path confinement | V |
| Power loss after CUPS accepts | Agent restart | Station | Second print | Claim is one-way; backend never re-offers a PRINTING job; agent journal resumes monitoring; no journal means no retry | V (code); S (hardware) |
| Agent local controls | `/local/*` on the Pi | Kiosk browser on loopback | Release, test print | Loopback, Host, Origin, Sec-Fetch-Site, JSON-only, internal token for print and test | V |
| CUPS arguments | `cups_service` | Agent | Command execution | Printer name and URI validation, argument lists without a shell | V |
| Browser cookies and CSRF | All browser calls | Browser | Sessions | HttpOnly SameSite=Strict scoped cookies, origin check on writes, JS sees only timing markers | V |
| Headers and caching | FastAPI middleware, Apache `/achuppori/` | All | Cached secrets | CSP, frame-ancestors none, `no-store` on `/api/` and the app shell | V |
| Android | `MainActivity`, app links, manifest | Device owner | Tokens, scans | Backups off, cleartext off, verified app links only, release signing required | V (config); S (signed APK) |
| Errors and input | Global handlers, Pydantic schemas | All | Internals | Generic 500, strict schemas, ORM queries | V |
| Reports and exports | `/api/reports/*` CSV, XLSX, PDF | Admin | Personal and payment data | Admin check, allow-listed print settings, formula escaping, HTML escaping in PDF | V |
| Audit log | `/api/admin/audit-logs` | Admin | Actions | Actor recorded on user changes | F (F5) |
| Email | Notification outbox, resend | System, owner | Codes by email | Outbox claim, DB throttles | F (F6) |
| Health | `/health`, `/health/live` | Public | Operational state | No customer or gateway data | V |
| Worker | `python -m app.worker` | System | Reconciliation | Stage isolation, heartbeat, readiness | V |
| APK download | `/api/downloads/apk` | Public | Binary | Read-only mount | V |
| Retired routes | `/kiosk`, `/local/*` on API, `POST /api/orders/{id}/release` | None | Release bypass | Return 410 or 403 | V |
| Docker and systemd | `deploy/docker/compose.yaml`, unit files | Operator | Host | Non-root, read-only rootfs, caps dropped, no-new-privileges, loopback bind | V |
| CI | `.github/workflows/build.yml` | Repository | Supply chain | `contents: read`, lockfile enforced, every action pinned by commit SHA | F |
| Backup and restore | `scripts/backup_production.py`, `restore_production.py`, timer | Operator | Database, documents, keys | Encrypted archive with manifest; keyring and secrets kept in the operator store | V (local tests); S (full restore) |
| MySQL locking and migration | `scripts/verify_mysql_upgrade.py` | Operator | Schema, duplicate claims | Row locks, conditional updates | S (Docker daemon not running) |
| iOS, desktop targets | `frontend/ios` etc. | None | None | Not shipped | N/A |

## Changes

- `backend/app/api/customer_access.py`: guest session proves ownership only of guest records (F1).
- `frontend/lib/widgets/user_action.dart`, `frontend/lib/services/api_service.dart`: sign-out clears the order recovery slot and ends an idle guest session (F1, F8).
- `backend/app/schemas/auth.py`: staff password login accepts any valid email domain (F7).
- `scripts/provision_super_admin.py`: creates or promotes a super administrator from an environment variable or prompt; prints only the outcome and user id.
- `backend/app/services/admin_service.py`, `backend/app/api/routes/admin.py`: super administrator authority, actor in audit, safe roster import (F2, F3, F5).
- `backend/app/services/document_retention.py`, `job_service.py`, `order_service.py`: shared-document holds (F4).
- `backend/app/api/routes/orders.py`, `reports.py`: database-backed email throttles (F6).
- `.github/workflows/build.yml`: `checkout`, `setup-python`, `flutter-action`, and `upload-artifact` pinned to the commit their current tag names, with the version in a comment.
- `backend/tests/test_audit_2026_12_04.py`: 17 regression tests. `frontend/test/guest_session_signout_test.dart`: 8 tests.
- `frontend/lib/services/api_error.dart`: client messages for `SUPER_ADMIN_REQUIRED` and `LAST_SUPER_ADMIN`.
- `backend/tests/conftest.py` `checkout_payload` now takes the account's headers. Two existing tests created payment for a student-owned order with only the guest session, which is the path F1 closes. The frontend sends the account token on every payment call (`api_service.dart` `_post`).

## Verification

Local verification (Windows 11, Python 3.13.2, Flutter 3.47.5):

| Command | Result |
|---|---|
| `cd backend; python -m pytest tests -q` | 317 passed (baseline before changes: 300 passed) |
| `cd print-agent; python -m pytest tests -q` | 58 passed, 1 skipped (Linux namespace sandbox test, needs Linux) |
| `python -m pytest scripts/tests -q` | 36 passed |
| `cd frontend; flutter analyze --no-pub` | No issues |
| `cd frontend; flutter test --no-pub` | 160 passed |
| `cd backend; python ../scripts/provision_super_admin.py` (credentials from environment) | Local MySQL: super administrator created as user 5; role, active state, and password verified; existing administrator unchanged |
| `python scripts/verify_mysql_upgrade.py` | Not run: Docker daemon not running. No change here alters the schema or lock order. |
| `python run-server.py build --build` | Not run locally; CI runs it on every push. |

College acceptance items stay open until the named person records the result:

| Check | Who | Result that closes it |
|---|---|---|
| Staff MFA and recovery through Cloudflare Access | College IT (Access owner) and one administrator | Admin login fails without a valid Access assertion; succeeds with it; a lost-factor recovery is performed and logged |
| Razorpay test capture and refund | Project owner with the test-mode dashboard | One test payment captured, the release code shown, a cancel creates one refund that reaches `processed`, and the dashboard shows exactly one refund |
| Encrypted restore with documents and keys | Server operator | Restore into a clean host from the encrypted archive plus the operator-store keyring and secrets; an existing paid order shows its release code and its document previews |
| Physical SmartiPi print | Station attendant | One release prints once; pulling power right after CUPS accepts a job leaves the order in PRINTING with no second copy after restart |
| Disposable MySQL check | Developer with Docker running | `python scripts/verify_mysql_upgrade.py` passes |
| Signed release APK | Release owner | `apksigner verify` succeeds and `assetlinks.json` matches the signing certificate |
