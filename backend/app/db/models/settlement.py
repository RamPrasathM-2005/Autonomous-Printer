"""Razorpay settlement records and their match to the college bank account.

Amounts are integer paise exactly as the gateway reports them. The Razorpay
account is shared with other college systems, so only Achuppori transactions
are stored individually; everything else stays inside the settlement totals.
"""
from datetime import datetime, timezone
from sqlalchemy import BigInteger, Boolean, Column, Date, DateTime, Integer, String
from app.config.database import Base


class SettlementSync(Base):
    __tablename__ = "settlement_syncs"

    month = Column(String(7), primary_key=True)  # YYYY-MM, IST
    status = Column(String(16), nullable=False)  # QUEUED, RUNNING, SUCCESS, FAILED
    requested_at = Column(DateTime, nullable=False, default=lambda: datetime.now(timezone.utc))
    started_at = Column(DateTime, nullable=True)
    succeeded_at = Column(DateTime, nullable=True)
    error_message = Column(String(255), nullable=True)


class Settlement(Base):
    __tablename__ = "settlements"

    id = Column(String(64), primary_key=True)  # setl_...
    amount_paise = Column(BigInteger, nullable=False)
    status = Column(String(16), nullable=False, index=True)  # created, processed, failed
    utr = Column(String(64), nullable=True, index=True)
    created_at = Column(DateTime, nullable=False, index=True)
    # Every gateway transaction in this settlement, including other college systems.
    item_count = Column(Integer, nullable=False, default=0)
    items_net_paise = Column(BigInteger, nullable=False, default=0)
    # Evidence from the bank statement (STATEMENT) or entered by staff (MANUAL).
    bank_source = Column(String(16), nullable=True)
    bank_amount_paise = Column(BigInteger, nullable=True)
    bank_credited_on = Column(Date, nullable=True)
    bank_reference = Column(String(255), nullable=True)
    bank_checked_by = Column(Integer, nullable=True)
    bank_checked_at = Column(DateTime, nullable=True)


class SettlementItem(Base):
    __tablename__ = "settlement_items"

    entity_id = Column(String(64), primary_key=True)  # pay_... or rfnd_...
    kind = Column(String(16), nullable=False)  # payment, refund
    month = Column(String(7), nullable=False, index=True)
    settlement_id = Column(String(64), nullable=True, index=True)
    payment_id = Column(String(64), nullable=False, index=True)
    order_id = Column(String(64), nullable=True)
    amount_paise = Column(BigInteger, nullable=False)
    credit_paise = Column(BigInteger, nullable=False)
    debit_paise = Column(BigInteger, nullable=False)
    fee_paise = Column(BigInteger, nullable=False)
    tax_paise = Column(BigInteger, nullable=False)
    on_hold = Column(Boolean, nullable=False, default=False)
    created_at = Column(DateTime, nullable=False, index=True)
    settled_at = Column(DateTime, nullable=True)


class ReconciliationReview(Base):
    """A difference staff investigated and closed. The note is the explanation."""
    __tablename__ = "reconciliation_reviews"

    key = Column(String(160), primary_key=True)  # CODE:entity
    note = Column(String(255), nullable=False)
    user_id = Column(Integer, nullable=True)
    created_at = Column(DateTime, nullable=False, default=lambda: datetime.now(timezone.utc))
