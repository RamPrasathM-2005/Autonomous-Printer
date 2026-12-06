from app.services.printer_availability import eligible_order_printers, mismatch_reason, order_problem, printer_state
from app.db.models.print_server import PrintServer
from app.schemas.print_server import PrinterResponse
import uuid
from datetime import datetime, timezone
from typing import List, Optional, Dict, Any
from fastapi import APIRouter, Depends, Header, status
from sqlalchemy.orm import Session

from pydantic import BaseModel
from app.db.models.printer import Printer
from app.db.session import get_db
from app.db.models.order import Order, OrderStatus
from app.db.models.otp import OTP
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.schemas.order import OrderCreateRequest, OrderResponse, OTPResponse
from app.services.order_service import order_service
from app.services.otp_service import code_expired, otp_service
from app.utils.crypto import hash_sha256, encrypt_value
from app.utils.errors import AppException
from app.utils.messages import message, PRINTER_REASON_KEYS
from app.api.customer_access import customer_access, identity, check_owner
from fastapi import Request

router = APIRouter(prefix="/api/orders", tags=["Orders"], dependencies=[Depends(customer_access)])

def receipt_settings(db, order):
    from app.db.models.document import Document
    cfg = dict(order.print_settings or {})
    if not cfg.get("document_filename"):
        doc = db.get(Document, order.document_id)
        if doc:
            cfg["document_filename"] = doc.original_filename
    if "source_category" not in cfg and not cfg.get("items"):
        cfg["source_category"] = "unknown"
    return cfg


@router.post("", response_model=OrderResponse, status_code=status.HTTP_201_CREATED)
def create_order(
    request: Request,
    req: OrderCreateRequest,
    authorization: Optional[str] = Header(None),
    x_customer_session: Optional[str] = Header(None, alias="X-Customer-Session"),
    db: Session = Depends(get_db)
):
    """
    Public order creation - no login required.
    Creates an order for an uploaded document and calculates authoritative price.
    Stores session_token for persistent customer order recovery.
    """
    session_token, customer = identity(request, db)
    user_id = customer.id if customer else None

    order = order_service.create_order(db=db, req=req, user_id=user_id, session_token=session_token)
    return OrderResponse(
        id=order.id,
        user_id=order.user_id,
        roll_number=order.roll_number,
        department=order.department,
        document_id=order.document_id,
        print_server_id=order.print_server_id,
        print_settings=receipt_settings(db, order),
        total_pages=order.total_pages,
        copies=order.copies,
        amount=float(order.amount),
        currency=order.currency,
        status=order.status,
        created_at=order.created_at
    )

@router.get("/my", response_model=List[OrderResponse])
def get_my_orders(
    request: Request,
    db: Session = Depends(get_db)
):
    _, customer = identity(request, db)
    if not customer:
        raise AppException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            error_code="UNAUTHENTICATED",
            message="Please log in to view your orders."
        )
    orders = order_service.get_orders_for_user(db=db, user_id=customer.id)
    result = []
    for o in orders:
        release_code = None
        if o.status in [OrderStatus.WAITING_FOR_OTP, OrderStatus.PAID, OrderStatus.JOB_QUEUED] and (o.print_settings or {}).get("printer_selection_locked") is True:
            try:
                from app.db.models.document import Document
                from app.services.document_retention import document_available
                if document_available(db.get(Document, o.document_id)):
                    otp_service.ensure_current_codes(db, o)
                    plaintext, _, _ = otp_service.get_otp_for_order(db, o.id)
                    release_code = plaintext
            except Exception:
                pass

        result.append(
            OrderResponse(
                id=o.id,
                user_id=o.user_id,
                roll_number=o.roll_number,
                department=o.department,
                document_id=o.document_id,
                print_server_id=o.print_server_id,
                print_settings=receipt_settings(db, o),
                total_pages=o.total_pages,
                copies=o.copies,
                amount=float(o.amount),
                currency=o.currency,
                status=o.status,
                releaseCode=release_code,
                created_at=o.created_at
            )
        )
    return result

