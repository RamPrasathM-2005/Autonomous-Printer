from pathlib import Path
from unittest.mock import Mock
import pytest
import requests
from app.services.file_service import FileService
from app.services.cups_service import CupsService
from app.services.backend_client import BackendClient
from app.services.print_service import PrintService
from app.services.job_journal import JobJournal
from app.utils.errors import StorageException, CupsException


def test_download_failure_never_creates_replacement_document(tmp_path, monkeypatch):
    service = FileService(tmp_path)
    monkeypatch.setattr("app.services.backend_client.backend_client.download_file", lambda *args: False)
    with pytest.raises(StorageException):
        service.resolve_and_verify_file("documents/missing-customer.pdf")
    assert not (tmp_path / "documents/missing-customer.pdf").exists()


@pytest.mark.parametrize("state, expected", [(9, "COMPLETED"), (7, "FAILED"), (8, "FAILED")])
def test_cups_requires_explicit_terminal_state(state, expected):
    service = CupsService()
    service.has_pycups = True
    service.mock_mode = False
    service.cups = Mock()
    service.cups.Connection.return_value.getJobAttributes.return_value = {"job-state": state}
    assert service.monitor_job("42", target_printer="Department_HP") == expected


def test_cups_query_failure_does_not_report_completed():
    service = CupsService()
    service.has_pycups = True
    service.mock_mode = False
    service.cups = Mock()
    service.cups.Connection.side_effect = ConnectionError("CUPS disconnected")
    assert service.monitor_job("42", target_printer="Department_HP") == "STATUS_UNKNOWN"
    service.cups.Connection.assert_called_once()


def test_physical_job_rejects_display_name_and_paused_queue(tmp_path):
    service = CupsService()
    service.has_pycups = True
    service.mock_mode = False
    service.printer_name = "Default"
    service.cups = Mock()
    service.prepare_printable_file = Mock(side_effect=lambda path, settings: path)
    conn = service.cups.Connection.return_value
    conn.getPrinters.return_value = {"Desk": {"device-uri": "usb://device/desk", "printer-state": 5}}
    source = tmp_path / "doc.pdf"
    with pytest.raises(CupsException):
        service.submit_job(source, {"printer_name": "Desk"})
    with pytest.raises(CupsException):
        service.submit_job(source, {"cups_printer_name": "Desk"})
    conn.enablePrinter.assert_not_called()
    conn.printFile.assert_not_called()


def test_missing_selected_queue_does_not_fall_back(tmp_path):
    service = CupsService()
    service.has_pycups = True
    service.mock_mode = False
    service.printer_name = "Wrong_Default"
    service.cups = Mock()
    service.cups.Connection.return_value.getPrinters.return_value = {"Wrong_Default": {}}
    source = tmp_path / "document.pdf"
    source.write_bytes(b"%PDF-1.4")
    with pytest.raises(CupsException):
        service.submit_job(source, {"cups_printer_name": "Assigned_Queue"})
    service.cups.Connection.return_value.printFile.assert_not_called()


def test_status_outbox_survives_restart_and_replays_same_event(tmp_path, monkeypatch):
    journal = JobJournal(tmp_path / "journal.sqlite3")
    monkeypatch.setattr("app.services.backend_client.job_journal", journal)
    client = BackendClient()
    client.session = Mock()
    client.session.post.side_effect = ConnectionError("offline")
    assert client.update_job_status("job-42", "COMPLETED", cups_job_id="42") is False
    payload = journal.entries("pending")[0][1]
    restarted = JobJournal(journal.path)
    monkeypatch.setattr("app.services.backend_client.job_journal", restarted)
    client.session.post.side_effect = None
    client.session.post.return_value.status_code = 200
    client.flush_status_updates()
    assert client.session.post.call_args.kwargs["json"] == payload
    assert not restarted.entries("pending")


@pytest.mark.parametrize("confirmed,display", [("COMPLETED", "COMPLETED"), ("FINAL_FAILED", "FAILED")])
def test_replayed_page_count_updates_kiosk(confirmed, display):
    from app.services.print_service import print_service

    client = BackendClient()
    client.session = Mock()
    client.session.post.side_effect = requests.Timeout()
    assert not client.update_job_status("padded", "FAILED", cups_job_id="42", pages_printed=9)
    client.session.post.side_effect = None
    client.session.post.return_value.status_code = 200
    client.session.post.return_value.json.return_value = {"status": confirmed}
    client.flush_status_updates()
    assert print_service.get_job_state("padded")["status"] == display


