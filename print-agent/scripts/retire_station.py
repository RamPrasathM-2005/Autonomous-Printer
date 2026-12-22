"""Explicit clean installation on a dedicated Pi. Run as the desktop user."""
import os
from pathlib import Path
import sqlite3
import subprocess


def check_journal(agent):
    settings = agent / '.env'
    if settings.exists():
        for line in settings.read_text().splitlines():
            name, _, value = line.partition('=')
            if name.strip() == 'STORAGE_ROOT' and value.strip().strip("'\"") not in ('./storage', 'storage'):
                raise SystemExit('Nonstandard journal location. Review storage first.')
    journal = agent / 'storage/agent-journal.sqlite3'
    if not journal.exists():
        return
    with sqlite3.connect(journal.as_uri() + '?mode=ro', uri=True) as db:
        for table in ('claims', 'pending', 'submissions'):
            if db.execute(f'SELECT 1 FROM {table} LIMIT 1').fetchone():
                raise SystemExit('Agent has unfinished work. Reconcile it before reinstalling.')


def retire(home, cups, run=subprocess.run):
    retired = home / '.achuppori-retired'
    paths = [home / 'print-agent', home / 'achuppori/print-agent']
    if retired.exists() or retired.is_symlink():
        raise SystemExit('An earlier retirement folder exists. Review it first.')
    for path in paths:
        if path.is_symlink() or path.parent.is_symlink():
            raise SystemExit('Unexpected symlink in the station path.')
        if path.exists() and not (path / 'app/main.py').is_file():
            raise SystemExit(f'Unrecognized installation at {path}')
    for path in paths:
        check_journal(path)
    unit = run(['systemctl', 'show', 'print-agent.service', '-p', 'WorkingDirectory', '--value'],
               capture_output=True, text=True, check=True).stdout.strip()
    if unit and Path(unit) not in paths:
        raise SystemExit('Unrecognized service directory. Inspect systemctl cat print-agent first.')
    queues = sorted(cups.getPrinters())
    if cups.getJobs(which_jobs='not-completed', my_jobs=False):
        raise SystemExit('CUPS still has jobs. No queues removed.')
    print('Local CUPS queues to remove:', ', '.join(queues) or 'none')
    print('Installations to retire:', *[p for p in paths if p.exists()])
    if input('Type RESET to remove all local queues and retire this station: ') != 'RESET':
        raise SystemExit('Cancelled')
    if unit:
        run(['sudo', 'systemctl', 'disable', '--now', 'print-agent.service'], check=True)
    for path in paths:
        check_journal(path)
    # Prevent a late local submission between the last check and queue deletion.
    for queue in queues:
        run(['sudo', 'cupsreject', '-h', '/run/cups/cups.sock', queue], check=True)
    if cups.getJobs(which_jobs='not-completed', my_jobs=False) or sorted(cups.getPrinters()) != queues:
        raise SystemExit('Queue state changed. Inspect CUPS before continuing.')
    for queue in queues:
        run(['sudo', 'lpadmin', '-h', '/run/cups/cups.sock', '-x', queue], check=True)
    if cups.getPrinters():
        raise SystemExit('CUPS still has queues. Check automatic queue creation.')
    retired.mkdir(mode=0o700)
    for path in paths:
        if path.exists():
            path.rename(retired / ('standalone' if path.parent == home else 'managed'))
    print('Station retired. Keep the private backup until a physical print succeeds.')


if __name__ == '__main__':
    if os.geteuid() == 0:
        raise SystemExit('Run as the desktop user, without sudo.')
    import cups
    retire(Path.home(), cups.Connection(host='/run/cups/cups.sock'))