@router.get("/notifications")
def get_order_notifications(request: Request, db: Session = Depends(get_db)):
    """The customer's order notices: payment confirmed, print complete, and
    cancelled or failed paid orders with their refund state.

    Read-only: codes are never refreshed here, and a code is included only while
    it is the current, valid code for an order that can still be printed.
    """
    _, customer = identity(request, db)
    if not customer:
        raise AppException(401, "UNAUTHENTICATED", "Please log in to view notifications.")
    from app.db.models.document import Document
    from app.db.models.refund import Refund, RefundStatus
    from app.services.document_retention import document_available

    def utc(value):
        return value.replace(tzinfo=timezone.utc) if value and value.tzinfo is None else value

    # 50 most recent orders: O(n) with one job, OTP and document lookup per order.
    items = []
    for order in order_service.get_orders_for_user(db=db, user_id=customer.id):
        cfg = order.print_settings or {}
        sent = cfg.get("emails_sent") or []
        document = db.get(Document, order.document_id)
        name = document.original_filename if document else None
        if order.status == OrderStatus.COMPLETED:
            job = db.query(PrintJob).filter(PrintJob.order_id == order.id).first()
            at = (job.completed_at if job and job.completed_at else order.updated_at) or order.created_at
            items.append({"id": f"{order.id}:COMPLETED", "orderId": order.id, "kind": "PRINT_COMPLETE",
                          "title": "Print complete", "document": name, "code": None, "note": None,
                          "at": utc(at).isoformat()})
        if "WAITING_FOR_OTP" in sent or (cfg.get("printer_selection_locked") is True and order.status in (
                OrderStatus.WAITING_FOR_OTP, OrderStatus.RELEASED, OrderStatus.PRINTING, OrderStatus.COMPLETED)):
            code = None
            if order.status == OrderStatus.WAITING_FOR_OTP and document_available(document):
                active = db.query(OTP).filter(OTP.order_id == order.id, OTP.active == True).first()
                if active and not code_expired(active):
                    try:
                        code, _, _ = otp_service.get_otp_for_order(db, order.id)
                    except AppException:
                        code = None
            items.append({"id": f"{order.id}:PAID", "orderId": order.id, "kind": "PAYMENT_CONFIRMED",
                          "title": "Payment confirmed", "document": name, "code": code, "note": None,
                          "at": utc(order.created_at).isoformat()})
        if order.status in (OrderStatus.CANCELLED, OrderStatus.REFUNDED, OrderStatus.FAILED):
            # Only paid orders: an unpaid cancellation has no money to report.
            refund = db.query(Refund).filter(Refund.order_id == order.id).first()
            if refund is not None:
                done = refund.status == RefundStatus.COMPLETED
                amount = f"Rs. {float(refund.amount):.2f}"
                # A settled refund changes the order status. The job retains its outcome.
                failed = order.status == OrderStatus.FAILED or db.query(PrintJob.id).filter(
                    PrintJob.order_id == order.id,
                    PrintJob.status.in_((PrintJobStatus.FAILED, PrintJobStatus.FINAL_FAILED)),
                ).first() is not None
                items.append({
                    "id": f"{order.id}:CANCELLED", "orderId": order.id,
                    "kind": "PRINT_FAILED" if failed else "ORDER_CANCELLED",
                    "title": "Print failed" if failed else "Order cancelled",
                    "document": name, "code": None,
                    "note": f"Refund {amount} {'completed' if done else 'in progress'}",
                    # Completion moves the notice up again so the refund is seen.
                    "at": utc(refund.refund_completed_at if done and refund.refund_completed_at
                              else refund.refund_requested_at).isoformat(),
                })
    items.sort(key=lambda item: item["at"], reverse=True)
    return items[:20]

