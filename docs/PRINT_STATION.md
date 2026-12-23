# Achuppori print station | Raspberry Pi production setup

Use one dedicated Raspberry Pi OS **Desktop** station per location. Run commands as its desktop user in Bash. Use sudo only where shown. Start with one or two supervised stations. Test payments still release real paper, and in live mode every order takes real money.

## 1. Prepare the station

Use a trusted network. Connect the display, touch USB cable if needed, and printer. Confirm touch input and orientation in the desktop first. Disconnect unrelated USB printers. Pause student releases at this station and reconcile outstanding jobs in Admin before replacing an install.

```bash
cd "$HOME"
hostname -I
ip -br address
ip route
sudo apt-get update
sudo apt-get install -y git curl cups python3-cups chromium
sudo systemctl enable --now cups
curl -fsS --max-time 15 https://nec.edu.in/achuppori/health
curl -fsS --max-time 15 https://nec.edu.in/achuppori/api/payments/capabilities |
  python3 -c 'import json,sys; m=json.load(sys.stdin).get("paymentMode"); print("Payments:", m); sys.exit(0 if m in ("test","live") else "STOP: payments are not configured")'
```

Stop on errors. Check the backend and worker are healthy. Leave certificate checks enabled. Pi internet access to GitHub, OS package sources and Python packages is required. For a blocked connection, see [campus network recovery](COLLEGE_AGENT_RECOVERY.md).

- The **Pi IP** identifies the station on the LAN for support. DHCP is sufficient. The backend receives outbound HTTPS requests. Leave the kiosk on loopback.
- The **printer IP** comes from its physical configuration page or the network team. Reserve it by MAC address. Do not assign the same address to the Pi. Check the route with `ip route get "$PRINTER_IP"` after setting the variable below.
- The **server URL** is `https://nec.edu.in/achuppori`. Setup supplies the API suffix.

Use a fresh staging directory. Clone as the desktop user so the agent service runs under that account. Git 2.36+ can select just the station directory and repository root files. Verify the full commit against the reviewed revision with a successful Build and test run before running setup.

```bash
git clone --filter=blob:none --sparse --branch main --single-branch https://github.com/RamPrasathM-2005/Autonomous-Printer.git "$HOME/achuppori-next" &&
git -C "$HOME/achuppori-next" sparse-checkout set --cone print-agent &&
git -C "$HOME/achuppori-next" rev-parse HEAD
lpstat -p
lpstat -o
systemctl show print-agent.service -p WorkingDirectory --value
```

On a new Pi with no agent, no queues and no existing `~/achuppori`, skip directly to step 3. An empty printer list or a missing service is expected there. If this is a routine update use step 6 instead of reinstalling.

## 2. Clean reinstall only

This removes **every local CUPS printer** on this dedicated Pi. Record queue names, model, driver, paper sizes, duplex options and IPs before removal. Check `lpoptions -p QUEUE -l` for each queue. Verify the admin station ID and mappings. Never enable a paused queue to clear it. Old jobs can print immediately.

```bash
cd "$HOME"
python3 "$HOME/achuppori-next/print-agent/scripts/retire_station.py"
```

Review the listed paths and queues. Type `RESET` only when all belong to this station. The helper stops the old service, checks the print journal, rejects new submissions, rechecks CUPS and removes its queues. It moves the old agent out of the installation path into a private recovery folder. Supported layouts are `~/print-agent` and `~/achuppori/print-agent` with default storage. Stop for any other layout or custom storage. If the check fails, leave the station paused and resolve pending jobs or undelivered results before retrying. A late job can leave a queue rejecting submissions.

Only after successful retirement, move the remaining dedicated checkout aside. Leave unrelated folders alone.

```bash
(
  set -eu
  cd "$HOME"
  test -d .achuppori-retired
  if test -e achuppori; then
    test -d .achuppori-retired/managed
    test -d achuppori/.git
    test ! -e .achuppori-retired/checkout
    mv -T achuppori .achuppori-retired/checkout
  fi
  lpstat -p
)
```

The printer list should be empty. If printers reappear, check automatic CUPS queue creation before proceeding. Keep the same agent record and rotate its token in **Admin → Printers → Agents**. Never reuse a token on two Pis.

## 3. Install and pair

For a new station, use **Admin → Printers → Agents → Add Agent**. Enter the station ID and token at the prompts. Press Enter for the college URL. The token belongs only in the protected local environment file.

```bash
cd "$HOME" &&
test ! -e achuppori &&
mv -T achuppori-next achuppori &&
sudo bash "$HOME/achuppori/print-agent/achuppori-agent" setup
```

Setup installs CUPS discovery, the PDF sandbox and the systemd service. It configures Chromium autostart. If setup fails after the move, fix the reported problem and rerun only the final setup command.

```bash
achuppori-agent status
curl -fsS http://127.0.0.1:5001/health
curl -fsS http://127.0.0.1:5001/kiosk -o /dev/null
achuppori-agent printers
```

