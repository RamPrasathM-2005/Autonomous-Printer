"""IST presentation for report timestamps stored as UTC in the database."""
from datetime import datetime, timedelta, timezone

IST = timezone(timedelta(hours=5, minutes=30), name="IST")


def format_report_time(value: datetime) -> str:
    # SQLAlchemy's timezone-naive database values represent UTC, not host time.
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(IST).strftime("%Y-%m-%d %H:%M:%S IST")


def parse_report_bound(value: str, *, end: bool = False) -> datetime:
    """Normalize report filters to database UTC; calendar dates belong to IST."""
    parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    if len(value) == 10:
        parsed = parsed.replace(tzinfo=IST)
        if end:
            parsed = parsed.replace(hour=23, minute=59, second=59, microsecond=999999)
    elif parsed.tzinfo is None:
        # Preserve the existing contract for explicit timezone-naive timestamps.
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.astimezone(timezone.utc).replace(tzinfo=None)
