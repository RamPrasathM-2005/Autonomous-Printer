from fastapi import APIRouter, Depends, Request, Header, status
from fastapi.concurrency import run_in_threadpool
from sqlalchemy.orm import Session
from typing import Optional

from app.config.settings import settings
from app.db.session import get_db
from app.schemas.payment import PaymentCreateRequest, PaymentCreateResponse, PaymentVerifyRequest
from app.services.payment_service import payment_service
from app.api.customer_access import customer_access, require_account
from app.utils.rate_limit import auth_limiter

router = APIRouter(prefix="/api/payments", tags=["Payments"])

@router.get("/capabilities")
def payment_capabilities():
    mode = "unavailable"
    if settings.RAZORPAY_KEY_SECRET and settings.RAZORPAY_KEY_ID not in {"rzp_test_key_id", "test_key"}:
        if settings.RAZORPAY_KEY_ID.startswith("rzp_test_"):
            mode = "test"
        elif settings.RAZORPAY_KEY_ID.startswith("rzp_live_"):
            mode = "live"
    return {"paymentMode": mode}

@router.post("/create", dependencies=[Depends(customer_access), Depends(require_account)], response_model=PaymentCreateResponse, status_code=status.HTTP_201_CREATED)
def create_payment(
    req: PaymentCreateRequest,
    db: Session = Depends(get_db)
):
    """
    Initializes a Razorpay order for the signed-in customer's print order.
    """
    auth_limiter.check(("payment", req.orderId), limit=60, window=60, db=db)
    res = payment_service.create_payment(
        db=db,
        order_id=req.orderId,
        user_id=None
    )
    return res

@router.post("/verify", dependencies=[Depends(customer_access)])
def verify_payment(
    req: PaymentVerifyRequest,
    db: Session = Depends(get_db)
):
    """
    Verifies / confirms payment and transitions order to WAITING_FOR_OTP,
    automatically generating the 6-digit release OTP.
    """
    auth_limiter.check(("payment", req.orderId), limit=60, window=60, db=db)
    res = payment_service.verify_or_confirm_payment(
        db=db,
        order_id=req.orderId,
        rzp_order_id=req.razorpayOrderId,
        rzp_payment_id=req.razorpayPaymentId,
        rzp_signature=req.razorpaySignature
    )
    return res

@router.post("/reconcile", dependencies=[Depends(customer_access)])
def reconcile_payment(
    payload: dict,
    db: Session = Depends(get_db)
):
    """
    Reconciles payment status for an order.
    Checks if order or payment record is confirmed and idempotently updates state.
    """
    from app.utils.errors import AppException

    order_id = payload.get("orderId") or payload.get("order_id")
    if not order_id:
        raise AppException(
            status_code=status.HTTP_400_BAD_REQUEST,
            error_code="MISSING_ORDER_ID",
            message="orderId is required."
        )

    auth_limiter.check(("payment", str(order_id)), limit=60, window=60, db=db)
    result = payment_service.reconcile_payment(db, order_id)
    db.commit()
    return result

@router.post("/webhook")
async def razorpay_webhook(
    request: Request,
    x_razorpay_signature: Optional[str] = Header(None, alias="X-Razorpay-Signature"),
    db: Session = Depends(get_db)
):
    raw_body = await request.body()
    # Database and gateway calls block, so they must not run on the event loop.
    return await run_in_threadpool(payment_service.handle_webhook, db, raw_body, x_razorpay_signature)
