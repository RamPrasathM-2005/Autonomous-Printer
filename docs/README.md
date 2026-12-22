# Documentation index

## Use these

| Guide | For |
|---|---|
| [ARCHITECTURE.md](ARCHITECTURE.md) | How the parts fit together |
| [DEVELOPMENT.md](DEVELOPMENT.md) | Running and testing locally, shipping a change |
| [MANUAL_PRODUCTION_DEPLOYMENT.md](MANUAL_PRODUCTION_DEPLOYMENT.md) | Existing NEC server without Git: website release |
| [MANUAL_PRODUCTION_DEPLOYMENT_release-20261214-r1.md](MANUAL_PRODUCTION_DEPLOYMENT_release-20261214-r1.md) | December 14 full release, for the record |
| [DEPLOYMENT.md](DEPLOYMENT.md) | Alternative for servers with Git and registry access |
| [PRINT_STATION.md](PRINT_STATION.md) | Raspberry Pi stations with `achuppori-agent` |
| [PAYMENTS.md](PAYMENTS.md) | Payment checks, refunds and bank reconciliation |
| [HANDOFF_2026-12-05.md](HANDOFF_2026-12-05.md) | Print-flow rules agreed with the owner, and open items |
| [LIBRARY_PRINT_AGENT_SETUP.md](LIBRARY_PRINT_AGENT_SETUP.md) | Facts about the real library Pi and Toshiba printer |
| [COLLEGE_AGENT_RECOVERY.md](COLLEGE_AGENT_RECOVERY.md) | CSE station addresses and the campus firewall certificate problem |
| [ADMIN_PRINTER_AND_AGENT_GUIDE.md](ADMIN_PRINTER_AND_AGENT_GUIDE.md) | Static IP addresses for a Pi and a printer |
| [PI_KIOSK_STARTUP.md](PI_KIOSK_STARTUP.md) | How the touchscreen starts |
| [SECURITY.md](SECURITY.md), [SECURITY_OPERATIONS.md](SECURITY_OPERATIONS.md) | Security design, keys, backups |
| [ANDROID_SECURITY_RELEASE.md](ANDROID_SECURITY_RELEASE.md) | Building and signing the Android app |
| [CLOUDFLARE_CACHE_RULE.md](CLOUDFLARE_CACHE_RULE.md) | Cloudflare caching |

## NEC server without Git

Use [the offline upgrade guide](MANUAL_PRODUCTION_DEPLOYMENT.md) for the website ZIP and checksum. It preserves existing records and requires Razorpay test mode. Keep the site limited to authorized testing. The server needs no Git or online package downloads.

## Records

Kept for reference. They describe the system on their date, so do not follow them as instructions.

- Older deployment methods: `DEPLOYMENT_SYSTEMD`, `DEVELOPMENT_AND_DEPLOYMENT`, `DOCKER_APACHE_DEPLOYMENT`, `ERP_DEPLOYMENT_GUIDE`, `OFFLINE_ZIP_DEPLOYMENT_GUIDE`, `SERVER_MIGRATION_AND_LOCAL_TESTING_GUIDE`, `SERVER_ROOM_UPDATE_20261121`, `SERVER_UPDATE_AND_DEPLOYMENT_GUIDE`, `UPGRADE_EXISTING_SERVER`
- Security and payment reviews: `SECURITY_AUDIT*`, `SECURITY_FIXES*`, `SECURITY_REMEDIATION*`, `PAYMENT_*`
- Test and release reports: `AUDIT`, `PI_STABILIZATION*`, `PRINTER_STATUS*`, `RELEASE_REVIEW*`, `TEST_VERIFICATION*`, `UI_UX_FIXES*`, `WORKFLOW_*`, `CHECKOUT_MOTION`
- Long reference, November 2026: `SOFTWARE_ARCHITECTURE_AND_DEVELOPER_HANDBOOK`
