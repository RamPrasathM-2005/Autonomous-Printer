"""Maintenance on an installed station. Never cancel jobs or retire the agent."""
from contextlib import contextmanager
import os
from pathlib import Path
import sqlite3
import subprocess
import sys

from app.services import duplex
from app.services.printer_security import validate_queue
from scripts.retire_station import check_journal

SOCKET = '/run/cups/cups.sock'
SERVICE = 'print-agent.service'
AGENT = Path(__file__).resolve().parents[1]


def command(*args):
    return subprocess.run(args, check=True, capture_output=True, text=True,
                          env={**os.environ, 'LC_ALL': 'C'}, timeout=45).stdout.strip()


def check_idle(cups):
    if cups.getJobs(which_jobs='not-completed', my_jobs=False):
        raise SystemExit('CUPS has unfinished jobs. Check lpstat -o first.')
    check_journal(AGENT)


def check_assignments():
    # A heartbeat without printer inventory leaves the server mappings intact.
    # Enabled assignments would recreate removed IPP queues at the next poll.
    import requests
    from app.config import config
    headers = {'Authorization': f'Bearer {config.AGENT_TOKEN}', 'X-Station-ID': config.AGENT_ID,
               'X-Print-Simulation': 'false'}
    url = config.BACKEND_URL + '/agent'
    try:
        response = requests.post(url + '/heartbeat', headers=headers, timeout=8, allow_redirects=False,
                                 json={'printerState': 'OFFLINE', 'paperState': 'UNKNOWN'})
        data = response.json() if response.status_code == 200 else {}
        if data.get('status') != 'OK' or data.get('assignments') != []:
            raise SystemExit('Disable all printer mappings for this station in Admin and verify connectivity.')
        jobs = requests.get(url + '/jobs', headers=headers, timeout=8, allow_redirects=False)
        if jobs.status_code != 200 or jobs.json() != []:
            raise SystemExit('Cannot confirm an empty release queue. Check station jobs in Admin.')
    except (requests.RequestException, ValueError, AttributeError):
        raise SystemExit('Cannot verify station assignments. Check the server connection.') from None


@contextmanager
def maintenance(cups, queues):
    check_idle(cups)
    if command('systemctl', 'show', SERVICE, '-p', 'WorkingDirectory', '--value') != str(AGENT):
        raise SystemExit('Service directory differs from this installation.')
    state = command('systemctl', 'show', SERVICE, '-p', 'ActiveState', '--value')
    if state not in ('active', 'inactive'):
        raise SystemExit('Check print-agent.service before changing queues.')
    paused = []
    try:
        if state == 'active':
            command('systemctl', 'stop', SERVICE)
        check_idle(cups)
        for name in queues:
            accepting = cups.getPrinterAttributes(name).get('printer-is-accepting-jobs')
            if accepting is None:
                raise SystemExit('Cannot determine whether the queue accepts jobs.')
            if accepting:
                command('cupsreject', '-h', SOCKET, name)
                paused.append(name)
        check_idle(cups)
        yield
    finally:
        try:
            # Leave intentionally disabled queues alone. Recover from a partial failure.
            remaining = cups.getPrinters()
            failures = []
            for name in paused:
                if name not in remaining:
                    continue
                try:
                    command('cupsaccept', '-h', SOCKET, name)
                except (OSError, subprocess.SubprocessError):
                    failures.append(name)
            if failures:
                raise SystemExit('Check queues still rejecting jobs: ' + ', '.join(failures))
        finally:
            if state == 'active':
                command('systemctl', 'start', SERVICE)


def remove_all(cups):
    queues = sorted(validate_queue(name) for name in cups.getPrinters())
    if not queues:
        print('No local queues.')
        return
    check_idle(cups)
    print('Local CUPS queues:', ', '.join(queues))
    print('Disable all printer mappings for this station in Admin first.')
    if input('Type REMOVE to delete these queues and their driver settings: ') != 'REMOVE':
        raise SystemExit('Cancelled.')
    with maintenance(cups, queues):
        check_assignments()
        if sorted(cups.getPrinters()) != queues:
            raise SystemExit('Printer list changed. Review the queues again.')
        for name in queues:
            check_idle(cups)
            command('lpadmin', '-h', SOCKET, '-x', name)
            duplex.disabled_marker(name).unlink(missing_ok=True)
            print('Removed', name)
        if cups.getPrinters():
            raise SystemExit('Queues remain. Check for automatic CUPS discovery.')


def set_duplex(cups, name, enable):
    validate_queue(name)
    if name not in cups.getPrinters():
        raise SystemExit('Unknown queue. Check achuppori-agent printers.')
    marker = duplex.disabled_marker(name)
    with maintenance(cups, [name]):
        options = command('lpoptions', '-h', SOCKET, '-p', name, '-l')
        unit = duplex.duplexer(options)
        flags = ['-o', 'sides-default=one-sided']
        if any(line.startswith('Duplex/') and 'None' in line for line in options.splitlines()):
            flags += ['-o', 'Duplex=None']
        if unit:
            key, on, off = unit
            value = on if enable else off
            flags += ['-o', f'{key}={value}']
        elif enable:
            sides = cups.getPrinterAttributes(name).get('sides-supported') or []
            if isinstance(sides, str):
                sides = [sides]
            if not any(str(s).startswith('two-sided') for s in sides):
                raise SystemExit('No supported duplex unit found. Check the model and CUPS driver.')
        command('lpadmin', '-h', SOCKET, '-p', name, *flags)
        if unit:
            updated = command('lpoptions', '-h', SOCKET, '-p', name, '-l')
            if not any(row.partition('/')[0] == key and '*' + value in row.split()
                       for row in updated.splitlines()):
                raise SystemExit('CUPS did not confirm the duplex unit setting. Check lpoptions.')
        if enable:
            marker.unlink(missing_ok=True)
        else:
            marker.parent.mkdir(mode=0o755, parents=True, exist_ok=True)
            marker.touch()
    print(f'{name}: duplex {"enabled" if enable else "disabled"}. Default: single-sided.')
    print('Check the next heartbeat in Admin and verify with a two-page test.')


if __name__ == '__main__':
    import cups
    from app.config import config
    if os.geteuid() != 0:
        raise SystemExit('Use sudo achuppori-agent.')
    if config.CUPS_SERVER not in ('localhost', '127.0.0.1', SOCKET) or config.MOCK_CUPS:
        raise SystemExit('Queue maintenance requires a local physical CUPS station.')
    try:
        connection = cups.Connection(host=SOCKET)
        match sys.argv[1:]:
            case ['remove-all']:
                remove_all(connection)
            case ['duplex', queue, ('enable' | 'disable') as mode]:
                set_duplex(connection, queue, mode == 'enable')
            case _:
                raise SystemExit('Use remove-all or duplex QUEUE enable|disable.')
    except subprocess.CalledProcessError as exc:
        raise SystemExit(f'{exc.cmd[0]} failed: {exc.stderr.strip()}') from None
    except (ValueError, OSError, RuntimeError, sqlite3.Error, cups.IPPError, subprocess.TimeoutExpired) as exc:
        raise SystemExit(str(exc)) from None
