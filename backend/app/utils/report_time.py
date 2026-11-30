"""IST presentation for report timestamps stored as UTC in the database."""
from datetime import datetime, timedelta, timezone

IST = timezone(timedelta(hours=5, minutes=30), name="IST")


def format_report_time(value: datetime) -> str:
    # SQLAlchemy's timezone-naive database values represent UTC, not host time.
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value.astimezone(IST).strftime("%Y-%m-%d %H:%M:%S IST")
