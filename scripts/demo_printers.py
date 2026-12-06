"""Demo print stations with simulated printers, for manual testing on a development machine.

    python scripts/demo_printers.py up [--backend http://127.0.0.1:8000/api]
        Adds the demo departments, stations and printers, then runs one simulated
        print agent per station until Ctrl+C. Station keypads: http://127.0.0.1:51xx/kiosk
    python scripts/demo_printers.py status
        Lists the demo stations, printers, states and job outcomes.
    python scripts/demo_printers.py set <PRINTER> [state=...] [outcome=...]
        Changes a printer while `up` is running; agents pick it up within one heartbeat.
        States: ready, offline, out_of_paper, paper_low, toner_low, toner_empty, paper_jam, cover_open.
        Outcomes: completed, failed (no pages out), failed_after:N, out_of_paper.
    python scripts/demo_printers.py down
        Removes every demo department, station, printer and the orders placed on them.

Nothing here changes application code: the simulated printers are patched into each
agent process at start-up. Refuses to run against a production environment.
"""
import argparse
import json
import os
import secrets
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BACKEND = ROOT / "backend"
AGENT = ROOT / "print-agent"
STATE_DIR = ROOT / ".runtime" / "demo"
CONTROL = STATE_DIR / "control.json"
PREFIX = "DEMO-"

# station id, department (code, name), station name, agent port (None = agent not running),
# station status, printers: (queue, label, colour, duplex, state, outcome)
STATES = ("ready", "offline", "out_of_paper", "paper_low", "toner_low", "toner_empty", "paper_jam", "cover_open")

SCENARIOS = [
    ("DEMO-STATION-1", ("DEMO-1", "Demo 1 - B&W and colour printers"), "Demo 1 station", 5101, "ONLINE", [
        ("DEMO1_BW_DOUBLE", "B&W double-sided", False, True, "ready", "completed"),
        ("DEMO1_BW_SINGLE", "B&W single-sided", False, False, "ready", "completed"),
        ("DEMO1_COLOUR", "Colour single-sided", True, False, "ready", "completed"),
    ]),
    ("DEMO-STATION-2", ("DEMO-2", "Demo 2 - B&W only"), "Demo 2 station A", 5102, "ONLINE", [
        ("DEMO2_BW", "B&W double-sided", False, True, "ready", "completed"),
    ]),
    ("DEMO-STATION-2B", ("DEMO-2", "Demo 2 - B&W only"), "Demo 2 station B (offline)", None, "OFFLINE", [
        ("DEMO2B_BW", "B&W double-sided", False, True, "ready", "completed"),
    ]),
    ("DEMO-STATION-3", ("DEMO-3", "Demo 3 - Colour only"), "Demo 3 station", 5103, "ONLINE", [
        ("DEMO3_COLOUR", "Colour double-sided", True, True, "ready", "completed"),
    ]),
    ("DEMO-STATION-4", ("DEMO-4", "Demo 4 - Single-sided only"), "Demo 4 station", 5104, "ONLINE", [
        ("DEMO4_BW", "B&W single-sided", False, False, "ready", "completed"),
    ]),
    ("DEMO-STATION-5", ("DEMO-5", "Demo 5 - Printer offline"), "Demo 5 station", 5105, "ONLINE", [
        ("DEMO5_BW", "B&W double-sided", False, True, "offline", "completed"),
    ]),
    ("DEMO-STATION-6", ("DEMO-6", "Demo 6 - Stops after 3 pages"), "Demo 6 station", 5106, "ONLINE", [
        ("DEMO6_BW", "B&W double-sided", False, True, "ready", "failed_after:3"),
    ]),
    ("DEMO-STATION-7", ("DEMO-7", "Demo 7 - Fails before printing"), "Demo 7 station", 5107, "ONLINE", [
        ("DEMO7_BW", "B&W double-sided", False, True, "ready", "failed"),
    ]),
    ("DEMO-STATION-8", ("DEMO-8", "Demo 8 - Paper runs out"), "Demo 8 station", 5108, "ONLINE", [
        ("DEMO8_BW", "B&W double-sided", False, True, "ready", "out_of_paper"),
    ]),
    ("DEMO-STATION-9", ("DEMO-9", "Demo 9 - Station under maintenance"), "Demo 9 station", 5109, "MAINTENANCE", [
        ("DEMO9_BW", "B&W double-sided", False, True, "ready", "completed"),
    ]),
]

