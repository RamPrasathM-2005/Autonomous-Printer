"""Aggregate redacted security events from stdin; emit local JSON alerts only."""
import json
import sys
import time
from collections import deque

LIMITS = {'authentication_failed': 20, 'refresh_reused': 1, 'rate_limited': 10,
          'storage_quota': 5, 'storage_pressure': 1, 'otp_invalid': 20,
          'printer_target_rejected': 1, 'parser_failed': 5, 'database_contention': 3}


class Monitor:
    def __init__(self, window=300):
        self.window = window
        self.events = {name: deque(maxlen=limit) for name, limit in LIMITS.items()}
        self.last_alert = {}

    def feed(self, line, now=None):
        if len(line) > 8192:
            return None
        try:
            data = json.loads(line[line.index('{'):])
        except (ValueError, TypeError):
            return None
        event = data.get('event') if isinstance(data, dict) else None
        if event not in LIMITS:
            return None
        now = time.monotonic() if now is None else now
        queue = self.events[event]
        while queue and queue[0] <= now - self.window:
            queue.popleft()
        queue.append(now)
        if len(queue) >= LIMITS[event] and now - self.last_alert.get(event, -float('inf')) >= self.window:
            self.last_alert[event] = now
            return {'alert': event, 'count': len(queue), 'window_seconds': self.window}
        return None


if __name__ == '__main__':
    monitor = Monitor()
    for line in sys.stdin:
        alert = monitor.feed(line)
        if alert:
            print(json.dumps(alert), flush=True)
