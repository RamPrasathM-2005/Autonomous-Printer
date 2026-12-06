import json
from datetime import datetime, timezone
from typing import List, Dict, Any
import logging
from sqlalchemy.orm import Session
from sqlalchemy import update as sql_update
from fastapi import status

from app.config.settings import settings
from app.db.models.order import Order, OrderStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.document import Document, DocumentStatus
from app.schemas.agent import AgentJobResponse, AgentJobStatusUpdate
from app.schemas.order import sanitize_print_settings
from app.services.refund_service import refund_service
from app.utils.errors import AppException
from app.utils.state_machine import validate_job_transition, validate_order_transition

class JobService:
    @staticmethod
    def output_pages(order: Order) -> int:
        """Sheet sides the printer produces for this order, including copies."""
        cfg = order.print_settings or {}
        return max(1, int(cfg.get("output_pages") or (order.total_pages or 1) * (order.copies or 1)))

    @staticmethod
    def billable_progress(order: Order, impressions: int) -> tuple[int, int]:
        """Map the printer's output-side count to delivered customer pages."""
        output = JobService.output_pages(order)
        done = impressions or 0
        items = (order.print_settings or {}).get("items") or []
        if not any(item.get("sides", "one-sided") != "one-sided" for item in items):
            return min(done, output), output

        # Existing merged orders retain the ordered file settings. Each copy
        # starts on a front side and simplex pages each get a blank back.
        offset = delivered = total = 0
        for item in items:
            pages = item["pages"]
            step = 2 if item.get("sides", "one-sided") == "one-sided" else 1
            for _ in range(item.get("copies", 1)):
                offset += offset % 2
                sides = min(max(done - offset, 0), pages * step)
                delivered += (sides + step - 1) // step
                offset += pages * step
                total += pages
        return delivered, total

    @staticmethod
    def report_figures(db: Session, job: PrintJob, order: Order, doc: Document = None) -> tuple[int, float]:
        """Printed pages and kept revenue for reports.

        A completed job counts in full. A failed job counts the pages that came out
        and the amount kept after its refund. Anything else counts nothing.
        """
        if not order:
            return 0, 0.0
        if job.status == PrintJobStatus.COMPLETED:
            per_copy = order.total_pages or (doc.page_count if doc and doc.page_count else 1)
            return per_copy * (order.copies or 1), float(order.amount or 0)
        if job.status in (PrintJobStatus.FAILED, PrintJobStatus.FINAL_FAILED) and job.pages_printed:
            pages, _ = JobService.billable_progress(order, job.pages_printed)
            if pages <= 0:
                return 0, 0.0
            from app.db.models.refund import Refund, RefundStatus
            refund = db.query(Refund).filter(Refund.order_id == order.id, Refund.status == RefundStatus.COMPLETED).first()
            kept = float(order.amount or 0) - (float(refund.amount) if refund else 0.0)
            return pages, max(round(kept, 2), 0.0)
        return 0, 0.0

    @staticmethod
    def refund_amount(order: Order, pages_printed):
        """Refund only what did not print. Unknown or zero printed pages: full refund.

        The base fee is kept once any page has printed.
        """
        from decimal import Decimal, ROUND_HALF_UP
        amount = Decimal(str(order.amount))
        if not pages_printed:
            return amount
        printed, total = JobService.billable_progress(order, pages_printed)
        base_fee = Decimal(str((order.print_settings or {}).get("base_fee") or 0))
        page_part = max(amount - base_fee, Decimal("0"))
        refund = page_part * Decimal(total - printed) / Decimal(total)
        return refund.quantize(Decimal("0.01"), rounding=ROUND_HALF_UP)

    @staticmethod
    def claim_job(db: Session, server_id: str, job_id: str, claim_token=None) -> bool:
        candidate = db.query(PrintJob).filter(PrintJob.id == job_id, PrintJob.server_id == server_id).first()
        if not candidate:
            return False
        order = db.query(Order).filter(Order.id == candidate.order_id).with_for_update().populate_existing().first()
        if not order:
            return False
        current = db.query(PrintJob).filter_by(id=job_id, server_id=server_id).with_for_update().populate_existing().first()
        if not current or current.status != PrintJobStatus.RELEASED:
            # A committed claim can be acknowledged again until physical submission is reported.
            owned = bool(current and claim_token and current.claim_token == claim_token and
                         current.status == PrintJobStatus.PRINTING and not current.cups_job_id and
                         current.error_code != "SUBMISSION_UNKNOWN")
            db.commit()
            return owned
        if current.printer_id:
            from app.db.models.printer import Printer
            from app.services.printer_availability import supports_settings
            printer = db.get(Printer, current.printer_id)
            if not printer or not printer.is_enabled or not supports_settings(printer, order.print_settings or {}):
                db.commit()
                return False
        from app.services.document_retention import require_document
        require_document(db.get(Document, order.document_id))
        # A conditional UPDATE arbitrates duplicate pollers, kiosk threads, and
        # restarted agents before any irreversible CUPS submission.
        result = db.execute(sql_update(PrintJob).where(
            PrintJob.id == job_id, PrintJob.server_id == server_id,
            PrintJob.status == PrintJobStatus.RELEASED,
        ).values(status=PrintJobStatus.PRINTING, claim_token=claim_token, updated_at=datetime.now(timezone.utc)))
        if result.rowcount != 1:
            db.commit()
            return False
        order.status = OrderStatus.PRINTING
        order.updated_at = datetime.now(timezone.utc)
        db.commit()
        return True

    @staticmethod
    def get_pending_jobs_for_server(db: Session, server_id: str) -> List[AgentJobResponse]:
        """
        Returns all RELEASED jobs for the authenticated print server.
        """
        results = (
            db.query(PrintJob, Order, Document)
            .join(Order, Order.id == PrintJob.order_id)
            .join(Document, Document.id == Order.document_id)
            .filter(
                PrintJob.server_id == server_id,
                PrintJob.status == PrintJobStatus.RELEASED
            )
            .all()
        )

        job_responses = []
        for job, order, doc in results:
            job_responses.append(AgentJobResponse(
                job_id=job.id,
                order_id=order.id,
                storage_key=doc.storage_key,
                settings=sanitize_print_settings(order.print_settings)
            ))
        return job_responses

    @staticmethod
    def update_job_status(
        db: Session,
        server_id: str,
        job_id: str,
        update: AgentJobStatusUpdate
    ) -> PrintJob:
        candidate = db.query(PrintJob).filter(
            PrintJob.id == job_id,
            PrintJob.server_id == server_id
        ).first()

        if candidate:
            db.query(Order).filter(Order.id == candidate.order_id).with_for_update().populate_existing().first()
        job = db.query(PrintJob).filter(
            PrintJob.id == job_id, PrintJob.server_id == server_id
        ).with_for_update().populate_existing().first()

        if not job:
            raise AppException(
                status_code=status.HTTP_404_NOT_FOUND,
                error_code="NOT_FOUND",
                message="Print job not found for this print server."
            )

        seen = json.loads(job.status_events or "[]")
        if update.eventId and (job.last_status_event == update.eventId or update.eventId in seen):
            # A redelivered event from an earlier attempt must not act on the current one.
            return job
        if job.status == PrintJobStatus.FINAL_FAILED and update.status == PrintJobStatus.FAILED:
            return job
        if job.status == PrintJobStatus.COMPLETED and update.status == PrintJobStatus.COMPLETED:
            # Repeated completion must not restart document retention.
            return job
        if update.status == PrintJobStatus.FAILED and job.cups_job_id and not update.cupsJobId:
            # A failure before submission belongs to an earlier attempt once this attempt reached CUPS.
            return job
        if job.cups_job_id and update.cupsJobId and update.cupsJobId != job.cups_job_id:
            from app.services.audit_service import audit_service
            audit_service.log(db, action="CUPS_JOB_MISMATCH", actor_type="AGENT",
                              entity_type="PrintJob", entity_id=job.id,
                              meta_data={"station_id": server_id, "recorded": job.cups_job_id,
                                         "reported": update.cupsJobId, "status": update.status.value})
            db.commit()
            raise AppException(409, "CUPS_JOB_MISMATCH", "This status is for a different printer queue job.")

        order = db.query(Order).filter(Order.id == job.order_id).with_for_update().first()
        if not order:
            raise AppException(
                status_code=status.HTTP_404_NOT_FOUND,
                error_code="NOT_FOUND",
                message="Associated order not found."
            )

        target_status = update.status
        # A failure after every page came out is a completed print.
        if target_status == PrintJobStatus.FAILED and update.pagesPrinted is not None:
            delivered, total = JobService.billable_progress(order, update.pagesPrinted)
            if delivered >= total:
                job.pages_printed = update.pagesPrinted
                target_status = PrintJobStatus.COMPLETED
        if target_status not in (PrintJobStatus.PRINTING, PrintJobStatus.COMPLETED, PrintJobStatus.FAILED):
            raise AppException(400, "INVALID_STATE", "Agents may report printing, completed, or failed jobs only.")
        validate_job_transition(job.status, target_status)

        now = datetime.now(timezone.utc)
        job.updated_at = now
        job.last_status_event = update.eventId
        if update.eventId:
            job.status_events = json.dumps((seen + [update.eventId])[-50:])
        if update.cupsJobId:
            job.cups_job_id = update.cupsJobId

        if target_status == PrintJobStatus.PRINTING:
            job.status = PrintJobStatus.PRINTING
            if update.cupsJobId:
                job.cups_job_id = update.cupsJobId
            if update.errorCode in ("STATUS_UNKNOWN", "SUBMISSION_UNKNOWN") and job.error_code != update.errorCode:
                from app.services.audit_service import audit_service
                audit_service.log(db, action="PRINT_OUTCOME_UNCERTAIN", actor_type="AGENT",
                                  entity_type="PrintJob", entity_id=job.id,
                                  meta_data={"order_id": order.id, "station_id": server_id,
                                             "cups_job_id": job.cups_job_id, "error_code": update.errorCode})
            job.error_code = update.errorCode
            job.error_message = update.message
            if order.status == OrderStatus.RELEASED:
                validate_order_transition(order.status, OrderStatus.PRINTING)
                order.status = OrderStatus.PRINTING
                order.updated_at = now

        elif target_status == PrintJobStatus.COMPLETED:
            job.status = PrintJobStatus.COMPLETED
            job.completed_at = now
            job.error_code = None
            job.error_message = None
            if order.status in [OrderStatus.PRINTING, OrderStatus.RELEASED, OrderStatus.WAITING_FOR_OTP]:
                validate_order_transition(order.status, OrderStatus.COMPLETED)
                order.status = OrderStatus.COMPLETED
                order.updated_at = now

            # The print is taken: delete the file after the short post-print window.
            from app.services.document_retention import release_after_print
            release_after_print(db.query(Document).filter(Document.id == order.document_id).first(), now,
                                db=db, order_id=order.id)

        elif target_status == PrintJobStatus.FAILED:
            job.error_code = update.errorCode
            job.error_message = update.message

            if update.errorCode == "FILE_NOT_FOUND" and not job.cups_job_id and job.retry_count < settings.MAX_PRINT_RETRIES:
                job.retry_count += 1
                job.status = PrintJobStatus.RELEASED
            else:
                job.status = PrintJobStatus.FINAL_FAILED
                job.completed_at = now
                if order.status in [OrderStatus.RELEASED, OrderStatus.PRINTING]:
                    validate_order_transition(order.status, OrderStatus.FAILED)
                    order.status = OrderStatus.FAILED
                    order.updated_at = now

                reason = update.message or "Print failed after retries"
                job.pages_printed = update.pagesPrinted
                refund_service.request_refund(db, order.id, reason,
                                              amount=JobService.refund_amount(order, update.pagesPrinted))
                db.commit()
                try:
                    refund_service.process_refund(db, order.id, reason)
                except AppException:
                    logging.getLogger(__name__).warning("Refund deferred for failed job %s", job.id)

        db.commit()
        db.refresh(job)

        try:
            from app.services.email_service import email_service
            extra_info = {}
            if target_status == PrintJobStatus.FAILED:
                extra_info["error_message"] = update.message or job.error_message
            email_service.notify_order_status(db, order, order.status, extra_info=extra_info)
        except Exception:
            pass

        return job

job_service = JobService()
