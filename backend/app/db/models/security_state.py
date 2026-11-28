from datetime import datetime, timezone
from sqlalchemy import Column, String, DateTime, Integer, Boolean, ForeignKey, BigInteger
from app.config.database import Base


class GuestSession(Base):
    __tablename__ = 'guest_sessions'
    token_hash = Column(String(64), primary_key=True)
    created_at = Column(DateTime, nullable=False, default=lambda: datetime.now(timezone.utc))
    expires_at = Column(DateTime, nullable=False, index=True)
    revoked = Column(Boolean, nullable=False, default=False)


class PrinterReleaseCode(Base):
    __tablename__ = 'printer_release_codes'
    code_hash = Column(String(64), primary_key=True)
    order_id = Column(String(64), ForeignKey('orders.id'), nullable=False, index=True)
    cups_name = Column(String(128), nullable=False)
    expires_at = Column(DateTime, nullable=False, index=True)


class SecurityCounter(Base):
    __tablename__ = 'security_counters'
    key = Column(String(64), primary_key=True)
    count = Column(Integer, nullable=False, default=0)
    expires_at = Column(DateTime, nullable=False, index=True)


class EmailChallenge(Base):
    __tablename__ = 'email_challenges'
    email = Column(String(255), primary_key=True)
    code_hash = Column(String(64), nullable=False)
    purpose = Column(String(16), nullable=False)
    expires_at = Column(DateTime, nullable=False)
    attempts = Column(Integer, nullable=False, default=0)
    consumed = Column(Boolean, nullable=False, default=False)


class SecurityMigration(Base):
    __tablename__ = 'security_migrations'
    name = Column(String(64), primary_key=True)


class StorageBudget(Base):
    __tablename__ = 'storage_budgets'
    key = Column(String(64), primary_key=True)
    bytes_used = Column(BigInteger, nullable=False, default=0)
    documents = Column(Integer, nullable=False, default=0)


class StorageReservation(Base):
    __tablename__ = 'storage_reservations'
    id = Column(String(64), primary_key=True)
    owner_key = Column(String(64), nullable=False, index=True)
    amount = Column(BigInteger, nullable=False)
    document_id = Column(String(64), nullable=False, unique=True)
    temp_key = Column(String(512), nullable=True)
    storage_key = Column(String(512), nullable=True)
    state = Column(String(16), nullable=False, default='pending', index=True)
    expires_at = Column(DateTime, nullable=False, index=True)
