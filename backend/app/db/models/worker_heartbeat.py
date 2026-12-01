"""Durable worker progress shared by the API and reconciliation process."""
from sqlalchemy import Column, DateTime, String
from app.config.database import Base


class WorkerHeartbeat(Base):
    __tablename__ = "worker_heartbeats"

    name = Column(String(32), primary_key=True)
    last_finished_at = Column(DateTime, nullable=False)
    last_success_at = Column(DateTime, nullable=True)
    failed_stages = Column(String(128), nullable=False, default="")
