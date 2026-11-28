import pytest
from fastapi.testclient import TestClient
from app.main import app
from app.db.session import get_db
from app.db.models.user import User, UserRole
from app.config.security import hash_password
from app.db.models.refresh_token import RefreshToken

@pytest.mark.parametrize('role', [UserRole.ADMIN, UserRole.SUPER_ADMIN])
def test_admin_login_and_logout(db_session, role):
    user = User(email='admin@printplatform.local', password_hash=hash_password('AdminPass123!'), role=role, is_active=True)
    db_session.add(user)
    db_session.commit()
    app.dependency_overrides[get_db] = lambda: db_session
    try:
        client = TestClient(app)
        response = client.post('/api/auth/admin/login', json={'email': user.email, 'password': 'AdminPass123!'})
        assert response.status_code == 200, response.text
        tokens = response.json()
        headers = {'Authorization': 'Bearer ' + tokens['access_token']}
        assert client.get('/api/auth/admin/me', headers=headers).json()['role'] == role.value
        assert client.post('/api/auth/logout', json={'refresh_token': tokens['refresh_token']}).status_code == 200
        assert client.post('/api/auth/refresh', json={'refresh_token': tokens['refresh_token']}).status_code == 401
    finally:
        app.dependency_overrides.clear()

@pytest.mark.parametrize('role,active,password,expected', [
    (UserRole.USER, True, 'correct', 403),
    (UserRole.ADMIN, False, 'correct', 403),
    (UserRole.ADMIN, True, 'wrong', 401),
])
def test_admin_login_rejects_without_issuing_tokens(db_session, role, active, password, expected):
    user = User(email='login@example.com', password_hash=hash_password('correct'), role=role, is_active=active)
    db_session.add(user)
    db_session.commit()
    before = db_session.query(RefreshToken).count()
    app.dependency_overrides[get_db] = lambda: db_session
    try:
        client = TestClient(app)
        assert client.post('/api/auth/admin/login', json={'email': user.email, 'password': password}).status_code == expected
        assert db_session.query(RefreshToken).count() == before
        assert client.get('/api/auth/admin/me').status_code == 401
    finally:
        app.dependency_overrides.clear()


@pytest.mark.parametrize('role', [UserRole.ADMIN, UserRole.SUPER_ADMIN])
def test_admin_absolute_deadline_and_legacy_sessions(client, db_session, role):
    import time
    from datetime import timedelta
    from app.services.auth_service import AuthService
    from app.config.security import decode_token, create_access_token, create_refresh_token, hash_token
    from app.utils.errors import AppException
    user = User(email='deadline@nec.edu.in', role=role, is_active=True)
    db_session.add(user)
    db_session.commit()
    _, access, refresh, _ = AuthService._issue_tokens(db_session, user)
    claims = decode_token(access)
    assert 14390 < claims['admin_session_exp'] - time.time() <= 14400
    assert claims['exp'] - time.time() <= 900
    renewed, refresh, _ = AuthService.refresh_access_token(db_session, refresh)
    assert decode_token(renewed)['admin_session_exp'] == claims['admin_session_exp']
    for deadline in (None, int(time.time()) - 1):
        data = {'sub': str(user.id), 'role': role.value}
        if deadline is not None:
            data['admin_session_exp'] = deadline
        old_access = create_access_token(data, timedelta(hours=6))
        assert client.get('/api/auth/admin/me', headers={'Authorization': 'Bearer ' + old_access}).status_code == 401
        old_refresh = create_refresh_token(data)
        row = db_session.query(RefreshToken).filter_by(token_hash=hash_token(refresh)).one()
        row.token_hash = hash_token(old_refresh)
        db_session.commit()
        with pytest.raises(AppException) as error:
            AuthService.refresh_access_token(db_session, old_refresh)
        assert error.value.status_code == 401
        row.token_hash = hash_token(refresh)
        db_session.commit()
    data = {'sub': str(user.id), 'role': role.value, 'admin_session_exp': int(time.time()) + 30}
    short_refresh = create_refresh_token(data)
    row = db_session.query(RefreshToken).filter_by(token_hash=hash_token(refresh)).one()
    row.token_hash = hash_token(short_refresh)
    db_session.commit()
    renewed, _, expires = AuthService.refresh_access_token(db_session, short_refresh)
    assert 0 < expires <= 30
    assert decode_token(renewed)['exp'] <= data['admin_session_exp']
