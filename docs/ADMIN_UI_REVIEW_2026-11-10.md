# Administration UI — 10 November 2026

The administration interface now uses a compact blue and neutral visual system, informed by the shadcn component references. Changes are confined to Flutter presentation and UI interaction widgets.

## Updated interface

- Dashboard, department, printer, user and report counts share a single summary strip. Individual counts no longer sit inside large cards with colored icon tiles.
- Department labels in the user and department tables use plain text. Color remains useful for actions, selection and status.
- Selects share a consistent border, spacing, dropdown indicator and selected-item checkmark. They use native Flutter focus/menu/form behavior and preserve nullable All options, disabled choices, existing callbacks and validation.
- Printer, department and report tabs use small text labels. Their controllers, contents and selected values retain the existing behavior.
- Settings sections can collapse while preserving their mounted fields and unsaved controller values. Paired fields stack on phones.
- Administration has its own theme for buttons, inputs, menus, date pickers, switches, checkboxes, radio controls, tables and dialogs. The customer upload typography and layout continue to use the customer theme.
- Loading placeholders follow the compact summary/table layout. Existing loading indicators use the shared small blue spinner and respect reduced-motion settings.
- Long sidebar labels, department dialog headings and metadata fit narrow layouts. Duplicate refresh controls and explanatory department-page headings were removed.

## Verification

All 77 Flutter tests passed, analysis reported no issues, and the release web build succeeded through the laptop launcher. Focused tests cover selected-item menus, keyboard opening/dismissal, nullable filter values, form validation, retained edits after collapse, and compact metric layout. Populated fixtures cover dashboard/reports, users, departments, department details, printers and settings at desktop and phone widths. Opening and cancelling forms issues no mutation request.

Screenshots use synthetic data and local rendering. Open `release-artifacts/admin-ui-review-20261110/index.html` for the gallery and selected before/after comparisons. Live payments, email delivery, production data and hardware were not exercised for this visual update.

## Laptop preview

From the repository root in PowerShell:

```powershell
python run-local.py run --no-agent
```

Open `http://127.0.0.1:3000/#/admin/login`. The launcher uses the existing laptop backend configuration and database. Stop it with Ctrl+C.

Production configuration, backend services, permissions, data calculations and provider integrations were not edited. The prepared `release-20261110` deployment bundle ships this UI with the verified existing backend image. Follow `UPGRADE.md` from that bundle or [the current server update guide](UPGRADE_EXISTING_SERVER.md). Earlier release ZIPs retain their original contents.

Package verification also caught CRLF line endings in the extensionless Ubuntu wrapper. The packager now normalizes that file to LF, with a regression check and a Git attribute to preserve its Unix line endings. This changes packaging rather than application behavior.

## References

[Select](https://ui.shadcn.com/docs/components/base/select), [tabs](https://ui.shadcn.com/docs/components/base/tabs), [buttons](https://ui.shadcn.com/docs/components/base/button), [skeleton](https://ui.shadcn.com/docs/components/base/skeleton), and the previously supplied calendar, dialog and loading examples informed the design. The app continues to use Flutter widgets and requires no new component-library dependency.
