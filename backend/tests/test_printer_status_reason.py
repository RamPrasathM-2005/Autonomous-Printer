"""Admin printer list explains why a printer is not validated or not ready."""
from datetime import datetime, timezone, timedelta

import pytest

from app.db.models.print_server import PrintServerStatus
from app.db.models.printer import Printer
from app.db.models.user import User, UserRole
from app.services.printer_diagnosis import diagnose_printer, diagnostic_alerts
from app.utils.messages import PRINTER_STATUS_REASONS
from tests.test_department_print_flow import AGENT

QUEUE = "HP_LaserJet_400_M401dn_F36EC0"


@pytest.fixture
def admin_headers(client, db_session):
    from app.services.auth_service import AuthService
    admin = User(email="reason_admin@test.local", full_name="Admin", role=UserRole.ADMIN, is_active=True)
    db_session.add(admin)
    db_session.commit()
    return {"Authorization": f"Bearer {AuthService._issue_tokens(db_session, admin)[1]}"}


@pytest.fixture
def printer(test_print_server, db_session):
    p = db_session.get(Printer, "TEST-PRINTER-0")
    p.test_status = "PENDING"
    p.is_active = False
    db_session.commit()
    return p


def heartbeat(client, **rep):
    body = {"printers": [{"cups_printer_name": QUEUE, **rep}, {"cups_printer_name": "HP_LaserJet_400_M401dn_E9A0F4"}]}
    assert client.post("/api/agent/heartbeat", headers=AGENT, json=body).status_code == 200


def admin_row(client, headers, pid="TEST-PRINTER-0"):
    rows = client.get("/api/admin/printers", headers=headers).json()
    return next(r for r in rows if r["id"] == pid)


def test_every_reason_code_has_wording():
    assert all(text and not text.endswith(" ") for text in PRINTER_STATUS_REASONS.values())


@pytest.mark.parametrize("diagnostic, expected", [
    ("media-low-warning, toner-low-report", ["PAPER_LOW", "TONER_LOW"]),
    ("media-empty-error, media-low-warning", ["OUT_OF_PAPER"]),
    ("media-jam-error; Paper jam in tray 2", ["PAPER_JAM"]),
    ("door-open-report", ["COVER_OPEN"]),
    ("marker-supply-empty-error, marker-supply-low-warning", ["TONER_EMPTY"]),
    ("offline-report; The printer is not responding.", ["OFFLINE"]),
    ("none", []),
    (None, []),
])
def test_diagnostic_alerts(diagnostic, expected):
    assert diagnostic_alerts(diagnostic) == expected


@pytest.mark.parametrize("rep, code", [
    ({"status": "OFFLINE", "diagnostic": "offline-report; Unable to connect"}, "PRINTER_OFFLINE"),
    ({"status": "OFFLINE", "diagnostic": "offline-report; Printer in sleep mode"}, "PRINTER_ASLEEP"),
    ({"status": "OUT_OF_PAPER", "diagnostic": "media-empty-error"}, "OUT_OF_PAPER"),
    ({"status": "ERROR", "diagnostic": "media-jam-error"}, "PAPER_JAM"),
    ({"status": "ERROR", "diagnostic": "cover-open-error"}, "COVER_OPEN"),
    ({"status": "ERROR", "diagnostic": "toner-empty-error"}, "TONER_EMPTY"),
    ({"status": "ERROR", "diagnostic": "Filter failed"}, "DRIVER_ERROR"),
    ({"status": "ERROR", "diagnostic": "other-error"}, "PRINTER_ERROR"),
    ({"status": "STOPPED", "diagnostic": "paused"}, "QUEUE_STOPPED"),
    ({"status": "DISCOVERED"}, "CONFIGURING"),
    ({"status": "OFFLINE", "device_uri": "file:///dev/null"}, "NOT_PHYSICAL_DEVICE"),
])
def test_heartbeat_state_explains_pending_printer(client, admin_headers, printer, rep, code):
    heartbeat(client, **rep)
    row = admin_row(client, admin_headers)
    assert row["test_status"] == "PENDING"
    assert row["status_reason_code"] == code
    assert row["status_reason"] == PRINTER_STATUS_REASONS[code]
    assert row["printer_alerts"] == []


