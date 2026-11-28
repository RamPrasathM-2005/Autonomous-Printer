import json
import pytest
from cryptography.fernet import Fernet
from cryptography.exceptions import InvalidTag
from scripts.backup_crypto import encrypt, decrypt
from scripts.security_monitor import Monitor


def test_backup_tampering_never_leaves_plaintext(tmp_path, monkeypatch):
    key = tmp_path / 'key'
    key.write_bytes(Fernet.generate_key())
    key.chmod(0o600)
    monkeypatch.setenv('ACHUPPORI_BACKUP_KEY_FILE', str(key))
    source, sealed, restored = [tmp_path / name for name in ('source', 'sealed', 'restored')]
    source.write_bytes(b'private document' * 1000)
    encrypt(source, sealed)
    value = bytearray(sealed.read_bytes())
    value[-1] ^= 1
    sealed.write_bytes(value)
    with pytest.raises(InvalidTag):
        decrypt(sealed, restored)
    assert not restored.exists()


def test_monitor_threshold_window_redaction_and_cooldown():
    monitor = Monitor()
    line = json.dumps({'event': 'authentication_failed', 'password': 'never-copy'})
    for now in range(19):
        assert monitor.feed(line, now) is None
    alert = monitor.feed(line, 19)
    assert alert == {'alert': 'authentication_failed', 'count': 20, 'window_seconds': 300}
    assert monitor.feed(line, 20) is None
    assert monitor.feed(line, 500) is None
    assert monitor.feed('malformed') is None


def test_decrypt_preserves_existing_destination(tmp_path, monkeypatch):
    key = tmp_path / 'key'
    key.write_bytes(Fernet.generate_key()); key.chmod(0o600)
    monkeypatch.setenv('ACHUPPORI_BACKUP_KEY_FILE', str(key))
    source, destination = tmp_path / 'source', tmp_path / 'existing'
    source.write_bytes(b'invalid')
    destination.write_bytes(b'preserve')
    with pytest.raises(FileExistsError):
        decrypt(source, destination)
    assert destination.read_bytes() == b'preserve'
