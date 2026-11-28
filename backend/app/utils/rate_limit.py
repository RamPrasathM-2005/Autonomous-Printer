"""Request throttling with shared database counters at security boundaries."""
import threading
import time
from collections import OrderedDict, deque
from app.utils.errors import AppException


class RateLimiter:
    def __init__(self):
        self.entries = OrderedDict()
        self.lock = threading.Lock()

    def check(self, key, limit, window, db=None, amount=1):
        if db is not None:
            return self._persistent(db, key, limit, window, amount)
        now = time.monotonic()
        with self.lock:
            attempts = self.entries.setdefault(key, deque())
            self.entries.move_to_end(key)
            while attempts and attempts[0] <= now - window:
                attempts.popleft()
            if len(attempts) >= limit:
                raise AppException(429, "RATE_LIMIT_EXCEEDED", "Too many requests. Please wait before trying again.")
            attempts.append(now)
            while len(self.entries) > 10000:
                self.entries.popitem(last=False)



    def _persistent(self, db, key, limit, window, amount):
        from datetime import datetime, timezone, timedelta
        from sqlalchemy import update, delete
        from sqlalchemy.exc import IntegrityError
        from app.config.security import hash_token
        from app.db.models.security_state import SecurityCounter
        now = datetime.now(timezone.utc)
        bucket = hash_token(repr(key))
        db.execute(delete(SecurityCounter).where(SecurityCounter.key == bucket, SecurityCounter.expires_at <= now))
        if not db.get(SecurityCounter, bucket):
            try:
                with db.begin_nested():
                    db.add(SecurityCounter(key=bucket, count=0, expires_at=now + timedelta(seconds=window)))
                    db.flush()
            except IntegrityError:
                pass
        changed = db.execute(update(SecurityCounter).where(SecurityCounter.key == bucket, SecurityCounter.count <= limit - amount).values(count=SecurityCounter.count + amount)).rowcount
        db.commit()
        if not changed:
            from app.utils.security_events import emit
            emit("rate_limited", limit=limit)
            raise AppException(429, 'RATE_LIMIT_EXCEEDED', 'Too many requests. Please wait before trying again.')


auth_limiter = RateLimiter()