@router.get("/active")
def get_active_order(
    request: Request,
    order_id: Optional[str] = None,
    authorization: Optional[str] = Header(None),
    x_customer_session: Optional[str] = Header(None, alias="X-Customer-Session"),
    db: Session = Depends(get_db)
):
    """
    Authoritative single-source-of-truth order recovery check.
    Checks if an unfinished order exists for the given order_id or customer session.
    Returns the exact stage and data without regenerating payments or OTPs.
    """
    session_token, customer = identity(request, db)
    user_id = customer.id if customer else None

    order = None
    if order_id and order_id.strip():
        order = db.query(Order).filter(Order.id == order_id.strip()).first()

    # Search active order for logged-in user
    if not order and user_id:
        order = db.query(Order).filter(
            Order.user_id == user_id,
            Order.status.in_([
                OrderStatus.CREATED,
                OrderStatus.PAID,
                OrderStatus.JOB_QUEUED,
                OrderStatus.WAITING_FOR_OTP,
                OrderStatus.RELEASED,
                OrderStatus.PRINTING
            ])
        ).order_by(Order.created_at.desc()).first()

    if not order and session_token:
        from app.db.models.document import Document
        order = (db.query(Order).join(Document, Document.id == Order.document_id)
                 .filter(Document.session_token == session_token,
                         (Order.user_id.is_(None)) | (Order.user_id == user_id))
                 .order_by(Order.created_at.desc()).first())

    if not order:
        return {
            "hasActiveOrder": False,
            "stage": "NONE",
            "canUploadNew": True,
            "order": None
        }

    check_owner(order, session_token, customer)
    order = db.query(Order).filter(Order.id == order.id).with_for_update().populate_existing().one()
    job = db.query(PrintJob).filter(PrintJob.order_id == order.id).first()
    cur_settings = dict(order.print_settings or {})
    ord_resp = OrderResponse(
        id=order.id,
        user_id=order.user_id,
        roll_number=order.roll_number,
        department=order.department,
        document_id=order.document_id,
        print_server_id=order.print_server_id,
        print_settings=receipt_settings(db, order),
        total_pages=order.total_pages,
        copies=order.copies,
        amount=float(order.amount),
        currency=order.currency,
        status=order.status,
        error_code=order_problem(db, order, job)[0],
        error_message=order_problem(db, order, job)[1],
        created_at=order.created_at
    )

    if order.status == OrderStatus.CREATED:
        return {
            "hasActiveOrder": True,
            "stage": "UNPAID",
            "canUploadNew": True,
            "order": ord_resp
        }

    if order.status in [OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.WAITING_FOR_OTP]:
        from app.services.document_retention import document_available
        from app.db.models.document import Document
        if not document_available(db.get(Document, order.document_id)):
            # Paid but the file is unavailable: the order (errorCode DOCUMENT_MISSING)
            # offers re-upload or a refund; no release code is issued.
            return {
                "hasActiveOrder": True,
                "stage": "WAITING_FOR_OTP",
                "canUploadNew": True,
                "selectedPrinter": cur_settings.get("cups_printer_name") or cur_settings.get("selected_printer"),
                "printerSelectionLocked": cur_settings.get("printer_selection_locked", False),
                "order": ord_resp,
                "otp": None,
            }
        # Keep the current code; replace it only after the refresh period.
        if otp_service.ensure_current_codes(db, order):
            cur_settings = dict(order.print_settings or {})

        plaintext, expires_at, printer_otps = otp_service.get_otp_for_order(db, order.id)
        if not (order.print_settings or {}).get("printer_selection_locked"):
            plaintext = ""
            printer_otps = {k: {key: value for key, value in v.items() if key not in ("otp", "otp_hash")} for k, v in printer_otps.items()}
        ord_resp.releaseCode = plaintext or None
        selected_printer = cur_settings.get("cups_printer_name") or cur_settings.get("selected_printer")
        is_locked = cur_settings.get("printer_selection_locked", False)

        return {
            "hasActiveOrder": True,
            "stage": "WAITING_FOR_OTP",
            "canUploadNew": True,
            "selectedPrinter": selected_printer,
            "printerSelectionLocked": is_locked,
            "order": ord_resp,
            "otp": {
                "orderId": order.id,
                "otp": plaintext,
                "expiresAt": expires_at,
                "printerOtps": printer_otps,
                "selectedPrinter": selected_printer,
                "printerSelectionLocked": is_locked
            }
        }

    if order.status in [OrderStatus.RELEASED, OrderStatus.PRINTING]:
        # Once accepted and printing starts, OTP is permanently invalid and never returned.
        return {
            "hasActiveOrder": True,
            "stage": "PRINTING",
            "canUploadNew": True,
            "selectedPrinter": cur_settings.get("cups_printer_name") or cur_settings.get("selected_printer"),
            "order": ord_resp
        }

    if order.status == OrderStatus.COMPLETED:
        # Order is completed and read-only. No longer recoverable as unfinished.
        return {
            "hasActiveOrder": False,
            "stage": "COMPLETED",
            "isCompletedReceipt": True,
            "canUploadNew": True,
            "selectedPrinter": cur_settings.get("cups_printer_name") or cur_settings.get("selected_printer"),
            "order": ord_resp
        }

    # FAILED, EXPIRED, REFUNDED
    return {
        "hasActiveOrder": False,
        "stage": "TERMINATED",
        "canUploadNew": True,
        "order": ord_resp
    }

