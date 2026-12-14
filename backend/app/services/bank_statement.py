"""Bank evidence for settlements: statement upload and manual entry.

A settlement is bank verified only when its UTR appears on a credit line of the
exact amount, or when an administrator enters the credit date and reference.
"""
import csv
import io
import re
import zipfile
from datetime import date, datetime, timezone
from decimal import Decimal
from itertools import islice

import openpyxl

from app.db.models.settlement import Settlement
from app.services.audit_service import audit_service
from app.services.settlement_sync import clear_bank_match, utcnow
from app.utils.errors import AppException
from app.utils.report_time import IST

MAX_BYTES = 5 * 1024 * 1024
MAX_LINES = 20000


def bank_verified(record):
    return bool(record and record.status == "processed" and record.bank_source
                and record.bank_amount_paise == record.amount_paise)


def _set_bank(record, user, source, amount, credited_on, reference):
    record.bank_source, record.bank_amount_paise = source, amount
    record.bank_credited_on, record.bank_reference = credited_on, reference[:255]
    record.bank_checked_by, record.bank_checked_at = user.id, utcnow()


def _settlement(db, settlement_id):
    record = db.query(Settlement).filter(Settlement.id == settlement_id).with_for_update().populate_existing().first()
    if not record:
        raise AppException(404, "NOT_FOUND", "Settlement not found.")
    return record


def verify_settlement(db, settlement_id, credited_on, reference, user):
    record = _settlement(db, settlement_id)
    if record.status != "processed":
        raise AppException(409, "SETTLEMENT_NOT_PROCESSED", "Razorpay has not paid this settlement.")
    created = record.created_at.replace(tzinfo=timezone.utc).astimezone(IST).date()
    if not created <= credited_on <= datetime.now(IST).date():
        raise AppException(422, "INVALID_DATE", "Enter the credit date shown on the bank statement.")
    _set_bank(record, user, "MANUAL", record.amount_paise, credited_on, reference)
    audit_service.log(db, "SETTLEMENT_BANK_VERIFIED", user_id=user.id, entity_type="Settlement", entity_id=record.id,
                      meta_data={"credited_on": credited_on.isoformat(), "reference": reference, "source": "MANUAL"})
    db.commit()


def clear_verification(db, settlement_id, user):
    record = _settlement(db, settlement_id)
    previous = {"source": record.bank_source, "reference": record.bank_reference}
    clear_bank_match(record)
    audit_service.log(db, "SETTLEMENT_BANK_CLEARED", user_id=user.id, entity_type="Settlement",
                      entity_id=record.id, meta_data=previous)
    db.commit()


def _bad(message):
    return AppException(422, "INVALID_STATEMENT", message)


