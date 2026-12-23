"""Orders and payments need an account; a shared campus address must not block sign-in."""
import threading

import pytest

from app.config.settings import settings
from app.db.base import Order, Payment
from app.services import auth_service as auth_module
from app.services.auth_service import auth_service
from app.services.email_service import email_service
from tests.conftest import sign_out
from tests.test_review_fixes_2026_12_06 import upload


def order_body(client, station):
    return {"documentId": upload(client), "printServerId": station.id}


@pytest.mark.parametrize("credentials", ["guest session", "guest bearer", "forged token", "refresh token"])
def test_server_refuses_orders_without_an_account(client, db_session, test_user, test_print_server, credentials):
    sign_out(client)
    body = order_body(client, test_print_server)
    headers = {}
    if credentials == "guest bearer":
        headers["Authorization"] = "Bearer " + client.headers["X-Customer-Session"]
    elif credentials == "forged token":
        headers["Authorization"] = "Bearer eyJhbGciOiJub25lIn0.eyJzdWIiOiIxIn0."
    elif credentials == "refresh token":
        tokens = client.post("/api/auth/login", json={"email": test_user.email, "password": "SecurePass123!"}).json()
        headers["Authorization"] = "Bearer " + tokens["refresh_token"]
    response = client.post("/api/orders", headers=headers, json=body)
    assert response.status_code == 401 and response.json()["error"] == "UNAUTHENTICATED"
    assert db_session.query(Order).count() == 0


def test_deactivated_account_cannot_order(client, db_session, test_user, test_print_server):
    from tests.conftest import get_auth_token
    body = order_body(client, test_print_server)
    headers = {"Authorization": "Bearer " + get_auth_token(client, test_user)}
    test_user.is_active = False
    db_session.commit()
    assert client.post("/api/orders", headers=headers, json=body).status_code == 401
    assert db_session.query(Order).count() == 0


def test_old_guest_order_needs_sign_in_to_pay(client, db_session, test_print_server):
    from app.schemas.order import OrderCreateRequest
    from app.services.order_service import order_service
    signed_in = {"Authorization": client.headers["Authorization"]}
    sign_out(client)
    order = order_service.create_order(db_session, OrderCreateRequest(**order_body(client, test_print_server)),
                                       session_token=client.headers["X-Customer-Session"])
    # The guest can still see an order made before this rule, but cannot start a payment.
    assert client.get(f"/api/orders/{order.id}").status_code == 200
    assert client.post("/api/payments/create", json={"orderId": order.id}).status_code == 401
    assert db_session.query(Payment).count() == 0
    assert client.post("/api/payments/create", headers=signed_in, json={"orderId": order.id}).status_code == 201


def test_website_cookie_sign_in_can_order_until_the_cookie_is_gone(client, test_user, test_print_server):
    # The website never holds the real token: it sends a marker and an HttpOnly cookie.
    client.headers["Origin"] = "https://nec.edu.in"
    sign_out(client)
    body = order_body(client, test_print_server)
    login = client.post("/api/auth/login", json={"email": test_user.email, "password": "SecurePass123!"})
    marker = {"Authorization": "Bearer " + login.json()["access_token"]}
    assert marker["Authorization"].startswith("Bearer browser-")
    order = client.post("/api/orders", headers=marker, json=body)
    assert order.status_code == 201 and order.json()["userId"] == test_user.id
    client.cookies.clear()
    assert client.post("/api/orders", headers=marker, json=body).status_code == 401


def test_a_class_can_sign_in_from_one_address(client, monkeypatch):
    monkeypatch.setattr(auth_service, "send_email_otp", lambda *args, **kwargs: None)
    monkeypatch.setattr(settings, "CAMPUS_EMAIL_CODES_PER_MINUTE", 70)
    codes = [client.post("/api/auth/send-otp", json={"email": f"s{i}@nec.edu.in"}).status_code for i in range(71)]
    # More than the old limit of 60 requests, but bulk email sending still stops.
    assert codes == [200] * 70 + [429]


def test_password_guessing_from_one_address_stays_limited(client):
    codes = [client.post("/api/auth/admin/login", json={"email": f"a{i}@nec.edu.in", "password": "wrong"}).status_code
             for i in range(61)]
    assert codes == [401] * 60 + [429]


def test_codes_are_sent_in_parallel(db_session, monkeypatch):
    # A barrier passes only if both deliveries run at the same time.
    barrier = threading.Barrier(2, timeout=5)
    monkeypatch.setattr(auth_module.AuthService, "_create_email_challenge",
                        staticmethod(lambda db, email, purpose: (email, purpose, "123456", "hash")))
    monkeypatch.setattr(email_service, "send_otp", lambda *args: barrier.wait() >= 0)
    results = []
    threads = [threading.Thread(target=lambda n=n: results.append(auth_service.send_email_otp(None, f"{n}@nec.edu.in")))
               for n in range(2)]
    [t.start() for t in threads]
    [t.join() for t in threads]
    assert results == ["123456", "123456"]


def test_undelivered_code_cannot_be_used(client, test_user, monkeypatch):
    sent = []
    monkeypatch.setattr(email_service, "send_otp", lambda email, otp, purpose: sent.append(otp))  # None: not sent
    assert client.post("/api/auth/send-otp", json={"email": test_user.email}).status_code == 503
    response = client.post("/api/auth/student/login", json={"email": test_user.email, "otp": sent[0]})
    assert response.status_code == 400
    slots = [auth_module._email_slots.acquire(blocking=False) for _ in range(5)]
    assert slots == [True] * 5  # A failed delivery returns its slot.
    [auth_module._email_slots.release() for _ in slots]
