"""Printer listing for `achuppori-agent printers`."""
import sys


def printers():
    from app.services.cups_service import cups_service
    if not cups_service.has_pycups:
        print('CUPS is not available. Run: sudo achuppori-agent setup')
        return 1
    rows = cups_service.get_detected_printers(force=True)
    if not rows:
        print('No printers found. Check the printer is on and on the same network, or add it:')
        print('  sudo achuppori-agent add <printer IP address>')
        return 0
    width = max(len(row['cups_printer_name']) for row in rows)
    flags = {True: 'yes', False: 'no', None: '?'}
    print(f"{'Queue'.ljust(width)}  {'Status':<12}  {'Address':<15}  Jobs  Color  Duplex  Note")
    for row in sorted(rows, key=lambda r: (r['status'] == 'DISCOVERED', r['cups_printer_name'])):
        note = 'Found on the network; register it in Admin > Printers > Register Printer' if row['status'] == 'DISCOVERED' else (
            row.get('diagnostic') or '')
        jobs = row.get('jobs')
        print(f"{row['cups_printer_name'].ljust(width)}  {row['status']:<12}  {row.get('ip_address') or '-':<15}  "
              f"{jobs if jobs is not None else '?':<4}  {flags[row.get('supports_color')]:<5}  "
              f"{flags[row.get('supports_duplex')]:<6}  {note}")
    return 0


if __name__ == '__main__':
    commands = {'printers': printers}
    if len(sys.argv) != 2 or sys.argv[1] not in commands:
        raise SystemExit('usage: python -m app.cli printers')
    raise SystemExit(commands[sys.argv[1]]())
