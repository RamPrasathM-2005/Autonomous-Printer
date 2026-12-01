"""Durable, encrypted outbox; SMTP is performed only by the reconciliation worker."""
import json
import logging
import uuid
from datetime import datetime, timedelta, timezone
from sqlalchemy import update, delete
from app.db.models.email_notification import EmailNotification
from app.utils.crypto import encrypt_value, decrypt_value

log = logging.getLogger(__name__)


def enqueue_notification(db, payload):
    db.add(EmailNotification(id=str(uuid.uuid4()),
                            payload=encrypt_value(json.dumps(payload)),
                            available_at=datetime.now(timezone.utc).replace(tzinfo=None)))
    db.commit()
    return True


def queue_printer_incident(db, printer, station, observed):
    from app.db.models.department import Department
    department = db.get(Department, printer.department_id) if printer.department_id else None
    fields = {
        "Printer": printer.display_name, "Status": printer.printer_status,
        "Reported detail": printer.health_detail or printer.mismatch_details or "No device detail",
        "Queue": printer.cups_printer_name, "Address": printer.ip_address,
        "Station": station.name, "Agent ID": station.id,
        "Department": department.name if department else None,
        "Location": printer.location or station.location, "Observed (UTC)": observed.isoformat(),
    }
    db.add(EmailNotification(id=str(uuid.uuid4()),
                             payload=encrypt_value(json.dumps({"printer_incident": fields})),
                             available_at=observed.replace(tzinfo=None)))


def deliver_notifications(db, limit=20):
    from app.services.email_service import EmailService
    from app.config.settings import settings
    successful = True
    now = datetime.now(timezone.utc).replace(tzinfo=None)
    db.execute(delete(EmailNotification).where(EmailNotification.created_at < now - timedelta(days=7)))
    db.commit()
    ids = db.query(EmailNotification.id).filter(
        EmailNotification.available_at <= now, EmailNotification.attempts < 5
    ).order_by(EmailNotification.available_at).limit(limit).all()
    for (notification_id,) in ids:
        now = datetime.now(timezone.utc).replace(tzinfo=None)
        token = str(uuid.uuid4())
        claimed = db.execute(update(EmailNotification).where(
            EmailNotification.id == notification_id,
            EmailNotification.available_at <= now,
            EmailNotification.attempts < 5,
        ).values(available_at=now + timedelta(minutes=5), lease_token=token,
                 attempts=EmailNotification.attempts + 1))
        db.commit()
        if claimed.rowcount != 1:
            continue
        item = db.get(EmailNotification, notification_id)
        try:
            payload = json.loads(decrypt_value(item.payload))
            if "printer_incident" in payload:
                from html import escape
                fields = payload["printer_incident"]
                body = "\n".join(f"{name}: {value}" for name, value in fields.items() if value)
                subject = f"Achuppori printer alert: {fields['Status']}"
                recipient = settings.REPORT_SYSADMIN_EMAIL.strip() or settings.ADMIN_EMAIL.strip()
                sent = bool(recipient) and EmailService._dispatch_smtp(recipient, subject, body,
                                                   "<pre>" + escape(body) + "</pre>")
            elif not settings.ENABLE_EMAIL_STATUS_NOTIFICATIONS:
                db.execute(update(EmailNotification).where(
                    EmailNotification.id == notification_id,
                    EmailNotification.lease_token == token,
                ).values(available_at=now + timedelta(hours=1), lease_token=None,
                         attempts=EmailNotification.attempts - 1))
                db.commit()
                continue
            else:
                if payload.get("status") == "WAITING_FOR_OTP":
                    from app.db.models.order import Order, OrderStatus
                    from app.services.otp_service import otp_service
                    order = db.get(Order, payload.get("order_id"))
                    valid = bool(order and order.status == OrderStatus.WAITING_FOR_OTP and
                                 (order.print_settings or {}).get("printer_selection_locked") is True)
                    if valid:
                        current_code, _, _ = otp_service.get_otp_for_order(db, order.id)
                        valid = payload.get("otp_code") == current_code
                    if not valid:
                        db.execute(delete(EmailNotification).where(EmailNotification.id == notification_id, EmailNotification.lease_token == token))
                        db.commit()
                        continue
                sent = EmailService.send_order_status_notification(**payload)
        except Exception:
            log.exception('Notification delivery failed: %s', notification_id)
            sent = False
        owned = (EmailNotification.id == notification_id, EmailNotification.lease_token == token)
        if sent:
            db.execute(delete(EmailNotification).where(*owned))
        else:
            successful = False
            db.execute(update(EmailNotification).where(*owned).values(
                available_at=datetime.now(timezone.utc).replace(tzinfo=None) + timedelta(seconds=30 * 2 ** item.attempts),
                lease_token=None))
            log.warning('Notification %s delivery attempt %s failed', notification_id, item.attempts)
        db.commit()
    return successful
