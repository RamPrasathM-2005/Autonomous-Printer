import json
import pytest
from cryptography.fernet import Fernet
from app.config.settings import settings
from app.utils.crypto import encrypt_value, decrypt_value, hash_release_code, release_code_hashes


def test_rotation_preserves_existing_codes_and_station_scope(tmp_path, monkeypatch):
    key = tmp_path / 'keys.json'
    ring = {'active': 'v1', 'keys': {'v1': {'encryption': Fernet.generate_key().decode(),
                                         'hmac': Fernet.generate_key().decode()}}}
    key.write_text(json.dumps(ring)); key.chmod(0o600)
    monkeypatch.setattr(settings, 'OTP_KEYRING_FILE', str(key))
    encrypted = encrypt_value('123456')
    digest = hash_release_code('123456', 'station-one')
    assert digest != hash_release_code('123456', 'station-two')
    monkeypatch.setattr(settings, 'JWT_SECRET_KEY', 'changed-independent-signing-key')
    assert decrypt_value(encrypted) == '123456'
    assert hash_release_code('123456', 'station-one') == digest
    ring['keys']['v2'] = {'encryption': Fernet.generate_key().decode(), 'hmac': Fernet.generate_key().decode()}
    ring['active'] = 'v2'
    key.write_text(json.dumps(ring))
    assert decrypt_value(encrypted) == '123456'
    assert digest in release_code_hashes('123456', 'station-one')
    assert encrypt_value('123456').startswith('v2:')


def test_missing_or_reused_keys_fail_closed(tmp_path, monkeypatch):
    key = tmp_path / 'keys.json'
    monkeypatch.setattr(settings, 'OTP_KEYRING_FILE', str(key))
    with pytest.raises(RuntimeError, match='unavailable'):
        encrypt_value('123456')
    shared = Fernet.generate_key().decode()
    key.write_text(json.dumps({'active': 'v1', 'keys': {'v1': {'encryption': shared, 'hmac': shared}}}))
    key.chmod(0o600)
    with pytest.raises(RuntimeError, match='independent'):
        encrypt_value('123456')
