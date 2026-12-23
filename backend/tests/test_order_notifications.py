"""Customer nav-bar notices mirror the two order emails."""
from tests.conftest import sign_out, checkout_payload, confirm_printer, create_sample_pdf, get_auth_token

AGENT = {"Authorization": "Bearer test-agent-device-token-secret"}


def owned_paid_order(client, headers, station, gateway, filename="notice.pdf"):
    upload = client.post("/api/documents/upload", headers=headers, files={"file": (filename, create_sample_pdf(1), "application/pdf")})
    order = client.post("/api/orders", headers=headers, json={
        "document_id": upload.json()["documentId"], "print_server_id": station.id, "settings": {"copies": 1}})
    order_id = order.json()["id"]
    assert client.post("/api/payments/verify", headers=headers,
                       json=checkout_payload(client, gateway, order_id, headers)).status_code == 200
    return order_id


def test_notifications_show_code_then_completion(client, test_user, test_print_server, gateway):
    headers = {"Authorization": f"Bearer {get_auth_token(client, test_user)}"}
    order_id = owned_paid_order(client, headers, test_print_server, gateway)
    # Paid but no printer chosen yet: no code exists, so nothing to announce.
    assert client.get("/api/orders/notifications", headers=headers).json() == []

    confirm_printer(client, order_id, headers=headers)
    code = client.get(f"/api/orders/{order_id}/otp", headers=headers).json()["otp"]
    [paid] = client.get("/api/orders/notifications", headers=headers).json()
    assert paid["kind"] == "PAYMENT_CONFIRMED" and paid["code"] == code and paid["document"] == "notice.pdf"

    job_id = client.post("/api/agent/release", headers=AGENT, json={"otp": code}).json()["jobId"]
    for stage in ("PRINTING", "COMPLETED"):
        assert client.post(f"/api/agent/jobs/{job_id}/status", headers=AGENT, json={"status": stage}).status_code == 200
    items = client.get("/api/orders/notifications", headers=headers).json()
    assert [item["kind"] for item in items] == ["PRINT_COMPLETE", "PAYMENT_CONFIRMED"]
    # A used code is never shown again.
    assert all(item["code"] is None for item in items)


def test_notifications_require_login(client):
    sign_out(client)
    assert client.get("/api/orders/notifications").status_code == 401


def test_cancelled_paid_order_shows_refund_notice(client, test_user, test_print_server, gateway):
    headers = {"Authorization": f"Bearer {get_auth_token(client, test_user)}"}
    order_id = owned_paid_order(client, headers, test_print_server, gateway, "cancel.pdf")
    confirm_printer(client, order_id, headers=headers)
    assert client.post(f"/api/orders/{order_id}/cancel", headers=headers).status_code == 200

    items = client.get("/api/orders/notifications", headers=headers).json()
    cancelled = next(item for item in items if item["kind"] == "ORDER_CANCELLED")
    assert cancelled["title"] == "Order cancelled"
    assert cancelled["note"].startswith("Refund Rs. ") and cancelled["note"].endswith("completed")
    assert cancelled["code"] is None
    # The earlier payment notice no longer carries a usable code.
    paid = next(item for item in items if item["kind"] == "PAYMENT_CONFIRMED")
    assert paid["code"] is None


def test_refunded_printer_failure_keeps_failure_notice(client, test_user, test_print_server, gateway):
    headers = {"Authorization": f"Bearer {get_auth_token(client, test_user)}"}
    order_id = owned_paid_order(client, headers, test_print_server, gateway)
    confirm_printer(client, order_id, headers=headers)
    code = client.get(f"/api/orders/{order_id}/otp", headers=headers).json()["otp"]
    job = client.post("/api/agent/release", headers=AGENT, json={"otp": code}).json()["jobId"]
    assert client.post(f"/api/agent/jobs/{job}/claim", headers=AGENT).json()["claimed"]
    assert client.post(f"/api/agent/jobs/{job}/status", headers=AGENT, json={
        "status": "FAILED", "cupsJobId": "1", "errorCode": "PRINT_ERROR", "pagesPrinted": 0,
    }).status_code == 200
    notices = client.get("/api/orders/notifications", headers=headers).json()
    failure = next(item for item in notices if item["kind"] == "PRINT_FAILED")
    assert failure["note"].endswith("completed") and failure["code"] is None
