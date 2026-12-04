import time
from types import SimpleNamespace
import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from app.config.security import hash_password
from app.config.settings import settings
from app.db.models.user import User, UserRole
from app.services import staff_access


@pytest.mark.parametrize('route', ['/api/auth/login', '/api/auth/admin/login'])
def test_staff_sign_in_binds_verified_identity_and_rejects_old_sessions(client, db_session, monkeypatch, route):
    email = 'staff@nec.edu.in'
    credentials = {'email': email, 'password': 'synthetic-password-for-test'}
    db_session.add(User(email=email, password_hash=hash_password(credentials['password']), role=UserRole.ADMIN))
    db_session.commit()
    old = client.post(route, json=credentials).json()
    monkeypatch.setattr(settings, 'ENVIRONMENT', 'production')
    assert client.post(route, json=credentials).status_code == 503
    monkeypatch.setattr(settings, 'STAFF_ACCESS_TEAM', 'campus')
    monkeypatch.setattr(settings, 'STAFF_ACCESS_AUDIENCE', 'staff-app')
    private = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    monkeypatch.setattr(staff_access, '_keys', lambda issuer: SimpleNamespace(
        get_signing_key_from_jwt=lambda _: SimpleNamespace(key=private.public_key())))
    now = int(time.time())
    claims = dict(sub='staff-id', email=email, type='app', exp=now+600, iat=now-1,
                  aud='staff-app', iss='https://campus.cloudflareaccess.com')
    def login(**changes):
        assertion = jwt.encode({**claims, **changes}, private, algorithm='RS256')
        return client.post(route, json=credentials, headers={'Cf-Access-Jwt-Assertion': assertion})
    assert client.post(route, json=credentials).status_code == 403
    for changes in [dict(email='other@nec.edu.in'), dict(aud='other'), dict(exp=now-5), dict(type='org')]:
        assert login(**changes).status_code == 403
    assert client.get('/api/auth/admin/me', headers={'Authorization':'Bearer '+old['access_token']}).status_code == 401
    assert client.post('/api/auth/refresh', json={'refresh_token':old['refresh_token']}).status_code == 401
    good = login()
    assert good.status_code == 200
    refreshed = client.post('/api/auth/refresh', json={'refresh_token':good.json()['refresh_token']})
    assert refreshed.status_code == 200
    token = refreshed.json()['access_token']
    assert client.get('/api/auth/admin/me', headers={'Authorization':'Bearer '+token}).status_code == 200
    assert jwt.decode(token, options={'verify_signature': False})['admin_session_exp'] <= claims['exp']


def test_explicit_opt_out_allows_password_only_admin_sign_in(client, db_session, monkeypatch):
    email = 'operator@nec.edu.in'
    credentials = {'email': email, 'password': 'synthetic-password-for-test'}
    db_session.add(User(email=email, password_hash=hash_password(credentials['password']), role=UserRole.SUPER_ADMIN))
    db_session.commit()
    monkeypatch.setattr(settings, 'ENVIRONMENT', 'production')
    # Default stays secure: production refuses admin sign-in without Access.
    assert client.post('/api/auth/admin/login', json=credentials).status_code == 503
    monkeypatch.setattr(settings, 'STAFF_ACCESS_REQUIRED', False)
    assert not staff_access.required()
    signed_in = client.post('/api/auth/admin/login', json=credentials)
    assert signed_in.status_code == 200
    token = signed_in.json()['access_token']
    assert client.get('/api/auth/admin/me', headers={'Authorization': 'Bearer ' + token}).status_code == 200
