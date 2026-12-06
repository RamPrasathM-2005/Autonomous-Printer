"""Printer supply and fault problems shown on the station keypad."""
import threading
import time

from app.config import config
from app.utils.logging import agent_logger

ERROR = "error"
WARNING = "warning"

# Problem key -> (keypad label, severity). All keypad wording lives here.
PROBLEMS = {
    "offline": ("Offline", ERROR),
    "driver_error": ("Driver error", ERROR),
    "out_of_paper": ("Out of paper", ERROR),
    "paper_jam": ("Paper jam", ERROR),
    "cover_open": ("Cover open", ERROR),
    "toner_empty": ("Toner empty", ERROR),
    "tray_missing": ("Paper tray missing", ERROR),
    "output_full": ("Output tray full", ERROR),
    "paused": ("Queue paused", ERROR),
    "paper_low": ("Paper low", WARNING),
    "toner_low": ("Toner low", WARNING),
}

# CUPS / IPP printer-state-reasons keyword (suffix removed) -> problem key.
REASONS = {
    "filter-failed": "driver_error",
    "media-empty": "out_of_paper",
    "media-needed": "out_of_paper",
    "media-low": "paper_low",
    "media-jam": "paper_jam",
    "jam": "paper_jam",
    "door-open": "cover_open",
    "cover-open": "cover_open",
    "interlock-open": "cover_open",
    "toner-empty": "toner_empty",
    "marker-supply-empty": "toner_empty",
    "toner-low": "toner_low",
    "marker-supply-low": "toner_low",
    "input-tray-missing": "tray_missing",
    "output-area-full": "output_full",
    "output-tray-missing": "output_full",
    "offline": "offline",
    "connecting-to-device": "offline",
    "shutdown": "offline",
    "timed-out": "offline",
}

# Some drivers expose the fault only in their status message.
MESSAGE_REASONS = {
    "out of paper": "media-needed", "load paper": "media-needed",
    "paper jam": "media-jam", "door open": "door-open", "cover open": "cover-open",
    "toner empty": "toner-empty", "toner low": "toner-low",
    "unreachable": "offline", "unable to connect": "offline", "not responding": "offline",
    "may not exist": "offline", "offline": "offline", "filter failed": "filter-failed",
}

SUFFIXES = ("-error", "-warning", "-report")
ORDER = list(PROBLEMS)


def _problem(key, severity=None):
    label, default = PROBLEMS[key]
    return {"key": key, "label": label, "severity": severity or default}


def problems_from_reasons(reasons):
    """Map printer-state-reasons to problems. A -report suffix is informational, so it is never blocking."""
    if isinstance(reasons, str):
        reasons = reasons.replace(",", " ").split()
    found = {}
    for raw in reasons or []:
        reason = str(raw).strip().lower()
        suffix = next((s for s in SUFFIXES if reason.endswith(s)), "")
        key = REASONS.get(reason[: len(reason) - len(suffix)] if suffix else reason)
        if not key:
            continue
        severity = WARNING if suffix == "-report" else PROBLEMS[key][1]
        if key not in found or (severity == ERROR and found[key] == WARNING):
            found[key] = severity
    return [_problem(key, found[key]) for key in ORDER if key in found]


def _as_list(value):
    if value is None:
        return []
    return list(value) if isinstance(value, (list, tuple)) else [value]


def heartbeat_diagnostic(attrs):
    """Keep unknown driver reasons while publishing resolved supply and fault labels."""
    raw = attrs.get("printer-state-reasons") or []
    reasons = raw.replace(",", " ").split() if isinstance(raw, str) else raw
    other = [str(r) for r in reasons if r != "none" and not problems_from_reasons([r])]
    labels = [problem["key"].replace("_", "-") for problem in printer_problems(attrs)]
    return "; ".join(filter(None, labels + other + [attrs.get("printer-state-message")]))[:500]


