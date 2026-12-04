"""Read-only production preflight. Never print connection strings or secrets."""
import argparse
import re
import sys
from pathlib import Path


class ConfigurationError(Exception):
    pass


def staff_access_enabled(settings):
    # Older settings objects (and tests) without the flag keep the secure default.
    return getattr(settings, 'STAFF_ACCESS_REQUIRED', True) is not False


def validate_configuration(settings, engine, payment_mode=None):
    required = ('JWT_SECRET_KEY', 'ADMIN_EMAIL', 'SMTP_HOST', 'SMTP_USER',
                'SMTP_PASSWORD', 'SMTP_FROM_EMAIL', 'RAZORPAY_KEY_ID',
                'RAZORPAY_KEY_SECRET', 'RAZORPAY_WEBHOOK_SECRET')
    if staff_access_enabled(settings):
        required += ('STAFF_ACCESS_TEAM', 'STAFF_ACCESS_AUDIENCE')
    invalid = [key for key in required if not str(getattr(settings, key, '')).strip()
               or 'REPLACE_' in str(getattr(settings, key, ''))]
    if invalid:
        raise ConfigurationError('Configure: ' + ', '.join(invalid))
    if settings.ENVIRONMENT.lower() not in ('production', 'prod') or engine.dialect.name != 'mysql':
        raise ConfigurationError('This deployment requires production mode and MySQL.')
    if settings.EMAIL_PROVIDER != 'smtp':
        raise ConfigurationError('Production requires EMAIL_PROVIDER=smtp.')
    if settings.ROOT_PATH != '/achuppori':
        raise ConfigurationError('Set ROOT_PATH=/achuppori for the college Apache routes.')
    if not settings.ALLOWED_ORIGINS or any(
            origin != 'https://nec.edu.in' for origin in settings.ALLOWED_ORIGINS):
        raise ConfigurationError('Set ALLOWED_ORIGINS=["https://nec.edu.in"].')
    if staff_access_enabled(settings) and not re.fullmatch(
            r'[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?', settings.STAFF_ACCESS_TEAM):
        raise ConfigurationError('STAFF_ACCESS_TEAM must be the Cloudflare team slug, not a URL.')
    if not re.fullmatch(r'rzp_(test|live)_[A-Za-z0-9]+', settings.RAZORPAY_KEY_ID):
        raise ConfigurationError('Configure a valid Razorpay key ID; placeholder keys are not accepted.')
    if payment_mode and not settings.RAZORPAY_KEY_ID.startswith(f'rzp_{payment_mode}_'):
        raise ConfigurationError(f'This release requires Razorpay {payment_mode} mode.')
    if Path(settings.STORAGE_ROOT).as_posix() != '/data/storage':
        raise ConfigurationError('Set STORAGE_ROOT=/data/storage for the persistent Docker mount.')


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--payment-mode', choices=('test', 'live'),
                        help='Require the selected Razorpay credential mode without changing production behavior.')
    args = parser.parse_args(argv)
    try:
        from app.config.settings import settings
        from app.config.database import engine
        from sqlalchemy import text

        validate_configuration(settings, engine, args.payment_mode)
        from app.utils.crypto import keyring
        keyring()
        with engine.connect() as conn:
            conn.execute(text('SELECT 1'))
        import tempfile
        with tempfile.TemporaryFile(dir=Path(settings.STORAGE_ROOT)) as file:
            file.write(b'preflight')
        from app.utils.parser_selftest import check_parser
        check_parser()
        print('Configuration, database connection, storage access and document sandbox passed.')
        if args.payment_mode:
            print(f'Payment credentials: Razorpay {args.payment_mode} mode; application: production.')
        if not staff_access_enabled(settings):
            print('WARNING: STAFF_ACCESS_REQUIRED=false. Admin sign-in uses passwords only.')
        print('SMTP delivery, payments, Apache routing and physical printing still need live checks.')
        return 0
    except ConfigurationError as exc:
        print(str(exc), file=sys.stderr)
    except Exception as exc:
        print(f'Preflight failed ({type(exc).__name__}). Check private configuration, MySQL, storage permissions '
              'and Linux document sandbox support.', file=sys.stderr)
    return 1


if __name__ == '__main__':
    raise SystemExit(main())
