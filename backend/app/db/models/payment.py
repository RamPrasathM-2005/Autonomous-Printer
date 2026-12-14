import enum
from datetime import datetime, timezone
from sqlalchemy import Column, Integer, String, DateTime, Enum, ForeignKey, Numeric, JSON, func
from app.config.database import Base
from app.config.settings import settings


def gateway_mode():
    return "live" if settings.RAZORPAY_KEY_ID.startswith("rzp_live_") else "test"

class PaymentStatus(str, enum.Enum):
    PENDING = "PENDING"
    CAPTURED = "CAPTURED"
    FAILED = "FAILED"
    REFUNDED = "REFUNDED"

class Payment(Base):
    __tablename__ = "payments"

    id = Column(String(64), primary_key=True, index=True)
    order_id = Column(String(64), ForeignKey("orders.id"), nullable=False, unique=True, index=True)
    user_id = Column(Integer, ForeignKey("users.id", ondelete="SET NULL"), nullable=True, index=True)
    
    razorpay_order_id = Column(String(128), unique=True, nullable=False, index=True)
    razorpay_payment_id = Column(String(128), unique=True, nullable=True, index=True)
    razorpay_signature = Column(String(255), nullable=True)
    
    amount = Column(Numeric(10, 2), nullable=False)
    currency = Column(String(10), default="INR", nullable=False)
    status = Column(Enum(PaymentStatus), default=PaymentStatus.PENDING, nullable=False)
    raw_payload = Column(JSON, nullable=True)
    # Set when gateway evidence contradicts this record and staff must decide.
    review_code = Column(String(32), nullable=True)
    # Nullable for checkouts still in progress and payments before this migration.
    captured_at = Column(DateTime, nullable=True)
    gateway_mode = Column(String(4), nullable=True)

    @classmethod
    def current_gateway(cls):
        # The previous NEC release had no mode column. Keep those rows intact.
        return func.coalesce(cls.gateway_mode, settings.RAZORPAY_LEGACY_MODE or gateway_mode()) == gateway_mode()

    def matches_gateway(self):
        return (self.gateway_mode or settings.RAZORPAY_LEGACY_MODE or gateway_mode()) == gateway_mode()
    
    created_at = Column(DateTime, default=lambda: datetime.now(timezone.utc), nullable=False)
    updated_at = Column(DateTime, default=lambda: datetime.now(timezone.utc), onupdate=lambda: datetime.now(timezone.utc), nullable=False)

    @property
    def gateway_attempts(self):
        # Historical payloads may contain provider-specific fields and types.
        if not isinstance(self.raw_payload, dict):
            return []
        attempts = self.raw_payload.get("gateway_attempts")
        if not isinstance(attempts, list):
            return []
        return [item for item in attempts if isinstance(item, dict) and isinstance(item.get("id"), str)]
