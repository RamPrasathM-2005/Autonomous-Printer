"""Streaming authenticated backup encryption using a separately managed key file."""
import base64
import os
from pathlib import Path
from cryptography.hazmat.primitives.ciphers import Cipher, algorithms, modes

HEADER = b'ACHUPPORI-BACKUP-1\n'


def load_key():
    path = Path(os.environ.get('ACHUPPORI_BACKUP_KEY_FILE', '/etc/achuppori/keys/backup.key'))
    if not path.is_file() or (os.name != 'nt' and path.stat().st_mode & 0o077):
        raise ValueError('Private backup encryption key is unavailable or has unsafe permissions.')
    key = base64.urlsafe_b64decode(path.read_bytes().strip())
    if len(key) != 32:
        raise ValueError('Backup key must contain 32 random bytes encoded as base64url.')
    return key


def encrypt(source, destination):
    key = load_key()
    nonce = os.urandom(12)
    cipher = Cipher(algorithms.AES(key), modes.GCM(nonce)).encryptor()
    cipher.authenticate_additional_data(HEADER)
    with open(source, 'rb') as incoming, open(destination, 'xb') as outgoing:
        os.chmod(destination, 0o600)
        outgoing.write(HEADER + nonce)
        while chunk := incoming.read(1024 * 1024):
            outgoing.write(cipher.update(chunk))
        outgoing.write(cipher.finalize())
        outgoing.write(cipher.tag)


def decrypt(source, destination):
    key = load_key()
    created = False
    try:
        with open(source, 'rb') as incoming, open(destination, 'xb') as outgoing:
            created = True
            os.chmod(destination, 0o600)
            if incoming.read(len(HEADER)) != HEADER:
                raise ValueError('Unsupported encrypted backup format.')
            nonce = incoming.read(12)
            incoming.seek(-16, 2)
            tag = incoming.read(16)
            remaining = incoming.tell() - len(HEADER) - 12 - 16
            incoming.seek(len(HEADER) + 12)
            cipher = Cipher(algorithms.AES(key), modes.GCM(nonce, tag)).decryptor()
            cipher.authenticate_additional_data(HEADER)
            while remaining > 0:
                chunk = incoming.read(min(1024 * 1024, remaining))
                if not chunk:
                    raise ValueError('Truncated backup.')
                remaining -= len(chunk)
                outgoing.write(cipher.update(chunk))
            outgoing.write(cipher.finalize())
    except BaseException:
        if created:
            Path(destination).unlink(missing_ok=True)
        raise
