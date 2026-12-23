"""Reversibly hide closed test orders from history and operational reports."""
import argparse
from datetime import datetime, timezone

from sqlalchemy import update
from sqlalchemy.exc import SQLAlchemyError

from app.config.database import SessionLocal
from app.config.settings import settings
from app.db.base import AuditLog, Order, Payment, PrintJob, Refund


def candidates(db, args, *, lock=False):
    # Read the recorded mode, never infer it from the currently installed key.
    query = (db.query(Order.id, Order.status, Order.created_at, Order.amount, Order.currency,
                      Order.test_archived_at, Payment.gateway_mode, Payment.status.label("payment"),
                      Payment.review_code, PrintJob.status.label("job"), Refund.status.label("refund"))
             .join(Payment, Payment.order_id == Order.id)
             .outerjoin(PrintJob, PrintJob.order_id == Order.id)
             .outerjoin(Refund, Refund.order_id == Order.id)
             .order_by(Order.id))
    if args.restore or args.archived:
        query = query.filter(Order.test_archived_at.is_not(None))
        if args.restore:
            query = query.filter(Order.id == args.restore)
    else:
        query = query.filter(Order.test_archived_at.is_(None))
        if args.live_order:
            query = query.filter(Order.id == args.live_order)
        elif not args.list_live:
            query = query.filter(Payment.gateway_mode == "test")

    rows = []
    for row in (query.with_for_update() if lock else query):
        if args.restore or args.archived:
            if not args.restore or row.id == args.restore:
                rows.append(row)
            continue
        if args.live_order or args.list_live:
            if args.live_order and row.id != args.live_order:
                continue
            if (row.gateway_mode or settings.RAZORPAY_LEGACY_MODE) != "live":
                continue
        elif row.gateway_mode != "test":
            continue
        # Never hide an active print, unresolved payment or pending refund.
        if row.review_code or row.job not in (None, "COMPLETED", "FINAL_FAILED", "CANCELLED"):
            continue
        if row.refund not in (None, "COMPLETED", "NOT_REQUIRED"):
            continue
        if (row.status == "COMPLETED" and row.payment == "CAPTURED"
                or row.status == "REFUNDED" and row.payment == "REFUNDED"
                or row.status in ("CANCELLED", "FAILED", "EXPIRED") and row.payment == "FAILED"):
            rows.append(row)
    return rows


def run(db, args):
    rows = candidates(db, args)
    db.rollback()  # Never hold a transaction open while waiting for a human.
    if not rows:
        print("No eligible orders matched.")
        return
    for row in rows:
        print(row.id, row.created_at, row.currency, row.amount, row.gateway_mode or "legacy",
              row.status.value, row.payment.value)
    if args.list_live or args.archived:
        print(f"{len(rows)} orders. Read only.")
        return
    action = "RESTORE" if args.restore else "ARCHIVE"
    if args.live_order:
        print("Real money. Verify this exact test order against the gateway before archiving.")
    print(f"{action} {len(rows)} order(s) in history and reports. Financial records stay intact.")
    if not args.apply:
        print("Preview only. Add --apply to confirm interactively.")
        return
    phrase = f"{action} {args.live_order or args.restore or len(rows)}"
    if input(f"Type {phrase} to continue: ") != phrase:
        raise ValueError("Cancelled.")

    with db.begin():
        if candidates(db, args, lock=True) != rows:
            raise ValueError("Orders changed. Preview again.")
        now = datetime.now(timezone.utc)
        # Preserve business timestamps used for retention and payment reconciliation.
        db.execute(update(Order).where(Order.id.in_([r.id for r in rows])).values(
            test_archived_at=None if args.restore else now, updated_at=Order.updated_at))
        for row in rows:
            db.add(AuditLog(actor_type="SYSTEM", action=f"TEST_ORDER_{action}",
                            entity_type="Order", entity_id=row.id,
                            meta_data={"gateway_mode": row.gateway_mode, "source": "server_cli"}))
    print(f"{action} complete. {len(rows)} order(s).")


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    group = parser.add_mutually_exclusive_group()
    group.add_argument("--list-live", action="store_true", help="List eligible live orders for review only")
    group.add_argument("--live-order", metavar="ID", help="Select one verified real-money test order")
    group.add_argument("--archived", action="store_true", help="List archived orders")
    group.add_argument("--restore", metavar="ID", help="Return one archived order to history")
    parser.add_argument("--apply", action="store_true", help="Require typed confirmation after preview")
    args = parser.parse_args(argv)
    if args.apply and (args.archived or args.list_live):
        parser.error("Listing orders is read only.")
    if args.live_order == "" or args.restore == "":
        parser.error("An order ID is required.")
    with SessionLocal() as db:
        try:
            run(db, args)
        except (EOFError, ValueError) as exc:
            parser.exit(1, f"Archive stopped. {exc}\n")
        except SQLAlchemyError:
            parser.exit(1, "Database operation failed. Verify the release schema and archive status.\n")


if __name__ == "__main__":
    main()
