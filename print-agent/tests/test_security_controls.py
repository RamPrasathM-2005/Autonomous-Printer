from unittest.mock import Mock


def test_remote_network_cannot_operate_keypad(agent_client, monkeypatch):
    release = Mock()
    monkeypatch.setattr('app.routes.local.backend_client.release_job', release)
    response = agent_client.post('/local/release', json={'otp': '123456'}, environ_overrides={'REMOTE_ADDR': '192.168.1.50'})
    assert response.status_code == 403
    release.assert_not_called()


def test_cross_origin_browser_cannot_operate_keypad(agent_client):
    response = agent_client.post('/local/release', json={'otp': '123456'}, headers={'Origin': 'https://attacker.example'})
    assert response.status_code == 403
    assert agent_client.post('/local/release', data='otp=123456').status_code == 415


def test_wrong_codes_never_lock_the_shared_station(agent_client):
    # Many students share one kiosk: a mistyped code must not make the next student wait.
    for _ in range(25):
        assert agent_client.post('/local/release', json={'otp': 'bad'}).status_code == 400


def test_json_arrays_are_rejected_without_server_error(agent_client):
    assert agent_client.post('/local/release', json=[1, 2]).status_code == 400


def test_kiosk_has_browser_security_headers(agent_client):
    response = agent_client.get('/kiosk')
    assert response.headers['X-Frame-Options'] == 'DENY'
    assert response.headers['X-Content-Type-Options'] == 'nosniff'


def test_dns_rebinding_host_cannot_operate_keypad(agent_client):
    response = agent_client.post('/local/release', json={'otp': '123456'},
        headers={'Host': 'attacker.example', 'Origin': 'http://attacker.example'})
    assert response.status_code == 403


def test_printer_enumeration_routes_require_internal_token(agent_client):
    from app.config import config

    for path in ('/local/cups-printers', '/local/detected-printers'):
        assert agent_client.get(path).status_code == 401
        assert agent_client.get(
            path,
            headers={'Authorization': f'Bearer {config.INTERNAL_AGENT_TOKEN}'},
        ).status_code == 200


def test_printer_fault_reason_string_is_not_split_into_characters(monkeypatch):
    from app.services import printer_health
    monkeypatch.setattr(printer_health, "reachable", lambda *args: True)
    state, _ = printer_health.observe({"printer-state-reasons": "toner-empty-error", "printer-state": 3})
    assert state == "ERROR"
