import io
import json
import zipfile
import pytest
from types import SimpleNamespace
from app.db.models.user import UserRole
from tests.conftest import create_sample_pdf


def test_forged_guest_is_rejected(client):
    response = client.get('/api/orders', headers={'X-Customer-Session': 'sess_' + 'a' * 32})
    assert response.status_code == 401


def test_refresh_rotation_and_logout_revoke_access(client, test_user):
    tokens = client.post('/api/auth/login', json={'email': test_user.email, 'password': 'SecurePass123!'}).json()
    renewed = client.post('/api/auth/refresh', json={'refresh_token': tokens['refresh_token']})
    assert renewed.status_code == 200
    assert renewed.json()['refresh_token'] != tokens['refresh_token']
    assert client.post('/api/auth/refresh', json={'refresh_token': tokens['refresh_token']}).status_code == 401
    assert client.post('/api/auth/logout', json={'refresh_token': renewed.json()['refresh_token']}).status_code == 200
    for access in (tokens['access_token'], renewed.json()['access_token']):
        assert client.get('/api/auth/me', headers={'Authorization': 'Bearer ' + access}).status_code == 401


def test_browser_cookies_and_origin_enforcement(client, test_user):
    origin = {'Origin': 'https://nec.edu.in'}
    response = client.post('/api/auth/login', headers=origin,
                           json={'email': test_user.email, 'password': 'SecurePass123!'})
    assert response.status_code == 200
    token = response.json()['access_token']
    assert token.startswith('browser-student.')
    assert all('HttpOnly' in cookie and 'SameSite=strict' in cookie for cookie in response.headers.get_list('set-cookie'))
    headers = {'Authorization': 'Bearer ' + token}
    assert client.get('/api/auth/me', headers=headers).status_code == 200
    assert client.put('/api/auth/me', headers={**headers, 'Origin': 'https://attacker.invalid'},
                      json={'full_name': 'Changed'}).status_code == 403
    refresh = response.json()['refresh_token']
    assert client.post('/api/auth/refresh', headers=origin, json={'refresh_token': refresh}).status_code == 200
    client.cookies.clear()
    assert client.get('/api/auth/me', headers=headers).status_code == 401


def test_email_challenge_persists_only_hash_and_is_single_use(client, test_user, db_session, isolate_email_delivery):
    from app.db.models.security_state import EmailChallenge
    from app.services.auth_service import AuthService
    client.post('/api/auth/send-otp', json={'email': test_user.email, 'purpose': 'login'})
    code = isolate_email_delivery[test_user.email]
    record = db_session.get(EmailChallenge, test_user.email)
    assert code not in record.code_hash
    AuthService._email_otps.clear()
    body = {'email': test_user.email, 'otp': code}
    assert client.post('/api/auth/student/login', json=body).status_code == 200
    assert client.post('/api/auth/student/login', json=body).status_code == 400


def test_rate_limits_survive_limiter_recreation(db_session):
    from app.utils.rate_limit import RateLimiter
    from app.utils.errors import AppException
    RateLimiter().check(('shared', 'key'), 1, 60, db=db_session)
    with pytest.raises(AppException) as error:
        RateLimiter().check(('shared', 'key'), 1, 60, db=db_session)
    assert error.value.status_code == 429


def test_pdf_active_content_rejected_and_temp_removed(client):
    from pypdf import PdfWriter
    from app.services.storage_service import storage_service
    before = set(storage_service.get_temp_dir().glob('upload_*'))
    writer = PdfWriter()
    writer.add_blank_page(72, 72)
    from pypdf.generic import NameObject, DictionaryObject, TextStringObject
    writer._root_object[NameObject('/OpenAction')] = DictionaryObject({
        NameObject('/S'): NameObject('/JavaScript'), NameObject('/JS'): TextStringObject('app.alert("unsafe")')})
    output = io.BytesIO()
    writer.write(output)
    response = client.post('/api/documents/upload', files={'file': ('active.pdf', output.getvalue(), 'application/pdf')})
    assert response.status_code == 400
    assert set(storage_service.get_temp_dir().glob('upload_*')) == before
    assert client.post('/api/documents/upload', files={'file': ('safe.pdf', create_sample_pdf(1), 'application/pdf')}).status_code == 201


@pytest.mark.parametrize('uri', ['http://127.0.0.1/admin', 'socket://169.254.169.254:9100',
                                'ipp://10.1.1.1:22/', 'socket://8.8.8.8:9100', 'file:///etc/passwd'])
def test_unsafe_printer_targets_rejected(uri):
    from app.utils.printer_security import validate_uri
    with pytest.raises(ValueError):
        validate_uri(uri)


