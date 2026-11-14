# Admin workspace and CI correction

## Reported build failure

The GitHub Actions run [43465136155](https://github.com/RamPrasathM-2005/Autonomous-Printer/actions/runs/43465136155), commit `da5cc6eb`, failed on both Windows and Ubuntu at `actions/upload-artifact@v4`:

> Artifact storage quota has been hit. Unable to upload any new artifacts.

The test and web-build steps succeeded in both jobs. The failing stage was the artifact upload.

`.github/workflows/build.yml` keeps all test and build steps mandatory on pushes and pull requests. Uploads now run only when a manually dispatched workflow explicitly enables `upload_web_artifacts`. Requested artifacts have a one-day retention period. This change does not free existing GitHub storage; manual uploads still require available quota. It takes effect after the updated workflow is pushed; rerunning the old commit uses its old workflow.

## Layout changes

- A continuous white workspace replaces independently bordered page panels.
- A navy navigation rail provides contrast, with readable selected, hover, account and collapsed states.
- Statistics share a compact band with separators instead of a separate card per value.
- Desktop search and actions share a row; secondary filters sit beneath them.
- Phone filters collapse behind a filter control, including an active-filter count.
- Settings use a section-label column beside the form controls on desktop, with stacked fields on phones. Collapsing retains unsaved values.
- Page spacing and section padding are reduced while table headers, row dividers and pagination remain distinct.
- Existing dialog, select, keyboard, calendar, retry, import and export callbacks remain in place.

A mobile regression check covers opening a user dialog after expanding filters. The filter disclosure uses a normal widget key rather than storing a boolean under the same page-storage identifier used by descendant scroll views.

## Verification scope

Local checks include Flutter tests and analysis, backend and printer-agent tests with isolated/mock integrations, script tests, and the workflow's `python run-server.py build --build` command. Screenshots use synthetic fixtures, including a populated nine-user table. The customer-facing layout and backend business operations are outside the UI change.

Verified locally on 14 November 2026:

- Flutter: 92 tests passed; the final settings change also passed its three responsive checks.
- Backend: 146 tests passed against isolated test storage and mocked providers.
- Printer agent: 53 tests passed; the committed-source checkout also passed without private `.env` files.
- Script suite: 12 tests passed.
- `flutter analyze --no-pub`: no issues.
- `python run-server.py build --build`: successful release web build.
- Workflow YAML and mandatory test/build gates were checked locally; the updated hosted workflow requires a push to take effect.
- Local frontend, backend proxy and simulated-agent health checks returned HTTP 200.

The local visual gallery is `frontend/build/ui-review-admin-20261114/index.html`. It is a review artifact, not a deployment bundle.

No production deployment, artifact deletion, billing change, commit or push is performed by this review.
