"""Release regressions for report disclosure, filtering and bounded pagination."""
import io
import json
import zipfile
from datetime import datetime, timezone

import pytest
from sqlalchemy import event

from app.api.dependencies import get_current_admin
from app.db.models.document import Document
from app.db.models.order import Order, OrderStatus
from app.db.models.print_job import PrintJob, PrintJobStatus
from app.main import app
from app.schemas.report import reporting_print_settings
from app.services.export_service import export_service
from app.services.report_service import ReportService


SECRET = "SECRET_REPORT_CANARY_4529"


@pytest.fixture
def report_jobs(db_session, test_print_server, test_user):
    document = Document(
        id="report_doc", original_filename="report.pdf", stored_filename="report.pdf",
        storage_key="reports/report.pdf", mime_type="application/pdf", file_size=100,
        sha256="a" * 64, page_count=3, session_token=SECRET,
    )
    db_session.add(document)
    db_session.flush()

    def add(index, *, color=False, created_at=None):
        order = Order(
            id=f"report_order_{index:03}", user_id=test_user.id, document_id=document.id,
            print_server_id=test_print_server.id, total_pages=3, copies=1, amount=6,
            status=OrderStatus.COMPLETED,
            print_settings={
                "colour": color, "copies": 1, "sides": "one-sided",
                "session_token": SECRET, "otp_encrypted": SECRET,
                "printer_otps": {"queue": {"encrypted": SECRET}},
                "items": [{"filename": "part.pdf", "pages": 3, "session_token": SECRET,
                           "sides": {"nested": SECRET}, "unknown": {"token": SECRET}}],
                "paper_size": [SECRET],
            },
        )
        db_session.add(order)
        db_session.flush()
        job = PrintJob(
            id=f"report_job_{index:03}", order_id=order.id, server_id=test_print_server.id,
            printer_id="TEST-PRINTER-0", status=PrintJobStatus.COMPLETED,
            created_at=created_at or datetime(2026, 12, 1, 0),
        )
        db_session.add(job)
        db_session.flush()
        return job

    return add


def test_reports_allow_only_safe_settings_in_lists_details_printers_and_exports(
    client, db_session, test_user, report_jobs,
):
    job = report_jobs(1)
    app.dependency_overrides[get_current_admin] = lambda: test_user
    try:
        for url in ["/api/reports/jobs", f"/api/reports/jobs/{job.id}",
                    "/api/reports/printers/TEST-PRINTER-0"]:
            response = client.get(url)
            assert response.status_code == 200, response.text
            assert SECRET not in response.text
            assert "session_token" not in response.text
            assert "printer_otps" not in response.text
        settings = client.get(f"/api/reports/jobs/{job.id}").json()["print_settings"]
        assert settings == {"colour": False, "copies": 1, "sides": "one-sided",
                            "items": [{"filename": "part.pdf", "pages": 3}]}
        for format in ("csv?report_type=jobs", "excel", "pdf"):
            response = client.get(f"/api/reports/export/{format}")
            assert response.status_code == 200, response.text
            content = response.content
            if format == "excel":
                with zipfile.ZipFile(io.BytesIO(content)) as archive:
                    content = b"".join(archive.read(name) for name in archive.namelist())
            elif format == "pdf":
                from pypdf import PdfReader
                content = "".join(page.extract_text() for page in PdfReader(io.BytesIO(content)).pages).encode()
            assert SECRET.encode() not in content
    finally:
        app.dependency_overrides.pop(get_current_admin, None)
    # Sanitizing a response never mutates the private order configuration.
    assert db_session.get(Order, job.order_id).print_settings["session_token"] == SECRET


def test_settings_allowlist_rejects_nested_values_even_under_allowed_names():
    assert reporting_print_settings({"copies": {"token": SECRET}, "items": [
        {"filename": {"otp": SECRET}, "amount": [SECRET], "pages": 2}, SECRET,
    ]}) == {"items": [{"pages": 2}]}


