from unittest.mock import Mock

import pytest

from app.services import duplex
from scripts import queue_admin as admin


@pytest.fixture
def station(tmp_path, monkeypatch):
    monkeypatch.setattr(admin, 'AGENT', tmp_path)
    monkeypatch.setattr(duplex, 'DISABLED', tmp_path / 'disabled')
    monkeypatch.setattr(admin, 'check_assignments', Mock())
    monkeypatch.setattr('builtins.input', lambda _: 'REMOVE')
    queues = {'Laser': True, 'Desk': False}
    cups = Mock()
    cups.getPrinters.side_effect = lambda: dict(queues)
    cups.getPrinterAttributes.side_effect = lambda name: {
        'printer-is-accepting-jobs': queues[name], 'sides-supported': ['one-sided']}
    cups.getJobs.return_value = {}
    calls = []
    driver = ['Option1/Duplexer: *False True', 'Duplex/Duplex: *None DuplexNoTumble']

    def run(*args):
        calls.append(args)
        if args[0:2] == ('systemctl', 'show'):
            return str(tmp_path) if 'WorkingDirectory' in args else 'active'
        if args[0] == 'lpoptions':
            return '\n'.join(driver)
        if args[0] == 'lpadmin':
            if '-x' in args:
                del queues[args[-1]]
            elif 'Option1=True' in args:
                driver[0] = 'Option1/Duplexer: False *True'
            elif 'Option1=False' in args:
                driver[0] = 'Option1/Duplexer: *False True'
        if args[0] in ('cupsreject', 'cupsaccept'):
            queues[args[-1]] = args[0] == 'cupsaccept'

    monkeypatch.setattr(admin, 'command', run)
    return cups, queues, calls, driver


def test_remove_queues_preserves_install_and_restarts(station, tmp_path):
    cups, queues, calls, _ = station
    (tmp_path / '.env').touch()
    admin.remove_all(cups)
    assert not queues and (tmp_path / '.env').exists()
    assert calls[-1] == ('systemctl', 'start', admin.SERVICE)
    assert [call[-1] for call in calls if call[0] == 'cupsreject'] == ['Laser']
    admin.check_assignments.assert_called_once()


def test_cancellation_and_busy_station_do_not_stop_service(station, monkeypatch):
    cups, queues, calls, _ = station
    monkeypatch.setattr('builtins.input', lambda _: 'no')
    with pytest.raises(SystemExit, match='Cancelled'):
        admin.remove_all(cups)
    cups.getJobs.return_value = {1: {}}
    with pytest.raises(SystemExit, match='unfinished'):
        admin.remove_all(cups)
    assert not calls and len(queues) == 2


def test_late_job_restores_only_previously_accepting_queue(station):
    cups, queues, calls, _ = station
    cups.getJobs.side_effect = [{}, {}, {}, {1: {}}]
    with pytest.raises(SystemExit, match='unfinished'):
        admin.remove_all(cups)
    assert queues == {'Laser': True, 'Desk': False}
    assert not any(c[0] == 'lpadmin' for c in calls)
    assert calls[-1] == ('systemctl', 'start', admin.SERVICE)


def test_enabled_mapping_prevents_removal(station):
    cups, queues, calls, _ = station
    admin.check_assignments.side_effect = SystemExit('mapped')
    with pytest.raises(SystemExit, match='mapped'):
        admin.remove_all(cups)
    assert queues == {'Laser': True, 'Desk': False}
    assert calls[-1] == ('systemctl', 'start', admin.SERVICE)


def test_duplex_switch_preserves_simplex_default_and_other_queues(station):
    cups, queues, calls, _ = station
    admin.set_duplex(cups, 'Laser', False)
    assert duplex.supported('Laser', ['two-sided-long-edge']) is False
    assert duplex.supported('Desk', 'two-sided-short-edge') is True
    admin.set_duplex(cups, 'Laser', True)
    assert duplex.supported('Laser', ['two-sided-long-edge']) is True
    changes = [c for c in calls if c[0] == 'lpadmin']
    assert [c[-1] for c in changes] == ['Option1=False', 'Option1=True']
    assert all('Duplex=None' in c and 'Laser' in c for c in changes)
    assert queues == {'Laser': True, 'Desk': False}


def test_do_not_guess_driver_option_or_create_printer(station):
    cups, queues, calls, driver = station
    driver[0] = 'Option1/Extra tray: True *False'
    with pytest.raises(SystemExit, match='Unknown queue'):
        admin.set_duplex(cups, 'Missing', True)
    with pytest.raises(SystemExit, match='No supported duplex'):
        admin.set_duplex(cups, 'Laser', True)
    assert not any(c[0] == 'lpadmin' for c in calls)
    assert queues == {'Laser': True, 'Desk': False}


def test_cannot_reset_with_unreported_job(station, tmp_path):
    import sqlite3
    cups, queues, calls, _ = station
    (tmp_path / 'storage').mkdir()
    with sqlite3.connect(tmp_path / 'storage/agent-journal.sqlite3') as db:
        db.execute('CREATE TABLE claims (id INTEGER)')
        db.execute('INSERT INTO claims VALUES (1)')
    with pytest.raises(SystemExit, match='unfinished'):
        admin.remove_all(cups)
    assert not calls and len(queues) == 2


@pytest.mark.parametrize('assignments,jobs', [([{'cups_printer_name': 'Laser'}], []), ([], [{}]), (None, [])])
def test_backend_must_confirm_no_assignments_or_released_jobs(monkeypatch, assignments, jobs):
    import requests
    status = Mock(status_code=200)
    status.json.return_value = {'status': 'OK', 'assignments': assignments}
    pending = Mock(status_code=200)
    pending.json.return_value = jobs
    post = Mock(return_value=status)
    monkeypatch.setattr(requests, 'post', post)
    monkeypatch.setattr(requests, 'get', Mock(return_value=pending))
    with pytest.raises(SystemExit):
        admin.check_assignments()
    assert 'printers' not in post.call_args.kwargs['json']


def test_driverless_duplex_uses_advertised_sides(station):
    cups, _, calls, driver = station
    driver[:] = ['Duplex/Two-sided: *None DuplexNoTumble']
    cups.getPrinterAttributes.side_effect = lambda _: {
        'printer-is-accepting-jobs': True, 'sides-supported': 'two-sided-long-edge'}
    admin.set_duplex(cups, 'Laser', False)
    admin.set_duplex(cups, 'Laser', True)
    assert not any('Option1=' in str(c) for c in calls)
    assert duplex.supported('Laser', 'two-sided-long-edge') is True
    assert duplex.supported('../other', 'two-sided-long-edge') is False
