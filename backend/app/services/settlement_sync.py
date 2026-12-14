"""Read-only copy of Razorpay settlements for the reconciliation report."""
import logging
import re
from datetime import datetime, timedelta, timezone

from app.db.models.payment import Payment
from app.db.models.refund import Refund, RefundStatus
from app.db.models.settlement import Settlement, SettlementItem, SettlementSync
from app.services.audit_service import audit_service
from app.utils.errors import AppException
from app.utils.report_time import IST

log = logging.getLogger("reconciliation")

PAGE = 100
MAX_PAGES = 1000
AUTO_SYNC_MINUTES = 60
RETRY_MINUTES = 15
PREFIXES = {"payment": "pay", "refund": "rfnd", "transfer": "trf", "adjustment": "adj"}


def utcnow():
    return datetime.now(timezone.utc).replace(tzinfo=None)


def current_month():
    return datetime.now(IST).strftime("%Y-%m")


def shift_month(month, step):
    year, number = map(int, month.split("-"))
    index = year * 12 + number - 1 + step
    return f"{index // 12:04d}-{index % 12 + 1:02d}"


def month_bounds(month):
    """First instant of an IST month and of the next one, as naive UTC."""
    if not re.fullmatch(r"20\d{2}-(0[1-9]|1[0-2])", month or "") or month > current_month():
        raise AppException(422, "INVALID_MONTH", "Select the current month or an earlier one.")

    def start(value):
        year, number = map(int, value.split("-"))
        return datetime(year, number, 1, tzinfo=IST).astimezone(timezone.utc).replace(tzinfo=None)
    return start(month), start(shift_month(month, 1))


def _invalid(detail):
    return AppException(502, "SETTLEMENT_DATA_INVALID", f"Razorpay returned unexpected settlement data ({detail}).")


def _integer(row, key):
    value = row.get(key)
    if value is None and key in ("fee", "tax"):
        return 0
    if type(value) is not int or value < 0:
        raise _invalid(key)
    return value


def _reference(value, prefix, optional=False):
    if optional and not value:
        return None
    if not isinstance(value, str) or not re.fullmatch(prefix + r"_[A-Za-z0-9]{1,50}", value):
        raise _invalid(prefix)
    return value


def _instant(value):
    if type(value) is not int or value <= 0:
        raise _invalid("date")
    return datetime.fromtimestamp(value, timezone.utc).replace(tzinfo=None)


def _epoch(value):
    return int(value.replace(tzinfo=timezone.utc).timestamp())


def _parse_item(row):
    kind = row.get("type") if isinstance(row, dict) else None
    if kind not in PREFIXES or row.get("currency") != "INR":
        raise _invalid("type")
    entity = _reference(row.get("entity_id"), PREFIXES[kind])
    settled = bool(row.get("settled"))
    return {
        "entity_id": entity, "kind": kind,
        "settlement_id": _reference(row.get("settlement_id"), "setl", optional=not settled),
        "payment_id": entity if kind == "payment" else
        _reference(row.get("payment_id"), "pay", optional=kind != "refund"),
        "order_id": _reference(row.get("order_id"), "order", optional=True),
        "receipt": row["order_receipt"] if isinstance(row.get("order_receipt"), str) else "",
        "amount_paise": _integer(row, "amount"), "credit_paise": _integer(row, "credit"),
        "debit_paise": _integer(row, "debit"), "fee_paise": _integer(row, "fee"), "tax_paise": _integer(row, "tax"),
        "on_hold": bool(row.get("on_hold")), "created_at": _instant(row.get("created_at")),
        "settled_at": _instant(row.get("settled_at")) if settled else None,
    }


def _parse_settlement(row):
    if not isinstance(row, dict) or row.get("status") not in ("created", "processed", "failed"):
        raise _invalid("settlement status")
    utr = row.get("utr") or None
    if utr is not None and (not isinstance(utr, str) or len(utr) > 64):
        raise _invalid("utr")
    return {"id": _reference(row.get("id"), "setl"), "amount_paise": _integer(row, "amount"),
            "status": row["status"], "utr": utr, "created_at": _instant(row.get("created_at"))}


def _pages(call, params):
    from app.services.payment_service import payment_service
    rows = []
    for page in range(MAX_PAGES):
        result = payment_service._gateway_call(call, {**params, "count": PAGE, "skip": page * PAGE})
        items = result.get("items") if isinstance(result, dict) else None
        if not isinstance(items, list) or len(items) > PAGE:
            raise _invalid("page")
        rows.extend(items)
        if len(items) < PAGE:
            return rows
    raise _invalid("page limit")


def _own_items(db, rows):
    """Keep only this platform's transactions from the shared merchant account."""
    known = {row["entity_id"] for row in rows
             if row["kind"] == "payment" and row["receipt"].startswith("printer_")}
    unknown = list({row["payment_id"] for row in rows if row["payment_id"]} - known)
    for index in range(0, len(unknown), 500):
        chunk = unknown[index:index + 500]
        for column in (Payment.razorpay_payment_id, SettlementItem.payment_id):
            known.update(value for (value,) in db.query(column).filter(column.in_(chunk)))
    return [row for row in rows if row["kind"] in ("payment", "refund") and row["payment_id"] in known]


def clear_bank_match(record):
    for key in ("bank_source", "bank_amount_paise", "bank_credited_on", "bank_reference",
                "bank_checked_by", "bank_checked_at"):
        setattr(record, key, None)


