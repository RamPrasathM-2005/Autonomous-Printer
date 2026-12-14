# Android release 1.0.10

Both downloads use package `com.autonomous.printer.frontend`, version code 15011 and the 1.0.5 signing certificate. The website's `downloads/achuppori.apk` serves 32-bit and 64-bit ARM phones. Intel Android devices use `downloads/achuppori-x86_64.apk`. The student app reads both per-page rates and the base fee from the server and asks for confirmation when a checkout total changes.

Phones running 1.0.5 through 1.0.8 can update in place. Version 1.0.4 used the previous key and requires a one-time uninstall. The deployment guide covers the college's Android App Links association. [Server-room deployment](MANUAL_PRODUCTION_DEPLOYMENT.md)

For subsequent APK releases, point `ACHUPPORI_ANDROID_SIGNING_PROPERTIES` at this release's private properties file, or use the project's private `frontend/android/key.properties` on the signing workstation. Back up the properties and encrypted keystore together in the operator's restricted recovery store. Check the APK with `apksigner verify --verbose --print-certs` and compare its signing fingerprint with the public association. [Public certificate fingerprint](../deploy/android/assetlinks.json)

Build from `frontend` in PowerShell. Save the ARM APK before the second build writes the same output path. Keep the Dart symbols with the release on the build workstation.

```powershell
$artifacts = (New-Item -ItemType Directory -Force -Path ..\release-artifacts\2026-12-14 -ErrorAction Stop).FullName
$symbols = Join-Path $artifacts 'android-symbols-1.0.10+15011'
flutter build apk --release --target-platform=android-arm,android-arm64 --split-debug-info="$symbols" --dart-define=BACKEND_URL=https://nec.edu.in/achuppori --dart-define=APP_RELEASE=release-20261214-r1
if ($LASTEXITCODE -ne 0) { throw 'ARM build failed' }
Copy-Item build\app\outputs\flutter-apk\app-release.apk (Join-Path $artifacts 'achuppori-1.0.10+15011.apk')
flutter build apk --release --target-platform=android-x64 --split-debug-info="$symbols" --dart-define=BACKEND_URL=https://nec.edu.in/achuppori --dart-define=APP_RELEASE=release-20261214-r1
if ($LASTEXITCODE -ne 0) { throw 'Intel build failed' }
Copy-Item build\app\outputs\flutter-apk\app-release.apk (Join-Path $artifacts 'achuppori-1.0.10+15011-x86_64.apk')
```

