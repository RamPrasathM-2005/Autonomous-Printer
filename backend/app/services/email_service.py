import logging
import smtplib
import ssl
from html import escape
from email.mime.multipart import MIMEMultipart
from email.mime.text import MIMEText
from email.utils import formataddr, formatdate, make_msgid
from typing import Optional, Dict, Any
from sqlalchemy.orm import Session

from app.config.settings import settings

logger = logging.getLogger(__name__)

# Customers get two order emails: payment confirmed (with the code) and print complete.
CUSTOMER_EMAIL_STATUSES = ("WAITING_FOR_OTP", "COMPLETED")

class EmailService:
    @staticmethod
    def _dispatch_smtp(to_email: str, subject: str, text_content: str, html_content: str) -> bool:
        """
        Sends an email using configured SMTP credentials (e.g. Gmail SMTP).
        """
        clean_email = to_email.strip().lower()
        smtp_user = settings.SMTP_USER.strip()
        smtp_password = settings.SMTP_PASSWORD.replace(" ", "").strip()
        smtp_host = settings.SMTP_HOST.strip() or "smtp.gmail.com"
        smtp_port = int(settings.SMTP_PORT or 587)
        from_email = settings.SMTP_FROM_EMAIL.strip() or smtp_user
        from_name = settings.SMTP_FROM_NAME.strip() or "Achuppori Cloud Print"

        if not (smtp_user and smtp_password):
            logger.warning("[EMAIL] SMTP credentials incomplete; email was not sent.")
            return False

        if from_email.lower() != smtp_user.lower():
            # The From address must be the account that signs the mail (or a verified
            # alias); otherwise SPF/DKIM do not align with it, DMARC fails, and the
            # receiver files the message as spam or rejects it.
            logger.warning("[EMAIL] SMTP_FROM_EMAIL differs from SMTP_USER; it must be a verified alias of that account.")

        msg = MIMEMultipart("alternative")
        msg["Subject"] = subject
        # formataddr encodes non-ASCII names correctly; a malformed From is a spam signal.
        msg["From"] = formataddr((from_name, from_email))
        msg["To"] = clean_email
        # Date and a Message-ID on the sender's own domain: missing or foreign IDs score as spam.
        msg["Date"] = formatdate(localtime=False)
        msg["Message-ID"] = make_msgid(domain=from_email.rsplit("@", 1)[-1])
        reply_to = (settings.ADMIN_EMAIL or "").strip()
        if reply_to and reply_to.lower() != from_email.lower():
            msg["Reply-To"] = reply_to
        # RFC 3834: marks the mail as automated transactional, so out-of-office
        # replies are suppressed and filters treat it as a system notice.
        msg["Auto-Submitted"] = "auto-generated"

        part1 = MIMEText(text_content, "plain", "utf-8")
        part2 = MIMEText(html_content, "html", "utf-8")
        msg.attach(part1)
        msg.attach(part2)

        try:
            context = ssl.create_default_context()
            with smtplib.SMTP(smtp_host, smtp_port, timeout=12.0) as server:
                server.ehlo()
                server.starttls(context=context)
                server.ehlo()
                server.login(smtp_user, smtp_password)
                server.sendmail(from_email, [clean_email], msg.as_string())
            logger.info(f"[EMAIL] Email successfully sent to {clean_email} (Subject: {subject})")
            return True
        except Exception as e:
            logger.exception(f"[EMAIL] Failed to send email to {clean_email} via SMTP: {e}")
            return False

    @staticmethod
    def send_otp(email: str, otp: str, purpose: str = "login") -> bool:
        """
        Dispatches OTP code to the given email address using Gmail SMTP or configured provider.
        """
        clean_email = email.strip().lower()
        provider = (settings.EMAIL_PROVIDER or "smtp").lower().strip()

        if provider == "smtp":
            return EmailService._send_smtp(clean_email, otp, purpose)
        else:
            logger.info(f"[EMAIL MOCK] To: {clean_email} | Code: {otp} | Purpose: {purpose}")
            print(f"\n=======================================================", flush=True)
            print(f"[ACHUPPORI EMAIL OTP] Email: {clean_email} | Code: {otp} | Purpose: {purpose}", flush=True)
            print(f"=======================================================\n", flush=True)
            return True

    @staticmethod
    def _send_smtp(to_email: str, otp: str, purpose: str = "login") -> bool:
        clean_email = to_email.strip().lower()
        subject = f"Your Achuppori Verification Code: {otp}"
        action_text = "register your student account" if purpose == "signup" else "sign in to your student account"

        text_content = (
            f"Achuppori Cloud Print Verification\n\n"
            f"Your one-time verification code is: {otp}\n\n"
            f"Use this code to {action_text}. This code will expire in 5 minutes.\n"
            f"If you did not request this verification code, please ignore this email.\n\n"
            f"-- Achuppori Support"
        )

        html_content = f"""<!DOCTYPE html>
<html>
<head>
  <meta charset="utf-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>Verification Code</title>
</head>
<body style="margin: 0; padding: 0; background-color: #F8FAFC; font-family: -apple-system, BlinkMacSystemFont, 'Segoe UI', Roboto, Helvetica, Arial, sans-serif;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="background-color: #F8FAFC; padding: 30px 15px;">
    <tr>
      <td align="center">
        <table role="presentation" width="100%" style="max-width: 500px; background-color: #FFFFFF; border-radius: 16px; border: 1px solid #E2E8F0; overflow: hidden; box-shadow: 0 4px 12px rgba(15, 23, 42, 0.04);">
          <tr>
            <td style="background-color: #2563EB; padding: 24px 30px; text-align: center;">
              <h1 style="margin: 0; color: #FFFFFF; font-size: 20px; font-weight: 700; letter-spacing: 0.5px;">Achuppori Cloud Print</h1>
            </td>
          </tr>
          <tr>
            <td style="padding: 30px;">
              <h2 style="margin: 0 0 12px 0; color: #0F172A; font-size: 18px; font-weight: 600;">Verification Code</h2>
              <p style="margin: 0 0 20px 0; color: #475569; font-size: 14px; line-height: 1.5;">
                Use the one-time code below to {action_text}:
              </p>
              <div style="background-color: #EFF6FF; border: 1.5px dashed #3B82F6; border-radius: 12px; padding: 18px; text-align: center; margin-bottom: 24px;">
                <span style="font-size: 32px; font-weight: 800; letter-spacing: 8px; color: #1D4ED8; font-family: monospace;">{otp}</span>
              </div>
              <p style="margin: 0 0 8px 0; color: #64748B; font-size: 13px;">
                • Code expires in <strong>5 minutes</strong>.
              </p>
              <p style="margin: 0 0 24px 0; color: #64748B; font-size: 13px;">
                • Never share this code with anyone.
              </p>
              <hr style="border: none; border-top: 1px solid #E2E8F0; margin: 20px 0;">
              <p style="margin: 0; color: #94A3B8; font-size: 12px; line-height: 1.4;">
                If you did not request this verification code, you can safely disregard this email.
              </p>
            </td>
          </tr>
          <tr>
            <td style="background-color: #F8FAFC; padding: 16px 30px; text-align: center; border-top: 1px solid #E2E8F0;">
              <p style="margin: 0; color: #94A3B8; font-size: 11px;">
                © {settings.APP_NAME} Cloud Print Platform. All rights reserved.
              </p>
            </td>
          </tr>
        </table>
      </td>
    </tr>
  </table>
</body>
</html>
"""
        return EmailService._dispatch_smtp(clean_email, subject, text_content, html_content)

    @staticmethod
    def send_order_status_notification(
        to_email: str,
        order_id: str,
        status: str,
        recipient_name: Optional[str] = None,
        otp_code: Optional[str] = None,
        station_name: Optional[str] = None,
        printer_name: Optional[str] = None,
        document_name: Optional[str] = None,
        total_pages: Optional[int] = None,
        copies: Optional[int] = None,
        amount: Optional[float] = None,
        currency: str = "INR",
        error_message: Optional[str] = None,
        refund_status: Optional[str] = None,
    ) -> bool:
        """
        Sends an order/print status notification email to the customer.
        """
        clean_email = to_email.strip().lower()
        if not clean_email:
            return False

        clean_status = (status or "").upper().strip()
        paid = clean_status == "WAITING_FOR_OTP"
        if paid:
            title = "Payment confirmed"
            subject = f"Payment confirmed - Code {otp_code}" if otp_code else f"Payment confirmed - Order {order_id}"
            message = "Enter this code at the print station to print your document."
        elif clean_status == "COMPLETED":
            title = "Print complete"
            subject = f"Print complete - Order {order_id}"
            message = "Your document has been printed. Collect it from the printer."
        else:
            # Kept for direct callers; the customer flow only sends the two above.
            title = f"Order {clean_status.replace('_', ' ').lower()}"
            subject = f"{title.capitalize()} - Order {order_id}"
            message = error_message or refund_status or ""

        greeting = f"Hello {recipient_name}," if recipient_name else "Hello,"
        # Brief summary: label, value pairs in display order; empty values are skipped.
        summary = [
            ("Order", order_id),
            ("Document", document_name),
            ("Pages", f"{total_pages} x {copies or 1} copies" if total_pages is not None else None),
            ("Amount", f"{currency} {amount:.2f}" if amount is not None else None),
            ("Station", station_name),
            ("Printer", printer_name),
        ]
        summary = [(label, str(value)) for label, value in summary if value]

        # Plain text: greeting, code first, then the summary.
        text_lines = [greeting, ""]
        if paid and otp_code:
            text_lines += [f"Release code: {otp_code}", ""]
        if message:
            text_lines += [message, ""]
        text_lines += [f"{label}: {value}" for label, value in summary]
        text_lines += ["", f"{settings.APP_NAME} Cloud Print"]
        text_content = "\n".join(text_lines)

        # HTML: every dynamic value is escaped; the plain text above stays raw.
        esc = lambda value: escape(str(value), quote=True)
        code_html = ""
        if paid and otp_code:
            code_html = (
                '<div style="background:#EFF6FF;border:1px solid #BFDBFE;border-radius:12px;'
                'padding:18px;text-align:center;margin:0 0 16px 0;">'
                '<div style="font-size:12px;font-weight:600;color:#1D4ED8;margin-bottom:4px;">Release code</div>'
                f'<div style="font-size:32px;font-weight:800;letter-spacing:8px;color:#1D4ED8;'
                f'font-family:monospace;">{esc(otp_code)}</div></div>'
            )
        rows_html = "".join(
            f'<tr><td style="padding:4px 0;color:#64748B;font-size:13px;width:110px;">{esc(label)}</td>'
            f'<td style="padding:4px 0;color:#0F172A;font-size:13px;font-weight:500;">{esc(value)}</td></tr>'
            for label, value in summary
        )
        message_html = (f'<p style="margin:0 0 16px 0;color:#475569;font-size:14px;line-height:1.5;">'
                        f'{esc(message)}</p>') if message else ""
        html_content = f"""<!DOCTYPE html>
<html>
<head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1.0"><title>{esc(title)}</title></head>
<body style="margin:0;padding:24px 12px;background:#F8FAFC;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,Helvetica,Arial,sans-serif;">
  <table role="presentation" width="100%" cellspacing="0" cellpadding="0"><tr><td align="center">
    <table role="presentation" width="100%" style="max-width:480px;background:#FFFFFF;border:1px solid #E2E8F0;border-radius:14px;">
      <tr><td style="padding:24px;">
        <p style="margin:0 0 4px 0;color:#334155;font-size:14px;">{esc(greeting)}</p>
        <h2 style="margin:0 0 16px 0;color:#0F172A;font-size:18px;">{esc(title)}</h2>
        {code_html}
        {message_html}
        <table role="presentation" width="100%" cellspacing="0" cellpadding="0" style="border-top:1px solid #E2E8F0;padding-top:8px;">{rows_html}</table>
      </td></tr>
    </table>
    <p style="margin:12px 0 0 0;color:#94A3B8;font-size:11px;">{esc(settings.APP_NAME)} Cloud Print</p>
  </td></tr></table>
</body>
</html>
"""

        provider = (settings.EMAIL_PROVIDER or "smtp").lower().strip()
        if provider == "smtp":
            return EmailService._dispatch_smtp(clean_email, subject, text_content, html_content)
        else:
            logger.info(f"[EMAIL MOCK] To: {clean_email} | Subject: {subject} | Status: {clean_status}")
            print(f"\n=======================================================", flush=True)
            print(f"[ACHUPPORI EMAIL STATUS] To: {clean_email} | Order: {order_id} | Status: {clean_status}", flush=True)
            if otp_code:
                print(f"[ACHUPPORI EMAIL STATUS] Release Code: {otp_code}", flush=True)
            print(f"=======================================================\n", flush=True)
            return True

    @staticmethod
    def notify_order_status(
        db: Session,
        order: Any,
        new_status: Any,
        extra_info: Optional[Dict[str, Any]] = None,
        force: bool = False,
    ) -> bool:
        """
        Queue one of the two customer order emails: payment confirmed (with the
        release code) and print complete. Each is sent once per order unless
        `force` is set by the customer's resend request. Never raises.
        """
        try:
            if not getattr(settings, "ENABLE_EMAIL_STATUS_NOTIFICATIONS", True):
                return False

            if not order:
                return False

            settings_dict = dict(order.print_settings or {})
            recipient_email = settings_dict.get("notification_email") or settings_dict.get("email")
            recipient_name = None

            if order.user_id:
                from app.db.models.user import User
                user = db.get(User, order.user_id)
                if user:
                    if not recipient_email and user.email:
                        recipient_email = user.email
                    recipient_name = user.full_name or (user.email.split("@")[0] if user.email else None)

            if not recipient_email and order.document_id:
                from app.db.models.document import Document
                doc = db.get(Document, order.document_id)
                if doc and doc.user_id:
                    from app.db.models.user import User
                    u = db.get(User, doc.user_id)
                    if u and u.email:
                        recipient_email = u.email
                        recipient_name = recipient_name or u.full_name

            if not recipient_email:
                logger.debug(f"[EMAIL] No recipient email found for order {order.id}; status email skipped.")
                return False

            status_str = new_status.value if hasattr(new_status, "value") else str(new_status)
            if status_str not in CUSTOMER_EMAIL_STATUSES:
                return False
            if status_str == "WAITING_FOR_OTP" and settings_dict.get("printer_selection_locked") is not True:
                return False
            sent_for = list(settings_dict.get("emails_sent") or [])
            if status_str in sent_for and not force:
                return False

            station_name = None
            if order.print_server_id:
                from app.db.models.print_server import PrintServer
                server = db.get(PrintServer, order.print_server_id)
                if server:
                    station_name = server.name or server.location or server.id

            printer_name = settings_dict.get("printer_name") or settings_dict.get("cups_printer_name")

            otp_code = None
            if status_str == "WAITING_FOR_OTP":
                try:
                    from app.services.otp_service import otp_service
                    otp_code, _, _ = otp_service.get_otp_for_order(db, order.id)
                except Exception:
                    pass

            document_name = None
            if order.document_id:
                from app.db.models.document import Document
                doc = db.get(Document, order.document_id)
                if doc:
                    document_name = doc.original_filename

            error_message = (extra_info or {}).get("error_message")
            refund_status = (extra_info or {}).get("refund_status")

            if status_str not in sent_for:
                order.print_settings = {**settings_dict, "emails_sent": sent_for + [status_str]}
            from app.services.notification_service import enqueue_notification
            return enqueue_notification(db, dict(
                to_email=recipient_email,
                order_id=order.id,
                status=status_str,
                recipient_name=recipient_name,
                otp_code=otp_code,
                station_name=station_name,
                printer_name=printer_name,
                document_name=document_name,
                total_pages=order.total_pages,
                copies=order.copies,
                amount=float(order.amount) if order.amount is not None else None,
                currency=order.currency or "INR",
                error_message=error_message,
                refund_status=refund_status,
            ))
        except Exception as e:
            db.rollback()
            logger.warning(f"[EMAIL] Error in notify_order_status for order {getattr(order, 'id', 'unknown')}: {e}")
            return False

email_service = EmailService()