def test_cleanup_keeps_durable_journal(tmp_path):
    service = FileService(tmp_path)
    journal = JobJournal(tmp_path / "agent-journal.sqlite3")
    journal.put("pending", "job-42", {"status": "COMPLETED"})
    import os
    os.utime(journal.path, (0, 0))
    service.cleanup_orphaned_files(max_age_seconds=0)
    assert journal.entries("pending")[0][0] == "job-42"


def test_unclaimed_job_never_reaches_printer(monkeypatch):
    service = PrintService()
    monkeypatch.setattr("app.services.print_service.backend_client.claim_job", lambda job, token: False)
    execute = Mock()
    monkeypatch.setattr(service, "_do_execute", execute)
    assert service.execute_print_job({"jobId": "unclaimed-job"}) is False
    execute.assert_not_called()


def test_lost_claim_response_replays_after_restart(tmp_path, monkeypatch):
    from app.services.print_service import backend_client, cups_service, file_service

    path = tmp_path / "journal.sqlite3"
    journal = JobJournal(path)
    monkeypatch.setattr("app.services.print_service.job_journal", journal)
    accepted = Mock(status_code=200)
    accepted.json.return_value = {"claimed": True}
    denied = Mock(status_code=200)
    denied.json.return_value = {"claimed": False}
    request = Mock(side_effect=[requests.Timeout(), accepted, denied])
    monkeypatch.setattr(backend_client.session, "post", request)
    monkeypatch.setattr("app.services.backend_client.job_journal", journal)
    monkeypatch.setattr(backend_client, "_deliver_status", Mock(return_value=False))
    monkeypatch.setattr(cups_service, "mock_mode", True)
    monkeypatch.setattr(cups_service, "prepare_printable_file", lambda path, settings: path)
    submit = Mock(wraps=cups_service.submit_job)
    monkeypatch.setattr(cups_service, "submit_job", submit)
    monkeypatch.setattr(cups_service, "monitor_job", Mock(return_value="COMPLETED"))
    monkeypatch.setattr(file_service, "resolve_and_verify_file", Mock(return_value=tmp_path / "input.pdf"))
    job = {"jobId": "lost-ack", "orderId": "order", "storageKey": "input.pdf",
           "settings": {"cups_printer_name": "Queue"}}
    assert not PrintService().execute_print_job(job)
    submit.assert_not_called()
    reopened = JobJournal(path)
    monkeypatch.setattr("app.services.print_service.job_journal", reopened)
    _, intent = reopened.entries("claims")[0]
    assert PrintService().execute_print_job(intent["job"])
    assert request.call_args_list[0] == request.call_args_list[1]
    assert not reopened.entries("claims")
    assert not reopened.entries("submissions")
    assert reopened.entries("pending")[0][1]["status"] == "COMPLETED"
    assert not PrintService().execute_print_job(job)
    submit.assert_called_once()


def test_interrupted_submission_reports_uncertainty_without_reprinting(tmp_path, monkeypatch):
    from app.services.print_service import backend_client, cups_service

    path = tmp_path / "journal.sqlite3"
    journal = JobJournal(path)
    ident = "interrupted"
    intent = journal.claim_intent(ident, {"jobId": ident})
    entry = {"printer_name": "Queue", "order_id": "order"}
    assert journal.begin_submission(ident, intent, entry)
    assert not journal.begin_submission(ident, intent, entry)
    reopened = JobJournal(path)
    monkeypatch.setattr("app.services.backend_client.job_journal", reopened)
    monkeypatch.setattr(backend_client, "_deliver_status", Mock(return_value=False))
    submit = Mock()
    monkeypatch.setattr(cups_service, "submit_job", submit)
    service = PrintService()
    service._resume_submission(*reopened.entries("submissions")[0])
    assert reopened.entries("claims") == reopened.entries("submissions") == []
    status = reopened.entries("pending")[0][1]
    assert (status["status"], status["errorCode"]) == ("PRINTING", "SUBMISSION_UNKNOWN")
    assert service.get_job_state(ident)["status"] == "PAUSED"
    submit.assert_not_called()


