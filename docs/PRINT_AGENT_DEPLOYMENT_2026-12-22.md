# Library print agent deployment | 22 December 2026

Complete record of the Raspberry Pi print agent update, with every command needed to repeat it.
This file can be pasted into ChatGPT or another assistant as a handoff. It contains no passwords or tokens.

## Contents

1. Handoff summary
2. One-line update for next time
3. Remove printer queues, step by step
4. Add the Toshiba queue
5. What was run on 22 December, in order
6. Station settings and token
7. Admin steps
8. Checks and troubleshooting
9. Still to do
10. Rules for an assistant using this file

## 1. Handoff summary

| Item | Value |
|---|---|
| Project | Achuppori (Autonomous Printer), NEC college |
| Repository | `https://github.com/RamPrasathM-2005/Autonomous-Printer.git`, branch `main` |
| Pi | `achuppori@172.29.0.73`, hostname `raspberrypi`, Debian 13, 64-bit |
| Laptop IP on that day | `172.29.0.74` |
| Station | Library Print Agent, `AGENT-LIB-804A4B` |
| Agent folder on the Pi | `/home/achuppori/achuppori/print-agent` |
| Service | `print-agent.service` |
| Station command | `achuppori-agent` (`/usr/local/bin/achuppori-agent`) |
| Backend | `https://nec.edu.in/achuppori/api` |
| Version before | `9d977cc` |
| Version after | `e975783` (One Command Deployment) |
| Printer | Toshiba e-STUDIO 2329A, `172.29.0.72`, port 9100 |
| CUPS queue | `Toshiba_e-STUDIO_2329A` |
| Driver | Generic PCL Laser Printer (`drv:///sample.drv/generpcl.ppd`) |
| Queue defaults | A4, single-sided, duplexer installed |

Results on the day:

- After the reboot, the agent was healthy and connected to the college server. The touchscreen page loaded from the new version.
- The printer connection was losing 25 to 38% of pings. After the cable was replaced, 60 of 60 pings succeeded.
- A test page sent directly from the Pi printed.
- A full website order has not been confirmed yet.

Why PCL and not driverless printing: over IPP, the printer lists PCL, plain text and automatic detection. It does not list PDF, PWG Raster or Apple Raster, which driverless printing needs.

### Scripts

| Script | Purpose | Used on 22 December |
|---|---|---|
| `print-agent/achuppori-agent` | Station command: `setup`, `update`, `status`, `printers`, `add`, `test`, `logs`, `restart` | `restart`, `add`, `printers`, `status` |
| `app/services/parser_selftest.py` | Checks the PDF sandbox without printing | Yes |
| `print-agent/tests/` | Agent tests | Yes: 107 passed, 1 skipped |
| `scripts/tests/` | Release script tests | Yes: 64 passed, 5 skipped |
| `print-agent/scripts/retire_station.py` | Clean reinstall: removes all queues and retires the old agent | No |
| `achuppori-agent setup` | First install or repair | No |
| `achuppori-agent update` | One-line update from GitHub | Not yet. Use it next time |

## 2. One-line update for next time

First, push the tested changes from the laptop:

```powershell
git push origin main
```

Then run this on the Pi:

```bash
sudo achuppori-agent update && achuppori-agent status
```

**Will it work?** It should. On 22 December the Pi was left on `e975783` with no local file changes, which this command requires. The command itself has not been run on this Pi yet, so watch the first run.

What it does:

1. Fetches `main` from GitHub. If nothing in `print-agent/` changed, it stops there.
2. Stops if the Pi has local code changes or waiting print jobs.
3. Stops the service, updates the code and installs the required Python packages.
4. Runs the PDF sandbox self-test, restarts the service and waits for it to become healthy.
5. If a step after the code update fails, it goes back to the previous version.

It keeps `.env`, the token, the print records and the CUPS queues. It does not add, remove or rename printers.

If the touchscreen files changed, restart the Pi afterwards:

```bash
sudo reboot
```

If the update says `local changes block the update`, look at them first:

```bash
git -C ~/achuppori status --short
git -C ~/achuppori diff
```

Only if those changes are not needed, make the Pi match GitHub. This permanently discards code edits made on the Pi:

```bash
git -C ~/achuppori fetch origin main && git -C ~/achuppori reset --hard origin/main && sudo achuppori-agent restart
```

