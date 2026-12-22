# NEC deployment | supervised test payments

Use **one** path per component. Nothing runs on a push. The December 21 report showed backend `release-20261214-r1` and a healthy worker. The matching release manifest identifies source `d66f393`. The report did not establish active payment mode. Keep access limited to staff and the pilot locations. A Razorpay test payment can release real paper.

| Change | Manual action |
| --- | --- |
| Flutter web, no server Git | [Website manual](MANUAL_PRODUCTION_DEPLOYMENT.md) |
| Flutter web, Git enabled | `sudo achuppori web` |
| Pi or touchscreen | [Station guide](PRINT_STATION.md) and `sudo achuppori-agent update` on that Pi |
| Android | Separately sign and verify an in-place APK upgrade |
| Backend, Docker or Apache | Prepare a reviewed full release. The [December procedure](MANUAL_PRODUCTION_DEPLOYMENT_release-20261214-r1.md) documents the previous cutover. Never replay its old IDs or payment transition. |

## Website only on the existing server

Follow [MANUAL_PRODUCTION_DEPLOYMENT.md](MANUAL_PRODUCTION_DEPLOYMENT.md). It uses the December ZIP handoff: one bundle and its `.zip.sha256` in `~/Downloads`, the same checks, an atomic switch, origin and public verification, and a recorded rollback command. No Docker image build, database login, migration, APK replacement, configuration change or Apache reload is needed.

## Optional Git setup

Use this only after the updated commands have been reviewed and pushed. The current server can stay offline from GitHub. Git mode requires outbound access for the clone and the Flutter builder. The web build uses a disposable Docker builder and leaves both backend containers running.

## What lives where

| Item | Location |
|---|---|
| Code checkout (read-only, updated by the command) | `/opt/achuppori/source` |
| Backend releases | `/opt/achuppori/releases/<release>`; `current` and `previous` links in `/opt/achuppori` |
| Website releases | `/var/www/html/nec.edu.in/achuppori/releases/<release>`; Apache serves `.../achuppori/current` |
| Settings and secrets | `/etc/achuppori/backend.env` (root, 0600) |
| Keys | `/etc/achuppori/keys/otp-keys.json`, `/etc/achuppori/keys/backup.key` |
| Uploaded documents | `/var/lib/achuppori/storage` |
| Backups | `/var/backups/achuppori` |
| Containers | `achuppori-api-1`, `achuppori-worker-1` on `127.0.0.1:8010` |

A release is named `<date>-<time>-<commit>`, for example `20261215-1030-9f3c2ab`.

## Command reference

Choose a single command.

```text
sudo achuppori status            # running release, health, how many new commits are on GitHub
sudo achuppori web               # refuse backend changes
sudo achuppori web-rollback      # previous website only
sudo achuppori update            # full release if server sources changed
sudo achuppori update <branch|tag|commit>
sudo achuppori rollback          # back to the previous release; orders and payments are kept
sudo achuppori logs              # follow API and worker logs (logs api / logs worker)
sudo achuppori env               # edit settings, then restart
sudo achuppori restart
sudo achuppori backup            # encrypted database and document backup
sudo achuppori apk achuppori.apk [achuppori-x86_64.apk]   # publish a signed Android build
```

## Full update behavior

Use `web` for the pilot. The general updater skips unrelated changes and selects a website-only build if server sources match. The following steps apply only to a reviewed full release.

1. Fetches GitHub and shows the incoming commits. Nothing changes until you answer `y`.
2. Builds the backend image and the website on the server while the current site keeps running. The first build downloads Flutter (about 10 minutes); later builds reuse it.
3. Checks the settings, database, storage and document sandbox with the new version.
4. Waits for any print in progress to finish.
5. Pauses customer writes at Apache (pages still load), stops the old version and takes an encrypted backup.
6. Updates the database (only adds tables and columns), starts the new version and switches the website.
7. Verifies the site through Apache: pages, assets, health, payment mode and APK.
8. Reopens writes. Keeps the last three releases and five pre-update backups.

If step 6 or 7 fails, it restores the backup, starts the previous release and reopens writes. If anything before step 5 fails, the site was never touched.

## First time on the NEC server

Adopt the running backend once. Check its release first. Skip the clone if a verified root-owned checkout already exists.

**1. Check internet access from the server.** The build downloads code and packages.

```bash
curl -sSI https://github.com | head -1
curl -sSI https://storage.googleapis.com | head -1
curl -sSI https://pub.dev | head -1
sudo docker pull debian:bookworm-slim
```

Confirm each host is reachable. The web builder also needs Debian package mirrors and the Docker registry. A future full backend release requires access to Python packages.

A certificate error (`self-signed certificate in certificate chain`) means the campus firewall is inspecting HTTPS. Ask the network team to exempt the server for these sites. Do not turn certificate checks off. If access cannot be opened, use the workstation web build above.

**2. Install the tools and the command.**

```bash
sudo apt-get install -y git rsync python3-venv
sudo git clone https://github.com/RamPrasathM-2005/Autonomous-Printer.git /opt/achuppori/source
sudo bash /opt/achuppori/source/deploy/server/achuppori setup
sudo achuppori status
```

`setup` finds the running release from its containers and records it as `current`. Run it once; use `sudo achuppori web` for frontend changes. Refresh the installed command after reviewed updater changes with a fast-forward pull in the source checkout and rerun setup.

**3. Apply the website update.**

```bash
sudo achuppori web
```

Check the displayed commit before confirming. If only the Pi changed, update that station separately. Verify the public site and the supervised test order as above.

## Settings and recovery

Preserve the production environment, database account, SMTP, private keys, historical payment settings and storage. Keep the deployment login separate from the API account. Use the private station reference for the manual MariaDB username. Never share the environment file or print connection strings. Use only the Razorpay test dashboard and test webhook for this pilot.

A web rollback changes only the website. A full rollback requires compatible database schema and payment settings. Never restore an older snapshot over new activity. See the [full cutover procedure](MANUAL_PRODUCTION_DEPLOYMENT_release-20261214-r1.md) for write gating, backup validation and recovery, and [security operations](SECURITY_OPERATIONS.md) for key management.

## APK updates

The APK is signed on the release laptop (see [ANDROID_SECURITY_RELEASE.md](ANDROID_SECURITY_RELEASE.md)); the signing key never goes to the server or GitHub. Copy the signed files to the server, then:

```bash
sudo achuppori apk ~/achuppori.apk ~/achuppori-x86_64.apk
```

Updates carry the published APK into every new release.

## Cloudflare and caching

Each build puts its files in a new `flutter-assets-<hash>/` folder, so Cloudflare never serves a mix of old and new files. Older asset folders are replaced by a small script that moves stale pages to the live build. No cache purge is needed. Details: [CLOUDFLARE_CACHE_RULE.md](CLOUDFLARE_CACHE_RULE.md).
