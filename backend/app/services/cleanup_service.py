from datetime import datetime, timezone, timedelta
import logging

from sqlalchemy import or_
from sqlalchemy.orm import Session

from app.db.models.document import Document, DocumentStatus
from app.db.models.order import Order, OrderStatus
from app.services.document_retention import expired, HELD_ORDER_STATUSES
from app.services.storage_service import storage_service
from app.services.storage_budget import release_document

log = logging.getLogger(__name__)
TERMINAL = (DocumentStatus.EXPIRED, DocumentStatus.DELETED)


class CleanupService:
    @staticmethod
    def run_storage_cleanup(db: Session):
        now = datetime.now(timezone.utc)
        candidates = db.query(Document.id).filter(
            Document.deleted_at.is_(None),
            Document.retention_hold.isnot(True),
            or_(Document.status != DocumentStatus.ACTIVE,
                Document.created_at <= now - timedelta(hours=24),
                Document.expires_at <= now),
        ).all()
        counts = dict(deleted_documents=0, skipped_active=0, failed_deletions=0)
        for (document_id,) in candidates:
            try:
                if CleanupService._remove(db, document_id):
                    counts["deleted_documents"] += 1
                else:
                    db.rollback()
                    counts["skipped_active"] += 1
            except Exception:
                db.rollback()
                counts["failed_deletions"] += 1
                log.exception("Document cleanup failed for %s", document_id)
        return counts

    @staticmethod
    def _remove(db, document_id):
        # Serialize with payment capture. SQLite needs an explicit write lock.
        query = db.query(Document).filter_by(id=document_id)
        if db.get_bind().dialect.name == "sqlite":
            query.update({Document.id: Document.id}, synchronize_session=False)
        doc = query.with_for_update().populate_existing().first()
        if not doc or doc.deleted_at or doc.retention_hold:
            return False
        if doc.status not in TERMINAL:
            elapsed = expired(doc)
            protected = [OrderStatus(value) for value in HELD_ORDER_STATUSES]
            if not elapsed:
                if doc.status != DocumentStatus.CLEANUP_PENDING or doc.expires_at:
                    return False
                protected.extend([OrderStatus.CREATED, OrderStatus.COMPLETED])
            if db.query(Order.id).filter(Order.document_id == doc.id, Order.status.in_(protected)).first():
                return False
            # Commit unavailability before unlinking. A crash or failed unlink
            # leaves deleted_at empty so the next pass can finish safely.
            doc.status = DocumentStatus.EXPIRED if elapsed else DocumentStatus.DELETED
            db.commit()

        storage_service.delete_file(doc.storage_key)
        doc.deleted_at = datetime.now(timezone.utc)
        release_document(db, document_id)
        db.commit()
        return True


cleanup_service = CleanupService()