`reset --hard` does not install Python packages. If `requirements.txt` changed, run `sudo achuppori-agent setup` afterwards.

## 3. Remove printer queues, step by step

Run these on the Pi. Removing a queue does not affect the agent or its token.

**Step 1. Pause the printer in Admin.** Go to **Printers**, edit the printer, turn **Printer Enabled** off and save. This stops new orders during the change.

**Step 2. List the queues.**

```bash
lpstat -v
lpstat -p
```

**Step 3. Check for waiting jobs.** No output means there are none.

```bash
lpstat -o
```

**Step 4. If jobs are waiting, decide what to do with them.** They may be paid orders, so check them in Admin first. This permanently cancels every job in one queue:

```bash
sudo cancel -a QUEUE_NAME
```

**Step 5. Stop the queue from accepting new jobs.**

```bash
sudo cupsreject QUEUE_NAME
```

**Step 6. Check again, then remove the queue.**

```bash
lpstat -o
sudo lpadmin -x QUEUE_NAME
```

For the Toshiba, the last command is:

```bash
sudo lpadmin -x Toshiba_e-STUDIO_2329A
```

**Step 7. Confirm that it is gone.**

```bash
lpstat -v
achuppori-agent printers
```

`lpstat: No destinations added.` means there are no queues left.

**Step 8. Update Admin.** Delete the printer there. If it has print history, the server refuses, so leave it disabled instead.

### Remove every queue

From agent `3a75b2f`, use the built-in command. It also checks the print records, the server's printer mappings and released jobs, and it asks before deleting:

```bash
sudo achuppori-agent remove-all
```

Only on an older agent, use this block. It makes fewer checks:

It stops without removing anything if CUPS is not running or any job is waiting:

```bash
(
  export LC_ALL=C
  lpstat -r | grep -q 'is running' || { echo 'STOP: CUPS is not running'; exit 1; }
  jobs=$(lpstat -o) || { echo 'STOP: cannot read jobs'; exit 1; }
  [ -z "$jobs" ] || { echo "$jobs"; echo 'STOP: jobs are waiting'; exit 1; }
  lpstat -v 2>/dev/null | sed -n 's/^device for \([^:]*\):.*/\1/p' | while read -r q; do
    sudo lpadmin -x "$q" </dev/null && echo "Removed $q"
  done
  lpstat -v
)
```

### Good to know

- `lpadmin: The printer or class does not exist` means the queue is already gone.
- A printer shown as `DISCOVERED` is not a queue. It was found on the network and needs no removal.
- CUPS can briefly create a queue for a network printer by itself. `Canon_iR_C3326` appeared and disappeared this way.
- If a printer is still registered in Admin and advertises itself on the network, the agent can create its queue again. Remove or disable it in Admin first.

## 4. Add the Toshiba queue

One command creates the queue with its name, driver, A4 and duplexer:

```bash
sudo lpadmin -p Toshiba_e-STUDIO_2329A -E -v socket://172.29.0.72:9100 -m drv:///sample.drv/generpcl.ppd -D "Toshiba e-STUDIO 2329A" -L "Library" -o printer-is-shared=false -o PageSize=A4 -o Option1=True -o Duplex=None
```

| Part | Meaning |
|---|---|
| `-p` | Queue name; no spaces |
| `-E` after `-p` | Enable the queue and accept jobs |
| `-v` | Printer address |
| `-m` | Driver |
| `-D`, `-L` | Readable name and location |
| `PageSize=A4` | Default paper size |
| `Option1=True` | The printer has a duplexer |
| `Duplex=None` | Single-sided unless the order asks for double-sided |

`Printer drivers are deprecated` is a warning. The queue is still created.

Check it:

```bash
lpstat -v
lpoptions -p Toshiba_e-STUDIO_2329A -l
achuppori-agent printers
```

Print one double-sided test. This uses paper:

```bash
seq 1 100 | lp -d Toshiba_e-STUDIO_2329A -o Duplex=DuplexNoTumble
```

The built-in alternative, `sudo achuppori-agent add 172.29.0.72 pcl`, names the queue `Printer_172_29_0_72` and does not set A4 or the duplexer. From agent `3a75b2f`, turn the duplexer on or off with `sudo achuppori-agent duplex QUEUE enable` or `disable`.

## 5. What was run on 22 December, in order

This is a record, not a script to run again. Use sections 2 to 4 for that. Long inspection commands are shortened to their important parts.