@pytest.mark.parametrize("route", [
    "/api/reports/jobs", "/api/reports/department", "/api/reports/analytics",
    "/api/reports/printers", "/api/reports/export/csv?report_type=jobs",
    "/api/reports/export/excel", "/api/reports/export/pdf",
])
def test_nonexistent_department_never_broadens_report(client, test_user, report_jobs, route):
    report_jobs(1)
    app.dependency_overrides[get_current_admin] = lambda: test_user
    try:
        response = client.get(route + ("&" if "?" in route else "?") + "department_id=999999")
        assert response.status_code == 404
        assert response.json()["error"] == "DEPARTMENT_NOT_FOUND"
    finally:
        app.dependency_overrides.pop(get_current_admin, None)


def test_filtered_pagination_only_loads_and_formats_the_requested_page(db_session, report_jobs, monkeypatch):
    for index in range(61):
        report_jobs(index, color=index % 2 == 0)
    formatted = []
    original = ReportService._format_job_detail

    def track(*args):
        formatted.append(args[0].id)
        return original(*args)

    monkeypatch.setattr(ReportService, "_format_job_detail", staticmethod(track))
    statements = []

    def record_sql(connection, cursor, statement, parameters, context, executemany):
        statements.append(statement)

    connection = db_session.connection()
    event.listen(connection, "before_cursor_execute", record_sql)
    try:
        page = ReportService.get_print_job_logs(db_session, is_color=True, page=2, page_size=7)
    finally:
        event.remove(connection, "before_cursor_execute", record_sql)
    assert page.total == 31
    assert page.total_pages == 5
    assert [job.id for job in page.jobs] == [f"report_job_{n:03}" for n in range(14, 28, 2)]
    assert len(formatted) == 7
    selects = [sql for sql in statements if sql.lstrip().upper().startswith("SELECT")]
    assert len(selects) == 2
    assert "count(" in selects[0].lower()
    assert "LIMIT" in selects[1] and "OFFSET" in selects[1]


def test_today_and_date_only_filters_use_ist_in_jobs_analytics_and_exports(
    client, db_session, test_user, report_jobs, monkeypatch,
):
    import importlib
    module = importlib.import_module("app.services.report_service")

    class FrozenDatetime(datetime):
        @classmethod
        def now(cls, tz=None):
            return datetime(2026, 12, 1, 1, tzinfo=timezone.utc).astimezone(tz)

    monkeypatch.setattr(module, "datetime", FrozenDatetime)
    report_jobs(0, created_at=datetime(2026, 11, 30, 18, 29, 59))
    report_jobs(1, created_at=datetime(2026, 11, 30, 18, 30))
    report_jobs(2, created_at=datetime(2026, 12, 1, 18, 29, 59))
    report_jobs(3, created_at=datetime(2026, 12, 1, 18, 30))
    start, end, label = ReportService.resolve_period_dates("today")
    assert start == datetime(2026, 11, 30, 18, 30)
    assert end == datetime(2026, 12, 1, 18, 29, 59, 999999)
    assert "Dec 01, 2026" in label
    app.dependency_overrides[get_current_admin] = lambda: test_user
    try:
        for suffix in ("period=today", "start_date=2026-12-01&end_date=2026-12-01"):
            response = client.get("/api/reports/jobs?" + suffix)
            assert response.status_code == 200, response.text
            assert {row["id"] for row in response.json()["jobs"]} == {"report_job_001", "report_job_002"}
        analytics = client.get("/api/reports/analytics?period=today").json()
        assert analytics["summary"]["total_jobs"] == 2
        assert analytics["daily_trends"] == [{"period_label": "Dec 01", "jobs": 2,
                                            "pages": 6, "revenue": 12.0, "color_pages": 0, "bw_pages": 6}]
        csv = client.get("/api/reports/export/csv?report_type=jobs&period=today").text
        assert "report_job_001" in csv and "report_job_002" in csv
        assert "report_job_000" not in csv and "report_job_003" not in csv
        excel = export_service.generate_excel_report(db_session, period_preset="today")
        with zipfile.ZipFile(io.BytesIO(excel)) as archive:
            workbook_text = b"".join(archive.read(name) for name in archive.namelist()).decode(errors="replace")
        assert "report_job_001" in workbook_text
        assert "report_job_000" not in workbook_text and "report_job_003" not in workbook_text
    finally:
        app.dependency_overrides.pop(get_current_admin, None)
