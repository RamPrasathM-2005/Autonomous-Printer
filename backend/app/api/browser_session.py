"""Browser credentials remain in scoped HttpOnly cookies; native clients use bearer tokens."""
import base64
import json
from datetime import datetime, timezone
from fastapi import Request, Response
from app.config.settings import settings
from app.config.security import decode_token
from app.utils.errors import AppException


def browser_request(request: Request) -> bool:
    return bool(request.headers.get('origin') or request.headers.get('sec-fetch-mode'))


def check_origin(request: Request):
    origin = request.headers.get('origin')
    allowed = set(settings.ALLOWED_ORIGINS)
    if settings.ENVIRONMENT.lower() not in ('prod', 'production'):
        allowed.add(str(request.base_url).rstrip('/'))
    if origin not in allowed:
        raise AppException(403, 'INVALID_ORIGIN', 'Request origin is not allowed.')


def cookie(response: Response, name: str, value: str, seconds: int):
    response.set_cookie('achuppori_' + name, value, max_age=max(0, seconds),
                        httponly=True, secure=settings.ENVIRONMENT.lower() in ('prod', 'production'),
                        samesite='strict', path=(settings.ROOT_PATH.rstrip('/') or '') + '/')


def deliver_tokens(request: Request, response: Response, access: str, refresh: str):
    if not browser_request(request):
        return access, refresh
    check_origin(request)
    payload = decode_token(access)
    group = 'admin' if payload.get('role') in ('ADMIN', 'SUPER_ADMIN') else 'student'
    for kind, token in [('access', access), ('refresh', refresh)]:
        expires = decode_token(token)['exp']
        cookie(response, group + '_' + kind, token, int(expires - datetime.now(timezone.utc).timestamp()))
    # Only timing metadata is readable by JavaScript. This marker authenticates nothing by itself.
    timing = {key: payload[key] for key in ('exp', 'admin_session_exp') if key in payload}
    encoded = base64.urlsafe_b64encode(json.dumps(timing).encode()).decode().rstrip('=')
    return f'browser-{group}.{encoded}.cookie', f'browser-{group}-refresh'


def resolve_refresh(request: Request, token: str):
    if token in ('browser-admin-refresh', 'browser-student-refresh'):
        check_origin(request)
        return request.cookies.get('achuppori_' + token[8:].replace('-', '_'), '')
    return token


def resolve_headers(request: Request):
    headers = dict(request.headers)
    authorization = headers.get('authorization', '')
    marker = authorization.removeprefix('Bearer ')
    group = next((g for g in ('admin', 'student') if marker.startswith('browser-' + g + '.')), None)
    guest_marker = 'sess_browser_cookie_reference'
    uses_guest = headers.get('x-customer-session') == guest_marker or marker == guest_marker
    if group or uses_guest:
        if request.method not in ('GET', 'HEAD', 'OPTIONS'):
            check_origin(request)
        if group:
            headers['authorization'] = 'Bearer ' + request.cookies.get('achuppori_' + group + '_access', '')
        if uses_guest:
            token = request.cookies.get('achuppori_guest', '')
            headers['x-customer-session'] = token
            if marker == guest_marker:
                headers['authorization'] = 'Bearer ' + token
        request.scope['headers'] = [(k.encode('latin-1'), v.encode('latin-1')) for k, v in headers.items()]
        if hasattr(request, '_headers'):
            del request._headers
