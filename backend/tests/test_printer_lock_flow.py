from unittest.mock import Mock
from app.db.models.order import Order, OrderStatus
from app.services.otp_service import otp_service
from app.services.email_service import email_service
from app.config.settings import settings
from tests.test_non_expiring_order_codes import paid_order


def test_code_hidden_and_unusable_until_printer_confirmation(client, test_print_server, gateway, db_session, monkeypatch):
    monkeypatch.setattr(settings, "ENABLE_EMAIL_STATUS_NOTIFICATIONS", True)
    enqueue = Mock(return_value=True)
    monkeypatch.setattr("app.services.notification_service.enqueue_notification", enqueue)
    order_id = paid_order(client, test_print_server, gateway)
    order = db_session.get(Order, order_id)
    cfg = dict(order.print_settings)
    cfg["notification_email"] = "student@example.com"
    order.print_settings = cfg
    db_session.commit()
    assert email_service.notify_order_status(db_session, order, OrderStatus.WAITING_FOR_OTP) is False
    assert not enqueue.called
    before = client.get(f"/api/orders/{order_id}/otp").json()
    assert before["otp"] == ""
    assert all("otp" not in p and "otp_hash" not in p for p in before["printerOtps"].values())
    active = client.get(f"/api/orders/active?order_id={order_id}").json()
    assert active["otp"]["otp"] == ""
    leaked, _, _ = otp_service.get_otp_for_order(db_session, order_id)
    agent = {"Authorization": "Bearer test-agent-device-token-secret"}
    assert client.post("/api/agent/release", headers=agent, json={"otp": leaked}).status_code == 409
    selected = "HP_LaserJet_400_M401dn_E9A0F4"
    locked = client.post(f"/api/orders/{order_id}/printer", json={"cups_printer_name": selected})
    assert locked.status_code == 200
    after = client.get(f"/api/orders/{order_id}/otp").json()
    assert len(after["otp"]) == 6 and after["otp"] != leaked
    assert enqueue.called
    assert enqueue.call_args.args[1]["otp_code"] == after["otp"]
    assert client.post("/api/agent/release", headers=agent, json={"otp": leaked}).status_code == 400
    released = client.post("/api/agent/release", headers=agent, json={"otp": after["otp"]})
    assert released.status_code == 200
    assert released.json()["settings"]["cups_printer_name"] == selected
