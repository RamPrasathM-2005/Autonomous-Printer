"""Monthly reconciliation of Achuppori payments, Razorpay settlements and bank credits."""
import io
import re
from datetime import datetime, timedelta, timezone
from decimal import Decimal
from itertools import islice

import openpyxl
from sqlalchemy import func, or_

from app.config.settings import settings
from app.db.models.order import Order
from app.db.models.payment import Payment, PaymentStatus
from app.db.models.refund import Refund, RefundStatus
from app.db.models.settlement import ReconciliationReview, Settlement, SettlementItem, SettlementSync
from app.db.models.user import User
from app.services.audit_service import audit_service
from app.services.bank_statement import bank_verified
from app.services.settlement_sync import current_month, month_bounds, shift_month, utcnow
from app.utils.errors import AppException
from app.utils.report_time import format_report_time

# Razorpay settles in two to three working days; allow for weekends and holidays.
SETTLEMENT_DAYS = 7

ISSUES = {
    "PAYMENT_NOT_CONFIRMED": "Paid at Razorpay, order not confirmed",
    "PAYMENT_NOT_RECORDED": "Paid at Razorpay, no matching order",
    "PAYMENT_REVIEW": "Payment does not match Razorpay",
    "PAYMENT_AMOUNT": "Payment amount differs",
    "PAYMENT_NOT_SETTLED": "Payment not settled",
    "REFUND_NOT_RECORDED": "Refunded at Razorpay, not recorded",
    "REFUND_AMOUNT": "Refund amount differs",
    "REFUND_NOT_SETTLED": "Refund missing from settlements",
    "REFUND_REVIEW": "Refund needs review",
    "SETTLEMENT_FAILED": "Settlement failed",
    "SETTLEMENT_TOTAL": "Settlement differs from its transactions",
    "BANK_AMOUNT": "Bank credit differs from settlement",
}
STATES = {"BANK_VERIFIED": "Bank verified", "SETTLED": "Settled, bank not checked",
          "AWAITING": "Awaiting settlement", "ON_HOLD": "On hold"}


def _paise(amount):
    return int(Decimal(str(amount)) * 100)


def _iso(value):
    return value.replace(tzinfo=timezone.utc).isoformat() if value else None


def _load(db, target, column, values):
    """Add the records whose column matches values to target, keyed by that column."""
    missing = list({value for value in values if value} - target.keys())
    for index in range(0, len(missing), 500):
        for record in db.query(column.class_).filter(column.in_(missing[index:index + 500])):
            target[getattr(record, column.key)] = record
    return target


def _state(item, settlement):
    if settlement is None or settlement.status != "processed":
        return "ON_HOLD" if item is not None and item.on_hold else "AWAITING"
    return "BANK_VERIFIED" if bank_verified(settlement) else "SETTLED"


