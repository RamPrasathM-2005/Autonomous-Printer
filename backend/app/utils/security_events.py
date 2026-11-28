"""Small allowlisted events, without user identifiers, paths, tokens or payloads."""
import json
import logging

logger = logging.getLogger('achuppori.security')
ALLOWED = {'authentication_failed', 'refresh_reused', 'rate_limited', 'storage_quota',
           'storage_pressure', 'otp_invalid', 'printer_target_rejected', 'parser_failed',
           'database_contention', 'session_revoked'}


def emit(event, **values):
    if event not in ALLOWED:
        raise ValueError('Unknown security event')
    safe = {'event': event}
    for key in ('count', 'bytes', 'limit', 'status'):
        if isinstance(values.get(key), int):
            safe[key] = values[key]
    logger.warning(json.dumps(safe, sort_keys=True))
