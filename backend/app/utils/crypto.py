import secrets
import hashlib
import base64
from cryptography.fernet import Fernet
from app.config.settings import settings

def keyring():
    import json
    import os
    from pathlib import Path
    path = Path(settings.OTP_KEYRING_FILE)
    if not settings.OTP_KEYRING_FILE or not path.is_file():
        raise RuntimeError('OTP keyring is unavailable.')
    if os.name != 'nt' and path.stat().st_mode & 0o077:
        raise RuntimeError('OTP keyring permissions must be 0600 or 0400.')
    value = json.loads(path.read_text(encoding='utf-8'))
    active = value['active']
    import re
    if not re.fullmatch(r'[A-Za-z0-9_-]{1,32}', active):
        raise RuntimeError('Invalid OTP key identifier.')
    entry = value['keys'][active]
    enc = base64.urlsafe_b64decode(entry['encryption'])
    mac = base64.urlsafe_b64decode(entry['hmac'])
    if len(enc) != 32 or len(mac) != 32 or enc == mac:
        raise RuntimeError('OTP encryption and HMAC keys must be independent 32-byte keys.')
    if any(k == settings.JWT_SECRET_KEY.encode() for k in (enc, mac)):
        raise RuntimeError('OTP keys must be separate from authentication signing.')
    return value


def encrypt_value(plain_text: str) -> str:
    ring = keyring()
    key_id = ring['active']
    return key_id + ':' + Fernet(ring['keys'][key_id]['encryption'].encode()).encrypt(plain_text.encode()).decode()


def decrypt_value(cipher_text: str) -> str:
    ring = keyring()
    if ':' in cipher_text:
        key_id, token = cipher_text.split(':', 1)
        entry = ring['keys'].get(key_id)
        if not entry:
            raise RuntimeError('Required historical OTP encryption key is unavailable.')
        return Fernet(entry['encryption'].encode()).decrypt(token.encode()).decode()
    legacy = ring.get('legacy_encryption')
    if not legacy:
        raise RuntimeError('Legacy OTP decryption key is required for migration.')
    return Fernet(legacy.encode()).decrypt(cipher_text.encode()).decode()


def generate_secure_otp(length: int = 6) -> str:
    """Generates a cryptographically secure numeric OTP."""
    digits = "0123456789"
    return "".join(secrets.choice(digits) for _ in range(length))

def hash_sha256(data: str | bytes) -> str:
    """Computes SHA-256 hash of a string or byte sequence."""
    if isinstance(data, str):
        data = data.encode('utf-8')
    return hashlib.sha256(data).hexdigest()

def compute_file_sha256(file_path: str) -> str:
    """Computes SHA-256 hash of a file on disk in chunks."""
    sha256 = hashlib.sha256()
    with open(file_path, "rb") as f:
        while chunk := f.read(65536):
            sha256.update(chunk)
    return sha256.hexdigest()


def hash_release_code(value: str, station_id: str = '', key_id: str = None) -> str:
    import hmac
    ring = keyring()
    entry = ring['keys'][key_id or ring['active']]
    message = ('release:' + station_id + ':' + value).encode()
    return hmac.new(base64.urlsafe_b64decode(entry['hmac']), message, hashlib.sha256).hexdigest()


def release_code_hashes(value: str, station_id: str):
    return [hash_release_code(value, station_id, key_id) for key_id in [keyring()['active']] + [k for k in keyring()['keys'] if k != keyring()['active']]]
