"""Mixed colour orders, empty odd/even ranges, unlimited codes, page counts and partial refunds."""
import pytest
from uuid import uuid4
from datetime import datetime, timezone
from app.db.models.order import Order, OrderStatus
from app.db.models.printer import Printer
from app.db.models.refund import Refund
from app.utils.messages import message
from tests.conftest import create_sample_pdf, checkout_payload, confirm_printer

AGENT = {"Authorization": "Bearer test-agent-device-token-secret"}


def upload(client, pages):
    response = client.post("/api/documents/upload", files={"file": ("f.pdf", create_sample_pdf(pages), "application/pdf")})
    assert response.status_code == 201
    return response.json()["documentId"]


def printing_job(client, gateway, station, pages, copies=1, claim_headers=None):
    order_id = client.post("/api/orders", json={"documentId": upload(client, pages), "printServerId": station.id,
                                                 "settings": {"copies": copies}}).json()["id"]
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, order_id)).status_code == 200
    confirm_printer(client, order_id)
    job = client.post("/api/agent/release", headers=AGENT,
                      json={"otp": client.get(f"/api/orders/{order_id}/otp").json()["otp"]}).json()["jobId"]
    assert client.post(f"/api/agent/jobs/{job}/claim", headers=claim_headers or AGENT).json()["claimed"]
    return order_id, job


def test_lost_claim_response_only_resumes_same_intent(client, gateway, test_print_server):
    headers = {**AGENT, "X-Print-Claim": str(uuid4())}
    _, job = printing_job(client, gateway, test_print_server, 1, claim_headers=headers)
    url = f"/api/agent/jobs/{job}"
    assert client.get("/api/agent/jobs", headers=AGENT).json() == []
    assert client.post(url + "/claim", headers=headers).json()["claimed"]
    for other in (AGENT, {**AGENT, "X-Print-Claim": str(uuid4())}):
        assert not client.post(url + "/claim", headers=other).json()["claimed"]
    assert client.post(url + "/status", headers=AGENT, json={"status": "PRINTING", "cupsJobId": "42"}).is_success
    assert not client.post(url + "/claim", headers=headers).json()["claimed"]


def test_mixed_colour_files_need_separate_orders(client, test_print_server, db_session):
    db_session.add(Printer(id="CLR", server_id=test_print_server.id, cups_printer_name="Colour_Q", display_name="Colour",
                           supports_color=True, is_enabled=True, is_active=True, printer_status="READY",
                           last_seen=datetime.now(timezone.utc)))
    db_session.commit()
    items = [{"documentId": upload(client, 2), "settings": {"colour": True}},
             {"documentId": upload(client, 2), "settings": {"colour": False}}]
    response = client.post("/api/orders", json={"printServerId": test_print_server.id, "items": items})
    assert response.status_code == 400
    assert response.json()["error"] == "MIXED_COLOUR"


def test_colour_at_bw_only_station_explains_why(client, test_print_server):
    response = client.post("/api/orders", json={"documentId": upload(client, 2), "printServerId": test_print_server.id,
                                                "settings": {"colour": True}})
    assert response.json()["message"] == message("COLOUR_NOT_OFFERED")


def test_even_range_on_one_page_document_is_rejected(client, test_print_server):
    response = client.post("/api/orders", json={"documentId": upload(client, 1), "printServerId": test_print_server.id,
                                                "settings": {"pageRange": "even"}})
    assert response.status_code == 400
    assert response.json()["message"] == message("NO_EVEN_PAGES")


def test_wrong_codes_never_lock_a_station(client, test_print_server, gateway):
    order_id = client.post("/api/orders", json={"documentId": upload(client, 1), "printServerId": test_print_server.id}).json()["id"]
    client.post("/api/payments/verify", json=checkout_payload(client, gateway, order_id))
    confirm_printer(client, order_id)
    for number in range(30):
        assert client.post("/api/agent/release", headers=AGENT, json={"otp": f"{300000 + number}"}).status_code == 400
    code = client.get(f"/api/orders/{order_id}/otp").json()["otp"]
    assert client.post("/api/agent/release", headers=AGENT, json={"otp": code}).status_code == 200


