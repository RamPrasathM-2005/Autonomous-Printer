# Admin visual polish: release-20261110-r2

This refinement adds the requested blue loading treatment and clearer separation between navigation, the page canvas and content surfaces.

- The admin loader uses eight rotating spokes, matching the supplied shadcn reference. It stays compact, uses blue on light surfaces and white within primary actions, and exposes a loading label to assistive technology. Animation stops when hidden or when reduced motion is enabled.
- Initial admin loading views retain their skeleton layout and show the spoke indicator. Pending admin actions and detail dialogs use the same loader.
- A pale blue page canvas and subtle vertical wash provide contrast behind white cards. Content borders and table headers use a restrained blue tint.
- Desktop branding aligns with the 220px sidebar. A continuous divider separates sidebar and content, with a distinct navbar border. The selected navigation item has a blue marker and quiet blue fill. The drawer retains its branding on smaller screens.
- The background fills the complete mobile viewport, including pages shorter than the screen.

All 78 Flutter tests passed, and analysis reported no issues. Coverage includes the loader's animation lifecycle, reduced motion and semantics, phone/desktop layouts, account navigation, selectors, form cancellation, date ranges, report tabs and unsaved settings preservation. Customer loading components and backend behavior retain their existing implementations.

Open `release-artifacts/admin-ui-review-20261110-r2/index.html` for screenshots and comparisons with the preceding UI. They use synthetic data and local Flutter rendering.

Use the `release-20261110-r2` update bundle and [the current server guide](UPGRADE_EXISTING_SERVER.md) for this version. The preceding `release-20261110` bundle remains the earlier visual release. The backend image is reused by its verified immutable image ID; this refinement changes the compiled Flutter UI.

For local preview, stop the existing launcher and run from the repository root:

```powershell
python run-local.py run --no-agent
```

Open `http://127.0.0.1:3000/#/admin/login` and hard-refresh after the launcher finishes building.

References: [spinner](https://ui.shadcn.com/docs/components/base/spinner), [sidebar](https://ui.shadcn.com/docs/components/base/sidebar).
