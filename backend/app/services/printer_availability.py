"""One availability policy for admin, checkout and release."""
from datetime import datetime, timezone, timedelta
from app.config.settings import settings


def recent(value):
    if value is None:
        return False
    if value.tzinfo is None:
        value = value.replace(tzinfo=timezone.utc)
    return value >= datetime.now(timezone.utc) - timedelta(seconds=settings.HEARTBEAT_TIMEOUT_SECONDS)


def printer_state(printer, server):
    if not server or not server.is_enabled or str(getattr(server.status, 'value', server.status)) != 'ONLINE' or not recent(server.last_heartbeat):
        return 'OFFLINE'
    if not printer.is_enabled:
        return 'DISABLED'
    if printer.has_mismatch or not recent(printer.last_seen):
        return 'OFFLINE'
    return printer.printer_status or 'UNKNOWN'


def available(printer, server):
    return printer.is_active and printer_state(printer, server) in ('READY', 'BUSY')


def mismatch_reason(printer, config):
    """Why a printer cannot take this order's settings, or None when it can.

    Orders created with match_colour keep black and white jobs off colour printers.
    Older orders without the flag keep their original rule.
    """
    colour = bool(config.get('colour', False))
    if colour and not printer.supports_color:
        return 'Black and white only'
    if not colour and config.get('match_colour') and printer.supports_color:
        return 'Colour prints only'
    if config.get('sides', 'one-sided') != 'one-sided' and not printer.supports_duplex:
        return 'Single-sided only'
    return None


def supports_settings(printer, config):
    return mismatch_reason(printer, config) is None


def eligible_order_printers(db, order):
    """Use the same current eligibility for checkout, receipt and confirmation."""
    from app.db.models.printer import Printer
    from app.db.models.print_server import PrintServer
    server = db.get(PrintServer, order.print_server_id)
    config = order.print_settings or {}
    selected = config.get('cups_printer_name') or config.get('selected_printer')
    printers = db.query(Printer).filter_by(server_id=order.print_server_id).order_by(Printer.id).all()
    return [p for p in printers if available(p, server) and supports_settings(p, config) and
            (not config.get('printer_selection_locked') or selected in (p.id, p.cups_printer_name))]


def order_problem(db, order, job):
    from app.db.models.printer import Printer
    from app.db.models.print_server import PrintServer
    if order.status.value in ('PAID', 'JOB_QUEUED', 'WAITING_FOR_OTP'):
        from app.db.models.document import Document
        from app.services.document_retention import document_available
        if not document_available(db.get(Document, order.document_id)):
            if (order.print_settings or {}).get('items'):
                return 'DOCUMENT_MISSING', 'Document unavailable. Cancel this order for a full refund.'
            return 'DOCUMENT_MISSING', 'Document unavailable. Upload the same file again, or cancel for a full refund.'
    if order.status.value not in ('WAITING_FOR_OTP', 'RELEASED', 'PRINTING'):
        return (job.error_code, job.error_message) if job else (None, None)
    server = db.get(PrintServer, order.print_server_id)
    if not server or not recent(server.last_heartbeat) or not server.is_enabled:
        return 'STATION_OFFLINE', 'Print station offline. Waiting for it to reconnect.'
    config = order.print_settings or {}
    if order.status.value == 'WAITING_FOR_OTP' and not config.get('printer_selection_locked'):
        # Before a printer is chosen, only "no suitable printer at all" matters.
        if not eligible_order_printers(db, order):
            from app.utils.messages import message
            return 'NO_SUITABLE_PRINTER', message('NO_SUITABLE_PRINTER')
        return (job.error_code, job.error_message) if job else (None, None)
    printer = db.get(Printer, job.printer_id) if job and job.printer_id else None
    if not printer:
        name = (order.print_settings or {}).get('cups_printer_name')
        printer = db.query(Printer).filter_by(server_id=order.print_server_id, cups_printer_name=name).first() if name else None
    if printer and order.status.value == 'WAITING_FOR_OTP' and not supports_settings(printer, config):
        from app.utils.messages import message
        return 'PRINTER_NO_LONGER_SUITABLE', message('PRINTER_NO_LONGER_SUITABLE')
    if printer:
        state = printer_state(printer, server)
        if state == 'ERROR':
            detail = str(printer.health_detail or '').lower()
            for markers, code, message in (
                (('media-jam', 'paper jam'), 'PRINTER_PAPER_JAM', 'Paper jam. Ask the attendant to clear it.'),
                (('toner-empty', 'toner empty'), 'PRINTER_TONER_EMPTY', 'Toner empty. Ask the attendant to replace it.'),
                (('door-open', 'cover-open'), 'PRINTER_COVER_OPEN', 'Close the printer cover to continue.'),
                (('filter failed', 'filter-failed'), 'PRINTER_FILTER_FAILED', 'The document could not be prepared for this printer. Contact the attendant.'),
            ):
                if any(marker in detail for marker in markers):
                    return code, message
        if state not in ('READY', 'BUSY'):
            return 'PRINTER_' + state, {
                'OFFLINE': 'Printer offline. Waiting for it to reconnect.',
                'OUT_OF_PAPER': 'Load paper to continue printing.',
                'STOPPED': 'Printer paused. Ask the attendant to resume it.',
            }.get(state, 'Printer unavailable. Ask the attendant for help.')
    return (job.error_code, job.error_message) if job else (None, None)
