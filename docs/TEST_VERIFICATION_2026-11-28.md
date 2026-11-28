# Test verification: 2026-11-28

Scope: current uncommitted working tree, repository test suites, build commands and the latest published GitHub Actions results. No commit, push, workflow dispatch or deployment was performed.

## Results

| Check | Result | Scope |
| --- | --- | --- |
| Windows backend | 207 passed | Isolated SQLite, Python 3.12 |
| Windows scripts | 24 passed | Includes six actual cmd.exe launcher cases |
| Linux backend and scripts | 225 passed, 6 skipped | WSL Ubuntu, Python 3.14.4; skipped cases are Windows-only launchers |
| Windows print agent | 55 passed | Mocked hardware/provider boundaries |
| Linux print agent | 55 passed | Unit tests without native pycups installation |
| Flutter tests | 128 passed | Entire frontend test directory |
| Flutter analysis | No issues | `flutter analyze --no-pub` |
| Web release build | Passed | `python run-server.py build --build`, local root-path build |
| Kiosk React UI | Build passed | esbuild, Chrome 90 target; output written to temporary files |
| Linux parser sandbox | Passed | Filesystem/network denial, resource limits, inspect/preview/merge/prepare and output-link rejection |
| CI dependency resolution | Passed after correction | Exact combined requirements command, clean-install dry run on Windows; backend dev lock installed on Linux |
| Diff whitespace check | Passed | `git diff --check` |

The Windows combined backend/scripts run reported 231 passed and 11 warnings. The Linux combined run reported 225 passed, six skipped and 11 warnings. Tests exercise synthetic data and mocked external boundaries; passing counts do not certify live provider or physical printer behavior.

## GitHub Actions

The latest published [Build and test run](https://github.com/RamPrasathM-2005/Autonomous-Printer/actions/runs/45763928289), created 2026-11-26, passed both `validate (ubuntu-latest)` and `validate (windows-latest)` for production commit `871ab0b5609d303274de4d901ba6effe43e06ce3`. All required install, backend, agent, script, Flutter analysis/test and web-build steps passed. Optional artifact upload was skipped by its configured condition. The six latest published runs inspected were successful.

Those GitHub results cover the committed revision, not the current uncommitted security and launcher changes. This review read run/job metadata through the authenticated GitHub API using the existing Git credential without exposing it. GitHub CLI was unavailable. No new workflow was triggered because the local changes have not been pushed.

## Error corrected during verification

The current `backend/requirements-dev.txt` previously included the hashed runtime lock alongside unpinned `pytest>=7.3.0` and `httpx>=0.24.0`. Pip activates hash verification for the combined input and rejected these unpinned entries, so the current code would fail the workflow's install step even though the earlier committed run was green.

Added `backend/requirements-dev.in` and regenerated `backend/requirements-dev.txt` with exact versions and hashes, constrained by the existing runtime lock. Generation command:

```text
uv pip compile backend/requirements-dev.in --python-version 3.12 --universal --generate-hashes --output-file backend/requirements-dev.txt
```

The workflow's combined install command now resolves successfully. Runtime versions were not intentionally upgraded; the development lock adds reproducible test dependencies. Linux tests ran with the installed development lock.

## Checks requiring other environments

- No Android device/emulator was connected. `scripts/run_dynamic_masvs_test.py` was inspected but not run because it installs an APK on a device. Existing Android release signing files are absent, so no signed APK build is claimed.
- WSL lacks a compiler and CUPS development headers, so the full native agent dependency installation failed at pycups. Agent unit tests passed with the remaining locked dependencies; native pycups/CUPS and physical printing remain unverified. GitHub's Linux workflow explicitly installs CUPS development headers.
- No current Docker image execution, production MySQL contention test, real Razorpay/SMTP delivery, camera-device test or physical Pi/printer test was performed in this verification pass.
- The kiosk UI package defines a build script but no standalone JavaScript test suite.
- Existing review ZIPs predate the latest launcher, historical-code migration and development-lock corrections. Rebuild a release from reviewed source before distribution.

Raw run logs remain in the user's temporary directory under `achuppori-all-*`, `achuppori-linux-tests.log`, `achuppori-linux-agent-tests.log` and `achuppori-ci-install-fixed.log`.

## Upload limits and error messages follow-up

- Upload now displays the 10-file order limit before selection. A picker batch exceeding the remaining slots is rejected before reading file contents; existing selections are preserved. Drop and scan additions share the same selection cap. Checkout and API validation retain their guards.
- Customer and administrator API failures use curated messages instead of raw server diagnostics. Validation errors identify recognized fields. Authentication-code expiry, paid-order recovery, refunds, station maintenance and release-state messages distinguish the relevant outcomes.
- A backend regression check requires every literal `AppException` code in backend application sources to have a frontend mapping. This is static coverage of declared codes, not proof that every possible runtime exception has been induced.
- Regression cases cover selecting 18 files, adding three with eight already selected, checkout overflow, field validation, unknown/proxy failures, authentication expiry and refund/release wording.

Follow-up verification: 134 Flutter tests passed; Flutter analysis found no issues; 18 focused backend tests passed (three warnings); local web release build passed; diff whitespace check passed. The print-agent suite previously passed 55 tests after kiosk message edits. No commit, push or deployment was performed.