### 5.1 Checks on the laptop

```bash
git fetch origin
git status -sb
git diff --stat origin/main -- print-agent
cd print-agent && python -m pytest -q tests
bash -n achuppori-agent
```

Ports 22 on the Pi and 80, 515, 631 and 9100 on the printer were open.

### 5.2 SSH key login

The key was created on the laptop, in Git Bash:

```bash
ssh-keygen -q -t ed25519 -N '' -C achuppori-pi-laptop -f ~/.ssh/achuppori_pi
```

The public half was then added on the Pi:

```bash
mkdir -p -m 700 ~/.ssh && echo 'CONTENTS_OF_achuppori_pi.pub' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && echo KEY_INSTALLED
```

Log in from the laptop with:

```powershell
ssh -i "$HOME\.ssh\achuppori_pi" achuppori@172.29.0.73
```

### 5.3 Pi checks before the change

```bash
systemctl show print-agent.service -p ActiveState -p User -p WorkingDirectory
lpstat -r
lpstat -v
lpstat -o
curl -sS http://127.0.0.1:5001/health
git -C ~/achuppori log -1 --oneline
ipptool -T 8 -tv ipp://172.29.0.72/ipp/print get-printer-attributes.test
```

There were already no printer queues, no waiting jobs and no unsent results in the live agent.

### 5.4 Agent files copied from the laptop

The new version was not on GitHub yet, so it was copied over SSH. Future updates do not need this step.

On the laptop, in Git Bash from the repository folder:

```bash
git ls-files -co --exclude-standard print-agent | sort > files.txt
tar --owner=0 --group=0 -czf agent.tgz -T files.txt
sha256sum agent.tgz
ssh -i ~/.ssh/achuppori_pi achuppori@172.29.0.73 'D=$(ls -d ~/.agent-stage.*); cat > $D/agent.tgz; sha256sum $D/agent.tgz; tar -xzf $D/agent.tgz -C $D/new' < agent.tgz
```

The first upload sent nothing because the `< agent.tgz` part was missing. It timed out without touching the live agent, and the second upload matched the checksum.

On the Pi, from the staged `print-agent` folder:

```bash
A=~/achuppori/print-agent
bash -n achuppori-agent
$A/venv/bin/python -m app.services.parser_selftest

# Convert Windows line endings
CR=$(printf '\r')
grep -rlI "$CR" . | while read -r f; do sed -i 's/\r$//' "$f"; done

# Back up the installed agent, then copy the new files over it
mkdir -m 700 ~/achuppori-backup-20261222
tar -czf ~/achuppori-backup-20261222/print-agent-before.tgz --exclude=venv -C ~/achuppori print-agent
cp -r ./. $A/
chmod 755 $A/achuppori-agent
```

The checksum of `.env` was the same before and after. The installed files matched the staged copy.

### 5.5 Restart and first printer queue

```bash
sudo achuppori-agent restart && sudo achuppori-agent add 172.29.0.72 pcl
/usr/sbin/lpadmin -p Printer_172_29_0_72 -o PageSize=A4
```

### 5.6 Old copies deleted

These were inspected and approved before deletion. This cannot be undone.

```bash
rm -rf --one-file-system -- /home/achuppori/print-agent-retired-before-002
rm -rf --one-file-system -- /home/achuppori/Autonomous-Printer
rm -rf --one-file-system -- /home/achuppori/achuppori-backup-20261222
```

The first folder held one result that was never sent: job `job_6dd9100dc081`, status `FAILED`, from the old station `AGENT-LIB-4253FB`.

### 5.7 Queue renamed to the printer model

The new queue was created and checked before the old one was removed:

```bash
/usr/sbin/lpadmin -h /run/cups/cups.sock -p Toshiba_e-STUDIO_2329A -E -v socket://172.29.0.72:9100 -m drv:///sample.drv/generpcl.ppd -D "Toshiba e-STUDIO 2329A" -L "Library" -o printer-is-shared=false -o PageSize=A4
/usr/sbin/lpadmin -h /run/cups/cups.sock -x Printer_172_29_0_72
```

### 5.8 GitHub push and Pi sync

Suggested laptop commands; the pushed commit is `e975783`, One Command Deployment:

```powershell
git commit -m "MESSAGE"
git push origin main
```

On the Pi:

```bash
git -C ~/achuppori fetch origin main && git -C ~/achuppori reset --hard origin/main && sudo achuppori-agent restart
sudo reboot
```

### 5.9 Connection test and double-sided printing

Run on the Pi after the cable was replaced:

```bash
ping -i 0.5 -c 60 172.29.0.72 | tail -2 &&
sudo lpadmin -p Toshiba_e-STUDIO_2329A -o Option1=True -o Duplex=None &&
lpoptions -p Toshiba_e-STUDIO_2329A -l | grep -i duplex &&
sudo achuppori-agent restart &&
achuppori-agent printers &&
seq 1 100 | lp -d Toshiba_e-STUDIO_2329A -o Duplex=DuplexNoTumble
```

## 6. Station settings and token

The settings are in `/home/achuppori/achuppori/print-agent/.env`. The file is private and is not on GitHub. The existing station ID and token were kept, and the token was not rotated.

```text
ENVIRONMENT=production
AGENT_ID=AGENT-LIB-804A4B
AGENT_TOKEN=<private>
BACKEND_URL=https://nec.edu.in/achuppori/api
KIOSK_WEB_URL=https://nec.edu.in/achuppori
MOCK_CUPS=false
CUPS_SERVER=localhost
PRINTER_NAME=
HOST=127.0.0.1
PORT=5001
STORAGE_ROOT=./storage
LOG_DIR=./logs
```

Rotate the token only if it leaks or the Pi is replaced. The old token stops working, so the station stays offline until the new one is saved:

1. In **Admin → Printers → Agents → ⋯**, choose **Rotate token** and copy the new token.
2. On the Pi, replace only the `AGENT_TOKEN` value, then restart:

```bash
nano ~/achuppori/print-agent/.env
sudo achuppori-agent restart
```

## 7. Admin steps

1. **Printers → Agents → ⋯ → Find Printers → Add Printer** next to Toshiba e-STUDIO 2329A.
2. Department: **Library**. Location: **Library Ground floor**.
3. Edit the printer: **Printer Enabled** on, **Colour printer** off, **Double-sided** on. Save.

Do not delete `AGENT-LIB-804A4B`. It is the live station.

Keep **Colour printer** off. The Pi uses a black-and-white driver, and the 2329A is believed to be a black-and-white model. The printer did not report its colour support, so check the toner: one black cartridge confirms it.

## 8. Checks and troubleshooting

```bash
achuppori-agent status
achuppori-agent printers
curl -fsS http://127.0.0.1:5001/health
systemctl is-active print-agent cups
lpstat -o
achuppori-agent logs
```

A healthy station shows `"status":"healthy"` and `"backend":"connected"`. Press Ctrl+C to leave the logs. After a reboot, allow about a minute before checking.

| Problem | What to do |
|---|---|
| Printer changes between `READY` and `OFFLINE` | Run `ping -i 0.5 -c 60 172.29.0.72`. If replies are lost, check the cable and switch port |
| Agent not answering | `sudo achuppori-agent restart`, then `achuppori-agent logs` |
| Server not connected | Check the internet connection, then the token in `.env` |
| Update says jobs are waiting | Check them in Admin, then finish or cancel them |
| Laptop cannot reach the Pi | Check that both are on the same network, then run `hostname -I` on the Pi |
| Double-sided prints on two sheets | Turn it off with `sudo lpadmin -p Toshiba_e-STUDIO_2329A -o Option1=False -o Duplex=None`, and turn it off in Admin |

## 9. Still to do

- Save the printer settings in Admin.
- Confirm the toner type.
- Place a one-page black-and-white order and a two-page double-sided order. Release both at the touchscreen and check that they show **Completed**.
- Ask the network team to reserve `172.29.0.72` for the printer and `172.29.0.73` for the Pi.
- If job `job_6dd9100dc081` was a real paid order, check whether it needs a refund.

## 10. Rules for an assistant using this file

- Do not ask for passwords or the agent token in chat.
- Check `lpstat -o` before removing or changing a queue. Waiting jobs may be paid orders.
- Do not delete the agent, rotate the token or remove `.env` during a normal update.
- Use `sudo achuppori-agent update` for routine updates. Do not reinstall.
- Ask before deleting anything, cancelling jobs or printing test pages.
- Check IP addresses first, because they may have changed.
- The college server is deployed separately. See `docs/DEPLOYMENT.md`.