def build_report(db, month):
    start, end = month_bounds(month)
    now = utcnow()
    syncs = {state.month: state for state in db.query(SettlementSync).filter(
        SettlementSync.month.in_((month, shift_month(month, 1))))}
    live = settings.RAZORPAY_KEY_ID.startswith("rzp_live_")
    # Live bank reconciliation must include every real payment, even a staff
    # test. Only explicitly tagged sandbox transactions can leave this view.
    visible = Payment.current_gateway()
    if not live:
        archived = db.query(Order.id).filter(Order.test_archived_at.is_not(None))
        visible = visible & or_(Payment.gateway_mode.is_(None), Payment.review_code.isnot(None),
                                ~Payment.order_id.in_(archived))

    # Legacy captures have no confirmation timestamp. Prefer the gateway
    # transaction date over checkout creation for those rows only.
    paid_at = func.coalesce(Payment.captured_at, SettlementItem.created_at, Payment.created_at)
    payments = db.query(Payment, paid_at).outerjoin(
        SettlementItem, SettlementItem.entity_id == Payment.razorpay_payment_id
    ).filter(
        visible,
        or_(Payment.status.in_((PaymentStatus.CAPTURED, PaymentStatus.REFUNDED)), Payment.review_code.isnot(None)),
        paid_at >= start, paid_at < end).order_by(paid_at).all()
    refunds = db.query(Refund).join(Payment, Payment.id == Refund.payment_id).filter(
        visible,
        Refund.refund_requested_at >= start, Refund.refund_requested_at < end,
        Refund.status != RefundStatus.NOT_REQUIRED).order_by(Refund.refund_requested_at).all()
    month_items = db.query(SettlementItem).filter(
        SettlementItem.created_at >= start, SettlementItem.created_at < end).all()
    items = _load(db, {item.entity_id: item for item in month_items}, SettlementItem.entity_id,
                  [p.razorpay_payment_id for p, _ in payments] + [r.razorpay_refund_id for r in refunds])
    listed = db.query(Settlement).filter(Settlement.created_at >= start, Settlement.created_at < end).order_by(
        Settlement.created_at.desc()).all()
    settlements = _load(db, {record.id: record for record in listed}, Settlement.id,
                        [item.settlement_id for item in items.values()])
    issues, entries = [], []

    def issue(code, entity, amount, when, order_id=None):
        issues.append({"key": f"{code}:{entity}", "code": code, "label": ISSUES[code], "reference": entity,
                       "order_id": order_id, "amount": amount / 100, "at": _iso(when)})

    def overdue(when, item):
        """Missing counts as a difference only once the gateway data is recent enough to prove it."""
        if not live or item is not None:
            return False
        deadline = when + timedelta(days=SETTLEMENT_DAYS)
        return deadline < now and all(
            value in syncs and syncs[value].succeeded_at and syncs[value].succeeded_at > deadline
            for value in (month, shift_month(month, 1)) if value <= current_month())

    def entry(kind, reference, order_id, amount, when, item):
        settlement = settlements.get(item.settlement_id) if item else None
        net = item.credit_paise - item.debit_paise if item else (amount if kind == "payment" else -amount)
        entries.append({"kind": kind, "reference": reference, "order_id": order_id, "amount": amount / 100,
                        "fee": item.fee_paise / 100 if item else None, "net": net / 100, "at": _iso(when),
                        "settlement_id": item.settlement_id if item else None,
                        "utr": settlement.utr if settlement else None, "state": _state(item, settlement)})

    seen = set()
    for payment, when in payments:
        amount, item = _paise(payment.amount), items.get(payment.razorpay_payment_id)
        reference = payment.razorpay_payment_id or payment.razorpay_order_id
        if payment.review_code:
            issue("PAYMENT_REVIEW", reference, amount, when, payment.order_id)
        if payment.status == PaymentStatus.PENDING:
            continue
        seen.add(payment.razorpay_payment_id)
        entry("payment", reference, payment.order_id, amount, when, item)
        if item and item.amount_paise != amount:
            issue("PAYMENT_AMOUNT", reference, item.amount_paise - amount, when, payment.order_id)
        elif overdue(when, item):
            issue("PAYMENT_NOT_SETTLED", reference, amount, when, payment.order_id)
    for refund in refunds:
        amount, item = _paise(refund.amount), items.get(refund.razorpay_refund_id)
        reference, when = refund.razorpay_refund_id or refund.id, refund.refund_requested_at
        seen.add(refund.razorpay_refund_id)
        if refund.status == RefundStatus.COMPLETED:
            entry("refund", reference, refund.order_id, amount, when, item)
            if item and item.amount_paise != amount:
                issue("REFUND_AMOUNT", reference, item.amount_paise - amount, when, refund.order_id)
            elif overdue(refund.refund_completed_at or when, item):
                issue("REFUND_NOT_SETTLED", reference, amount, when, refund.order_id)
        elif refund.status == RefundStatus.FAILED and refund.next_attempt_at is None:
            issue("REFUND_REVIEW", reference, amount, when, refund.order_id)

    # Gateway transactions that no local record above accounts for. A record from a
    # neighbouring month explains the item; anything else is a difference.
    extra = [item for item in month_items if item.entity_id not in seen]
    by_payment = _load(db, {}, Payment.razorpay_payment_id, [item.payment_id for item in extra])
    by_order = _load(db, {}, Payment.razorpay_order_id, [item.order_id for item in extra])
    by_refund = _load(db, {}, Refund.razorpay_refund_id, [item.entity_id for item in extra if item.kind == "refund"])
    for item in extra:
        owner = by_payment.get(item.payment_id) or by_order.get(item.order_id)
        order_id = owner.order_id if owner else None
        if item.kind == "refund" and item.entity_id not in by_refund:
            issue("REFUND_NOT_RECORDED", item.entity_id, item.amount_paise, item.created_at, order_id)
        elif item.kind == "payment" and item.entity_id not in by_payment:
            issue("PAYMENT_NOT_CONFIRMED" if owner else "PAYMENT_NOT_RECORDED",
                  item.entity_id, item.amount_paise, item.created_at, order_id)

    printing = {}
    for item in db.query(SettlementItem).filter(SettlementItem.settlement_id.in_([record.id for record in listed])):
        printing[item.settlement_id] = printing.get(item.settlement_id, 0) + item.credit_paise - item.debit_paise
    staff = dict(db.query(User.id, User.full_name).filter(
        User.id.in_({record.bank_checked_by for record in listed if record.bank_checked_by})).all())
    batches = []
    for record in listed:
        verified = bank_verified(record)
        if record.status == "failed":
            issue("SETTLEMENT_FAILED", record.id, record.amount_paise, record.created_at)
        elif record.item_count and record.items_net_paise != record.amount_paise:
            issue("SETTLEMENT_TOTAL", record.id, record.amount_paise - record.items_net_paise, record.created_at)
        if record.bank_source and not verified:
            issue("BANK_AMOUNT", record.id, record.bank_amount_paise - record.amount_paise, record.created_at)
        batches.append({
            "id": record.id, "status": record.status, "utr": record.utr, "at": _iso(record.created_at),
            "amount": record.amount_paise / 100, "printing_net": printing.get(record.id, 0) / 100,
            "bank_verified": verified, "bank_source": record.bank_source,
            "bank_amount": record.bank_amount_paise / 100 if record.bank_amount_paise is not None else None,
            "bank_credited_on": record.bank_credited_on.isoformat() if record.bank_credited_on else None,
            "bank_reference": record.bank_reference, "checked_by": staff.get(record.bank_checked_by),
        })

    reviews = _load(db, {}, ReconciliationReview.key, [value["key"] for value in issues])
    for value in issues:
        value["review_note"] = reviews[value["key"]].note if value["key"] in reviews else None
    issues.sort(key=lambda value: (value["review_note"] is not None, value["at"] or ""))

    def total(field, kind=None, states=STATES):
        return sum(round((value[field] or 0) * 100) for value in entries
                   if kind in (None, value["kind"]) and value["state"] in states) / 100

    state = syncs.get(month)
    active = next((value.status for value in syncs.values() if value.status in ("QUEUED", "RUNNING")), None)
    return {
        "month": month,
        "summary": {
            "collected": total("amount", "payment"), "refunded": total("amount", "refund"), "fees": total("fee"),
            "bank_verified": total("net", states=("BANK_VERIFIED",)), "settled": total("net", states=("SETTLED",)),
            "awaiting": total("net", states=("AWAITING", "ON_HOLD")),
            "open_issues": sum(value["review_note"] is None for value in issues),
        },
        "sync": {"status": active or (state.status if state else None),
                 "succeeded_at": _iso(state.succeeded_at) if state else None,
                 "error": state.error_message if state and not active else None},
        "issues": issues, "settlements": batches, "transactions": entries,
    }


