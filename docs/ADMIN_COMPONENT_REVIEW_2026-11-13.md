# Admin component review

The administrator interface uses the blue palette with consistent shadcn-style control composition. Customer pages, backend services, API payloads, authorization, payments, and printer-agent protocols are outside this change.

## Component coverage

| Reference pattern | Implementation and coverage |
| --- | --- |
| Sidebar, navigation, drawer, avatar, dropdown menu | `AdminShell`: integrated collapse control, compact rail, mobile drawer, authenticated email, account menu, existing destinations. |
| Field, label, input, input group, textarea | `AdminField`, `AdminInput`, `AdminFormInput`: external labels, common input borders, search/adornment support, multiline editing, native selection and validation. Applied across admin forms and sign-in. |
| Select, popover, menu items | `AdminSelect`: button trigger, bordered anchored menu, selected checkmark, nullable choices, disabled items, native keyboard focus and Escape handling. |
| Dialog, alert dialog | `AdminDialog`: bounded scrolling body, fixed heading, close control and separated action footer. Create/edit/confirmation/import/dispatch/agent-discovery and job-detail dialogs use this surface. |
| Accordion, collapsible | `AdminSection`: section grouping with preserved unsaved input when collapsed. |
| Button, button group, checkbox, radio, switch, toggle | Admin theme and `AdminToggle`: common corners, spacing, focus/disabled states and compact switches; original callbacks retained. |
| Calendar, date picker | `AdminDateRangePicker`: From/To controls, paired desktop calendars, single mobile calendar and explicit Apply/Cancel. Native date-grid keyboard behavior retained. |
| Table, data table, pagination, scroll area | `AdminTable`, `AdminRowActions`, `AdminPagination`: aligned numeric fields, readable headers, bounded long text, tooltips, horizontal scrolling and responsive table footers. |
| Alert, toast | `AdminAlert`, `AdminToast`: compact accessible feedback, dismissible floating notifications and existing error/success conditions. |
| Badge, tooltip | `AdminBadge`, `adminStatusLabel` and the admin theme: semantic status colors and concise labels. |
| Tabs | `AdminTabs`: content-sized segmented navigation with scrolling at narrow widths. |
| Chart, progress | `AdminBarChart`: grid, axis labels, exact-value tooltips and zero-height zero values. Existing distribution/utilization data and calculations remain unchanged. |
| Skeleton, spinner, empty | Existing skeleton/spoke loader and restrained empty states; no invented progress or production data. |
| Attachment | Roster/template selection, upload and result states retain their existing file handling, using the common dialogs, fields and actions. |

The component catalog is a reference for the application's existing workflows; unrelated chat, carousel, code and AI-trace features are not inserted into administrative forms.

## Validation

Local verification on 13 November 2026: **92 Flutter tests passed**, `flutter analyze --no-pub` reported no issues, and the production web build for `/achuppori/` completed successfully. `git diff --check` passed. The build output is `frontend/build/admin-component-check/`; no deployment bundle, commit or push was created.

Run from `frontend/`:

```powershell
flutter analyze --no-pub
flutter test --no-pub
flutter build web --release --no-pub --base-href /achuppori/ --dart-define=BACKEND_URL=https://nec.edu.in/achuppori --no-web-resources-cdn --no-wasm-dry-run --output build/admin-component-check
```

The tests cover desktop/mobile controls, keyboard dismissal, nullable and programmatically reset selects, authenticated account display, collapse without losing edits, scrollable forms, calendar Apply/Cancel, job retry cancellation without requests, exact chart values, and existing customer flows.

Optional local visual captures use `UI_REVIEW_FLUTTER_ROOT` and `UI_REVIEW_OUTPUT` as described by the test helpers. Captures use synthetic HTTP fixtures. These checks establish local UI behavior and compilation, not live provider or physical-printer operation. No deployment bundle is required for this source update.

References: [components](https://ui.shadcn.com/docs/components), [field](https://ui.shadcn.com/docs/components/base/field), [select](https://ui.shadcn.com/docs/components/base/select), [dialog](https://ui.shadcn.com/docs/components/base/dialog), [sidebar](https://ui.shadcn.com/docs/components/base/sidebar), [table](https://ui.shadcn.com/docs/components/base/table), [calendar](https://ui.shadcn.com/docs/components/base/calendar), [chart](https://ui.shadcn.com/docs/components/base/chart).
