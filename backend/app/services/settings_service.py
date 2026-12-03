from app.config.settings import settings
from app.db.models.platform_setting import PlatformSetting
from sqlalchemy import select

PRICE_KEYS = {"PER_PAGE_RATE", "COLOR_PAGE_RATE", "BASE_FEE"}
RUNTIME_KEYS = {"MAX_UPLOAD_MB", "RELEASE_CODE_REFRESH_HOURS", "MAX_OTP_ATTEMPTS",
                "MAX_PRINT_RETRIES", "HEARTBEAT_TIMEOUT_SECONDS"}
EDITABLE = PRICE_KEYS | RUNTIME_KEYS


def get_print_rates(db):
    """Read all prices together so one order uses one committed schedule."""
    rows = db.execute(select(PlatformSetting.key, PlatformSetting.value)
                      .where(PlatformSetting.key.in_(PRICE_KEYS)))
    saved = dict(rows.all())
    return {
        "per_page_rate": saved.get("PER_PAGE_RATE", settings.PER_PAGE_RATE),
        "color_rate": saved.get("COLOR_PAGE_RATE", settings.COLOR_PAGE_RATE),
        "base_fee": saved.get("BASE_FEE", settings.BASE_FEE),
    }


def load_platform_settings(db):
    for row in db.query(PlatformSetting).filter(PlatformSetting.key.in_(RUNTIME_KEYS)):
        setattr(settings, row.key, row.value)


def save_platform_settings(db, data):
    for name, value in data.model_dump(exclude_none=True).items():
        key = name.upper()
        if key in EDITABLE:
            row = db.get(PlatformSetting, key)
            if row is None:
                row = PlatformSetting(key=key)
                db.add(row)
            row.value = value
    db.commit()
