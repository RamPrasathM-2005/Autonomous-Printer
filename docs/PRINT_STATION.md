# Print station (Raspberry Pi)

Each department has a Raspberry Pi with a touchscreen next to its printers. The Pi runs the print agent: it reports every printer's live status to the server, downloads paid jobs when a student enters their code on the touchscreen, and prints them through CUPS.

One command manages the station: `achuppori-agent`.

```text
Server (nec.edu.in)  ◄──── HTTPS, every 10 s ────  Pi: print agent ──► CUPS ──► printers (network or USB)
                          heartbeat + printer list       │
                          released jobs                  └── touchscreen kiosk (http://127.0.0.1:5001/kiosk)
```

The Pi only makes outgoing HTTPS requests. Nothing on the server connects to the Pi, and the agent listens only on `127.0.0.1`.

## Set up a station

1. In the admin console open **Printers > Agents > Add Agent**. Copy the station ID and the token (the token is shown once).
2. On the Pi (Raspberry Pi OS with desktop, logged in as the normal user, not root):

```bash
git clone https://github.com/RamPrasathM-2005/Autonomous-Printer.git ~/achuppori
sudo bash ~/achuppori/print-agent/achuppori-agent setup
```

Setup asks for the station ID, the token and the server address (press Enter for `https://nec.edu.in/achuppori`). It installs CUPS and printer discovery, the agent service and the touchscreen kiosk, then prints the station status.

### A Pi that already runs the old agent

The same two commands take over an older install (for example `~/print-agent`). The station keeps its ID, token, CUPS queues and unsent print results. The old agent keeps working until the new one is ready. If a download fails or the new agent does not start, the old one stays in use.

Setup stops if print jobs are waiting in CUPS. Check them with `lpstat -o` before you finish or cancel them. On the library Pi, enabling the Toshiba queue prints the waiting jobs at once ([LIBRARY_PRINT_AGENT_SETUP.md](LIBRARY_PRINT_AGENT_SETUP.md)).

Check the Pi can download first:

```bash
curl -sSI https://github.com | head -1
curl -sSI https://pypi.org/simple/ | head -1
curl -sSI https://www.piwheels.org/simple/ | head -1
```

A certificate error means the campus firewall is inspecting HTTPS. This has happened on a college Pi before. Ask the network team to exempt the Pi, or use their verified CA certificate as described in [COLLEGE_AGENT_RECOVERY.md](COLLEGE_AGENT_RECOVERY.md). Do not turn certificate checks off.

3. Reboot or log out and in to start the kiosk on the touchscreen.

## Add printers

Network printers that advertise themselves (IPP Everywhere / AirPrint, almost every printer from the last ten years) appear on their own:

```bash
achuppori-agent printers
```

To register one, open **Printers > Register Printer** in the admin console and choose the station: its printers are listed with their status. Pick the printer, set the department, and save. The station creates its CUPS queue within a minute.

A printer that is not found automatically:

```bash
sudo achuppori-agent add 192.168.1.50
```

If the printer supports IPP, the station uses it. Otherwise it uses port 9100 with the generic PCL driver, which suits most office copiers such as the library Toshiba. Print a test page before students use it.

USB printers are added by CUPS when plugged in and then appear in the list the same way.

### Addresses

Printers found automatically are followed when their address changes: if the router gives the printer a new address, the station moves its queue to the new address and the server record updates with it. Printers added by address (`add`) cannot be followed; reserve their address on the router (DHCP reservation).

## Daily commands

```bash
achuppori-agent status           # service, server connection, every printer with its live status
achuppori-agent printers
achuppori-agent test <queue>     # CUPS test page
achuppori-agent logs
sudo achuppori-agent restart
sudo achuppori-agent update      # latest code from GitHub; returns to the previous version if it fails
```

`update` refuses to run while a job is printing.

## Live status in the admin console

Every heartbeat carries all of the station's printers with their state (Ready, Busy, Out of paper, Paper jam, Door open, Offline, Stopped) and colour and duplex support. The admin Printers page refreshes every 10 seconds. A station that stops sending heartbeats for two minutes is shown offline, and its printers stop accepting new orders.

## Files on the Pi

| Item | Location |
|---|---|
| Code | `~/achuppori` (agent in `~/achuppori/print-agent`) |
| Station ID and token | `~/achuppori/print-agent/.env` (0600) |
| Unsent print results | `~/achuppori/print-agent/storage/agent-journal.sqlite3` |
| Service | `print-agent.service` (`journalctl -u print-agent`) |
| Kiosk | `~/.config/autostart/kiosk.desktop` → `deploy/kiosk/kiosk-session.sh` |

If a station's token leaks, rotate it in the admin console (**Printers > Agents**, row menu, **Rotate token**), then run `sudo nano ~/achuppori/print-agent/.env`, replace `AGENT_TOKEN` and run `sudo achuppori-agent restart`.
