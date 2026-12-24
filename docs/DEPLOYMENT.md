# NEC deployment with one command

Code goes from GitHub `main` to the college server and the Pi. No ZIP files. Nothing deploys on a push: an operator runs one command on the machine.

| What changed | Run | On |
| --- | --- | --- |
| Website only (`frontend/`) | `sudo achuppori web` | College server |
| Backend, Docker or Apache files | `sudo achuppori update` | College server, in a maintenance window |
| Print agent (`print-agent/`) | `sudo achuppori-agent update` | Each Pi |
| The `achuppori` command itself | `sudo achuppori self-update` | College server |

Not sure which one? Run `sudo achuppori web`. It refuses and changes nothing if the backend also changed.

Every command works in Razorpay **test** and **live** mode. The mode comes from the key in the server settings, and an update never changes it. A test order still prints real paper, so only signed-in college accounts can order.

## Next deployment: Saturday 26 December 2026

The server backend is still the 14 December release (`d66f393`), and the backend has changed since. This one needs the full `update`. `web` will refuse and change nothing.

Do this when nobody is printing, with staff at a printer. Keep Razorpay in **test** mode; switch to live later as a separate job.

1. Finish [first-time setup](#first-time-setup-on-the-nec-server) if `sudo achuppori status` says command not found.
2. Check that **Build and test** passed on GitHub for the newest commit on `main`.
3. Start `tmux`, so a dropped connection does not stop the update:

```bash
tmux new -s achuppori
```

4. Update the command, then check that the API and worker are healthy and status shows `Payments: test`:

```bash
sudo achuppori self-update
sudo achuppori status
```

5. Run the update. Compare the target commit with GitHub, then type `y`. The first build takes about 10 minutes, and orders pause only near the end:

```bash
sudo achuppori update
```

6. Run `sudo achuppori status` again. Then open the site on a phone and a laptop, sign in, place one test order and print it.

If the new version has a problem after the update succeeds, run `sudo achuppori rollback`. A failed update goes back by itself.

What changes for students: they must sign in before ordering, which the installed app (1.0.10) already asks for. The database gets one new optional column. The Android app stays on its published version.

The Pi can be updated separately, before or after, with `sudo achuppori-agent update`. It adds queue cleanup and duplex controls.

## Every deployment

1. Push to `main`. Wait until **Build and test** passes on GitHub for that commit. The server does not check this.
2. On the server:

```bash
sudo achuppori self-update
sudo achuppori status
sudo achuppori web
sudo achuppori status
```

`self-update` comes first because the installed command does not change by itself. The command installed before 24 December 2026 refuses live mode until this is run once.

3. Read the target commit it shows. Type `y` to continue, or press Enter to cancel.
4. Open https://nec.edu.in/achuppori/ and place one supervised test order.

To deploy one exact commit, add its full ID: `sudo achuppori web <full-commit-id>`.

## All commands

| Command | What it does | Changes the live site? |
| --- | --- | --- |
| `sudo achuppori status` | Shows the backend release, website, health, payment mode and commits waiting on GitHub | No |
| `sudo achuppori web [commit]` | Builds and switches the website. Checks it, and switches back by itself if a check fails | Website only |
| `sudo achuppori web-rollback` | Returns to the previous website. Running it again switches forward | Website only |
| `sudo achuppori update [commit]` | Full release: backup, database upgrade, backend and website. Picks website-only by itself if the backend did not change | Yes, with a short pause in orders |
| `sudo achuppori rollback` | Returns to the previous full release. Does not undo database changes | Yes, with a short pause |
| `sudo achuppori self-update` | Installs the newest version of this command | No |
| `sudo achuppori logs [api\|worker]` | Follows the logs. Ctrl+C to exit | No |
| `sudo achuppori backup` | Encrypted copy of the database and documents. Deletes manual backups older than 30 days | No |
| `sudo achuppori restart` | Restarts the API and worker | Short interruption |
| `sudo achuppori env` | Edits the private settings, then offers a restart | After the restart |
| `sudo achuppori apk FILE [X86_FILE]` | Publishes signed Android files | Downloads only |
| `sudo achuppori super-admin [EMAIL]` | Lists Super Admins. With an email, creates one or promotes that account, and asks for a password twice. Add `--keep-password` to keep an existing password | Accounts only |
| `sudo achuppori archive-tests` | Lists closed test orders that can be hidden from history | Only with `--apply` |
| `sudo achuppori setup` | First-time connection to the running release. Safe to repeat | No |

Restoring data is deliberately not a command. See [security operations](SECURITY_OPERATIONS.md).

## First-time setup on the NEC server

Do this once. It leaves the website, containers and database as they are.

**1. Check the server.** Needs Git 2.36+, Python 3.12+ and both containers healthy.

```bash
sudo apt-get update && sudo apt-get install -y git python3-venv
git --version; sudo python3 --version; sudo docker compose version
sudo docker ps --format '{{.Names}} {{.Status}}'
curl -fsS http://127.0.0.1:8010/health
sudo sh -c 'for t in docker git curl apache2ctl mysqldump mysql flock tar; do command -v "$t" >/dev/null || echo "Missing $t"; done'
```

**2. Check internet access.** The build downloads code and packages.

```bash
git ls-remote https://github.com/RamPrasathM-2005/Autonomous-Printer.git refs/heads/main
for u in https://storage.googleapis.com https://pub.dev https://deb.debian.org https://pypi.org; do curl -sSI --max-time 15 "$u" | head -1; done
sudo docker pull debian:bookworm-slim
```

A `self-signed certificate` error means the campus firewall inspects HTTPS. Ask the network team to exempt the server. Do not turn certificate checks off.

**3. Get the code.** If `/opt/achuppori/source` already exists, stop and check what it is first. Never clone into a release or Apache folder.

```bash
src=/opt/achuppori/source
sudo test ! -e "$src" &&
sudo git clone --filter=blob:none --sparse --branch main https://github.com/RamPrasathM-2005/Autonomous-Printer.git "$src" &&
sudo git -C "$src" sparse-checkout set --cone backend frontend deploy scripts
```

**4. Install the command.**

```bash
sudo bash "$src/deploy/server/achuppori" setup && sudo achuppori status
```

Setup finds the running release through Docker and links it. Stop if status shows the wrong release, paused writes, an unhealthy service, or a payment mode other than `test`.

## What a full update does

Run it inside `tmux`, with staff at the printers.

1. Shows the incoming commits and waits for `y`.
2. Builds the backend image and website while the site keeps running. The first build downloads Flutter, about 10 minutes.
3. Checks settings, database, storage and the document sandbox with the new version.
4. Waits up to 2 minutes for active prints to finish, then asks whether to continue. Answer `y` only if nothing is printing.
5. Pauses orders at Apache, stops the old version, and takes and verifies an encrypted backup.
6. Adds new tables and columns, starts the new version and switches the website.
7. Checks pages, files, health, payment mode and APK, then reopens orders.

A failure before step 5 leaves the site untouched. From step 5 on, a failure, Ctrl+C or a dropped SSH connection restores the backup and the old release. After a dropped connection, read `/var/log/achuppori-update.log` and run `sudo achuppori status`. If status shows `Writes: PAUSED`, get help before doing anything else.

It keeps the last three full releases and five pre-update backups.

## Switch from test to live payments

Do this at night, when nobody is ordering. Deploy and test everything in test mode first.

**1. Finish the test orders.** In Admin, print or cancel every open test order and wait until its refund is complete. After the switch, an unfinished test order cannot be printed or refunded.

**2. Take a backup.**

```bash
sudo achuppori backup
```

**3. Set up Razorpay.** In the dashboard, switch to **Live Mode**. Turn on automatic capture. Add a webhook with a new secret:

- URL: `https://nec.edu.in/achuppori/api/payments/webhook`
- Events: `payment.captured`, `order.paid`, `refund.created`, `refund.processed`

**4. Change the three keys.** Replace `RAZORPAY_KEY_ID`, `RAZORPAY_KEY_SECRET` and `RAZORPAY_WEBHOOK_SECRET` with the live values. Leave `RAZORPAY_LEGACY_MODE` as it is. Save, then answer `y` to restart.

```bash
sudo achuppori env
sudo achuppori status
```

Status must show `Payments: live`.

**5. Check with real money.** Pay for a one-page order and print it. Pay for a second one, cancel it, and check that the refund appears in Razorpay.

To go back to test mode, finish the live orders and refunds first, then put the test keys back the same way.

## What lives where

| Item | Location |
|---|---|
| Code checkout | `/opt/achuppori/source` |
| Backend releases | `/opt/achuppori/releases/<release>`, with `current` and `previous` links in `/opt/achuppori` |
| Website releases | `/var/www/html/nec.edu.in/achuppori/releases/<release>`; Apache serves `current` |
| Settings and secrets | `/etc/achuppori/backend.env` (root, 0600) |
| Keys | `/etc/achuppori/keys/otp-keys.json`, `/etc/achuppori/keys/backup.key` |
| Uploaded documents | `/var/lib/achuppori/storage` |
| Backups | `/var/backups/achuppori` |
| Containers | `achuppori-api-1`, `achuppori-worker-1` on `127.0.0.1:8010` |

Full releases are named `<date>-<time>-<commit>`. Website releases are named `web-<commit>`.

## Archive test transactions

This needs a backend release that includes the archive feature, installed with `sudo achuppori update`. On an older backend the command says so and stops. Take and verify an encrypted backup before the first cleanup.

Preview closed transactions explicitly marked as Razorpay test mode. Review the rows before running the second command and typing the requested confirmation.

```bash
sudo achuppori archive-tests
sudo achuppori archive-tests --apply
```

For real-money testing, list eligible live orders privately. These include ordinary customer payments. Match a known test order to its gateway record before selecting its exact ID. Older untagged payments are selectable individually only when the configured historical mode is live. The current key never decides whether a historical payment was a test.

```bash
sudo achuppori archive-tests --list-live
read -rp 'Verified live test order ID: ' order
sudo achuppori archive-tests --live-order "$order" --apply
```

Archiving hides the order from routine history, dashboard metrics and operational reports. Live bank reconciliation retains real transactions. Archiving never issues refunds, deletes records or changes printer mappings. Resolve active jobs, payment reviews and outstanding refunds separately. The command records each change in the audit log.

To reverse a selection, list archived orders and restore the exact order ID.

```bash
sudo achuppori archive-tests --archived
read -rp 'Archived order ID: ' order
sudo achuppori archive-tests --restore "$order" --apply
```

## Settings and recovery

Keep the production settings, database account, SMTP, keys and storage as they are. Never share the settings file.

Do not wipe the live database: it holds real payment records. Use `archive-tests` to hide test orders.

Everyone on campus can reach the server from one internet address, so these limits are shared. Change them with `sudo achuppori env` only if students see "Too many requests".

| Setting | Default | Limits, per address and minute |
| --- | --- | --- |
| `CAMPUS_REQUESTS_PER_MINUTE` | 1200 | Sign-in requests, and separately station and price lookups |
| `CAMPUS_EMAIL_CODES_PER_MINUTE` | 120 | Sign-in codes emailed |

Password sign-in stays at 60 attempts. The mail account also has its own daily sending limit.

A website rollback changes only the website. A full rollback needs a compatible database and payment settings. Never restore an older backup over new orders or payments. [Security operations](SECURITY_OPERATIONS.md) covers keys and recovery.

## APK updates

The APK is signed on the release laptop (see [ANDROID_SECURITY_RELEASE.md](ANDROID_SECURITY_RELEASE.md)); the signing key never goes to the server or GitHub. Copy the signed files to the server, then:

```bash
sudo achuppori apk ~/achuppori.apk ~/achuppori-x86_64.apk
```

Updates carry the published APK into every new release.

## Cloudflare and caching

Each build puts its files in a new `flutter-assets-<hash>/` folder, so Cloudflare never serves a mix of old and new files. Older asset folders are replaced by a small script that moves stale pages to the live build. No cache purge is needed. Details: [CLOUDFLARE_CACHE_RULE.md](CLOUDFLARE_CACHE_RULE.md).