def test_file_sink_queue_cannot_print_or_advertise_ready(tmp_path, monkeypatch):
    service = CupsService()
    service.mock_mode = False
    service.has_pycups = True
    service.cups = Mock()
    connection = service.cups.Connection.return_value
    connection.getPrinters.return_value = {"HP": {"device-uri": "/dev/null", "printer-state": 3}}
    source = tmp_path / "document.pdf"
    monkeypatch.setattr(service, "prepare_printable_file", lambda *args: source)
    with pytest.raises(CupsException, match="physical device URI"):
        service.submit_job(source, {"cups_printer_name": "HP"})
    connection.printFile.assert_not_called()
    assert service.get_detected_printers()[0]["status"] == "OFFLINE"


def test_invalid_pdf_is_not_printed_as_fallback(tmp_path):
    source = tmp_path / "broken.pdf"
    source.write_bytes(b"not a PDF")
    with pytest.raises(CupsException, match="preparation failed"):
        CupsService().prepare_printable_file(source, {"orientation": "portrait"})


def test_empty_page_selection_does_not_print_entire_document(tmp_path):
    from pypdf import PdfWriter
    source = tmp_path / "single-page.pdf"
    writer = PdfWriter()
    writer.add_blank_page(width=595, height=842)
    writer.write(source)
    with pytest.raises(CupsException, match="preparation failed"):
        CupsService().prepare_printable_file(source, {"pageRange": "even"})


def test_production_does_not_treat_simulated_job_id_as_completed():
    service = CupsService()
    service.mock_mode = False
    service.has_pycups = True
    service.cups = Mock()
    assert service.monitor_job("cups-not-real", target_printer="HP") == "STATUS_UNKNOWN"


def test_recovery_exception_preserves_submission_for_next_poll(tmp_path, monkeypatch):
    journal = JobJournal(tmp_path / "recovery.sqlite3")
    entry = {"cups_job_id": "42", "printer_name": "HP"}
    journal.put("submissions", "job-42", entry)
    monkeypatch.setattr("app.services.print_service.job_journal", journal)
    monkeypatch.setattr("app.services.print_service.cups_service.monitor_job", Mock(side_effect=ConnectionError("offline")))
    service = PrintService()
    service.active_jobs.add("job-42")
    service._resume_submission("job-42", entry)
    assert journal.entries("submissions") == [("job-42", entry)]
    assert "job-42" not in service.active_jobs


def test_journal_failure_after_submission_does_not_report_print_failure(tmp_path, monkeypatch):
    service = PrintService()
    source = tmp_path / "document.pdf"
    source.write_bytes(b"document")
    monkeypatch.setattr("app.services.print_service.file_service.resolve_and_verify_file", lambda key: source)
    monkeypatch.setattr("app.services.print_service.cups_service.submit_job", lambda file, settings, guard: "42" if guard() else None)
    monkeypatch.setattr("app.services.print_service.cups_service.monitor_job", lambda *args, **kwargs: "COMPLETED")
    monkeypatch.setattr("app.services.print_service.cups_service.last_prepared_file", None)
    journal = Mock()
    journal.put.side_effect = OSError("journal unavailable")
    monkeypatch.setattr("app.services.print_service.job_journal", journal)
    report = Mock(return_value=True)
    monkeypatch.setattr("app.services.print_service.backend_client.update_job_status", report)
    assert service._do_execute("job-42", "order-42", "document.pdf", {"cups_printer_name": "HP"}, {"token": "test"})
    assert [call.kwargs["status"] for call in report.call_args_list] == ["PRINTING", "COMPLETED"]


def test_resume_printer_queue_calls_pycups_enable():
    service = CupsService()
    service.has_pycups = True
    service.mock_mode = False
    service.cups = Mock()
    mock_conn = Mock()
    service.cups.Connection.return_value = mock_conn

    assert service.resume_printer_queue("Test_USB_Printer") is True
    mock_conn.enablePrinter.assert_called_once_with("Test_USB_Printer")
    mock_conn.acceptJobs.assert_called_once_with("Test_USB_Printer")



@pytest.mark.parametrize("code,kept", [(409, False), (400, False), (503, True), (429, True)])
def test_permanently_rejected_status_leaves_the_outbox(tmp_path, monkeypatch, code, kept):
    journal = JobJournal(tmp_path / "journal.sqlite3")
    monkeypatch.setattr("app.services.backend_client.job_journal", journal)
    client = BackendClient()
    client.session = Mock()
    client.session.post.return_value.status_code = code
    assert client.update_job_status("job-42", "COMPLETED", cups_job_id="99") is False
    assert bool(journal.entries("pending")) is kept
