# UI and button audit fixes

Source: `UI_UX_BUTTON_AUDIT_2026-11-27.md` supplied by the user. Findings were checked against the repository before changes.

## Implemented changes

| Finding | Resolution |
| --- | --- |
| C1 | Native invoice saving uses the system file picker. Cancelling does not show success. The browser-only Open PDF action is hidden on native platforms. |
| C2 | Profile email is read-only and omitted from profile updates. Other profile fields remain editable. Email changes still require the backend verification flow. |
| C3 | User ID reaches the Reports Jobs tab and its API request; exports preserve the user filter. The tab identifies the selected user. Analytics outside the Jobs tab retain their existing college/department scope. |
| C4 | Kiosk failure, pause, and polling timeout expose Back to station. Failure and pause stop polling; dismissing does not cancel the print job. |
| C5 | Upload continuation requires an available selected station. No fallback station ID is supplied by the upload flow. |
| C6 | Normalized `/admin/reports/` routes use the same argument handling as `/admin/reports`. |
| H1 | Preview pricing loads the active backend monochrome rate, color rate, and base fee. Checkout remains authoritative. New orders store the charged base fee; invoices use order line amounts rather than current preview prices. Legacy single-document invoices without a fee snapshot do not invent a historical unit rate. |
| H2 | Editor and previews share strict range parsing. Invalid or empty selections cannot be saved. Reset restores current global defaults in place. |
| H3 | Single-document receipts use the stored filename. Missing department/location is shown as Not recorded. |
| H4 | Unlocked selection chooses an available printer. Confirm printer & view OTP and Print Another Document use Material buttons. Instructions use the selected station and friendly printer label. |
| H5 | Job dialogs fetch authoritative details when summary records omit detail fields. |
| H6 | Short or empty job IDs no longer cause substring failures. |
| H7 | Per-document copy overrides are tracked independently of other print settings. Global color, paper, orientation, and sides still apply to otherwise-default documents. |
| H8 | Draft review does not offer Cancel Order. Summary wording and service fees are consistent. Profile history includes refresh and progress actions. Leaving print progress preserves recovery state. |
| H9 | The five reported admin create/edit dialogs guard repeated submission, disable submit/cancel while pending, and recover from request errors. |
| H10 | Removed unreferenced station screens and the unused JavaScript kiosk bridge. APK downloads check artifact availability first. A signed APK still needs the existing release signing materials. |
| H11 | Profile content scrolls within the dialog. |
| M1 | Invoice metadata, branding, and summary sections wrap; customer detail values have bounded width. Narrow-screen regression coverage includes long metadata. |
| M2 | Broken metadata/report separators replaced with plain separators. |
| M3 | Printer/copy pluralization corrected; file prices use two decimal places. |
| M4 | Add file uses a Material button with spacing. Disabled removal has a disabled color. Admin tables retain full cell content within the existing horizontal scroll area. |
| M5 | Removed the redundant department-report request and constant conditional export type. |
| M6 | Shortened reported confirmation text and removed the reported em-dash strings. |
| M7 | Android browsers expose an explicit Open in app action using a package-targeted intent with a website fallback. Automatic detection remains conservative. Implementation follows [Chrome's Android intent documentation](https://developer.chrome.com/docs/android/intents). |

## Verification

- Flutter analysis: no issues.
- Frontend: 128 tests passed, including new audit regressions.
- Backend: 181 tests passed.
- Print agent: 55 tests passed.
- Web release build: passed with `/achuppori/` base path.
- `git diff --check`: passed.
- Responsive test captures generated in `frontend/build/ui-audit-20261127/`; selected narrow-screen upload, reports, and job-detail captures were visually reviewed.

## Deployment and device checks

- Deploy frontend and backend together because price previews and APK availability use new API endpoints.
- Web output retains `/achuppori/` as its base path.
- Release APK build is blocked by missing `frontend/android/key.properties` and the existing release keystore. The build's signing guard was retained. No unsigned/debug APK was placed in `downloads/achuppori.apk`.
- Android system saving, sideload launch behavior, and physical kiosk/printer behavior still require device checks after deployment.
- No commit, push, rebase, or deployment was performed.