def _rows(data):
    """Read a CSV, tab-separated or XLSX statement as rows of cells."""
    if len(data) > MAX_BYTES:
        raise _bad("Use a statement up to 5 MB.")
    if data.startswith(b"PK"):
        try:
            with zipfile.ZipFile(io.BytesIO(data)) as archive:
                entries = archive.infolist()
                if (len(entries) > 200 or sum(entry.file_size for entry in entries) > 50 * 1024 * 1024 or
                        any(entry.file_size > max(1, entry.compress_size) * 100 for entry in entries)):
                    raise ValueError("Archive limit")
            book = openpyxl.load_workbook(io.BytesIO(data), data_only=True, read_only=True, keep_links=False)
            try:
                rows = [row[:50] for row in islice(book.active.iter_rows(values_only=True), MAX_LINES + 1)]
            finally:
                book.close()
        except Exception as exc:
            raise _bad("The spreadsheet could not be read.") from exc
    elif data.startswith((b"\xd0\xcf\x11\xe0", b"%PDF")):
        raise _bad("Save the statement as XLSX or CSV and upload it again.")
    else:
        # Several Indian banks export tab-separated text with an .xls name.
        text = data.decode("utf-16" if data[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8-sig", errors="replace")
        delimiter = max("\t;|,", key=text[:20000].count)
        try:
            rows = [row[:50] for row in islice(csv.reader(io.StringIO(text), delimiter=delimiter), MAX_LINES + 1)]
        except csv.Error as exc:
            raise _bad("The file could not be read.") from exc
    if len(rows) > MAX_LINES:
        raise _bad("Upload a statement with up to 20,000 lines.")
    return rows


def _amount(value):
    """Paise from a statement cell, or None when it is not a positive amount."""
    if value is None or isinstance(value, bool):
        return None
    # Accept ungrouped, Indian and Western grouping. Never round a statement
    # amount or silently strip characters from the middle of a number.
    match = re.fullmatch(
        r"(?:₹|INR|Rs\.?)?\s*([0-9]{1,16}|[0-9]{1,3}(?:,[0-9]{3}){1,5}|"
        r"[0-9]{1,2}(?:,[0-9]{2}){1,6},[0-9]{3})(\.[0-9]{1,2})?\s*(?:CR\.?)?",
        str(value).strip(), re.IGNORECASE)
    if not match:
        return None
    amount = Decimal(match[1].replace(",", "") + (match[2] or ""))
    paise = int(amount * 100)
    return paise if 0 < paise < 2**63 else None


def _date(value):
    if isinstance(value, datetime):
        return value.date()
    if isinstance(value, date):
        return value
    match = re.match(r"\s*(\d{4}-\d{2}-\d{2}|\d{1,2}[-/. ](?:\d{1,2}|[A-Za-z]{3,9})[-/. ]\d{2,4})", str(value or ""))
    if match:
        text = re.sub(r"[/. ]", "-", match.group(1))
        for pattern in ("%Y-%m-%d", "%d-%m-%Y", "%d-%m-%y", "%d-%b-%Y", "%d-%b-%y", "%d-%B-%Y"):
            try:
                return datetime.strptime(text, pattern).date()
            except ValueError:
                continue
    return None


def _columns(rows):
    """Locate the header row and the date, amount and credit/debit columns."""
    def first(names, test):
        return next((index for index, name in enumerate(names) if test(name)), None)

    for index, row in enumerate(rows[:60]):
        names = [re.sub(r"[^a-z]", "", str(cell or "").lower()) for cell in row]
        dates = [i for i, name in enumerate(names) if "date" in name or name.endswith("dt")]
        if not dates:
            continue
        kind = first(names, lambda n: n in ("drcr", "crdr", "debitcredit", "creditdebit", "type", "transactiontype"))
        credit = first(names, lambda n: re.fullmatch(r"(?:credit|deposit|cr)(?:amount|amt)?(?:inr|rs)?", n))
        if credit is not None:
            return index, dates, credit, kind
        amount = first(names, lambda n: "amount" in n or n == "amt")
        if amount is not None and kind is not None:
            return index, dates, amount, kind
    raise _bad("No date and credit columns were found in this statement.")


def import_statement(db, data, user):
    """Match statement credits to settlements by UTR and exact amount.

    Only lines carrying a known settlement UTR are stored. Other transactions
    of the college account are never saved, logged or returned.
    """
    rows = _rows(data)
    header, dates, amount_column, kind_column = _columns(rows)
    records = {}
    for record in db.query(Settlement).filter(Settlement.status == "processed", Settlement.utr.isnot(None)):
        utr = record.utr.strip().upper()
        if re.fullmatch(r"[A-Z0-9]{8,64}", utr):
            # A duplicate reference cannot uniquely identify a settlement.
            records[utr] = record if utr not in records else None
    found = {}
    for row in rows[header + 1:]:
        if len(row) <= max(amount_column, kind_column or 0):
            continue
        if kind_column is not None and str(row[kind_column]).strip().upper() not in {
                "C", "CR", "CR.", "CREDIT", "DEP", "DEPOSIT"}:
            continue
        credit = _amount(row[amount_column])
        if credit is None:
            continue
        # Tokenize once per row. A longer reference must never match a prefix,
        # and a single credit cannot verify two settlements.
        matches = {}
        for i, cell in enumerate(row):
            if cell is None or i in dates or i in (amount_column, kind_column):
                continue
            for token in re.findall(r"[A-Z0-9]+", str(cell).upper()):
                if token in records:
                    matches[token] = str(cell)
        if len(matches) != 1:
            continue
        utr, narration = matches.popitem()
        record = records[utr]
        if record and (credit == record.amount_paise or record.id not in found):
            credited_on = next((d for d in (_date(row[i]) for i in dates if i < len(row)) if d), None)
            found[record.id] = (record, credit, credited_on, narration)
    result = {"verified": 0, "different": 0, "unchanged": 0}
    for record, credit, credited_on, narration in found.values():
        if bank_verified(record):
            result["unchanged"] += 1
            continue
        _set_bank(record, user, "STATEMENT", credit, credited_on, narration)
        exact = credit == record.amount_paise
        result["verified" if exact else "different"] += 1
        audit_service.log(db, "SETTLEMENT_BANK_VERIFIED" if exact else "SETTLEMENT_BANK_DIFFERENT", user_id=user.id,
                          entity_type="Settlement", entity_id=record.id,
                          meta_data={"amount_paise": credit, "source": "STATEMENT"})
    audit_service.log(db, "BANK_STATEMENT_IMPORTED", user_id=user.id, entity_type="Settlement", meta_data=dict(result))
    db.commit()
    return result