@router.get("", response_model=List[OrderResponse])
def list_orders(request: Request, db: Session = Depends(get_db)):
    session, user = identity(request, db)
    query = db.query(Order)
    from app.db.models.user import UserRole
    if not user or user.role not in (UserRole.ADMIN, UserRole.SUPER_ADMIN):
        owner_filter = (Order.print_settings["session_token"].as_string() == session) & Order.user_id.is_(None)
        if user:
            owner_filter = owner_filter | (Order.user_id == user.id)
        query = query.filter(owner_filter)
    orders = query.order_by(Order.created_at.desc()).limit(50).all()
    return [
        OrderResponse(
            id=o.id,
            user_id=o.user_id,
            document_id=o.document_id,
            print_server_id=o.print_server_id,
            print_settings=receipt_settings(db, o),
            total_pages=o.total_pages,
            copies=o.copies,
            amount=float(o.amount),
            currency=o.currency,
            status=o.status,
            created_at=o.created_at
        )
        for o in orders
    ]

@router.get("/{order_id}", response_model=OrderResponse)
def get_order(
    order_id: str,
    db: Session = Depends(get_db)
):
    order = db.query(Order).filter(Order.id == order_id).with_for_update().populate_existing().first()
    if not order:
        raise AppException(
            status_code=status.HTTP_404_NOT_FOUND,
            error_code="NOT_FOUND",
            message="Order not found."
        )

    job = db.query(PrintJob).filter(PrintJob.order_id == order.id).first()
    return OrderResponse(
        id=order.id,
        user_id=order.user_id,
        roll_number=order.roll_number,
        department=order.department,
        document_id=order.document_id,
        print_server_id=order.print_server_id,
        print_settings=receipt_settings(db, order),
        total_pages=order.total_pages,
        copies=order.copies,
        amount=float(order.amount),
        currency=order.currency,
        status=order.status,
        error_code=order_problem(db, order, job)[0],
        error_message=order_problem(db, order, job)[1],
        created_at=order.created_at
    )

