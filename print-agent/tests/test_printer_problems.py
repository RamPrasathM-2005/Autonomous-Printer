import importlib.util
import json
from pathlib import Path

import pytest

from app.services import printer_problems as pp
from app.services.printer_problems import (
    PrinterProblemService, printer_problem_service, printer_problems, problems_from_markers, problems_from_reasons,
)


def keys(problems):
    return [(p["key"], p["severity"]) for p in problems]


@pytest.mark.parametrize("reason, key, severity", [
    ("media-empty", "out_of_paper", "error"),
    ("media-empty-error", "out_of_paper", "error"),
    ("media-empty-warning", "out_of_paper", "error"),
    ("media-needed", "out_of_paper", "error"),
    ("media-low-warning", "paper_low", "warning"),
    ("toner-low", "toner_low", "warning"),
    ("marker-supply-low-warning", "toner_low", "warning"),
    ("toner-empty-error", "toner_empty", "error"),
    ("marker-supply-empty-error", "toner_empty", "error"),
    ("media-jam-error", "paper_jam", "error"),
    ("door-open-error", "cover_open", "error"),
    ("cover-open", "cover_open", "error"),
    ("offline-error", "offline", "error"),
    ("connecting-to-device", "offline", "error"),
    ("input-tray-missing", "tray_missing", "error"),
])
def test_reason_maps_to_problem(reason, key, severity):
    assert keys(problems_from_reasons([reason])) == [(key, severity)]


def test_report_suffix_is_never_blocking_and_unknown_reasons_ignored():
    assert keys(problems_from_reasons(["media-empty-report"])) == [("out_of_paper", "warning")]
    assert problems_from_reasons(["none", "cups-waiting-for-job-completed", "Media-Foo"]) == []
    assert problems_from_reasons("media-low-warning, MEDIA-JAM-ERROR") == problems_from_reasons(
        ["media-jam", "media-low"])


def test_labels_come_from_one_table():
    problem = problems_from_reasons(["media-low-warning"])[0]
    assert problem["label"] == pp.PROBLEMS["paper_low"][0] == "Paper low"
    assert {pp.PROBLEMS[k][0] for k in pp.REASONS.values()} >= {
        "Out of paper", "Paper low", "Toner low", "Toner empty", "Paper jam", "Cover open", "Offline"}


def test_marker_levels():
    attrs = {"marker-levels": [5, 0, -3, 80], "marker-low-levels": [10, 10, 10, 10],
             "marker-types": ["toner", "toner", "toner", "waste-toner"]}
    assert keys(problems_from_markers(attrs)) == [("toner_empty", "error")]
    assert keys(problems_from_markers({"marker-levels": [8], "marker-types": ["ink-cartridge"]})) == [("toner_low", "warning")]
    assert problems_from_markers({"marker-levels": [-1, 60]}) == []


def test_printer_problems_order_and_overrides():
    result = printer_problems({"printer-state-reasons": ["media-low-warning", "media-jam-error"],
                               "marker-levels": [4], "marker-types": ["toner"]})
    assert [p["key"] for p in result] == ["paper_jam", "paper_low", "toner_low"]
    assert keys(printer_problems({"printer-state-reasons": ["media-low", "media-empty"]})) == [("out_of_paper", "error")]
    assert keys(printer_problems({"printer-state-reasons": ["offline-error", "toner-low"]})) == [("offline", "error")]
    assert keys(printer_problems({"printer-state": 5, "printer-state-reasons": ["paused"]})) == [("paused", "error")]
    assert printer_problems({"printer-state": 3, "printer-state-reasons": ["none"]}) == []


def fake_printers(monkeypatch, rows):
    monkeypatch.setattr(PrinterProblemService, "read_printers", lambda self: rows)
    monkeypatch.setattr(printer_problem_service, "_cache", None)


def test_endpoint_reports_only_printers_with_problems(monkeypatch, agent_client):
    fake_printers(monkeypatch, [
        ("LAB_BW", {"printer-info": "Lab B&W", "printer-state-reasons": ["media-low-warning"]}),
        ("LAB_OK", {"printer-state-reasons": ["none"]}),
        ("LAB_COLOUR", {"printer-state-reasons": ["media-empty-error", "toner-low"]}),
    ])
    response = agent_client.get("/local/printer-problems")
    assert response.status_code == 200
    printers = response.get_json()["printers"]
    assert [p["queue"] for p in printers] == ["LAB_COLOUR", "LAB_BW"]
    assert printers[0] == {"queue": "LAB_COLOUR", "name": "LAB_COLOUR", "severity": "error", "problems": [
        {"key": "out_of_paper", "label": "Out of paper", "severity": "error"},
        {"key": "toner_low", "label": "Toner low", "severity": "warning"}]}
    assert printers[1]["name"] == "Lab B&W" and printers[1]["severity"] == "warning"