def test_lan_and_usb_printers_preserved():
    from app.utils.printer_security import validate_uri, validate_queue
    assert validate_uri('socket://192.168.1.10:9100') == ('192.168.1.10', 9100)
    assert validate_uri('ipp://10.0.1.15:631/ipp/print') == ('10.0.1.15', 631)
    assert validate_uri('usb://TOSHIBA/e-STUDIO?serial=123') is None
    assert validate_queue('Toshba-studio2329A') == 'Toshba-studio2329A'
    with pytest.raises(ValueError):
        validate_queue('-hattacker')


def test_compressed_roster_bomb_rejected(db_session):
    from app.services.admin_service import AdminService
    from app.utils.errors import AppException
    output = io.BytesIO()
    with zipfile.ZipFile(output, 'w', compression=zipfile.ZIP_DEFLATED) as archive:
        archive.writestr('xl/worksheets/sheet1.xml', b'A' * 1000000)
    with pytest.raises(AppException) as error:
        AdminService.import_roster(output.getvalue(), 'roster.xlsx', db_session,
                                    SimpleNamespace(role=UserRole.SUPER_ADMIN))
    assert error.value.status_code == 422


def test_spreadsheet_control_characters_do_not_hide_formula():
    from app.services.export_service import safe_spreadsheet_text
    assert safe_spreadsheet_text('\x00\t=HYPERLINK("https://evil")').startswith("'")


def test_upgrade_preserves_paid_guest_and_encrypts_legacy_codes(client, db_session, test_print_server, gateway):
    from copy import deepcopy
    from tests.test_non_expiring_order_codes import paid_order
    from app.db.models.order import Order
    from app.db.models.security_state import GuestSession, PrinterReleaseCode, SecurityMigration
    from app.config.security import hash_token
    from app.services.otp_service import otp_service
    from app.services.security_migration import migrate_security_state, migrate_guest_owners
    order_id = paid_order(client, test_print_server, gateway)
    order = db_session.get(Order, order_id)
    codes = otp_service.get_otp_for_order(db_session, order_id)[2]
    config = deepcopy(order.print_settings)
    # Pre-upgrade guest records stored the original session credential.
    from app.db.models.document import Document
    token = client.headers['X-Customer-Session']
    config['session_token'] = token
    document = db_session.get(Document, order.document_id)
    document.session_token = token
    order.user_id = document.user_id = None
    client.headers.pop('Authorization')
    for queue, item in config['printer_otps'].items():
        item.pop('encrypted_value')
        item['otp'] = codes[queue]['otp']
    order.print_settings = config
    db_session.query(GuestSession).delete()
    db_session.query(PrinterReleaseCode).delete()
    db_session.query(SecurityMigration).delete()
    db_session.commit()
    migrate_security_state(db_session)
    migrate_security_state(db_session)
    migrate_guest_owners(db_session)
    db_session.refresh(order)
    for queue, item in order.print_settings['printer_otps'].items():
        assert 'otp' not in item and item['encrypted_value']
        assert db_session.get(PrinterReleaseCode, item['otp_hash']).order_id == order_id
    assert db_session.get(GuestSession, hash_token(client.headers['X-Customer-Session']))
    assert otp_service.get_otp_for_order(db_session, order_id)[2] == codes
    response = client.get('/api/orders/' + order_id)
    assert response.status_code == 200
    assert 'encrypted_value' not in response.text


def test_refresh_reuse_revokes_the_rotated_family(client, test_user):
    tokens = client.post('/api/auth/login', json={'email': test_user.email, 'password': 'SecurePass123!'}).json()
    rotated = client.post('/api/auth/refresh', json={'refresh_token': tokens['refresh_token']}).json()
    assert client.post('/api/auth/refresh', json={'refresh_token': tokens['refresh_token']}).status_code == 401
    assert client.post('/api/auth/refresh', json={'refresh_token': rotated['refresh_token']}).status_code == 401
    assert client.get('/api/auth/me', headers={'Authorization': 'Bearer ' + rotated['access_token']}).status_code == 401


def test_guest_browser_cookie_cannot_be_replaced_by_marker_alone(client):
    client.headers.pop('X-Customer-Session', None)
    response = client.post('/api/sessions', headers={'Origin': 'https://nec.edu.in'})
    assert response.status_code == 201
    marker = response.json()['token']
    headers = {'X-Customer-Session': marker, 'Authorization': 'Bearer ' + marker}
    assert client.get('/api/orders', headers=headers).status_code == 200
    client.cookies.clear()
    assert client.get('/api/orders', headers=headers).status_code == 401


def test_oversized_chunked_request_is_bounded(client, monkeypatch):
    from app.config.settings import settings
    monkeypatch.setattr(settings, 'MAX_UPLOAD_MB', 1)
    def chunks():
        for _ in range(4):
            yield b'x' * 1024 * 1024
    response = client.post('/api/auth/login', content=chunks(), headers={'Content-Type': 'application/json'})
    assert response.status_code == 413
