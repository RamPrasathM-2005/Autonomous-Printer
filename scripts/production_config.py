"""Load production credentials explicitly; never guess a development database."""
import os
from pathlib import Path


def load_configuration(env_file, database_url=None, storage_dir=None):
    values = {}
    if env_file:
        from dotenv import dotenv_values
        path = Path(env_file)
        if not path.is_file():
            raise ValueError('Production environment file does not exist.')
        values = dotenv_values(path, interpolate=False)
    database_url = database_url or values.get('DATABASE_URL') or os.environ.get('DATABASE_URL')
    storage_dir = storage_dir or values.get('STORAGE_ROOT') or os.environ.get('STORAGE_ROOT')
    if not database_url or not storage_dir:
        raise ValueError('Supply --env-file or explicit database/storage configuration.')
    if storage_dir == '/data/storage':
        raise ValueError('Supply --storage-dir /var/lib/achuppori/storage for host backup/restore.')
    return database_url, storage_dir
