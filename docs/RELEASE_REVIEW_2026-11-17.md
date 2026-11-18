# Achuppori release-20261117-r1

Target: https://nec.edu.in/achuppori/

## Changes

- Android 1.0.3, version code 5004, with current student features and no admin routes. Universal APK supports ARM32, ARM64, and x86_64. Version code exceeds previous split builds (1003, 2003, 4003).
- Existing Android signing identity and application ID retained. Release builds fail without signing configuration; cleartext traffic and Android backup are disabled.
- Admin sessions have a four-hour absolute deadline and 15-minute access tokens. Refresh never extends the deadline. Existing admin access and refresh tokens require fresh sign-in after deployment. Student lifetimes are unchanged.
- Admin pages return to sign-in at the session deadline; rejected refresh credentials are cleared.
- Signed APK is published with the compiled website at /achuppori/downloads/achuppori.apk.
- Docker Compose fixes the production session limits even when older environment files contain longer values.

## Validation

- Backend and deployment tests: 160 passed.
- Printer-agent tests: 53 passed.
- Flutter widget tests: 103 passed; native routing checks reject admin navigation.
- Flutter analysis: no issues.
- Linux/amd64 Docker smoke: production startup, non-root/read-only operation, protected admin endpoints, login/refresh deadline, worker execution, and rejection of incomplete production preflight settings passed using isolated SQLite.

See RELEASE-VERIFICATION.txt in the transfer bundle for final build/signature/checksum details.

## Deployment limits

The running college server was not accessed or changed. MySQL connectivity, Apache routing, email, Razorpay, physical Android installation, and physical printing must be verified during the deployment procedure. The Docker smoke test uses isolated SQLite and no real providers. SHA-256 sidecars are integrity checks, not digital signatures. The Android APK has its own release signature.

Keep existing production secrets, database, storage, station credentials, and prior releases. Do not rerun first-install SQL or rotate JWT_SECRET_KEY. Use UPGRADE.md in the package for backup, cutover, verification, and rollback.
