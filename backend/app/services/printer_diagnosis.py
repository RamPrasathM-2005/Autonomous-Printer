"""Explain why a mapped printer is not validated or not ready, for the admin console.

Uses only what the backend already stores from station heartbeats: station
status and heartbeat time, the printer's reported state, mismatch flag and the
CUPS diagnostic text (printer-state-reasons and printer-state-message).
"""
from app.services.printer_availability import recent
from app.utils.messages import PRINTER_STATUS_REASONS

PHYSICAL_URI_PREFIXES = ("usb://", "hp:/", "hpfax:/", "ipp://", "ipps://", "socket://", "lpd://",
                         "dnssd://", "parallel:/", "serial:/")

# Diagnostic fragments reported by CUPS, checked in this order.
_ALERT_PATTERNS = (
    ("OUT_OF_PAPER", ("out-of-paper", "media-empty", "media-needed", "out of paper", "load paper")),
    ("PAPER_LOW", ("paper-low", "media-low")),
    ("TONER_EMPTY", ("toner-empty", "marker-supply-empty")),
    ("TONER_LOW", ("toner-low", "marker-supply-low")),
    ("PAPER_JAM", ("paper-jam", "media-jam", "paper jam")),
    ("COVER_OPEN", ("door-open", "cover-open", "cover open", "door open")),
    ("TRAY_MISSING", ("tray-missing",)),
    ("OUTPUT_FULL", ("output-full",)),
    ("SLEEP", ("sleep", "power-sav", "power sav", "standby")),
    ("OFFLINE", ("offline", "unreachable", "unable to connect", "not responding", "connecting-to-device",
                 "may not exist")),
    ("PAUSED", ("paused",)),
    ("NOT_ACCEPTING", ("rejecting", "not accepting")),
    ("DRIVER_ERROR", ("driver-error", "filter failed")),
)

# Alerts already stated by a reason are not repeated in the alert list.
_REASON_ALERTS = {
    "PRINTER_OFFLINE": {"OFFLINE"},
    "PRINTER_ASLEEP": {"SLEEP", "OFFLINE"},
    "OUT_OF_PAPER": {"OUT_OF_PAPER"},
    "PAPER_JAM": {"PAPER_JAM"},
    "COVER_OPEN": {"COVER_OPEN"},
    "TONER_EMPTY": {"TONER_EMPTY"},
    "TRAY_MISSING": {"TRAY_MISSING"},
    "OUTPUT_FULL": {"OUTPUT_FULL"},
    "DRIVER_ERROR": {"DRIVER_ERROR"},
    "QUEUE_STOPPED": {"PAUSED", "NOT_ACCEPTING"},
}


def diagnostic_alerts(diagnostic):
    """Alert codes found in a CUPS diagnostic string, most urgent first."""
    text = str(diagnostic or "").lower()
    if not text.strip():
        return []
    found = [code for code, patterns in _ALERT_PATTERNS if any(p in text for p in patterns)]
    if "OUT_OF_PAPER" in found and "PAPER_LOW" in found:
        found.remove("PAPER_LOW")
    if "TONER_EMPTY" in found and "TONER_LOW" in found:
        found.remove("TONER_LOW")
    return found


def _mismatch_reason(details):
    text = str(details or "").lower()
    if text.startswith("ip mismatch"):
        return "IP_MISMATCH"
    if text.startswith("device uri mismatch"):
        return "URI_MISMATCH"
    return "QUEUE_NOT_FOUND"


def _station_reason(server):
    if server is None:
        return "STATION_MISSING"
    status = str(getattr(server.status, "value", server.status))
    if status == "DISABLED" or server.is_enabled is False:
        return "STATION_DISABLED"
    if status == "MAINTENANCE":
        return "STATION_MAINTENANCE"
    if not server.last_heartbeat:
        return "STATION_NEVER_CONNECTED"
    if not recent(server.last_heartbeat) or status != "ONLINE":
        return "STATION_OFFLINE"
    return None


def _state_reason(printer, alerts):
    state = (printer.printer_status or "UNKNOWN").upper()
    if state == "OFFLINE":
        uri = (printer.device_uri or "").strip().lower()
        if uri and not uri.startswith(PHYSICAL_URI_PREFIXES):
            return "NOT_PHYSICAL_DEVICE"
        return "PRINTER_ASLEEP" if "SLEEP" in alerts else "PRINTER_OFFLINE"
    if state == "OUT_OF_PAPER":
        return "OUT_OF_PAPER"
    if state == "ERROR":
        for code in ("PAPER_JAM", "COVER_OPEN", "TONER_EMPTY", "OUT_OF_PAPER", "DRIVER_ERROR", "TRAY_MISSING", "OUTPUT_FULL"):
            if code in alerts:
                return code
        return "PRINTER_ERROR"
    if state == "STOPPED":
        return "QUEUE_STOPPED"
    if state in ("CONFIGURING", "DISCOVERED"):
        return "CONFIGURING"
    if state not in ("READY", "BUSY"):
        return "UNKNOWN_STATE"
    return None


def diagnose_printer(printer, server):
    """Return (reason_code or None, alert codes) for one mapped printer.

    reason_code is None only when the printer is validated, active and ready.
    Alerts list current printer problems from the latest station report.
    """
    reason = _station_reason(server)
    if reason:
        return reason, []
    if printer.is_enabled is False:
        reported = recent(printer.last_seen) and not printer.has_mismatch
        return "PRINTER_DISABLED", diagnostic_alerts(printer.health_detail) if reported else []
    if printer.has_mismatch:
        return _mismatch_reason(printer.mismatch_details), []
    if not printer.last_seen:
        return "AWAITING_REPORT", []
    if not recent(printer.last_seen):
        return "NOT_REPORTED", []

    alerts = diagnostic_alerts(printer.health_detail)
    reason = _state_reason(printer, alerts)
    if reason is None:
        test_status = (printer.test_status or "PENDING").upper()
        if test_status == "FAILED":
            reason = "VALIDATION_FAILED"
        elif test_status == "PENDING":
            reason = "VALIDATING"
        elif not printer.is_active:
            reason = "INACTIVE"
    covered = _REASON_ALERTS.get(reason, set())
    return reason, [a for a in alerts if a not in covered]


def describe_printer(printer, server):
    """Admin fields: status_reason_code, status_reason and printer_alerts."""
    code, alerts = diagnose_printer(printer, server)
    return {
        "status_reason_code": code,
        "status_reason": PRINTER_STATUS_REASONS[code] if code else None,
        "printer_alerts": alerts,
    }