def test_endpoint_distinguishes_clear_from_unreadable(monkeypatch, agent_client):
    fake_printers(monkeypatch, [("LAB_OK", {"printer-state-reasons": ["none"]})])
    assert agent_client.get("/local/printer-problems").get_json() == {"printers": []}

    def broken(self):
        raise RuntimeError("cups down")
    monkeypatch.setattr(PrinterProblemService, "read_printers", broken)
    monkeypatch.setattr(printer_problem_service, "_cache", None)
    assert agent_client.get("/local/printer-problems").status_code == 503


def test_endpoint_is_loopback_only(monkeypatch, agent_client):
    fake_printers(monkeypatch, [])
    response = agent_client.get("/local/printer-problems", environ_overrides={"REMOTE_ADDR": "192.168.1.50"})
    assert response.status_code == 403
    response = agent_client.get("/local/printer-problems", headers={"Origin": "http://evil.example"})
    assert response.status_code == 403


def test_kiosk_page_polls_printer_problems(agent_client):
    html = agent_client.get("/kiosk").get_data(as_text=True)
    assert 'id="printerAlert"' in html and "/local/printer-problems" in html


def test_demo_printer_states_report_matching_problems(monkeypatch, tmp_path):
    from app.services import cups_service as module
    for name in ("get_detected_printers", "monitor_job", "pages_completed", "is_printer_out_of_paper"):
        monkeypatch.setattr(module.CupsService, name, getattr(module.CupsService, name))
    monkeypatch.setattr(PrinterProblemService, "read_printers", PrinterProblemService.read_printers)
    script = Path(__file__).resolve().parents[2] / "scripts" / "demo_printers.py"
    spec = importlib.util.spec_from_file_location("demo_printers_under_test", script)
    demo = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(demo)
    expected = {"ready": [], "offline": ["offline"], "out_of_paper": ["out_of_paper"], "paper_low": ["paper_low"],
                "toner_low": ["toner_low"], "toner_empty": ["toner_empty"], "paper_jam": ["paper_jam"],
                "cover_open": ["cover_open"]}
    assert set(expected) == set(demo.STATES)
    control = tmp_path / "control.json"
    control.write_text(json.dumps({"stations": {"DEMO-T": {"printers": [
        {"queue": f"Q_{state}", "label": state, "colour": False, "duplex": True, "state": state, "outcome": "completed"}
        for state in expected]}}}))
    monkeypatch.setenv("DEMO_CONTROL", str(control))
    monkeypatch.setenv("AGENT_ID", "DEMO-T")
    from app.services.printer_monitor import PrinterMonitor
    monkeypatch.setattr(PrinterMonitor, "get_printer_status", PrinterMonitor.get_printer_status)
    exec(demo.AGENT_WRAPPER.replace("from app.main import run_agent\nrun_agent()", ""), {})
    monkeypatch.setattr(printer_problem_service, "_cache", None)
    report = {p["queue"]: [x["key"] for x in p["problems"]] for p in printer_problem_service.current()}
    assert report == {f"Q_{state}": keys for state, keys in expected.items() if keys}
    statuses = {p["cups_printer_name"]: p["status"] for p in module.cups_service.get_detected_printers()}
    assert statuses["Q_paper_low"] == "READY" and statuses["Q_paper_jam"] == "ERROR"


@pytest.mark.parametrize("attrs,key,state", [
    ({"marker-levels": [0]}, "toner_empty", "ERROR"),
    ({"printer-state-message": "Load paper in tray 1"}, "out_of_paper", "OUT_OF_PAPER"),
    ({"printer-state-reasons": ["media-empty-report"]}, "out_of_paper", "READY"),
    ({"printer-state-reasons": ["input-tray-missing"]}, "tray_missing", "ERROR"),
    ({"printer-state-reasons": ["output-area-full"]}, "output_full", "ERROR"),
    ({"printer-is-accepting-jobs": False}, "paused", "STOPPED"),
])
def test_release_state_matches_kiosk_diagnosis(attrs, key, state):
    from app.services.printer_health import observe
    assert printer_problems(attrs)[0]["key"] == key
    assert observe(attrs)[0] == state
