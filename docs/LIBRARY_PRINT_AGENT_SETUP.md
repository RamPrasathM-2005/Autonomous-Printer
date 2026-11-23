# Library print agent and printer setup

_Station observations recorded on 23 November 2026._

**For your existing library Pi, start at Step 1.** It is already registered as `AGENT-LIB-4253FB`, and the college backend accepted its heartbeat during our last SSH session. Its Toshiba queue was paused with **jobs 22 and 23 still waiting**.

The **new-station setup** is at the end. The new **Add Agent** credentials screen and **Rotate token** action become available on the college portal after the updated frontend and backend are deployed together.

## Existing library Pi and Toshiba printer

### 1. Connect the Pi and check the agent

Connect the Pi to the library network where it can reach both `nec.edu.in` and the Toshiba at `172.29.0.63`. On the Pi, run:

```bash
hostname -I
systemctl is-active print-agent cups
curl -fsS http://127.0.0.1:5001/health
```

**Expected:** both services say `active`, and the local health endpoint responds. If you are using SSH from Windows, use the **current Pi IP** shown by `hostname -I`. `10.45.250.145` was its address on the previous Wi-Fi.

In **Admin → Printers → Agents**, find `AGENT-LIB-4253FB`. Check that it shows **Online** and that **Last heartbeat** advances. This confirms the **Pi → college backend** connection.

### 2. Check the Toshiba connection from the Pi

```bash
nc -vz -w 3 172.29.0.63 9100
lpstat -v toshiba-studio2329A
lpstat -p toshiba-studio2329A
lpstat -o toshiba-studio2329A
```

| Check | Expected result |
|---|---|
| `nc` | Connection to port `9100` succeeds |
| `lpstat -v` | `socket://172.29.0.63:9100` |
| `lpstat -p` | Shows whether the queue is enabled or paused |
| `lpstat -o` | Lists waiting jobs so you can review them before resuming |

The Pi already has the **Generic PCL Laser Printer** driver configured on `toshiba-studio2329A`. Use that queue. There is also a separate, misspelled `Toshba-studio2329A` entry. If the port check times out, check the copier’s power, Ethernet connection, and current IP before proceeding.

### 3. Review the waiting jobs, then resume printing

**Enabling the queue can immediately print jobs 22 and 23.** If they are still listed, confirm with library staff that those documents should print. Once the destination and waiting jobs are confirmed, run:

```bash
sudo cupsaccept toshiba-studio2329A
sudo cupsenable toshiba-studio2329A
lpstat -p toshiba-studio2329A
lpstat -o toshiba-studio2329A
```

Watch the copier. If an approved waiting document prints correctly, that verifies physical output. If the queue is empty, send one CUPS test page:

```bash
lp -d toshiba-studio2329A /usr/share/cups/data/testprint
```

### 4. Confirm the printer mapping in Admin

1. Open **Admin → Printers → Agents**.
2. On `AGENT-LIB-4253FB`, open **Actions → Find Printers**.
3. Locate **`toshiba-studio2329A`**. If it says **Mapped**, keep the existing mapping. If it is unregistered, select **Add Printer**.
4. In the **Printers** tab, open the library Toshiba’s **Actions → Edit Configuration**. On the updated Admin page, confirm the **CUPS device URI** is `socket://172.29.0.63:9100`. Save if you corrected it.
5. Wait for the next heartbeat. With the copier reachable and the queue enabled, confirm that the printer becomes available. Then place **one test order through the student portal**, release it at the kiosk, and verify both the printed page and the final order status.

The checkpoints identify where a failure is happening: **fresh heartbeat** confirms pairing, **successful port check** confirms network reachability, **CUPS test page** confirms the queue and driver, and **completed portal order** confirms the full student workflow.

## Setting up a completely new print agent

Use this sequence for a **new Pi** after the Admin update is live.

1. **In Admin**, open **Printers → Agents → Add Agent**. Enter the station name and department. The Pi IP is optional. Save and copy the displayed **`AGENT_ID`**, **`BACKEND_URL`**, and one-time **`AGENT_TOKEN`**. Admin creates the station record and hashes the token automatically.
2. **On the new Pi**, place the project’s `print-agent` directory at `~/print-agent`, including `.env.example`, `requirements.txt`, `scripts`, and `deploy`. From the Pi account, run:

   ```bash
   cd ~/print-agent
   cp -n .env.example .env
   chmod 600 .env
   nano .env
   ```

3. Set these values in `.env`, using the **exact ID and token from Admin**:

   ```dotenv
   ENVIRONMENT=production
   AGENT_ID=<station ID from Admin>
   AGENT_TOKEN=<one-time token from Admin>
   BACKEND_URL=https://nec.edu.in/achuppori/api
   KIOSK_WEB_URL=https://nec.edu.in/achuppori
   MOCK_CUPS=false
   PORT=5001
   ```

4. **Install and start the service** from `~/print-agent`:

   ```bash
   sudo bash scripts/deploy.sh "$(id -un)"
   systemctl is-active print-agent cups
   curl -fsS http://127.0.0.1:5001/health
   ```

5. **Confirm the first heartbeat in Admin.** Then configure the physical printer’s CUPS queue on that Pi, print one local test page, and map the reported queue using **Actions → Find Printers → Add Printer**. [Pi installer](../print-agent/scripts/deploy.sh)

For the **existing library station**, its previous token appeared in the handoff. Once the updated Admin page is deployed, use **Actions → Rotate token** on `AGENT-LIB-4253FB`, replace only `AGENT_TOKEN` in `~/print-agent/.env`, run `sudo systemctl restart print-agent`, and confirm a fresh heartbeat. This preserves the station ID and printer mapping.
