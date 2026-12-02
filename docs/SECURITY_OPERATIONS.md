# Security upgrade operations

For the existing NEC server, follow the release's manual deployment guide for the cutover sequence. Apache serves `/achuppori/` from `/var/www/html/nec.edu.in/achuppori/current`. The private environment and persistent storage are shared across releases.

## Keys before startup

The API and worker require `/etc/achuppori/keys/otp-keys.json`. Keep the existing JWT signing key during migration. For first-time key initialization on the existing NEC installation, run the following from the root of the staged release after installing its offline host tools. Recover previously used keys from the operator store if they are missing.

```bash
sudo ./ops-venv/bin/python scripts/initialize_security_keys.py \
  --directory /etc/achuppori/keys --legacy-env /etc/achuppori/backend.env
sudo chown 10001:10001 /etc/achuppori/keys/otp-keys.json
sudo chmod 600 /etc/achuppori/keys/otp-keys.json
sudo chown root:root /etc/achuppori/keys/backup.key
sudo chmod 600 /etc/achuppori/keys/backup.key
```

For first-time installations omit `--legacy-env`; run key initialization after environment preparation and before Compose startup. Do not rerun `prepare-server.sh` on an existing installation. The initializer refuses to overwrite any existing key. Copy the key directory to a separate encrypted operator recovery store before migrating. Never put it in Git, a database, image, release ZIP or diagnostic export. Docker bind-mounts only the OTP key file read-only. The backup key remains available only to the host backup process.

The JSON keyring has an `active` identifier and a `keys` dictionary with independently generated Fernet-format `encryption` and `hmac` values. `legacy_encryption` is a temporary decryption-only key derived from the old signing secret to preserve existing paid codes. New encryption and lookup never derive keys from JWT signing. Do not remove the legacy entry until every database copy that must be recovered has been migrated or expired.

For rotation, pause order/code mutations and stop API/worker; take and verify an encrypted backup. Add a fresh pair under a new identifier, retain every historical entry, switch `active`, then restart and test old paid-code display/release and new issuance. Values are generated using `Fernet.generate_key()`, never human-selected strings. Historical HMAC keys remain searchable and ciphertext carries its encryption key ID. Replace files atomically and retain mode/ownership. Remove a historical entry only after no recoverable order or retained backup depends on it; verify this against an isolated restored database. Missing keys require recovery from the operator store, never regeneration of paid codes. Rotate JWT separately after planning account reauthentication; it does not change new OTP encryption.

## Backup, retention and restore

Full backups publish `backup.aes` plus a non-sensitive envelope manifest. AES-256-GCM authenticates the complete database/storage archive. Monthly database snapshots also use authenticated encryption. Set `ACHUPPORI_BACKUP_KEY_FILE` when using a non-default location; the default is `/etc/achuppori/keys/backup.key`. Install `backup_crypto.py` alongside all copied backup tools; older standalone backup tool copies must be updated together. The tools environment needs `cryptography` from the backend lock.

The optional monthly systemd service uses its own installation at `/opt/achuppori/tools-venv/bin/python` and `/opt/achuppori/backup-tools/monthly_backup.py`. If that timer is enabled, inspect `systemctl cat achuppori-monthly-backup.service` and update the scripts and locked dependencies at its configured paths. The release-local `ops-venv` is used by the manual cutover.

Run backup and `restore_production.py --dry-run` before migration; rehearse an actual restore only into an isolated database and storage directory. Decryption/authentication finishes before the restore utility changes the target database. A reviewed legacy backup requires explicit `--allow-legacy`; no historical backup is deleted by this code update. Full backups default to seven days of retention; retain monthly snapshots for twelve months unless the institution explicitly requires a different period. Review and expire older monthly snapshots before enabling its timer; the monthly script does not automatically delete historical archives.

Inventory old plaintext database dumps, archives, off-host copies and snapshots. Restrict their directories to root mode 0700 and files to 0600 immediately. Encrypt retained copies using the new backup utility and verify isolated restoration before expiring old copies. Retain only the institution's approved recovery period. Delete expired copies from each storage/snapshot destination and record completion without document names or OTP values. File overwriting does not guarantee erasure on SSDs, snapshots or copy-on-write filesystems; use encrypted volumes and provider-supported cryptographic expiration where available. Keep retired backup keys only for the lifetime of backups they decrypt.

Backup creation temporarily stages plaintext inside private mode-0700 directories, removed on normal completion and handled exceptions. Use an encrypted backup volume; for stronger protection use a suitably sized private tmpfs staging volume. After a crash, an operator must inspect abandoned `.private-backup-*`, `.private-restore-*` and `.snapshot-*` directories under the approved backup roots, confirm no backup process owns them, and remove them. Do not run wildcard cleanup against live backups. Existing 24-hour document deletion policy is unchanged.