# Runs inside each agent process: replaces printer discovery and job monitoring with
# the printers described in the control file, then starts the normal agent.
AGENT_WRAPPER = r'''
import json, os, time
from pathlib import Path
from app.services import cups_service as module
from app.services import printer_problems
from app.services.printer_monitor import PrinterMonitor

CONTROL = Path(os.environ["DEMO_CONTROL"])
STATION = os.environ["AGENT_ID"]
PRINTED = {}
# Demo state -> (heartbeat status, CUPS printer-state-reasons as a real queue reports them)
STATES = {
    "ready": ("READY", ["none"]),
    "offline": ("OFFLINE", ["offline-error"]),
    "out_of_paper": ("OUT_OF_PAPER", ["media-empty-error", "media-needed"]),
    "paper_low": ("READY", ["media-low-warning"]),
    "toner_low": ("READY", ["marker-supply-low-warning"]),
    "toner_empty": ("ERROR", ["toner-empty-error"]),
    "paper_jam": ("ERROR", ["media-jam-error"]),
    "cover_open": ("ERROR", ["cover-open-error"]),
}

def printers():
    return json.loads(CONTROL.read_text())["stations"][STATION]["printers"]

def detected(self, force=False):
    out = []
    for port, p in enumerate(printers(), start=9100):
        state = STATES.get(p["state"], (p["state"].upper(), []))[0]
        out.append({"cups_printer_name": p["queue"], "device_uri": f"socket://127.0.0.1:{port}",
                    "ip_address": "127.0.0.1", "status": state, "jobs": 0,
                    "diagnostic": ", ".join(STATES.get(p["state"], (state, []))[1]),
                    "supports_color": p["colour"], "supports_duplex": p["duplex"]})
    return out

def station_status(self):
    states = [printer["status"] for printer in detected(None)]
    state = next((value for value in states if value in ("READY", "BUSY")), states[0] if states else "OFFLINE")
    paper = "OUT_OF_PAPER" if state == "OUT_OF_PAPER" else "AVAILABLE" if state in ("READY", "BUSY") else "UNKNOWN"
    return state, paper

def monitor(self, cups_job_id, on_status_callback=None, target_printer=None):
    time.sleep(4)
    match = [p for p in printers() if p["queue"].lower() == str(target_printer or "").lower()]
    outcome = match[0]["outcome"].lower() if match else "completed"
    if outcome.startswith("failed_after:"):
        PRINTED[cups_job_id] = int(outcome.split(":", 1)[1])
        return "FAILED"
    if outcome == "failed":
        PRINTED[cups_job_id] = 0
        return "FAILED"
    if outcome == "out_of_paper":
        if on_status_callback:
            on_status_callback(status="PRINTING", error_code="OUT_OF_PAPER", message="Load paper to continue printing.")
        return "OUT_OF_PAPER"
    return "COMPLETED"

def pages(self, cups_job_id):
    return PRINTED.get(cups_job_id)

def problem_attributes(self):
    out = []
    for port, p in enumerate(printers(), start=9100):
        reasons = STATES.get(p["state"], ("", ["none"]))[1]
        out.append((p["queue"], {"printer-info": p["label"], "printer-state": 3,
                                 "printer-state-reasons": reasons,
                                 "device-uri": f"socket://127.0.0.1:{port}"}))
    return out

PrinterMonitor.get_printer_status = station_status
module.CupsService.get_detected_printers = detected
module.CupsService.monitor_job = monitor
module.CupsService.pages_completed = pages
module.CupsService.is_printer_out_of_paper = lambda self, printer_name=None: False
printer_problems.PrinterProblemService.read_printers = problem_attributes

from app.main import run_agent
run_agent()
'''


