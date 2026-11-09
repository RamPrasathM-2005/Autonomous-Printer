# Print Agent, Printer, and Static IP Configuration Guide

This guide describes the complete procedure for onboarding a new Print Agent, assigning a physical printer with a static IP address, configuring CUPS, pairing the agent with the backend, and verifying connectivity via the Admin Web Portal.

---

## Architecture Overview

```text
Physical Printer (Static IP: 172.17.3.8)
       ^
       | Raw Socket (9100) or IPP (631)
       v
Raspberry Pi Print Agent (Static IP: 172.17.1.183)
  - CUPS Spooler (Queue: HP_Color_Laser_MFP_178_179)
  - FastAPI Print Agent Service (Port 5001)
  - Kiosk Touchscreen UI (Port 5001 / Chromium)
       ^
       | Outbound HTTPS with Device Token
       v
College Production Server (nec.edu.in/achuppori)
  - Apache Reverse Proxy (/achuppori/api/ -> 127.0.0.1:8010)
  - Docker API + MySQL Database
       ^
       | Authenticated Admin Session
       v
Administrator Web Portal (https://nec.edu.in/achuppori/#/admin)
```

The Print Agent initiates all network communication outbound to the central backend. The backend never initiates direct inbound network connections to the Raspberry Pi. This avoids complex inbound firewall or NAT configurations across campus subnets.

---

## Step 1: Assign a Static IP to the Print Agent (Raspberry Pi)

A reliable static IP prevents the agent from changing addresses on DHCP lease expiration.

### Option A: Modern Raspberry Pi OS (NetworkManager via `nmcli`)

1. Find the active Ethernet connection name:
   ```bash
   nmcli connection show
   ```
   Assume the connection name is `Wired connection 1` and interface is `eth0`.

2. Configure static IPv4 parameters:
   ```bash
   sudo nmcli connection modify "Wired connection 1" \
     ipv4.method manual \
     ipv4.addresses 172.17.1.183/22 \
     ipv4.gateway 172.17.0.1 \
     ipv4.dns "172.17.0.10,8.8.8.8"
   ```

3. Reactivate the connection:
   ```bash
   sudo nmcli connection up "Wired connection 1"
   ```

### Option B: Legacy Raspberry Pi OS (`/etc/dhcpcd.conf`)

If using `dhcpcd`:
1. Edit configuration:
   ```bash
   sudo nano /etc/dhcpcd.conf
   ```
2. Append the static configuration block:
   ```ini
   interface eth0
   static ip_address=172.17.1.183/22
   static routers=172.17.0.1
   static domain_name_servers=172.17.0.10 8.8.8.8
   ```
3. Restart networking:
   ```bash
   sudo systemctl restart dhcpcd
   ```

4. Verify local IP and gateway reachability:
   ```bash
   ip addr show eth0
   ping -c 3 172.17.0.1
   ```

---

## Step 2: Assign a Static IP to the Physical Printer

Configure the printer hardware with a static IP outside the dynamic DHCP range (or reserve its MAC address in the campus router).

1. On the printer's physical control panel or its embedded web server (EWS):
   - Access **Network / TCP/IP Settings**.
   - Set **IP Configuration** to **Manual / Static**.
   - Set **IP Address**: e.g., `172.17.3.8`.
   - Set **Subnet Mask**: e.g., `255.255.252.0` (`/22`).
   - Set **Gateway**: e.g., `172.17.0.1`.
2. Verify reachability from the Raspberry Pi:
   ```bash
   ping -c 3 172.17.3.8
   nc -zv 172.17.3.8 9100 || nc -zv 172.17.3.8 631
   ```

---

## Step 3: Configure the CUPS Queue on the Print Agent

Install CUPS on the Raspberry Pi and configure the printer queue:

1. Install CUPS if not already present:
   ```bash
   sudo apt-get update
   sudo apt-get install -y cups cups-client libcups2-dev
   sudo usermod -aG lpadmin pi
   ```

2. Add the printer queue using `lpadmin`:

   * For JetDirect / Socket (Port 9100) (Recommended for stability):
     ```bash
     sudo lpadmin -p HP_LaserJet_Pro -E -v socket://172.17.3.8:9100 -m everywhere
     ```

   * For IPP (Port 631):
     ```bash
     sudo lpadmin -p HP_LaserJet_Pro -E -v ipp://172.17.3.8/ipp/print -m everywhere
     ```

   * If the driver requires a specific PPD file:
     ```bash
     sudo lpadmin -p HP_LaserJet_Pro -E -v socket://172.17.3.8:9100 -P /usr/share/cups/model/hp-laserjet.ppd
     ```

3. Enable and accept jobs for the queue:
   ```bash
   sudo cupsenable HP_LaserJet_Pro
   sudo cupsaccept HP_LaserJet_Pro
   ```

4. Verify the CUPS queue name:
   ```bash
   lpstat -p -d
   ```
   Note the exact queue name (e.g., `HP_LaserJet_Pro`). This must match the name registered in the Admin Portal.

---

## Step 4: Configure the Print Agent Application (`print-agent`)

1. Navigate to the agent directory:
   ```bash
   cd ~/print-agent
   ```

2. Generate a secure 32-character authentication token:
   ```bash
   openssl rand -hex 32
   ```
   Save the output string (e.g., `e4f9b8c72109...`).