@router.get("/{order_id}/otp", response_model=OTPResponse)
def get_order_otp(
    order_id: str,
    db: Session = Depends(get_db)
):
    """
    Retrieves the 6-digit release OTP for an order that is WAITING_FOR_OTP.
    Permanent invalidation enforced: once printer accepts OTP and job begins,
    or once completed, OTP is permanently invalid and cannot be viewed or reused.
    """
    order = db.query(Order).filter(Order.id == order_id).with_for_update().populate_existing().first()
    if not order:
        raise AppException(
            status_code=status.HTTP_404_NOT_FOUND,
            error_code="NOT_FOUND",
            message="Order not found."
        )

    if order.status in [OrderStatus.RELEASED, OrderStatus.PRINTING, OrderStatus.COMPLETED]:
        raise AppException(
            status_code=status.HTTP_400_BAD_REQUEST,
            error_code="OTP_INVALIDATED",
            message="OTP is permanently invalid once printing has begun or the order is completed."
        )

    if order.status in [OrderStatus.FAILED, OrderStatus.EXPIRED, OrderStatus.REFUNDED]:
        raise AppException(
            status_code=status.HTTP_400_BAD_REQUEST,
            error_code="OTP_NOT_ACTIVE",
            message="Order is no longer active."
        )

    from app.db.models.payment import Payment, PaymentStatus
    payment = db.query(Payment).filter(Payment.order_id == order.id, Payment.status == PaymentStatus.CAPTURED).first()
    if not payment or order.status not in (OrderStatus.PAID, OrderStatus.JOB_QUEUED, OrderStatus.WAITING_FOR_OTP):
        raise AppException(400, "PAYMENT_NOT_COMPLETED", "Complete payment before requesting a release code.")

    from app.services.document_retention import require_printable
    from app.db.models.document import Document
    require_printable(db, order, db.get(Document, order.document_id), "view")

    # A paid code stays valid until the print is taken. After the refresh
    # period it is replaced here, on the owner's visit, with no new payment.
    otp_service.ensure_current_codes(db, order)

    plaintext, expires_at, printer_otps = otp_service.get_otp_for_order(db, order.id)
    cur_settings = dict(order.print_settings or {})
    if not cur_settings.get("printer_selection_locked"):
        plaintext = ""
        printer_otps = {k: {key: value for key, value in v.items() if key not in ("otp", "otp_hash")} for k, v in printer_otps.items()}
    return OTPResponse(
        order_id=order.id,
        otp=plaintext,
        expires_at=expires_at,
        printer_otps=printer_otps,
        selected_printer=cur_settings.get("cups_printer_name") or cur_settings.get("selected_printer"),
        printer_selection_locked=cur_settings.get("printer_selection_locked", False)
    )

class OrderPrinterResponse(PrinterResponse):
    selectable: bool = False
    unavailable_reason: Optional[str] = None


@router.get("/{order_id}/printers", response_model=List[OrderPrinterResponse])
def list_order_printers(order_id: str, db: Session = Depends(get_db)):
    # The router's customer_access dependency checks ownership of order_id.
    order = db.get(Order, order_id)
    config = order.print_settings or {}
    eligible = eligible_order_printers(db, order)
    if order.status == OrderStatus.WAITING_FOR_OTP:
        assigned = config.get("printer_otps", {})
        eligible = [p for p in eligible if p.cups_printer_name in assigned]
    eligible_ids = {p.id for p in eligible}
    server = db.get(PrintServer, order.print_server_id)
    station_printers = db.query(Printer).filter(
        Printer.server_id == order.print_server_id, Printer.is_enabled == True
    ).order_by(Printer.id).all()
    return [
        OrderPrinterResponse.model_validate(p).model_copy(update={
            "printer_status": printer_state(p, server),
            "selectable": p.id in eligible_ids,
            "unavailable_reason": mismatch_reason(p, config),
        })
        for p in station_printers
    ]


class SelectPrinterRequest(BaseModel):
    cups_printer_name: Optional[str] = None
    printer_name: Optional[str] = None
    printer_id: Optional[str] = None