def backend_session():
    os.chdir(BACKEND)
    sys.path.insert(0, str(BACKEND))
    from app.config.settings import settings
    if str(getattr(settings, "ENVIRONMENT", "")).lower() in {"production", "prod"}:
        raise SystemExit("Demo stations are for development only.")
    from app.config.database import SessionLocal
    return SessionLocal()


def load_control():
    return json.loads(CONTROL.read_text()) if CONTROL.exists() else {"stations": {}}


def save_control(data):
    STATE_DIR.mkdir(parents=True, exist_ok=True)
    CONTROL.write_text(json.dumps(data, indent=2))


def seed():
    db = backend_session()
    from app.config.security import hash_token
    from app.db.models.department import Department
    from app.db.models.print_server import PrintServer, PrintServerStatus
    from app.db.models.printer import Printer
    now = datetime.now(timezone.utc)
    control = {"stations": {}}
    try:
        for station_id, (code, dept_name), name, port, status, printers in SCENARIOS:
            dept = db.query(Department).filter(Department.code == code).first()
            if not dept:
                dept = Department(code=code, name=dept_name, description="Demo")
                db.add(dept)
                db.flush()
            token = secrets.token_urlsafe(32)
            server = db.get(PrintServer, station_id)
            if not server:
                server = PrintServer(id=station_id, name=name, location="Demo", device_token_hash=hash_token(token))
                db.add(server)
            server.name, server.department_id, server.is_enabled = name, dept.id, True
            server.device_token_hash = hash_token(token)
            server.status = PrintServerStatus(status)
            if port is None:
                server.last_heartbeat = None
            entries = []
            for index, (queue, label, colour, duplex, state, outcome) in enumerate(printers, start=1):
                printer_id = f"{station_id}-P{index}"
                printer = db.get(Printer, printer_id)
                if not printer:
                    printer = Printer(id=printer_id, server_id=station_id, cups_printer_name=queue, display_name=label)
                    db.add(printer)
                printer.display_name, printer.department_id = label, dept.id
                printer.supports_color, printer.supports_duplex = colour, duplex
                printer.is_enabled, printer.is_active = True, True
                printer.test_status, printer.last_tested_at = "SUCCESS", now
                printer.printer_status = state.upper()
                printer.device_uri = f"socket://127.0.0.1:{9099 + index}"
                printer.has_mismatch, printer.mismatch_details = False, None
                entries.append({"queue": queue, "label": label, "colour": colour, "duplex": duplex,
                                "state": state, "outcome": outcome})
            control["stations"][station_id] = {"name": name, "department": dept_name, "port": port,
                                               "token": token, "printers": entries}
        db.commit()
    finally:
        db.close()
    save_control(control)
    return control


def up(backend_url):
    control = seed()
    python = ROOT / ".venv" / ("Scripts/python.exe" if os.name == "nt" else "bin/python")
    children = []
    try:
        for station_id, station in control["stations"].items():
            if not station["port"]:
                continue
            data = STATE_DIR / station_id
            env = {**os.environ, "AGENT_ID": station_id, "AGENT_TOKEN": station["token"],
                   "INTERNAL_AGENT_TOKEN": station["token"], "PORT": str(station["port"]),
                   "HOST": "127.0.0.1", "MOCK_CUPS": "true", "PRINTER_NAME": "", "MOCK_PRINTERS": "",
                   "ENVIRONMENT": "development", "BACKEND_URL": backend_url,
                   "STORAGE_ROOT": str(data / "storage"), "LOG_DIR": str(data / "logs"),
                   "DEMO_CONTROL": str(CONTROL)}
            data.mkdir(parents=True, exist_ok=True)
            log = (data / "agent.log").open("w")
            children.append((station_id, subprocess.Popen([str(python), "-u", "-c", AGENT_WRAPPER], cwd=AGENT,
                                                          env=env, stdout=log, stderr=subprocess.STDOUT), log))
        print_status(control)
        print("Demo agents running. Ctrl+C to stop them.", flush=True)
        while True:
            for station_id, child, _ in children:
                if child.poll() is not None:
                    raise SystemExit(f"{station_id} agent stopped. See {STATE_DIR / station_id / 'agent.log'}")
            time.sleep(2)
    except KeyboardInterrupt:
        pass
    finally:
        for _, child, log in children:
            child.terminate()
            try:
                child.wait(10)
            except subprocess.TimeoutExpired:
                child.kill()
            log.close()


