import sqlite3
from unittest.mock import Mock

import pytest

from scripts.retire_station import retire


@pytest.fixture
def station(tmp_path, monkeypatch):
    agent = tmp_path / 'print-agent'
    (agent / 'app').mkdir(parents=True)
    (agent / 'app/main.py').touch()
    (agent / 'storage').mkdir()
    cups = Mock()
    cups.getPrinters.side_effect = [{'Laser': {}, 'Desk': {}}] * 2 + [{}]
    cups.getJobs.return_value = {}
    run = Mock()
    run.return_value.stdout = str(agent)
    monkeypatch.setattr('builtins.input', lambda _: 'RESET')
    return agent, cups, run


def test_clean_reinstall_stops_then_rejects_then_removes_all_queues(station):
    agent, cups, run = station
    retire(agent.parent, cups, run)
    commands = [call.args[0] for call in run.call_args_list]
    assert [cmd[1] for cmd in commands[1:]] == ['systemctl', 'cupsreject', 'cupsreject', 'lpadmin', 'lpadmin']
    assert [cmd[-1] for cmd in commands[-2:]] == ['Desk', 'Laser']
    assert not agent.exists()
    assert (agent.parent / '.achuppori-retired/standalone/app/main.py').exists()


@pytest.mark.parametrize('late', [True, False])
def test_job_prevents_removal(station, late):
    agent, cups, run = station
    cups.getJobs.side_effect = ([{}] if late else []) + [{1: {}}]
    with pytest.raises(SystemExit):
        retire(agent.parent, cups, run)
    assert agent.exists()
    assert all('lpadmin' not in call.args[0] for call in run.call_args_list)


@pytest.mark.parametrize('table', ['claims', 'submissions', 'pending'])
def test_unfinished_journal_blocks_reset(station, table):
    agent, cups, run = station
    with sqlite3.connect(agent / 'storage/agent-journal.sqlite3') as db:
        for name in ('claims', 'submissions', 'pending'):
            db.execute(f'CREATE TABLE {name}(job_id INTEGER)')
        db.execute(f'INSERT INTO {table} VALUES (1)')
    with pytest.raises(SystemExit, match='unfinished'):
        retire(agent.parent, cups, run)
    run.assert_not_called()
    assert agent.exists()


def test_cancel_changes_nothing(station, monkeypatch):
    agent, cups, run = station
    monkeypatch.setattr('builtins.input', lambda _: '')
    with pytest.raises(SystemExit, match='Cancelled'):
        retire(agent.parent, cups, run)
    assert agent.exists()
    assert len(run.call_args_list) == 1
