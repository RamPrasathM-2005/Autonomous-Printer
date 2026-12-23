import io
from app.config.security import guest_owner
import uuid
import hashlib
from typing import Optional, List, Dict, Any
from datetime import datetime, timezone, timedelta
from sqlalchemy.orm import Session
from fastapi import status
from pypdf import PdfWriter, PdfReader
from PIL import Image

import app.db.base
from app.db.models.order import Order, OrderStatus
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.refund import Refund, RefundStatus
from app.db.models.document import Document, DocumentStatus
from app.db.models.print_server import PrintServer, PrintServerStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.db.models.otp import OTP
from app.config.settings import settings
from app.schemas.order import OrderCreateRequest, OrderItemConfig, PrintSettingsSchema
from app.services.pricing_service import pricing_service
from app.services.settings_service import get_print_rates
from app.services.storage_service import storage_service
from app.services.refund_service import refund_service
from app.utils.errors import AppException
from app.utils.messages import message
from app.utils.state_machine import validate_order_transition, validate_job_transition

class OrderService:
    @staticmethod
    def create_order(
        db: Session,
        req: OrderCreateRequest,
        user_id: Optional[int] = None,
        session_token: Optional[str] = None
    ) -> Order:
        roll_number = req.rollNumber
        department = req.department
        if user_id:
            from app.db.models.user import User
            usr = db.query(User).filter(User.id == user_id).first()
            if usr:
                if not usr.is_active:
                    raise AppException(
                        status_code=status.HTTP_403_FORBIDDEN,
                        error_code="USER_INACTIVE",
                        message="Your user account has been deactivated. Orders cannot be created."
                    )
                roll_number = roll_number or usr.roll_number
                department = department or usr.department

        # Validate print server
        server = db.query(PrintServer).filter(PrintServer.id == req.printServerId).first()
        if not server:
            raise AppException(
                status_code=status.HTTP_404_NOT_FOUND,
                error_code="NOT_FOUND",
                message="Print server station not found."
            )

        if server.status == PrintServerStatus.DISABLED or not server.is_enabled:
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="PRINT_SERVER_DISABLED",
                message="This print server station is currently disabled."
            )

        if server.status == PrintServerStatus.OFFLINE:
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="PRINT_SERVER_OFFLINE",
                message=message("STATION_OFFLINE")
            )
        heartbeat = server.last_heartbeat
        if heartbeat and heartbeat.tzinfo is None:
            heartbeat = heartbeat.replace(tzinfo=timezone.utc)
        if not heartbeat or heartbeat < datetime.now(timezone.utc) - timedelta(seconds=settings.HEARTBEAT_TIMEOUT_SECONDS):
            raise AppException(409, "PRINT_SERVER_OFFLINE", message("STATION_OFFLINE"))

        if server.status == PrintServerStatus.MAINTENANCE:
            raise AppException(409, "STATION_UNAVAILABLE", message("STATION_MAINTENANCE"))
        from app.db.models.printer import Printer
        station_printers = db.query(Printer).filter(Printer.server_id == server.id, Printer.is_enabled == True).all()
        from app.services.printer_availability import available
        available_printers = [p for p in station_printers if available(p, server)]
        if not available_printers:
            raise AppException(409, "PRINTER_UNAVAILABLE", message("NO_PRINTER_READY"))

        # Determine items to process
        items_to_process: List[OrderItemConfig] = []
        if req.items and len(req.items) > 0:
            items_to_process = req.items
        elif req.documentId:
            items_to_process = [
                OrderItemConfig(
                    documentId=req.documentId,
                    settings=req.settings or PrintSettingsSchema()
                )
            ]
        else:
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="MISSING_DOCUMENT",
                message="No document provided in order request."
            )

        # A merged document is sent to one physical queue, so one order is either
        # all colour (colour printer) or all black and white (B&W printer).
        if len({bool(item.settings.colour) for item in items_to_process}) > 1:
            raise AppException(400, "MIXED_COLOUR", message("MIXED_COLOUR"))
        # The merged job is printed on one paper size.
        if len({item.settings.paperSize for item in items_to_process}) > 1:
            raise AppException(400, "MIXED_PAPER_SIZE", message("MIXED_PAPER_SIZE"))
        from app.services.printer_availability import supports_settings
        needs_color = any(item.settings.colour for item in items_to_process)
        needs_duplex = any(item.settings.sides != "one-sided" for item in items_to_process)
        requirements = {"colour": needs_color, "match_colour": True,
                        "sides": "two-sided-long-edge" if needs_duplex else "one-sided"}
        if not any(supports_settings(p, requirements) for p in available_printers):
            kind = {"colour": needs_color, "match_colour": True}
            if not any(supports_settings(p, kind) for p in available_printers):
                # Say whether the department lacks this printer type or it is just not ready.
                exists = any(supports_settings(p, kind) for p in station_printers)
                if needs_color:
                    raise AppException(400, "COLOR_UNAVAILABLE", message("COLOUR_NOT_READY" if exists else "COLOUR_NOT_OFFERED"))
                raise AppException(400, "BW_UNAVAILABLE", message("BW_NOT_READY" if exists else "BW_NOT_OFFERED"))
            if not needs_color:
                raise AppException(400, "DUPLEX_UNAVAILABLE", message("DUPLEX_NOT_OFFERED_BW"))
            raise AppException(400, "UNSUPPORTED_OPTIONS", message("DUPLEX_NOT_OFFERED_COLOUR"))

        bindings = {item.settings.sides for item in items_to_process if item.settings.sides != "one-sided"}
        if len(bindings) > 1:
            raise AppException(400, "MIXED_BINDING", "Choose the same binding edge for all two-sided files.")
        rates = get_print_rates(db)
        # Case 1: Single Document Order
        if len(items_to_process) == 1:
            item = items_to_process[0]
            query = db.query(Document).filter(Document.id == item.documentId)
            if user_id is not None:
                query = query.filter((Document.user_id == user_id) | (Document.user_id == None))
            document = query.with_for_update().populate_existing().first()

            if not document:
                raise AppException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    error_code="NOT_FOUND",
                    message="Document not found."
                )

            if document.status != DocumentStatus.ACTIVE:
                raise AppException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    error_code="INVALID_STATE",
                    message=f"Document status is {document.status.value}, cannot be printed."
                )

            if document.expires_at:
                doc_expires = document.expires_at
                if doc_expires.tzinfo is None:
                    doc_expires = doc_expires.replace(tzinfo=timezone.utc)
                if doc_expires < datetime.now(timezone.utc):
                    raise AppException(
                        status_code=status.HTTP_400_BAD_REQUEST,
                        error_code="DOCUMENT_EXPIRED",
                        message="Document has expired."
                    )

            from app.services.document_retention import require_document
            require_document(document)
            selected_pages = pricing_service.parse_and_validate_page_range(
                item.settings.pageRange,
                document.page_count
            )
            total_pages = len(selected_pages)
            if total_pages * item.settings.copies > 1000:
                raise AppException(413, "ORDER_TOO_LARGE", "An order may contain at most 1000 printed pages including copies.")

            amount = pricing_service.calculate_price(
                selected_pages_count=total_pages,
                copies=item.settings.copies,
                per_page_rate=rates["color_rate" if item.settings.colour else "per_page_rate"],
                base_fee=rates["base_fee"],
            )

            order_id = f"ORD-{datetime.now().strftime('%Y%m%d')}-{uuid.uuid4().hex[:6].upper()}"

            single_settings = item.settings.model_dump(by_alias=True)
            single_settings["document_filename"] = document.original_filename
            single_settings["base_fee"] = rates["base_fee"]
            single_settings["source_category"] = item.sourceCategory
            single_settings["match_colour"] = True
            # Sheet sides the printer produces; partial refunds are measured against it.
            single_settings["output_pages"] = total_pages * item.settings.copies
            if user_id is None and session_token:
                single_settings["session_token"] = guest_owner(session_token)
            notification_email = req.email.strip().lower() if getattr(req, "email", None) else None
            if not notification_email and user_id:
                from app.db.models.user import User
                usr = db.get(User, user_id)
                if usr and usr.email:
                    notification_email = usr.email
            if notification_email:
                single_settings["notification_email"] = notification_email

            order = Order(
                id=order_id,
                user_id=user_id,
                roll_number=roll_number,
                department=department,
                document_id=document.id,
                print_server_id=server.id,
                print_settings=single_settings,
                total_pages=total_pages,
                copies=item.settings.copies,
                amount=amount,
                currency="INR",
                status=OrderStatus.CREATED,
                created_at=datetime.now(timezone.utc)
            )
            db.add(order)
            db.commit()
            db.refresh(order)
            return order

        # Case 2: Multi-Document Order (Merge all documents and calculate total sum)
        total_amount = 0.0
        total_print_pages = 0
        documents_for_merge = []
        items_summary = []
        any_colour = False

        for item in items_to_process:
            query = db.query(Document).filter(Document.id == item.documentId)
            if user_id is not None:
                query = query.filter((Document.user_id == user_id) | (Document.user_id == None))
            doc = query.first()

            if not doc:
                raise AppException(
                    status_code=status.HTTP_404_NOT_FOUND,
                    error_code="NOT_FOUND",
                    message=f"Document {item.documentId} not found."
                )

            if doc.status != DocumentStatus.ACTIVE:
                raise AppException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    error_code="INVALID_STATE",
                    message=f"Document '{doc.original_filename}' is not active."
                )

            from app.services.document_retention import require_document
            require_document(doc)
            selected_pages = pricing_service.parse_and_validate_page_range(
                item.settings.pageRange,
                doc.page_count
            )
            item_pages = len(selected_pages)
            item_price = pricing_service.calculate_price(
                selected_pages_count=item_pages,
                copies=item.settings.copies,
                per_page_rate=rates["color_rate" if item.settings.colour else "per_page_rate"],
                base_fee=0
            )

            total_amount += item_price
            total_print_pages += (item_pages * item.settings.copies)
            if total_print_pages > 1000:
                raise AppException(413, "ORDER_TOO_LARGE", "An order may contain at most 1000 printed pages including copies.")
            if item.settings.colour:
                any_colour = True

            doc_path = storage_service.resolve_storage_key(doc.storage_key)
            item_sides = getattr(item.settings, 'sides', 'one-sided') or 'one-sided'
            item_orient = getattr(item.settings, 'orientation', 'portrait') or 'portrait'
            item_paper = getattr(item.settings, 'paperSize', 'A4') or 'A4'
            documents_for_merge.append({
                "path": doc_path,
                "pages": selected_pages,
                "copies": item.settings.copies,
                "sides": item_sides,
                "orientation": item_orient,
                "paper_size": item_paper,
                "is_image": doc.mime_type.startswith("image/") or doc_path.suffix.lower() in [".png", ".jpg", ".jpeg", ".webp"]
            })
            items_summary.append({
                "document_id": doc.id,
                "filename": doc.original_filename,
                "source_category": item.sourceCategory,
                "pages": item_pages,
                "page_range": item.settings.pageRange or "all",
                "copies": item.settings.copies,
                "colour": item.settings.colour,
                "sides": item_sides,
                "orientation": item_orient,
                "paper_size": item_paper,
                "amount": item_price
            })

        order_id = f"ORD-{datetime.now().strftime('%Y%m%d')}-{uuid.uuid4().hex[:6].upper()}"

        # Combine documents into single unified PDF for physical and autonomous kiosk printing
        combined_doc_id = f"DOC-COMBINED-{uuid.uuid4().hex[:8].upper()}"
        target_combined_rel = f"documents/combined_{order_id}.pdf"
        target_combined_path = storage_service.storage_root / target_combined_rel
        target_combined_path.parent.mkdir(parents=True, exist_ok=True)


        from app.utils.parser_sandbox import run_parser, MAX_OUTPUT
        from app.services.storage_budget import reserve, release, settle
        reservation = reserve(db, MAX_OUTPUT, user_id, session_token, maximum=MAX_OUTPUT)
        reservation.document_id = combined_doc_id
        reservation.storage_key = target_combined_rel
        db.commit()
        try:
            page_count = run_parser({'operation': 'merge', 'items': documents_for_merge}, target_combined_path)['pages']
        except (ValueError, TimeoutError):
            target_combined_path.unlink(missing_ok=True)
            release(db, reservation)
            db.commit()
            raise AppException(400, 'DOCUMENT_PROCESSING_FAILED', 'Document processing failed or exceeded its limits.')

        file_bytes = target_combined_path.read_bytes()
        sha256 = hashlib.sha256(file_bytes).hexdigest()

        # Register merged document in DB
        merged_document = Document(
            id=combined_doc_id,
            user_id=user_id,
            session_token=guest_owner(session_token) if user_id is None and session_token else None,
            original_filename=f"Combined_{len(items_to_process)}_Documents.pdf",
            stored_filename=f"combined_{order_id}.pdf",
            storage_key=target_combined_rel,
            mime_type="application/pdf",
            file_size=len(file_bytes),
            sha256=sha256,
            page_count=page_count,
            status=DocumentStatus.ACTIVE,
            created_at=datetime.now(timezone.utc)
        )
        db.add(merged_document)
        settle(db, reservation, len(file_bytes))
        db.commit()

        # Save order with combined document and total amount
        combined_settings = req.settings.model_dump(by_alias=True) if req.settings else {}
        combined_settings["colour"] = any_colour
        combined_settings["paperSize"] = items_to_process[0].settings.paperSize
        combined_settings["match_colour"] = True
        combined_settings["copies"] = 1
        combined_settings["sides"] = next(iter(bindings), "one-sided")
        combined_settings["pageRange"] = "all"
        combined_settings["page_range"] = "all"
        combined_settings["items"] = items_summary
        combined_settings["base_fee"] = rates["base_fee"]
        # The merged file may hold blank pages that keep single-sided files one-sided
        # on a duplex printer. They are printed but never counted as pages.
        combined_settings["output_pages"] = page_count
        if user_id is None and session_token:
            combined_settings["session_token"] = guest_owner(session_token)
        notification_email = req.email.strip().lower() if getattr(req, "email", None) else None
        if not notification_email and user_id:
            from app.db.models.user import User
            usr = db.get(User, user_id)
            if usr and usr.email:
                notification_email = usr.email
        if notification_email:
            combined_settings["notification_email"] = notification_email

        order = Order(
            id=order_id,
            user_id=user_id,
            roll_number=roll_number,
            department=department,
            document_id=merged_document.id,
            print_server_id=server.id,
            print_settings=combined_settings,
            total_pages=total_print_pages,
            copies=1,
            amount=round(total_amount + rates["base_fee"], 2),
            currency="INR",
            status=OrderStatus.CREATED,
            created_at=datetime.now(timezone.utc)
        )
        db.add(order)
        db.commit()
        db.refresh(order)
        return order

    @staticmethod
    def cancel_order(
        db: Session,
        order_id: str,
        user_id: Optional[int] = None,
        session_token: Optional[str] = None,
        reason: str = "User requested cancellation"
    ) -> Dict[str, Any]:
        """
        Transactional cancellation of an order.
        - For UNPAID (CREATED) orders: cancels order immediately and marks documents for cleanup.
        - For PAID orders (WAITING_FOR_OTP, PAID, JOB_QUEUED): atomically invalidates OTPs,
          cancels queued print job, marks documents for cleanup, and triggers full refund.
        - For PRINTING, RELEASED, or COMPLETED orders: raises 400 error as physical printing
          cannot be reversed.
        """
        from app.services.payment_service import payment_service
        order = payment_service.lock_order(db, order_id)
        if not order:
            raise AppException(
                status_code=status.HTTP_404_NOT_FOUND,
                error_code="NOT_FOUND",
                message="Order not found."
            )

        # Validate non-cancellable states
        if order.status in [OrderStatus.RELEASED, OrderStatus.PRINTING, OrderStatus.COMPLETED]:
            raise AppException(
                status_code=status.HTTP_400_BAD_REQUEST,
                error_code="ORDER_NOT_CANCELLABLE",
                message="Order cannot be cancelled because printing has already started or completed."
            )

        if order.status == OrderStatus.CANCELLED:
            refund = db.query(Refund).filter_by(order_id=order.id).first()
            payment = db.query(Payment).filter_by(order_id=order.id).first()
            if payment and payment.status == PaymentStatus.CAPTURED:
                refund = refund_service.request_refund(db, order.id, reason)
                db.commit()
            if refund and refund.status != RefundStatus.NOT_REQUIRED:
                return {
                    "status": "SUCCESS", "orderId": order.id, "orderStatus": order.status.value,
                    "refundRequired": True, "refundId": refund.id, "refundStatus": refund.status.value,
                    "razorpayRefundId": refund.razorpay_refund_id, "amount": float(refund.amount),
                    "message": "Order cancelled. Refund status: " + refund.status.value,
                }
            return {
                "status": "SUCCESS",
                "orderId": order.id,
                "orderStatus": "CANCELLED",
                "refundRequired": False,
                "message": "Order is already cancelled."
            }

        if order.status == OrderStatus.REFUNDED:
            return {
                "status": "SUCCESS",
                "orderId": order.id,
                "orderStatus": "REFUNDED",
                "refundRequired": False,
                "message": "Order is already cancelled and refunded."
            }

        now = datetime.now(timezone.utc)

        # Helper to flag documents for cleanup
        def _flag_documents_cleanup():
            from app.services.document_retention import release_hold, needed_by_other_order
            doc = db.query(Document).filter(Document.id == order.document_id).first()
            # A document shared with another paid order keeps its hold; one shared with
            # an unpaid order stays active so that order can still be paid.
            if (release_hold(db, doc, order.id) and doc.status == DocumentStatus.ACTIVE
                    and not needed_by_other_order(db, doc, order.id, include_unpaid=True)):
                doc.status = DocumentStatus.CLEANUP_PENDING
            items = (order.print_settings or {}).get("items", [])
            for it in items:
                c_id = it.get("document_id")
                if c_id:
                    c_doc = db.query(Document).filter(Document.id == c_id).first()
                    if (c_doc and c_doc.status == DocumentStatus.ACTIVE and not c_doc.retention_hold
                            and not needed_by_other_order(db, c_doc, order.id, include_unpaid=True)):
                        c_doc.status = DocumentStatus.CLEANUP_PENDING

        # Case 1: Unpaid Order
        payment = db.query(Payment).filter_by(order_id=order.id).first()
        if order.status == OrderStatus.CREATED and (not payment or payment.status != PaymentStatus.CAPTURED):
            validate_order_transition(order.status, OrderStatus.CANCELLED)
            order.status = OrderStatus.CANCELLED
            order.updated_at = now
            _flag_documents_cleanup()
            db.commit()
            db.refresh(order)
            return {
                "status": "SUCCESS",
                "orderId": order.id,
                "orderStatus": "CANCELLED",
                "refundRequired": False,
                "message": "Order cancelled successfully."
            }

        # Case 2: Paid Pre-Release Order (WAITING_FOR_OTP, PAID, JOB_QUEUED)
        # 1. Atomically invalidate all active OTPs
        otps = db.query(OTP).filter(OTP.order_id == order.id, OTP.active == True).all()
        for o in otps:
            o.active = False
        cur_settings = dict(order.print_settings or {})
        if "printer_otps" in cur_settings:
            for p_key, p_info in cur_settings["printer_otps"].items():
                if isinstance(p_info, dict):
                    p_info["active"] = False
            order.print_settings = cur_settings

        # 2. Cancel queued print job
        job = db.query(PrintJob).filter(PrintJob.order_id == order.id).with_for_update().populate_existing().first()
        if job:
            if job.status in [PrintJobStatus.RELEASED, PrintJobStatus.PRINTING, PrintJobStatus.COMPLETED]:
                raise AppException(
                    status_code=status.HTTP_400_BAD_REQUEST,
                    error_code="ORDER_NOT_CANCELLABLE",
                    message="Print job has already started on the physical printer."
                )
            validate_job_transition(job.status, PrintJobStatus.CANCELLED)
            job.status = PrintJobStatus.CANCELLED
            job.error_message = reason
            job.completed_at = now
            job.updated_at = now

        # 3. Transition order status
        validate_order_transition(order.status, OrderStatus.CANCELLED)
        order.status = OrderStatus.CANCELLED
        order.updated_at = now
        _flag_documents_cleanup()
        db.flush()

        # 4. Commit the refund intent with cancellation before attempting I/O.
        intent = refund_service.request_refund(
            db, order.id, reason or "Customer cancelled order before print release")
        # A legacy dashboard refund may already have completed before repair.
        if intent.status == RefundStatus.COMPLETED:
            validate_order_transition(order.status, OrderStatus.REFUNDED)
            order.status = OrderStatus.REFUNDED
        db.commit()
        refund = refund_service.process_refund(
            db=db,
            order_id=order.id,
            reason=reason or "Customer cancelled order before print release"
        )

        db.commit()
        db.refresh(order)

        try:
            from app.services.email_service import email_service
            email_service.notify_order_status(db, order, OrderStatus.CANCELLED)
        except Exception:
            pass

        return {
            "status": "SUCCESS",
            "orderId": order.id,
            "orderStatus": order.status.value,
            "refundRequired": True,
            "refundId": refund.id,
            "razorpayRefundId": refund.razorpay_refund_id,
            "amount": float(refund.amount),
            "refundStatus": refund.status.value,
            "message": "Order cancelled. Refund status: " + refund.status.value
        }

    @staticmethod
    def get_orders_for_user(db: Session, user_id: int) -> List[Order]:
        return (db.query(Order).filter(Order.user_id == user_id, Order.test_archived_at.is_(None))
                .order_by(Order.created_at.desc()).limit(50).all())

order_service = OrderService()