3. Edit `~/print-agent/.env`:
   ```ini
   ENVIRONMENT=production
   BACKEND_URL=https://nec.edu.in/achuppori/api
   STATION_ID=AGENT-CSE-47F265
   DEVICE_TOKEN=e4f9b8c72109yourtokenhere32byteslong
   MOCK_CUPS=false
   POLL_INTERVAL=3
   HEARTBEAT_INTERVAL=10
   LOG_LEVEL=INFO
   ```

4. Restart the agent service and verify logs:
   ```bash
   sudo systemctl restart print-agent
   sudo systemctl status print-agent --no-pager
   sudo journalctl -u print-agent -n 30 --no-pager
   ```

---

## Step 5: Register the Print Agent in the Admin Portal

1. Open the college printing web application:
   ```text
   https://nec.edu.in/achuppori/#/admin
   ```
2. Log in using your Administrator credentials.
3. In the sidebar navigation, select **Printers & Stations**.
4. Click on the **Print Agents** tab.
5. Click **Register Print Agent**.
6. Fill in the modal fields:
   * **Station ID:** e.g., `AGENT-CSE-47F265` (Must match `STATION_ID` in the Pi `.env`).
   * **Name:** e.g., `CSE Department Station`.
   * **IP Address:** `172.17.1.183` (Static IP of the Raspberry Pi).
   * **Location:** e.g., `CSE Lab 3, Second Floor`.
   * **Department:** Select `Computer Science and Engineering`.
   * **Device Token:** Paste the 32-character token generated in Step 4.
7. Click **Save Agent**.

The backend hashes the token with SHA-256 and stores it in `print_servers`. Within 10 to 30 seconds, the agent will send an authenticated heartbeat, and its status will turn **ONLINE** (green indicator).

---

## Step 6: Register and Validate the Printer in the Admin Portal

Once the agent is online, register the physical printer attached to it:

1. In the **Printers & Stations** screen, select the **Registered Printers** tab.
2. Click **Add Printer** (top right button).
3. Fill in the printer configuration:
   * **CUPS Printer Name:** Enter the exact queue name configured in CUPS (e.g., `HP_LaserJet_Pro`).
   * **Display Name:** Friendly name for students (e.g., `CSE Main Laser Printer`).
   * **Static IP Address:** The printer's hardware IP (e.g., `172.17.3.8`).
   * **Protocol:** Select `Socket` (Port 9100) or `IPP` (Port 631).
   * **Device URI:** e.g., `socket://172.17.3.8:9100` or `ipp://172.17.3.8/ipp/print`.
   * **Assigned Print Agent:** Select `AGENT-CSE-47F265` from the dropdown list.
   * **Department:** Select the owning department.
   * **Capabilities:** Check `Supports Color` and `Supports Duplex` if applicable.
4. Click **Create Printer**.

### Testing the Printer Connection:
Newly registered printers start in an unverified state.
1. Locate the newly created printer in the table.
2. Click the **Test Connection** button.
3. The central backend instructs the assigned Print Agent to:
   - Check if `HP_LaserJet_Pro` exists in local CUPS and is accepting jobs.
   - Ping and open a TCP socket to `172.17.3.8` on the configured port.
4. When the check succeeds, the printer is automatically activated and marked **ACTIVE** (green status).

---

## Step 7: Alternative Agent Pairing (Direct Server Pairing Script)

If the agent was installed on the Raspberry Pi before being added in the Admin Portal, use the built-in pairing script on the server:

1. Obtain the SHA-256 hash of the device token on the Pi:
   ```bash
   echo -n "e4f9b8c72109yourtokenhere32byteslong" | sha256sum
   ```
2. On the college Ubuntu server inside the deployment directory:
   Update `scripts/pair_college_agent.py` with:
   - `STATION_ID = "AGENT-CSE-47F265"`
   - `ADDRESS = "172.17.1.183"`
   - `TOKEN_SHA256 = "<sha256_hash_here>"`
3. Execute preview:
   ```bash
   sudo bash deploy/docker/achuppori exec -T api python - < scripts/pair_college_agent.py
   ```
4. Apply the pairing:
   ```bash
   sudo bash deploy/docker/achuppori exec -T api python - --apply < scripts/pair_college_agent.py
   ```
5. Check that the station sends an authenticated heartbeat and comes online.

---

## Troubleshooting Checklist

| Issue | Likely Cause | Resolution |
| --- | --- | --- |
| Agent status stays OFFLINE | Token mismatch or firewall | Check `journalctl -u print-agent`. HTTP 401 indicates token hash mismatch. HTTP 403 indicates station ID mismatch. |
| TLS Certificate Error on Pi | Sophos Firewall interception | The campus firewall may be replacing `nec.edu.in` SSL cert. Add institution CA to `/etc/ssl/certs/` and configure `REQUESTS_CA_BUNDLE` in `~/print-agent/.env`. |
| Printer Test Connection Fails | IP unreachable or CUPS name typo | Verify `lpstat -p -d` matches CUPS Printer Name exactly. Verify Pi can reach `172.17.3.8:9100` via `nc -zv`. |
| Station ID Collision | Duplicate station registered | Delete old station registration or assign a unique `STATION_ID` in `~/print-agent/.env`. |