def test_queue_missing_and_address_change(client, admin_headers, printer, db_session):
    body = {"printers": [{"cups_printer_name": "Other_Queue", "status": "READY"}]}
    client.post("/api/agent/heartbeat", headers=AGENT, json=body)
    assert admin_row(client, admin_headers)["status_reason_code"] == "QUEUE_NOT_FOUND"

    # A new DHCP address reported by the station is followed, not flagged.
    printer.device_uri, printer.ip_address = "ipp://192.0.2.10/ipp/print", "192.0.2.10"
    db_session.commit()
    heartbeat(client, status="READY", device_uri="ipp://192.0.2.99/ipp/print", ip_address="192.0.2.99")
    row = admin_row(client, admin_headers)
    assert row["status_reason_code"] is None and row["test_status"] == "SUCCESS"
    db_session.refresh(printer)
    assert (printer.device_uri, printer.ip_address) == ("ipp://192.0.2.99/ipp/print", "192.0.2.99")


def test_ready_printer_validates_and_reports_supply_warnings(client, admin_headers, printer):
    heartbeat(client, status="READY", diagnostic="media-low-warning, toner-low-report")
    row = admin_row(client, admin_headers)
    assert row["test_status"] == "SUCCESS" and row["is_active"]
    assert row["status_reason_code"] is None and row["status_reason"] is None
    assert row["printer_alerts"] == ["PAPER_LOW", "TONER_LOW"]


def test_reasons_alerts_skip_what_the_reason_already_says(client, admin_headers, printer):
    heartbeat(client, status="OUT_OF_PAPER", diagnostic="media-empty-error, toner-low-report")
    row = admin_row(client, admin_headers)
    assert row["status_reason_code"] == "OUT_OF_PAPER"
    assert row["printer_alerts"] == ["TONER_LOW"]


def test_station_reasons_take_priority(test_print_server, printer, db_session):
    now = datetime.now(timezone.utc)
    test_print_server.last_heartbeat = None
    assert diagnose_printer(printer, test_print_server)[0] == "STATION_NEVER_CONNECTED"
    test_print_server.last_heartbeat = now - timedelta(minutes=10)
    assert diagnose_printer(printer, test_print_server)[0] == "STATION_OFFLINE"
    test_print_server.last_heartbeat = now
    test_print_server.status = PrintServerStatus.MAINTENANCE
    assert diagnose_printer(printer, test_print_server)[0] == "STATION_MAINTENANCE"
    test_print_server.status = PrintServerStatus.DISABLED
    assert diagnose_printer(printer, test_print_server)[0] == "STATION_DISABLED"
    assert diagnose_printer(printer, None)[0] == "STATION_MISSING"


def test_printer_level_reasons(test_print_server, printer):
    now = datetime.now(timezone.utc)
    printer.last_seen = None
    assert diagnose_printer(printer, test_print_server)[0] == "AWAITING_REPORT"
    printer.last_seen = now - timedelta(minutes=10)
    assert diagnose_printer(printer, test_print_server)[0] == "NOT_REPORTED"
    printer.last_seen = now
    printer.printer_status = "READY"
    assert diagnose_printer(printer, test_print_server)[0] == "VALIDATING"
    printer.test_status = "FAILED"
    assert diagnose_printer(printer, test_print_server)[0] == "VALIDATION_FAILED"
    printer.test_status = "SUCCESS"
    assert diagnose_printer(printer, test_print_server)[0] == "INACTIVE"
    printer.is_active = True
    assert diagnose_printer(printer, test_print_server) == (None, [])
    printer.printer_status = "SOMETHING"
    assert diagnose_printer(printer, test_print_server)[0] == "UNKNOWN_STATE"
    printer.is_enabled = False
    assert diagnose_printer(printer, test_print_server)[0] == "PRINTER_DISABLED"