def print_status(control=None):
    control = control or load_control()
    if not control["stations"]:
        print("No demo stations. Run: python scripts/demo_printers.py up")
        return
    for station_id, s in control["stations"].items():
        keypad = f"http://127.0.0.1:{s['port']}/kiosk" if s["port"] else "agent not running"
        print(f"{s['department']}\n  {s['name']} ({station_id})  keypad: {keypad}")
        for p in s["printers"]:
            kind = "colour" if p["colour"] else "B&W"
            sides = "double-sided" if p["duplex"] else "single-sided"
            print(f"    {p['queue']:<18} {kind:<6} {sides:<13} state={p['state']:<13} outcome={p['outcome']}")


def set_printer(queue, changes):
    control = load_control()
    for station in control["stations"].values():
        for p in station["printers"]:
            if p["queue"].lower() == queue.lower():
                for change in changes:
                    key, _, value = change.partition("=")
                    if key not in ("state", "outcome") or not value or (key == "state" and value.lower() not in STATES):
                        raise SystemExit(f"Use state={'|'.join(STATES)} or outcome=completed|failed|failed_after:N|out_of_paper")
                    p[key] = value.lower()
                save_control(control)
                print(f"{p['queue']}: state={p['state']} outcome={p['outcome']}")
                return
    raise SystemExit(f"No demo printer named {queue}.")


def down():
    db = backend_session()
    import importlib
    from sqlalchemy import delete, select
    from app.config.database import Base
    from app.db.models.department import Department
    from app.db.models.order import Order
    from app.db.models.print_server import PrintServer
    for module in sorted((BACKEND / "app/db/models").glob("*.py")):
        importlib.import_module(f"app.db.models.{module.stem}")
    try:
        stations = [sid for (sid,) in db.execute(select(PrintServer.id).where(PrintServer.id.like(f"{PREFIX}%")))]
        orders = [oid for (oid,) in db.execute(select(Order.id).where(Order.print_server_id.in_(stations)))] if stations else []

        def remove(table_name, column_name, ids):
            if not ids:
                return
            table = Base.metadata.tables[table_name]
            key = table.c[column_name]
            referencing = [(t, c) for t in Base.metadata.sorted_tables for c in t.columns
                           for fk in c.foreign_keys if fk.column.table.name == table_name]
            own_ids = [row[0] for row in db.execute(select(table.c[list(table.primary_key.columns)[0].name]).where(key.in_(ids)))]
            for t, c in referencing:
                if t.name != table_name and t.name not in ("departments",):
                    remove(t.name, c.name, own_ids)
            db.execute(delete(table).where(key.in_(ids)))

        remove("orders", "id", orders)
        remove("print_servers", "id", stations)
        db.execute(delete(Department).where(Department.code.like(f"{PREFIX}%")))
        db.commit()
        print(f"Removed {len(stations)} demo stations and {len(orders)} demo orders.")
    finally:
        db.close()
    if CONTROL.exists():
        CONTROL.unlink()


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("command", choices=["up", "status", "set", "down"])
    parser.add_argument("args", nargs="*")
    parser.add_argument("--backend", default="http://127.0.0.1:8000/api")
    args = parser.parse_args()
    if args.command == "up":
        up(args.backend)
    elif args.command == "status":
        print_status()
    elif args.command == "set":
        if len(args.args) < 2:
            raise SystemExit("Usage: set <PRINTER> state=... outcome=...")
        set_printer(args.args[0], args.args[1:])
    else:
        down()


if __name__ == "__main__":
    main()
