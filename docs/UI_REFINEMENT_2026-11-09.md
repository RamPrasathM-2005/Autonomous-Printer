# UI refinement — 9 November 2026

The customer upload hero, fonts, document validation, payment integrations and backend contracts are preserved. This update changes Flutter presentation and interaction controls.

## Changes

- Sign-in and signup fields have no leading icons. Keyboard-accessible tabs use a muted selected state. The OTP request remains visible before field focus; pending requests disable repeat actions and field edits.
- Processing uses one compact blue indicator with concise status text. Upload percentages represent completed files; there is no invented byte progress. The overlay blocks background pointer input, keyboard focus and back gestures while active.
- File attachments have quieter borders and an accessible Remove button. Clear and Continue use native buttons with keyboard focus and disabled states.
- Admin pages share restrained buttons, menus, dialogs, badges and tabs. Primary loading states use layout placeholders. Reduced-motion preferences stop skeleton/spinner animation.
- The admin header has an account menu and a single refresh action. The unconditional Online badge and duplicate dashboard heading/refresh were removed. Navigation continues to use the existing immediate page transitions.
- Admin cards are more compact. User filters and printer card heights fit narrow screens. Report tabs scroll horizontally, and the date-range picker uses a bounded blue calendar dialog.
- Report amounts are labelled Order value; the UI no longer calls them reconciled payments. This is a label correction, not a change to calculations.

## Verification

Flutter analysis passed with no issues, all 70 Flutter tests passed, and the release web build succeeded through `python run-local.py build --build`. Added coverage exercises icon-free sign-in/signup, OTP pending/cooldown states, file removal/clearing/completion, blocked background interactions, reduced motion, account/drawer navigation, populated admin forms and cancelled form submission. Existing report tests also exercise date-picker cancellation, job tabs, filtering and failed email delivery.

Visual captures use synthetic data and local test fonts at phone, tablet and desktop sizes. They are available in `release-artifacts/ui-review-20261109/`; `index.html` opens the gallery. They demonstrate local rendering, not production or physical-printer acceptance.

## Preview on the laptop

From the repository root in PowerShell, with the existing laptop database/settings configured:

```powershell
python run-local.py run --no-agent
```

Open `http://127.0.0.1:3000/`. Use `/admin/login` for administration. This starts the local API, worker and web server; the agent can remain on its separate computer. To also run the configured Windows simulation, omit `--no-agent` and use `MOCK_CUPS=true` with development/test payment settings. Stop the launcher with Ctrl+C.

Production `.env`, database, Apache configuration and printer credentials were not changed. Earlier deployment ZIPs do not contain this UI update; generate a fresh release before following the existing server upgrade guide.

## Design references

The user-provided screenshots and shadcn [spinner](https://ui.shadcn.com/docs/components/base/spinner), [skeleton](https://ui.shadcn.com/docs/components/base/skeleton), [tabs](https://ui.shadcn.com/docs/components/base/tabs), [select](https://ui.shadcn.com/docs/components/base/select), [calendar](https://ui.shadcn.com/docs/components/base/calendar) and [dialog](https://ui.shadcn.com/docs/components/base/alert-dialog) references informed the visual treatment. Controls remain native Flutter widgets; no React library or external runtime was added.