Wait for **Server connected**, simulation false, and an advancing heartbeat in Admin. A healthy local process alone cannot prove pairing. Check `achuppori-agent logs` for a rejected token or network outage. Log out and back in to start the kiosk. Test touch input on the keypad.

## 4. Register each printer

The Pi reads local CUPS queues, discovers advertised IPP devices and sends the list to the backend. The admin screen refreshes every 10 seconds. Network discovery is cached for 30 seconds. The printers command forces a scan. A discovered device requires registration before the agent provisions a queue.

1. In **Admin → Printers → Register Printer**, choose the correct station and match the physical printer to its queue and address. For an existing mapping, check it before adding another record.
2. For a discovered IPP device, save the mapping and wait for the next heartbeats. For USB, verify the local CUPS queue first. If absent, use the desktop printer settings to add the USB device with its model driver.
3. Only for an undiscovered network printer, read its current LAN address and choose **one** driver path.

```bash
read -rp 'Printer IPv4 address: ' PRINTER_IP
ip route get "$PRINTER_IP"
```

For IPP Everywhere at `/ipp/print` use

```bash
sudo achuppori-agent add "$PRINTER_IP"
```

For a confirmed PCL-compatible copier on TCP 9100 use

```bash
sudo achuppori-agent add "$PRINTER_IP" pcl
```

A failed IPP probe does not establish PCL support. Other models require their verified CUPS driver and endpoint. After a manual addition, select the new queue in Admin. An address change requires physical identity verification before remapping. A matching advertised name alone cannot authorize redirection.

## 5. Verify physical output before reopening

```bash
achuppori-agent printers
read -rp 'Exact CUPS queue: ' QUEUE
lpstat -p "$QUEUE"
lpoptions -p "$QUEUE" -l
lpstat -o
```

Confirm no waiting jobs. Compare the reported color, duplex and paper options against the device. A question mark means CUPS did not advertise that capability. Print one test page only with staff present.

```bash
achuppori-agent test "$QUEUE"
lpstat -o
```

Check the actual sheet and correct destination. With the queue empty, disconnect and reconnect the printer and watch Admin report the change. Complete a one-page test-mode order, enter its code at the touchscreen, and confirm exactly one sheet, one completed job and the correct payment record. Reboot and verify automatic kiosk startup, online status and the same queue. Repeat for each location. Keep general access closed until approved.

After successful verification, inspect the private recovery folder. Delete only the retired agent copies below. Keep the rest of the old checkout until local changes have been reviewed.

```bash
(
  set -eu
  cd "$HOME"
  test -d .achuppori-retired && test ! -L .achuppori-retired || exit 1
  systemctl is-active --quiet print-agent
  read -rp 'Permanently delete retired agent files? Type DELETE: ' answer
  test "$answer" = DELETE
  rm -rf -- .achuppori-retired/standalone .achuppori-retired/managed
)
```

## 6. Routine updates

Pause new releases here. Verify `lpstat -o` is empty. Run the following only when a reviewed agent change is on GitHub. No clean reinstall or token rotation is needed.

```bash
sudo achuppori-agent update
achuppori-agent status
achuppori-agent printers
```

The agent skips unrelated commits. After an update check the latest heartbeat and the touchscreen. For diagnostics use `achuppori-agent logs`. After editing station settings use `sudo achuppori-agent restart`. Never post tokens or the environment file in support messages.

## 7. Queue maintenance on an installed Pi

For a test station moving to production, pause new orders and reconcile outstanding jobs in Admin. Check the station and its local queues first.

```bash
achuppori-agent status
achuppori-agent printers
lpstat -o
```

**Change duplex capability for one installed queue.** Use the exact CUPS name. Run one command at a time with the station idle.

```bash
sudo achuppori-agent duplex Toshiba_e-STUDIO_2329A enable
sudo achuppori-agent duplex Toshiba_e-STUDIO_2329A disable
```

Enabling makes two-sided orders available on supported hardware. Single-sided remains the default. The command reads the driver's options, checks a recognized installable duplexer or advertised two-sided support, and refuses an unknown capability. Disabling also blocks two-sided jobs in the agent, even if a driver continues to advertise duplex. Verify Admin after the next heartbeat and test with two pages before enabling customer access. For a monochrome printer, confirm **Colour printer** is off.

**Remove all local queues.** Disable every printer mapped to this station in Admin first. Enabled IPP mappings can recreate queues. Keep the Pi connected to the server. This command is for a dedicated station only.

```bash
sudo achuppori-agent remove-all
```

Review the displayed names. Type `REMOVE` only to delete those queues and their driver settings. The command checks CUPS and the local print journal, pauses the service if running, rejects late submissions, and checks enabled mappings and released jobs on the server. It never cancels jobs or deletes the agent, credentials, order records or Admin mappings. Queue deletion is sequential. After an interruption check `lpstat -v`, `lpstat -a` and `achuppori-agent status` before continuing.

Re-add only the required printers using section 4. Reuse the correct disabled Admin record where possible and verify its address, capabilities and queue name before re-enabling. Nearby devices may still appear as discovered even after their local queue is gone.