def _store_settlement(db, batch, total):
    record = db.get(Settlement, batch["id"])
    if record is None:
        record = Settlement(id=batch["id"])
        db.add(record)
    elif ((record.amount_paise, record.utr) != (batch["amount_paise"], batch["utr"])
          or batch["status"] != "processed"):
        # Bank evidence belongs to the old amount or reference and must be checked again.
        clear_bank_match(record)
    for key in ("amount_paise", "status", "utr", "created_at"):
        setattr(record, key, batch[key])
    if total:
        record.item_count, record.items_net_paise = total


def sync_month(db, month):
    """Replace one month of settlement records with the gateway's current view."""
    from app.services.payment_service import payment_service
    start, end = month_bounds(month)
    state = db.get(SettlementSync, month) or SettlementSync(month=month)
    state.status, state.started_at, state.error_message = "RUNNING", utcnow(), None
    db.add(state)
    db.commit()
    try:
        # All gateway reads finish before the first write, so a failure changes nothing.
        gateway = payment_service._gateway_client()
        year, number = map(int, month.split("-"))
        rows = [_parse_item(row) for row in _pages(gateway.settlement.report, {"year": year, "month": number})]
        if len({row["entity_id"] for row in rows}) != len(rows):
            raise _invalid("records changed during sync")
        ours = _own_items(db, rows)
        needed = {row["settlement_id"] for row in ours if row["settlement_id"]}
        needed.update(value for (value,) in db.query(Settlement.id).filter(Settlement.status != "processed"))
        listed = map(_parse_settlement, _pages(gateway.settlement.all, {"from": _epoch(start), "to": _epoch(end) - 1}))
        batches = {batch["id"]: batch for batch in listed if batch["id"] in needed}
        for settlement_id in needed - batches.keys():
            batch = _parse_settlement(payment_service._gateway_call(gateway.settlement.fetch, settlement_id))
            if batch["id"] != settlement_id:
                raise _invalid("settlement reference")
            batches[settlement_id] = batch

        totals = {}
        for row in rows:
            if row["settlement_id"]:
                count, net = totals.get(row["settlement_id"], (0, 0))
                totals[row["settlement_id"]] = (count + 1, net + row["credit_paise"] - row["debit_paise"])
        for batch in batches.values():
            _store_settlement(db, batch, totals.get(batch["id"]))
        db.flush()
        db.query(SettlementItem).filter(SettlementItem.month == month).delete(synchronize_session=False)
        db.expire_all()
        for row in ours:
            db.merge(SettlementItem(month=month, **{key: value for key, value in row.items() if key != "receipt"}))
        state = db.get(SettlementSync, month)
        state.status, state.succeeded_at = "SUCCESS", utcnow()
        db.commit()
    except Exception as exc:
        db.rollback()
        state = db.get(SettlementSync, month)
        state.status = "FAILED"
        state.error_message = (exc.message if isinstance(exc, AppException) else "Sync failed.")[:255]
        db.commit()
        log.warning("Settlement sync failed for %s (%s)", month, getattr(exc, "error_code", type(exc).__name__))
        return False
    _adopt_gateway_refunds(db, month)
    return True


def _adopt_gateway_refunds(db, month):
    from app.services.payment_service import payment_service
    missing = db.query(SettlementItem).join(
        Payment, Payment.razorpay_payment_id == SettlementItem.payment_id
    ).outerjoin(Refund, Refund.payment_id == Payment.id).filter(
        SettlementItem.month == month, SettlementItem.kind == "refund",
        Refund.id.is_(None) | (Refund.status == RefundStatus.NOT_REQUIRED)).all()
    entities = [{"id": item.entity_id, "payment_id": item.payment_id, "amount": item.amount_paise}
                for item in missing]
    for entity in entities:
        try:
            payment_service.record_gateway_refund(db, entity)
        except Exception as exc:
            db.rollback()
            log.warning("Gateway refund %s not recorded (%s)", entity["id"], type(exc).__name__)


def request_sync(db, month, user):
    month_bounds(month)
    stale = utcnow() - timedelta(minutes=30)
    # A payment late in the month settles in the next one.
    for value in (month, shift_month(month, 1)):
        if value > current_month():
            continue
        state = db.get(SettlementSync, value)
        if state is None:
            db.add(SettlementSync(month=value, status="QUEUED", requested_at=utcnow()))
        elif state.status not in ("QUEUED", "RUNNING") or (state.started_at or state.requested_at) < stale:
            state.status, state.requested_at, state.error_message = "QUEUED", utcnow(), None
    audit_service.log(db, "SETTLEMENT_SYNC_REQUESTED", user_id=user.id, entity_type="Settlement", entity_id=month)
    db.commit()


def run_due_syncs(db):
    """Sync requested months first, then keep the previous and current month fresh."""
    due = [value for (value,) in db.query(SettlementSync.month).filter(
        SettlementSync.status == "QUEUED").order_by(SettlementSync.requested_at)]
    for value in (shift_month(current_month(), -1), current_month()):
        state = db.get(SettlementSync, value)
        last = (state.started_at or state.requested_at) if state else None
        wait = timedelta(minutes=RETRY_MINUTES if state and state.status == "FAILED" else AUTO_SYNC_MINUTES)
        if value not in due and (last is None or last <= utcnow() - wait):
            due.append(value)
    db.commit()
    for value in due:
        sync_month(db, value)
