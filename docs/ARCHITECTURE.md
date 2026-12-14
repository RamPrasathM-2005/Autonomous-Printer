# Architecture

```text
 Student phone / browser                Admin console (same web app, /#/admin)
          │ HTTPS                                 │ HTTPS
          ▼                                       ▼
 Cloudflare ──► Apache on nec.edu.in  (/achuppori/ → website files, /achuppori/api → 127.0.0.1:8010)
                       │
          ┌────────────┴─────────────┐
          ▼                          ▼
   API container (FastAPI)    Worker container ──────────► Razorpay (payments, refunds, settlements)
          │                          │                    ► SMTP (codes, receipts, reports)
          └──────────► MySQL ◄───────┘
                       Document storage /var/lib/achuppori/storage
          ▲
          │ HTTPS, outgoing only: heartbeat + printer list every 10 s, released jobs, job status
 Raspberry Pi station (print agent + touchscreen kiosk) ──► CUPS ──► printers
```

## Parts

| Part | Code | Runs as |
|---|---|---|
| Web and Android app | `frontend/` (Flutter) | Static files under Apache; signed APK under `downloads/` |
| API | `backend/app` (FastAPI) | Docker container `api`, one process, `127.0.0.1:8010` |
| Worker | `backend/app/worker.py` | Docker container `worker`, same image |
| Print agent | `print-agent/` (Flask, CUPS) | `print-agent.service` on each Pi, `127.0.0.1:5001` |
| Server command | `deploy/server/achuppori` | `/usr/local/bin/achuppori` |
| Station command | `print-agent/achuppori-agent` | `/usr/local/bin/achuppori-agent` |

## A print, end to end

1. **Upload.** The document is checked (type, size, pages, no scripts or embedded files) in a sandboxed parser and stored with its SHA-256.
2. **Order.** The student picks pages, copies, colour and a station. The server prices it from the department's rates.
3. **Pay.** Razorpay checkout; the server verifies signature and capture with Razorpay before anything else happens ([PAYMENTS.md](PAYMENTS.md)).
4. **Code.** The order gets a release code tied to one printer, stored encrypted with a keyed lookup digest, and emailed.
5. **Release.** At the station the student types the code on the touchscreen. The agent sends it to the server, which checks it belongs to this station and printer.
6. **Print.** The agent downloads the document, verifies its hash, prepares the pages and submits to CUPS. It reports progress and the final page count.
7. **Finish.** Printed documents are deleted two hours later. A failed print is refunded for the pages not printed.

## Worker

Every 15 seconds: confirm unresolved payments, send queued emails, refund paid orders not printed within 7 days, retry and confirm refunds, delete expired documents. Each pass writes a heartbeat; `/health` reports 503 if a pass fails or stops. Settlement downloads for reconciliation run on their own thread (hourly, or on request) so they never delay payments.

## Station and printers

The agent reports every CUPS queue with its live state, plus printers found on the network that have no queue yet. Admins register a printer from that list; the agent then creates the queue. Queues created from discovery follow the printer to a new DHCP address. A station silent for 120 seconds is offline and its printers stop taking orders. Details: [PRINT_STATION.md](PRINT_STATION.md).

## Data

MySQL holds users, departments, orders, payments, refunds, print jobs, encrypted release codes, settlements, audit logs and rate-limit counters. Schema changes are additive (`python -m app.db.migrate` adds tables and columns), which is what lets an update roll back without restoring data. Secrets and keys live only in `/etc/achuppori` on the server.

## Releases

GitHub `main` is the source of truth. `sudo achuppori update` builds a release on the server, backs up, migrates, switches and verifies ([DEPLOYMENT.md](DEPLOYMENT.md)). Stations update with `sudo achuppori-agent update`. Website files are content-hashed per build, so Cloudflare and browsers never mix versions.

Security design and operations: [SECURITY.md](SECURITY.md), [SECURITY_OPERATIONS.md](SECURITY_OPERATIONS.md).
