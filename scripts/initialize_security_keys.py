"""Create independent private keys without changing existing authentication secrets."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
from cryptography.fernet import Fernet


def initialize(directory, legacy_env=None):
    root = Path(directory).resolve()
    repository = Path(__file__).resolve().parents[1]
    if root == repository or root.is_relative_to(repository):
        raise ValueError('Store security keys outside the repository.')
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if os.name != 'nt':
        os.chmod(root, 0o700)
    ring_path, backup_path = root / 'otp-keys.json', root / 'backup.key'
    if ring_path.exists() or backup_path.exists():
        raise ValueError('Existing keys preserved. Use the documented rotation procedure.')
    ring = {'active': 'v1', 'keys': {'v1': {'encryption': Fernet.generate_key().decode(),
                                           'hmac': Fernet.generate_key().decode()}}}
    if legacy_env:
        from dotenv import dotenv_values
        secret = dotenv_values(legacy_env, interpolate=False).get('JWT_SECRET_KEY')
        if not secret:
            raise ValueError('Existing JWT secret is required to preserve legacy paid codes.')
        ring['legacy_encryption'] = base64.urlsafe_b64encode(hashlib.sha256(secret.encode()).digest()).decode()
    for path, data in ((ring_path, json.dumps(ring)), (backup_path, Fernet.generate_key().decode())):
        descriptor = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        with os.fdopen(descriptor, 'w') as stream:
            stream.write(data + '\n')
    return ring_path, backup_path


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--directory', required=True)
    parser.add_argument('--legacy-env', help='Existing private environment file, read only for legacy decryption')
    args = parser.parse_args()
    initialize(args.directory, args.legacy_env)
    print('Created private OTP and backup key files. Keep a separate encrypted recovery copy.')
