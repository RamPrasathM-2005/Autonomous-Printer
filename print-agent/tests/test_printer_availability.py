from unittest.mock import Mock
import pytest
from app.services.printer_health import observe, reachable, _cache
from app.services.printer_discovery import PrinterDiscovery
from app.services.cups_service import CupsService


def test_processing_queue_with_disconnected_device_is_offline(monkeypatch):
    monkeypatch.setattr('app.services.printer_health.reachable', lambda *args: False)
    assert observe({'device-uri': 'ipp://192.0.2.1/ipp/print', 'printer-state': 4})[0] == 'OFFLINE'


@pytest.mark.parametrize('reason,state', [('media-empty-warning', 'OUT_OF_PAPER'), ('media-jam-error', 'ERROR'), ('door-open-error', 'ERROR'), ('connecting-to-device', 'OFFLINE')])
def test_printer_reasons_override_busy(monkeypatch, reason, state):
    monkeypatch.setattr('app.services.printer_health.reachable', lambda *args: True)
    assert observe({'printer-state': 4, 'printer-state-reasons': [reason]})[0] == state


def test_tcp_probe_is_bounded_and_offline_is_cached(monkeypatch):
    _cache.clear()
    import socket
    from unittest.mock import MagicMock
    connection = MagicMock()
    connection.__enter__.return_value = connection
    connection.connect.side_effect = TimeoutError()
    monkeypatch.setattr('app.services.printer_health.resolve_target',
                        lambda host, port: (socket.AF_INET, socket.SOCK_STREAM, 6, '', ('192.168.1.10', port)))
    monkeypatch.setattr('socket.socket', lambda *args: connection)
    assert reachable('ipp://192.168.1.10/ipp/print') is False
    assert reachable('ipp://192.168.1.10/ipp/print') is False
    assert connection.connect.call_count == 1
    connection.settimeout.assert_called_once_with(1.5)


def test_uninstalled_advertised_printer_is_discovered_and_mapping_provisions(monkeypatch):
    run = Mock(return_value=Mock(stdout='HP Test\tipp://hp.local:631/ipp/print\n', returncode=0))
    monkeypatch.setattr('app.services.printer_discovery.subprocess.run', run)
    monkeypatch.setattr('socket.gethostbyname', lambda host: '192.0.2.7')
    discovery = PrinterDiscovery()
    printer = discovery.scan()[0]
    assert printer['status'] == 'DISCOVERED'
    assert printer['device_uri'] == 'ipp://192.0.2.7/ipp/print'
    assert run.call_count == 1  # Discovery itself creates no queue.
    discovery.provision([printer], set())
    assert run.call_args.args[0][0] == '/usr/sbin/lpadmin'
    assert printer['device_uri'] in run.call_args.args[0]
    discovery.provision([printer], {printer['cups_printer_name'].upper()})
    assert run.call_count == 2


def test_arbitrary_server_assignment_cannot_configure_undiscovered_device(monkeypatch):
    run = Mock()
    monkeypatch.setattr('app.services.printer_discovery.subprocess.run', run)
    PrinterDiscovery().provision([{'cups_printer_name': 'bad', 'device_uri': 'file:/dev/null'}], set())
    run.assert_not_called()


def test_existing_offline_job_reports_pause_then_completion_without_resubmit(monkeypatch):
    service = CupsService()
    service.has_pycups = True
    service.mock_mode = False
    service.cups = Mock()
    conn = service.cups.Connection.return_value
    conn.getJobAttributes.side_effect = [{'job-state': 5}, {'job-state': 9}]
    conn.getPrinterAttributes.return_value = {'device-uri': 'ipp://192.0.2.1/ipp/print', 'printer-state': 4}
    monkeypatch.setattr('app.services.printer_health.reachable', lambda *args: False)
    monkeypatch.setattr('time.sleep', lambda _: None)
    callback = Mock()
    assert service.monitor_job('6', on_status_callback=callback, target_printer='HP') == 'COMPLETED'
    assert callback.call_args.kwargs['error_code'] == 'OFFLINE'
    conn.printFile.assert_not_called()


def test_scan_skips_malformed_and_duplicate_advertisements(monkeypatch):
    run = Mock(return_value=Mock(stdout='Bad\tipp://device.local:bad/ipp/print\n' +
                                 'Printer\tipp://device.local:631/ipp/print\n' * 2))
    monkeypatch.setattr('app.services.printer_discovery.subprocess.run', run)
    monkeypatch.setattr('socket.gethostbyname', lambda _: '192.168.1.40')
    discovery = PrinterDiscovery()
    assert len(discovery.scan()) == len(discovery.scan()) == 1
    assert run.call_count == 1
    discovery.scan(force=True)
    assert run.call_count == 2


def test_heartbeat_reports_all_queues_without_retargeting_by_name(monkeypatch):
    from app.services.backend_client import BackendClient
    from app.services.cups_service import cups_service
    from app.config import config
    monkeypatch.setattr(config, 'MOCK_CUPS', False)
    monkeypatch.setattr(cups_service, 'mock_mode', False)
    monkeypatch.setattr(cups_service, 'has_pycups', True)
    monkeypatch.setattr(cups_service, 'cups', Mock())
    conn = cups_service.cups.Connection.return_value
    conn.getPrinters.return_value = {
        'Laser_00000000': {'device-uri': 'ipp://192.168.1.23/ipp/print', 'printer-state': 3},
        'Desk': {'device-uri': 'usb://device/usb', 'printer-state': 4, 'queued-job-count': 2,
                 'color-supported': False, 'sides-supported': 'two-sided-long-edge'}}
    run = Mock(return_value=Mock(stdout='Laser\tipp://device.local:631/ipp/print\n'))
    monkeypatch.setattr('app.services.printer_discovery.subprocess.run', run)
    monkeypatch.setattr('socket.gethostbyname', lambda _: '192.168.1.40')
    monkeypatch.setattr('app.services.printer_health.reachable', lambda uri, force: uri.startswith('usb'))
    client = BackendClient()
    client.session = Mock()
    response = client.session.post.return_value
    response.status_code = 200
    response.json.return_value = {'status': 'OK', 'assignments': []}
    assert client.connection_status() == 'waiting'
    assert client.send_heartbeat(force=True)
    assert client.connection_status() == 'connected'
    rows = client.session.post.call_args.kwargs['json']['printers']
    assert [p['status'] for p in rows] == ['OFFLINE', 'BUSY', 'DISCOVERED']
    assert rows[0]['ip_address'] == '192.168.1.23'
    assert rows[1]['jobs'] == 2 and rows[1]['supports_color'] is False and rows[1]['supports_duplex']
    assert run.call_count == 1 and run.call_args.args[0][0] == 'ippfind'
    client._heartbeat = (-1000, True)
    assert client.connection_status() == 'disconnected'
    response.status_code = 403
    assert not client.send_heartbeat()
    assert client.connection_status() == 'disconnected'
