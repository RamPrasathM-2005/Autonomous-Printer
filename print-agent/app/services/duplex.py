"""Queue-specific duplex policy. CUPS can advertise both sides even with the unit off."""
from pathlib import Path
import re

from app.services.printer_security import validate_queue


DISABLED = Path('/etc/achuppori-agent/duplex-disabled')


def disabled_marker(queue):
    return DISABLED / validate_queue(queue).casefold()


def supported(queue, sides):
    # A third-party CUPS name outside the agent's allowed set must not break
    # discovery of every other queue on the station.
    try:
        marker = disabled_marker(queue)
    except ValueError:
        return False
    if marker.exists():
        return False
    if isinstance(sides, str):
        sides = [sides]
    return any(str(side).startswith('two-sided') for side in sides) if sides else None


def duplexer(options):
    # Option1 is the duplex unit on Generic PCL, but may be a tray on other drivers.
    for line in options.splitlines():
        label, _, choices = line.partition(':')
        key = label.partition('/')[0]
        if not re.fullmatch(r'[A-Za-z0-9_.-]+', key):
            continue
        if key.lower() not in ('duplexer', 'duplexunit', 'duplexerinstalled') and not re.search(
                r'\bduplex(er| unit| printing unit)\b', label.lower()):
            continue
        values = {v.lstrip('*').lower(): v.lstrip('*') for v in choices.split()}
        for on, off in [('true', 'false'), ('installed', 'notinstalled'), ('on', 'off'), ('yes', 'no')]:
            if on in values and off in values:
                return key, values[on], values[off]
    return None