@router.post("/{order_id}/printer")
def select_order_printer(
    order_id: str,
    payload: SelectPrinterRequest,
    db: Session = Depends(get_db)
):
    order = db.query(Order).filter(Order.id == order_id).with_for_update().populate_existing().first()
    if not order:
        raise AppException(
            status_code=status.HTTP_404_NOT_FOUND,
            error_code="NOT_FOUND",
            message="Order not found."
        )

    current_settings = dict(order.print_settings or {})

    # Check if switching is already locked (one-time switch policy)
    if current_settings.get("printer_selection_locked", False):
        raise AppException(
            status_code=status.HTTP_400_BAD_REQUEST,
            error_code="PRINTER_LOCKED",
            message=message("PRINTER_ALREADY_CONFIRMED")
        )

    if order.status != OrderStatus.WAITING_FOR_OTP:
        raise AppException(400, "INVALID_STATE", "Printer selection is available after payment and before release.")
    chosen_printer = payload.cups_printer_name or payload.printer_name
    query = db.query(Printer).filter(Printer.server_id == order.print_server_id, Printer.is_enabled == True)
    p = query.filter(Printer.id == payload.printer_id).first() if payload.printer_id else query.filter(Printer.cups_printer_name == chosen_printer).first()
    if not p:
        raise AppException(400, "INVALID_PRINTER", "Choose a registered printer at this station.")
    reason = mismatch_reason(p, current_settings)
    if reason:
        raise AppException(400, "PRINTER_MISMATCH", message(PRINTER_REASON_KEYS[reason]))
    if p.cups_printer_name not in current_settings.get("printer_otps", {}):
        raise AppException(400, "INVALID_PRINTER", "Choose a registered printer at this station.")
    if p not in eligible_order_printers(db, order):
        raise AppException(409, "PRINTER_UNAVAILABLE", message("PRINTER_NOT_READY"))
    chosen_printer = p.cups_printer_name

    current_settings["printer_name"] = p.display_name
    current_settings["cups_printer_name"] = chosen_printer
    current_settings["selected_printer"] = chosen_printer
    current_settings["printer_switch_count"] = current_settings.get("printer_switch_count", 0) + 1
    current_settings["printer_selection_locked"] = True
    order.print_settings = current_settings

    # Rotate codes at confirmation so earlier leaked codes become invalid.
    otp_service.refresh_release_codes(db, order.id)

    db.commit()
    from app.services.email_service import email_service
    email_service.notify_order_status(db, order, OrderStatus.WAITING_FOR_OTP)

    return {
        "status": "SUCCESS",
        "orderId": order_id,
        "selectedPrinter": chosen_printer,
        "printerSelectionLocked": True
    }

@router.post("/{order_id}/release")
def release_order_endpoint(
    order_id: str,
    payload: Dict[str, Any],
    db: Session = Depends(get_db)
):
    raise AppException(403, "STATION_RELEASE_REQUIRED", "Enter your release code on the station touchscreen.")

@router.post("/{order_id}/cancel")
def cancel_order_endpoint(
    order_id: str,
    request: Request,
    payload: Optional[Dict[str, Any]] = None,
    authorization: Optional[str] = Header(None),
    x_customer_session: Optional[str] = Header(None, alias="X-Customer-Session"),
    db: Session = Depends(get_db)
):
    session_token, customer = identity(request, db)

    reason = (payload or {}).get("reason", "Customer cancelled order")
    return order_service.cancel_order(
        db=db,
        order_id=order_id,
        user_id=customer.id if customer else None,
        session_token=session_token,
        reason=reason
    )

@router.post("/{order_id}/resend-email")
def resend_order_email_endpoint(
    order_id: str,
    db: Session = Depends(get_db)
):
    order = db.query(Order).filter(Order.id == order_id).with_for_update().populate_existing().first()
    if not order:
        raise AppException(404, "NOT_FOUND", "Order not found.")
    from app.utils.rate_limit import auth_limiter
    auth_limiter.check(f"order-email:{order.id}", limit=1, window=60, db=db)
    from app.services.email_service import email_service
    sent = email_service.notify_order_status(db, order, order.status, force=True)
    return {"status": "SUCCESS", "orderId": order.id, "sent": sent}


class RestoreDocumentRequest(BaseModel):
    documentId: str


@router.post("/{order_id}/restore-document")
def restore_order_document(order_id: str, payload: RestoreDocumentRequest, db: Session = Depends(get_db)):
    from app.services.print_recovery import restore_document
    return restore_document(db, order_id, payload.documentId)