def review_issue(db, key, note, user):
    code, _, entity = key.partition(":")
    if code not in ISSUES or not re.fullmatch(r"[A-Za-z0-9_-]{1,100}", entity):
        raise AppException(422, "INVALID_ISSUE", "This difference is not valid.")
    record = db.get(ReconciliationReview, key) or ReconciliationReview(key=key)
    record.note, record.user_id, record.created_at = note, user.id, utcnow()
    db.add(record)
    audit_service.log(db, "RECONCILIATION_REVIEWED", user_id=user.id, entity_type="Reconciliation",
                      entity_id=key[:128], meta_data={"note": note})
    db.commit()


def export_workbook(report):
    from openpyxl.styles import Font, PatternFill
    from openpyxl.utils import get_column_letter
    from app.services.export_service import safe_spreadsheet_text

    def when(value):
        return format_report_time(datetime.fromisoformat(value)) if value else ""
    summary = report["summary"]
    sheets = {
        "Summary": (["Item", "Value"], [
            ["Month", report["month"]], ["Collected", summary["collected"]], ["Refunded", summary["refunded"]],
            ["Razorpay fees and tax", summary["fees"]], ["Bank verified (net)", summary["bank_verified"]],
            ["Settled, bank not checked (net)", summary["settled"]], ["Awaiting settlement", summary["awaiting"]],
            ["Open differences", summary["open_issues"]],
            ["Razorpay data as of", when(report["sync"]["succeeded_at"]) or "Not synced"]]),
        "Differences": (["Difference", "Reference", "Order", "Amount", "Date", "Review note"], [
            [i["label"], i["reference"], i["order_id"], i["amount"], when(i["at"]), i["review_note"]]
            for i in report["issues"]]),
        "Settlements": (["Settlement", "Date", "Status", "UTR", "Settlement amount", "Printing share (net)",
                         "Bank verified", "Bank amount", "Credit date", "Bank reference", "Checked by"], [
            [s["id"], when(s["at"]), s["status"], s["utr"], s["amount"], s["printing_net"],
             "Yes" if s["bank_verified"] else "No", s["bank_amount"], s["bank_credited_on"], s["bank_reference"],
             s["checked_by"]] for s in report["settlements"]]),
        "Transactions": (["Type", "Reference", "Order", "Amount", "Fee and tax", "Net", "Date", "Settlement",
                          "UTR", "State"], [
            [t["kind"].title(), t["reference"], t["order_id"], t["amount"], t["fee"], t["net"], when(t["at"]),
             t["settlement_id"], t["utr"], STATES[t["state"]]] for t in report["transactions"]]),
    }
    book = openpyxl.Workbook()
    book.remove(book.active)
    for title, (header, rows) in sheets.items():
        sheet = book.create_sheet(title)
        sheet.append(header)
        for row in rows:
            sheet.append([safe_spreadsheet_text(value) for value in row])
        for cell in sheet[1]:
            cell.font, cell.fill = Font(bold=True, color="FFFFFF"), PatternFill("solid", fgColor="1F2937")
        sheet.freeze_panes = "A2"
        for index, column in enumerate(sheet.columns, 1):
            width = max(len(str(cell.value or "")) for cell in islice(column, 200))
            sheet.column_dimensions[get_column_letter(index)].width = min(max(width + 2, 12), 48)
            for cell in column:
                if isinstance(cell.value, float):
                    cell.number_format = "#,##0.00"
    output = io.BytesIO()
    book.save(output)
    return output.getvalue()
