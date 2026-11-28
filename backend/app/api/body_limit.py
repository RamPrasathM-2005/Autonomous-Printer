"""Bound request bytes before Starlette's multipart parser spools them to disk."""
from app.config.settings import settings
from app.utils.errors import AppException


class RequestBodyLimit:
    def __init__(self, app):
        self.app = app

    async def __call__(self, scope, receive, send):
        if scope['type'] != 'http':
            return await self.app(scope, receive, send)
        limit = (settings.MAX_UPLOAD_MB + 1) * 1024 * 1024
        total = 0

        async def bounded_receive():
            nonlocal total
            message = await receive()
            if message['type'] == 'http.request':
                total += len(message.get('body', b''))
                if total > limit:
                    raise AppException(413, 'REQUEST_TOO_LARGE', 'Request exceeds upload limit.')
            return message

        await self.app(scope, bounded_receive, send)