## Parser requirements

Linux must provide Landlock and `libseccomp2`, run the worker non-root, and support x86_64 or aarch64. Unsupported kernels fail closed. The backend Dockerfile and Pi installer include the seccomp library. Validate the actual Pi kernel before upgrade; do not bypass isolation to recover printing. The worker denies network/process creation, restricts filesystem access to a private job workspace and interpreter/runtime files, and limits CPU, memory, descriptors, wall time and output. Input staging is capped at 100 MB per operation; output is capped at 100 MB. Two operations per process are admitted. Docker additionally bounds tmpfs, memory, CPU, PIDs and log size.

Run `python scripts/verify_parser_sandbox.py` as the non-root runtime identity on staging. It uses synthetic documents and verifies network/filesystem denial, resource limits, preview, merging and selected-page preparation. Windows development execution does not provide these Linux protections. Spreadsheet imports have separate ZIP, expanded-byte, row and column bounds.

## Local monitoring

`achuppori.security` emits allowlisted JSON events containing only event type and bounded numeric measurements. `scripts/security_monitor.py` consumes log lines on stdin and emits redacted JSON threshold alerts to stdout. It does not send messages or require another service. For a supervised local console, pipe the deployment's API logs into the monitor using the tools Python. Configure local journald/log retention according to college policy; Docker logs are capped at three 10 MB files per container.

Five-minute thresholds: 20 authentication failures or invalid OTPs, 10 request-limit events, five quota/parser failures, three DB contention events, or one refresh reuse, storage-pressure or rejected-printer-target event. Alerts are coalesced per event/window. Monitor restarts reset aggregation; enforcement counters remain in MySQL. An operator must connect the emitted alerts to the institution's existing monitoring process and verify response ownership. No notification destination is configured automatically.

## Cutover and rollback

Drain physical jobs, pause new orders, plan payment webhook retries, back up and stop old workers before migration. Rehearse additive columns/tables/indexes and code/quota backfills on an isolated MySQL copy. The release refuses ambiguous legacy station-code collisions; reconcile affected paid orders before retrying, without losing payment history. Check row counts and code recovery before reopening orders.

Existing browser account sessions require sign-in after migration from stored JWTs. Existing guest capabilities are accepted only if present in migrated ownership records, then used through scoped cookies; arbitrary supplied capabilities cannot enroll or transfer ownership. Browser refresh calls use Web Locks to serialize tabs; native calls coalesce in-process. A lost refresh response can require sign-in because consumed refresh tokens are never replayed. Account password, role and activation changes invalidate issued account sessions. Existing signed Android clients must support saving rotated refresh tokens; verify the distributed APK before enforcing the cutover. The release guide lists the signed APKs for this cutover.

Rollback cannot blindly start the old binary against migrated encrypted OTP JSON or restore a stale database over new payments. Preserve additive schema, keys and new session records. Prefer a compatible forward fix or maintenance mode; restore only with payment reconciliation and explicit operator approval. Keep the prior signed APK and frontend release available. Never run old and new schedulers concurrently against production.

## Staff sign-in and worker readiness

Before switching releases, configure a dedicated Cloudflare Access application for the staff sign-in endpoint at `/achuppori/api/auth/admin/login`. Give each staff member an individual college identity and an individual Achuppori administrator account with the same email. Require phishing-resistant MFA at the identity provider (WebAuthn passkey or hardware security key with user verification). Restrict the Access policy to the staff group; exclude bypass rules, email-code-only access and service tokens. The origin verifies the signed Access application assertion. The college owns the MFA policy and enrollment.

Set `STAFF_ACCESS_TEAM` to the team subdomain label and `STAFF_ACCESS_AUDIENCE` to the staff application's audience tag in the private backend environment. Have staff open `https://nec.edu.in/achuppori/api/auth/admin/login` in their browser. Access authenticates the user, then the origin redirects to the admin form. Test the browser redirect and the college edge rules in staging, including any native staff client. Missing configuration disables production staff sign-in. Existing staff sessions must sign in again. General password login requires the same signed staff identity for privileged accounts. Student accounts use the existing flow. Remove the bootstrap password after first provisioning. Use an audited recovery procedure at the college identity provider. Rotate any previously disclosed active credentials, coordinating shared Razorpay keys with the fee portal owner.

Monitor public `/achuppori/health` for HTTP 503 when a worker pass fails or its heartbeat becomes stale. From the active backend release directory, use `sudo bash deploy/docker/achuppori exec -T worker python -m app.services.worker_health` or the authenticated public path `/achuppori/api/admin/worker-status` for unresolved payment and refund ages. Investigate failed or uncertain refunds in Razorpay against the stored payment and refund records before any manual retry.
