"""Mixed colour orders, empty odd/even ranges, unlimited codes, page counts and partial refunds."""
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


def printing_job(client, gateway, station, pages, copies=1):
    order_id = client.post("/api/orders", json={"documentId": upload(client, pages), "printServerId": station.id,
                                                 "settings": {"copies": copies}}).json()["id"]
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, order_id)).status_code == 200
    confirm_printer(client, order_id)
    job = client.post("/api/agent/release", headers=AGENT,
                      json={"otp": client.get(f"/api/orders/{order_id}/otp").json()["otp"]}).json()["jobId"]
    assert client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT).json()["claimed"]
    return order_id, job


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


def test_blank_padding_pages_are_not_counted(client, test_print_server, db_session):
    duplex = db_session.get(Printer, "TEST-PRINTER-0")
    duplex.supports_duplex = True
    db_session.commit()
    items = [{"documentId": upload(client, 3), "settings": {"sides": "two-sided-long-edge"}},
             {"documentId": upload(client, 3)}]
    order = db_session.get(Order, client.post("/api/orders", json={"printServerId": test_print_server.id, "items": items}).json()["id"])
    assert order.total_pages == 6
    assert order.print_settings["output_pages"] == 10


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