@pytest.mark.parametrize("impressions,unprinted", [(3, 3), (4, 3), (8, 1), (9, 0)])
def test_blank_padding_pages_are_not_counted(client, test_print_server, db_session, gateway, impressions, unprinted):
    duplex = db_session.get(Printer, "TEST-PRINTER-0")
    duplex.supports_duplex = True
    db_session.commit()
    items = [{"documentId": upload(client, 3), "settings": {"sides": "two-sided-long-edge"}},
             {"documentId": upload(client, 3)}]
    order = db_session.get(Order, client.post("/api/orders", json={"printServerId": test_print_server.id, "items": items}).json()["id"])
    assert order.total_pages == 6
    assert order.print_settings["output_pages"] == 10
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, order.id)).is_success
    confirm_printer(client, order.id)
    otp = client.get(f"/api/orders/{order.id}/otp").json()["otp"]
    job = client.post("/api/agent/release", headers=AGENT, json={"otp": otp}).json()["jobId"]
    assert client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT).json()["claimed"]
    result = client.post(f"/api/agent/jobs/{job}/status", headers=AGENT,
                         json={"status": "FAILED", "cupsJobId": "42", "pagesPrinted": impressions})
    assert result.json()["status"] == ("FINAL_FAILED" if unprinted else "COMPLETED")
    refund = db_session.query(Refund).filter_by(order_id=order.id).first()
    if unprinted:
        assert refund.amount == order.amount * unprinted / 6
    else:
        assert refund is None
        assert order.status == OrderStatus.COMPLETED


def test_blank_backs_between_copies_keep_the_base_fee():
    from app.services.job_service import JobService

    order = Order(amount=8, total_pages=3, copies=1, print_settings={
        "base_fee": 2, "output_pages": 6, "items": [
            {"pages": 1, "copies": 2, "sides": "two-sided-long-edge"},
            {"pages": 1, "copies": 1, "sides": "one-sided"},
        ],
    })
    assert [JobService.refund_amount(order, i) for i in range(7)] == [8, 4, 4, 2, 2, 0, 0]


def test_partial_failure_refunds_only_unprinted_pages(client, test_print_server, gateway, db_session):
    order_id, job = printing_job(client, gateway, test_print_server, pages=10)
    client.post(f"/api/agent/jobs/{job}/status", headers=AGENT,
                json={"status": "FAILED", "cupsJobId": "9", "errorCode": "PRINT_ERROR", "pagesPrinted": 3})
    order = db_session.get(Order, order_id)
    refund = db_session.query(Refund).filter_by(order_id=order_id).one()
    assert float(refund.amount) == round(float(order.amount) * 7 / 10, 2)


def test_unknown_printed_pages_refund_in_full(client, test_print_server, gateway, db_session):
    order_id, job = printing_job(client, gateway, test_print_server, pages=4)
    client.post(f"/api/agent/jobs/{job}/status", headers=AGENT,
                json={"status": "FAILED", "cupsJobId": "9", "errorCode": "PRINT_ERROR"})
    refund = db_session.query(Refund).filter_by(order_id=order_id).one()
    assert float(refund.amount) == float(db_session.get(Order, order_id).amount)


def test_failure_after_all_pages_is_completed(client, test_print_server, gateway, db_session):
    order_id, job = printing_job(client, gateway, test_print_server, pages=3, copies=2)
    client.post(f"/api/agent/jobs/{job}/status", headers=AGENT,
                json={"status": "FAILED", "cupsJobId": "9", "errorCode": "PRINT_ERROR", "pagesPrinted": 6})
    assert db_session.get(Order, order_id).status == OrderStatus.COMPLETED
    assert db_session.query(Refund).filter_by(order_id=order_id).first() is None