From the repository root, package both APKs with the existing-server options in the [workstation handoff instructions](MANUAL_PRODUCTION_DEPLOYMENT.md). The packager enforces a 25,000,000-byte limit per download. Android verifies the signer and the integrity of each APK. Website installations can still show browser warnings, an install-source permission and a Play Protect scan. Google Play distribution gives students the store installation flow with Play Protect enabled. For in-place updates across distribution channels, enroll the existing release key as the Play app signing key. [Android signing](https://developer.android.com/studio/publish/app-signing) · [Play Protect](https://support.google.com/googleplay/answer/2812853)

The Android upload button opens the same source chooser as the mobile website. Scan & print opens the Google Play services document scanner. Upload & print opens the device file picker. The first use can require an internet connection to obtain the scanner module. The resulting PDF and page count enter the standard upload flow.

## Previous Android release 1.0.4

Native student access/refresh tokens and customer-session capabilities use flutter_secure_storage 11.2.0. Existing plaintext credentials are migrated by encrypted write/read verification before removing their old copy. Native admin credentials are removed. Ordinary preferences and pending orders remain. Browser storage is unchanged.

Migration/storage failures stop startup with Retry; they do not fall back to plaintext or delete the only recoverable legacy copy. New credential-write failures clear the in-memory session. Logout queues deletion after in-flight persistence. The Android backup/device-transfer rules exclude shared preferences. A compromised rooted device can still intercept runtime credentials.

## App links: college IT deployment

Merge deploy/android/assetlinks.json into any existing JSON array at the HTTPS virtual host document root: .well-known/assetlinks.json. Do not replace other applications' associations. This is at https://nec.edu.in/.well-known/assetlinks.json, NOT under /achuppori/. Serve JSON publicly with HTTP 200, application/json, valid HTTPS and no redirect or authentication. Keep existing Apache routing and TLS configuration.

After publishing, verify:

```sh
curl --fail --max-redirs 0 -i https://nec.edu.in/.well-known/assetlinks.json
adb shell pm verify-app-links --re-verify com.autonomous.printer.frontend
adb shell pm get-app-links com.autonomous.printer.frontend
adb shell am start -a android.intent.action.VIEW -d 'https://nec.edu.in/achuppori/'
```

Confirm nec.edu.in is verified. Also test /achuppori?station=... and /achuppori/...; unrelated /achuppori-other must not match. MainActivity remains exported for verified app links. Razorpay SDK return activities are retained for payment completion; never treat a deep-link callback alone as proof of payment.

## TLS

Release API configuration requires HTTPS. No certificate bypass was found in application Dart code. Android native-stack trust is explicitly system-only with cleartext disabled. Android network-security XML does not establish proof of Dart transport behavior: physical-device interception checks remain required. Pinning is deferred until college IT provides current and backup public keys plus a rotation procedure. Browser and Razorpay networking retain their existing certificate validation.

## Acceptance checks

Automated verification on 2026-11-19: Flutter analysis passed; all 115 Flutter tests passed, including credential migration, storage failure, login/refresh-after-logout and payment-screen recovery. Backend/script suite: 172 passed (11 warnings). Production web build passed. All 15 archived APK checksums match their archive manifest. Physical-device and live-server checks below are not covered by these results.

Install over the preceding signed APK. Verify sign-in migration, restart, logout, OTP, upload, payment, recovery after process death and simulated print completion. Inspect app storage using an authorized test device: no plaintext token/customer-session values should remain after successful migration. Test untrusted CA, wrong hostname, user-installed interception CA, and normal HTTPS against the release app. No physical device was connected during preparation, so these checks and server publication are outstanding.

## Artifacts

Previous APKs are in apk-archive/2026-11-19 with a hash/path manifest. This directory is explicitly gitignored. Historical deployment ZIPs remain unchanged and are superseded for Android; they contain older APKs. New small APKs are in release-artifacts/android-1.0.4. downloads/achuppori.apk is the ARM64 alias; downloads/achuppori-arm32.apk supports ARM32. Use matching architecture. Existing signing identity and application ID are retained; version codes exceed preceding split releases.

Verified signed release artifacts:

| APK | Version code | Bytes | Size |
| --- | --- | --- | --- |
| ARM64 | 12005 | 25,085,213 | 23.92 MiB |
| ARM32 | 11005 | 22,919,913 | 21.86 MiB |
| x86_64 | 14005 | 26,634,521 | 25.40 MiB |

All three APKs passed apksigner verification with the certificate in assetlinks.json. Package ID remains com.autonomous.printer.frontend, version 1.0.4. SHA256SUMS.txt and verification.json accompany the release. Manifest inspection confirms backup/cleartext disabled, backup rules and system trust configuration present, precise app-link paths, and Razorpay DeeplinkActivity retained. Release signing verification does not replace installation and payment testing on a device.

To reproduce using the existing private signing configuration (never commit the keystore or key.properties):

```powershell
cd frontend
flutter pub get
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --split-per-abi --dart-define=BACKEND_URL=https://nec.edu.in/achuppori --dart-define=APP_RELEASE=release-20261214-r1
flutter build web --release --base-href /achuppori/
```

For the existing college deployment, follow docs/UPGRADE_EXISTING_SERVER.md. Replace the served Android download with the new ARM64 alias and optionally publish the ARM32 file. Preserve the production environment, database, storage and Apache routing. Publishing the domain-root asset association is a separate college IT action; copying the file into the application subdirectory will not verify Android App Links. Do not rerun initial database setup.
