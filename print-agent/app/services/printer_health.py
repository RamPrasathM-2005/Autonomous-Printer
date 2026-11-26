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
        host = parts.hostname
        port = parts.port or {'ipp': 631, 'ipps': 631, 'socket': 9100, 'lpd': 515}[parts.scheme]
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
        with socket.create_connection((host, port), timeout=1.5):
            result = True
    except OSError:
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
    except (OSError, subprocess.TimeoutExpired):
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
    raw_reasons = info.get('printer-state-reasons') or []
    reasons = raw_reasons.lower() if isinstance(raw_reasons, str) else ' '.join(str(x).lower() for x in raw_reasons)
    message = str(info.get('printer-state-message') or '').lower()
    text = reasons + ' ' + message
    if any(x in text for x in ('offline', 'unreachable', 'unable to connect', 'not responding', 'may not exist', 'connecting-to-device')):
        return 'OFFLINE', 'Printer offline. Reconnect or turn on the printer.'
    if any(x in text for x in ('media-empty', 'media-needed', 'out of paper', 'load paper')):
        if device_media_status(uri) != 'ready' or 'load paper' in message or 'media-needed' in reasons:
            return 'OUT_OF_PAPER', 'Check the requested paper size and input tray.'
        # A clear device can override a stale supply warning, while other faults still apply.
    if any(x in text for x in ('media-jam', 'paper jam', 'door-open', 'cover-open', 'toner-empty', 'filter failed')):
        return 'ERROR', 'Printer needs attention. Check paper, covers and toner.'
    if info.get('printer-state') == 5 or info.get('printer-is-accepting-jobs') is False:
        return 'STOPPED', 'Printer queue paused. Ask the attendant to resume it.'
    return ('BUSY' if info.get('printer-state') == 4 else 'READY'), None
