from app.services.printer_security import validate_uri, resolve_target
"""Physical device observations, bounded separately from CUPS queue state."""
import re
import socket
import subprocess
import threading
import time
from urllib.parse import urlsplit

_cache = {}
_lock = threading.Lock()


def reachable(uri, force=False):
    parts = urlsplit(str(uri or ''))
    if parts.scheme not in ('ipp', 'ipps', 'socket', 'lpd'):
        return None
    try:
        host, port = validate_uri(uri)
        if not host:
            return False
    except ValueError:
        return False
    now = time.monotonic()
    with _lock:
        previous = _cache.get(uri)
        if not force and previous and now - previous[0] < 5:
            return previous[1]
    try:
        family, kind, protocol, _, address = resolve_target(host, port)
        with socket.socket(family, kind, protocol) as connection:
            connection.settimeout(1.5)
            connection.connect(address)
            result = True
    except (OSError, ValueError):
        result = False
    with _lock:
        if len(_cache) >= 128:
            _cache.clear()
        _cache[uri] = (now, result)
    return result


_media_observations = {}


def device_media_status(uri):
    """Recheck a CUPS paper report against the mapped IPP device."""
    if urlsplit(str(uri)).scheme not in ('ipp', 'ipps'):
        return None
    now = time.monotonic()
    with _lock:
        cached = _media_observations.get(uri)
        if cached and now - cached[0] < 8:
            return cached[1]
    result = None
    try:
        host, port = validate_uri(uri)
        # ipptool must use the validated address so a DNS change cannot redirect it.
        address = resolve_target(host, port)[4][0]
        parts = urlsplit(uri)
        from urllib.parse import urlunsplit
        host_literal = '[' + address + ']' if ':' in address else address
        uri = urlunsplit((parts.scheme, f'{host_literal}:{port}', parts.path, '', ''))
        probe = subprocess.run(
            ['ipptool', '-V', '1.0', '-T', '2', '-tv', uri,
             '/usr/share/cups/ipptool/get-printer-attributes.test'],
            capture_output=True, text=True, errors='replace', timeout=3,
        )
        # Older Toshiba firmware returns valid attributes but fails optional test assertions.
        attrs = dict(re.findall(r'^\s*(printer-state(?:-reasons)?|printer-is-accepting-jobs)\s+\([^)]*\) = ([^\r\n]+)',
                                probe.stdout, re.MULTILINE))
        if ('status-code = successful-ok' in probe.stdout
                and attrs.get('printer-state-reasons') == 'none'
                and attrs.get('printer-state') in ('idle', 'processing')
                and attrs.get('printer-is-accepting-jobs') == 'true'):
            result = 'ready'
    except (OSError, ValueError, subprocess.TimeoutExpired):
        pass
    with _lock:
        if len(_media_observations) >= 128:
            _media_observations.clear()
        _media_observations[uri] = (now, result)
    return result


def observe(info, force=False):
    uri = info.get('device-uri', '')
    if reachable(uri, force) is False:
        return 'OFFLINE', 'Printer offline. Reconnect or turn on the printer.'
    from app.services.printer_problems import printer_problems
    for problem in printer_problems(info):
        if problem["severity"] == "error":
            state = {"offline": "OFFLINE", "out_of_paper": "OUT_OF_PAPER", "paused": "STOPPED"}.get(problem["key"], "ERROR")
            return state, problem["label"]
    return ("BUSY" if info.get("printer-state") == 4 else "READY"), None


def queue_attributes(connection, name, summary):
    """CUPS may expose supply levels only through the per-queue request."""
    try:
        details = connection.getPrinterAttributes(name)
    except Exception:
        details = None
    return {**summary, **details} if isinstance(details, dict) else summary