def problems_from_markers(attrs):
    """Toner/ink level problems from marker-levels; negative levels mean unknown."""
    levels = _as_list(attrs.get("marker-levels"))
    types = _as_list(attrs.get("marker-types"))
    lows = _as_list(attrs.get("marker-low-levels"))
    keys = set()
    for index, level in enumerate(levels):
        try:
            level = int(level)
        except (TypeError, ValueError):
            continue
        kind = str(types[index]).lower() if index < len(types) else "toner"
        if level < 0 or "waste" in kind or not any(word in kind for word in ("toner", "ink")):
            continue
        try:
            low = int(lows[index]) if index < len(lows) else 10
        except (TypeError, ValueError):
            low = 10
        if level == 0:
            keys.add("toner_empty")
        elif level <= max(low, 1):
            keys.add("toner_low")
    if "toner_empty" in keys:
        keys.discard("toner_low")
    return [_problem(key) for key in ORDER if key in keys]


def printer_problems(attrs):
    """All problems for one printer's CUPS attributes, most urgent first."""
    from app.services.printer_health import device_media_status
    raw = attrs.get("printer-state-reasons") or []
    reasons = raw.replace(",", " ").split() if isinstance(raw, str) else list(raw)
    message = str(attrs.get("printer-state-message") or "").lower()
    reasons.extend(reason for text, reason in MESSAGE_REASONS.items() if text in message)
    if any(str(r).startswith("media-empty") for r in reasons) and device_media_status(attrs.get("device-uri")) == "ready":
        reasons = [r for r in reasons if not str(r).startswith("media-empty")]
    merged = {}
    for problem in problems_from_reasons(reasons) + problems_from_markers(attrs):
        current = merged.get(problem["key"])
        if not current or (problem["severity"] == ERROR and current["severity"] == WARNING):
            merged[problem["key"]] = problem
    if "toner_empty" in merged:
        merged.pop("toner_low", None)
    if "out_of_paper" in merged:
        merged.pop("paper_low", None)
    if (attrs.get("printer-state") == 5 or attrs.get("printer-is-accepting-jobs") is False) and not any(p["severity"] == ERROR for p in merged.values()):
        merged["paused"] = _problem("paused")
    if "offline" in merged and merged["offline"]["severity"] == ERROR:
        merged = {"offline": merged["offline"]}
    problems = [merged[key] for key in ORDER if key in merged]
    return sorted(problems, key=lambda p: p["severity"] != ERROR)


class PrinterProblemService:
    CACHE_SECONDS = 3

    def __init__(self):
        self._lock = threading.Lock()
        self._cache = None

    def read_printers(self):
        """CUPS attributes for each physical queue at this station: [(queue, attrs)]."""
        from app.services.cups_service import cups_service
        if not cups_service.has_pycups:
            return []
        from app.services.printer_health import queue_attributes, reachable
        conn = cups_service.cups.Connection(host=config.CUPS_SERVER)
        result = []
        for name, info in conn.getPrinters().items():
            if config.PRINTER_NAME and name != config.PRINTER_NAME:
                continue
            if not cups_service.mock_mode and not cups_service.is_physical_uri(info.get("device-uri")):
                continue
            attrs = queue_attributes(conn, name, info)
            if not cups_service.mock_mode and reachable(attrs.get("device-uri")) is False:
                reasons = _as_list(attrs.get("printer-state-reasons"))
                attrs["printer-state-reasons"] = reasons + ["offline-error"]
            result.append((name, attrs))
        return result

    def current(self):
        """Printers that need attention, with their problems."""
        now = time.monotonic()
        with self._lock:
            if self._cache and now - self._cache[0] < self.CACHE_SECONDS:
                return self._cache[1]
        try:
            printers = self.read_printers()
        except Exception as exc:
            agent_logger.warning(f"Printer problem check failed: {exc}")
            raise RuntimeError("Cannot read printer status") from exc
        report = []
        for queue, attrs in printers:
            problems = printer_problems(attrs)
            if not problems:
                continue
            name = str(attrs.get("printer-info") or "").strip() or queue
            report.append({
                "queue": queue,
                "name": name,
                "severity": ERROR if any(p["severity"] == ERROR for p in problems) else WARNING,
                "problems": problems,
            })
        if not printers and not config.MOCK_CUPS:
            report.append({"queue": "", "name": "No printer detected", "severity": ERROR, "problems": []})
        report.sort(key=lambda p: (p["severity"] != ERROR, p["name"].lower()))
        with self._lock:
            self._cache = (now, report)
        return report


printer_problem_service = PrinterProblemService()
