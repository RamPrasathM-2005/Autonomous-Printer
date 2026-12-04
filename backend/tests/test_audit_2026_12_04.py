"""Regression tests for the 2026-12-04 security audit findings.

Each test checks the denied action and the legitimate action that must keep working.
All data is synthetic; the gateway is the conftest fake in test mode.
"""
from datetime import datetime, timedelta, timezone

import pytest

from app.config.security import hash_password
from app.db.models.document import Document, DocumentStatus
from app.db.models.order import Order, OrderStatus
from app.db.models.print_job import PrintJob
from app.db.models.user import User, UserRole
from tests.conftest import checkout_payload, confirm_printer, create_sample_pdf


def _upload(client, headers=None):
    response = client.post("/api/documents/upload", headers=headers or {},
                           files={"file": ("notes.pdf", create_sample_pdf(2), "application/pdf")})
    assert response.status_code == 201, response.text
    return response.json()["documentId"]


def _paid_order(client, gateway, server, headers=None):
    doc_id = _upload(client, headers)
    order = client.post("/api/orders", headers=headers or {},
                        json={"documentId": doc_id, "printServerId": server.id, "settings": {"copies": 1}})
    assert order.status_code == 201, order.text
    order_id = order.json()["id"]
    # checkout_payload uses the client's default headers; pass the student's explicitly.
    created = client.post("/api/payments/create", headers=headers or {}, json={"orderId": order_id})
    assert created.status_code == 201, created.text
    gateway_order = created.json()["razorpayOrderId"]
    entity = gateway.capture(gateway_order)
    from tests.conftest import sign_payload
    verify = client.post("/api/payments/verify", headers=headers or {}, json={
        "orderId": order_id, "razorpayOrderId": gateway_order, "razorpayPaymentId": entity["id"],
        "razorpaySignature": sign_payload(f"{gateway_order}|{entity['id']}".encode(), "unit-test-secret")})
    assert verify.status_code == 200, verify.text
    confirm_printer(client, order_id, headers=headers)
    return order_id, doc_id


def _student_headers(client, test_user):
    login = client.post("/api/auth/login", json={"email": test_user.email, "password": "SecurePass123!"})
    assert login.status_code == 200, login.text
    return {"Authorization": "Bearer " + login.json()["access_token"]}, login.json()["refresh_token"]


# --- Finding 1: shared browser guest session reaches a signed-in student's orders ---

def test_guest_session_cannot_reach_student_order_after_logout(client, test_user, test_print_server, gateway):
    student, refresh = _student_headers(client, test_user)
    order_id, doc_id = _paid_order(client, gateway, test_print_server, student)

    # The student can still see their order and release code.
    assert client.get(f"/api/orders/{order_id}", headers=student).status_code == 200
    assert client.get(f"/api/orders/{order_id}/otp", headers=student).json()["otp"]

    assert client.post("/api/auth/logout", json={"refresh_token": refresh}).status_code == 200

    # The same browser, now without the student's credentials, keeps the guest session.
    for method, path in [
        ("get", f"/api/orders/{order_id}"),
        ("get", f"/api/orders/{order_id}/otp"),
        ("get", f"/api/orders/active?order_id={order_id}"),
        ("get", f"/api/documents/{doc_id}"),
        ("get", f"/api/documents/{doc_id}/preview"),
        ("post", f"/api/orders/{order_id}/cancel"),
    ]:
        response = getattr(client, method)(path)
        assert response.status_code == 404, (path, response.status_code, response.text)

    # Nothing changed for the student: the order is still payable-recoverable and uncancelled.
    again, _ = _student_headers(client, test_user)
    body = client.get(f"/api/orders/active?order_id={order_id}", headers=again).json()
    assert body["order"]["status"] == "WAITING_FOR_OTP"
    assert body["otp"]["otp"]


def test_second_student_on_shared_browser_cannot_reach_first_students_order(client, test_user, test_print_server, gateway, db_session):
    first, _ = _student_headers(client, test_user)
    order_id, _ = _paid_order(client, gateway, test_print_server, first)
    other = User(email="second@university.edu", full_name="Second", role=UserRole.USER,
                 password_hash=hash_password("SecurePass123!"), is_active=True)
    db_session.add(other)
    db_session.commit()
    second, _ = _student_headers(client, other)
    assert client.get(f"/api/orders/{order_id}", headers=second).status_code == 404
    assert client.get(f"/api/orders/{order_id}/otp", headers=second).status_code == 404


def test_guest_printing_and_guest_to_student_upload_still_work(client, test_user, test_print_server, gateway):
    # Legitimate guest flow on its own session.
    order_id, _ = _paid_order(client, gateway, test_print_server)
    assert client.get(f"/api/orders/{order_id}/otp").json()["otp"]
    # A file uploaded as a guest can be ordered after signing in on the same browser.
    doc_id = _upload(client)
    student, _ = _student_headers(client, test_user)
    response = client.post("/api/orders", headers=student,
                           json={"documentId": doc_id, "printServerId": test_print_server.id})
    assert response.status_code == 201, response.text
    assert response.json()["userId"] == test_user.id


# --- Finding 2: staff role hierarchy and session revocation ---

def _staff(db_session, email, role):
    user = User(email=email, full_name=email.split("@")[0], role=role,
                password_hash=hash_password("StaffPass123!"), is_active=True)
    db_session.add(user)
    db_session.commit()
    return user


def _admin_headers(client, user):
    response = client.post("/api/auth/admin/login", json={"email": user.email, "password": "StaffPass123!"})
    assert response.status_code == 200, response.text
    return {"Authorization": "Bearer " + response.json()["access_token"]}


def test_admin_cannot_manage_super_admin_accounts(client, db_session):
    admin = _staff(db_session, "admin@nec.edu.in", UserRole.ADMIN)
    root = _staff(db_session, "root@nec.edu.in", UserRole.SUPER_ADMIN)
    headers = _admin_headers(client, admin)

    denied = [
        client.patch(f"/api/admin/users/{root.id}", headers=headers, json={"password": "TakenOver123!"}),
        client.patch(f"/api/admin/users/{root.id}", headers=headers, json={"email": "mine@nec.edu.in"}),
        client.patch(f"/api/admin/users/{root.id}", headers=headers, json={"role": "USER"}),
        client.patch(f"/api/admin/users/{root.id}", headers=headers, json={"is_active": False}),
        client.delete(f"/api/admin/users/{root.id}", headers=headers),
        client.post("/api/admin/users", headers=headers,
                    json={"email": "new-root@nec.edu.in", "full_name": "New", "role": "SUPER_ADMIN"}),
    ]
    # Super administrator accounts are hidden from regular administrators (404); assigning
    # the role is refused outright (403).
    assert [r.status_code for r in denied] == [404] * 5 + [403], [r.text for r in denied]
    student = _staff(db_session, "student2@nec.edu.in", UserRole.USER)
    assert client.patch(f"/api/admin/users/{student.id}", headers=headers,
                        json={"role": "SUPER_ADMIN"}).status_code == 403

    db_session.refresh(root)
    assert root.role == UserRole.SUPER_ADMIN and root.is_active and root.email == "root@nec.edu.in"

    # Legitimate administration keeps working.
    assert client.patch(f"/api/admin/users/{student.id}", headers=headers,
                        json={"full_name": "Renamed"}).status_code == 200
    super_headers = _admin_headers(client, root)
    assert client.patch(f"/api/admin/users/{admin.id}", headers=super_headers,
                        json={"full_name": "Staff"}).status_code == 200


def test_credential_and_role_changes_end_existing_sessions(client, db_session):
    admin = _staff(db_session, "admin@nec.edu.in", UserRole.ADMIN)
    peer = _staff(db_session, "peer@nec.edu.in", UserRole.ADMIN)
    headers = _admin_headers(client, admin)
    peer_headers = _admin_headers(client, peer)
    assert client.get("/api/auth/admin/me", headers=peer_headers).status_code == 200

    assert client.patch(f"/api/admin/users/{peer.id}", headers=headers,
                        json={"password": "ResetByAdmin123!"}).status_code == 200
    assert client.get("/api/auth/admin/me", headers=peer_headers).status_code == 401
    # The new password works.
    login = client.post("/api/auth/admin/login", json={"email": peer.email, "password": "ResetByAdmin123!"})
    assert login.status_code == 200
    # A rename alone does not sign the account out.
    fresh = {"Authorization": "Bearer " + login.json()["access_token"]}
    assert client.patch(f"/api/admin/users/{peer.id}", headers=headers, json={"full_name": "P"}).status_code == 200
    assert client.get("/api/auth/admin/me", headers=fresh).status_code == 200


def test_user_changes_record_the_acting_administrator(client, db_session):
    from app.db.models.audit_log import AuditLog
    admin = _staff(db_session, "admin@nec.edu.in", UserRole.ADMIN)
    student = _staff(db_session, "student3@nec.edu.in", UserRole.USER)
    headers = _admin_headers(client, admin)
    assert client.patch(f"/api/admin/users/{student.id}", headers=headers, json={"full_name": "X"}).status_code == 200
    entry = db_session.query(AuditLog).filter(AuditLog.action == "USER_UPDATED").order_by(AuditLog.id.desc()).first()
    assert entry.user_id == admin.id


def test_roster_import_does_not_change_existing_staff_roles(client, db_session):
    admin = _staff(db_session, "admin@nec.edu.in", UserRole.ADMIN)
    root = _staff(db_session, "root@nec.edu.in", UserRole.SUPER_ADMIN)
    peer = _staff(db_session, "peer@nec.edu.in", UserRole.ADMIN)
    student = _staff(db_session, "existing@nec.edu.in", UserRole.USER)
    headers = _admin_headers(client, admin)
    csv = ("email,name,role\n"
           "root@nec.edu.in,Root,USER\n"
           "peer@nec.edu.in,Peer,\n"
           "existing@nec.edu.in,Existing,\n"
           "fresh@nec.edu.in,Fresh,\n").encode()
    response = client.post("/api/admin/users/import", headers=headers,
                           files={"file": ("roster.csv", csv, "text/csv")})
    assert response.status_code == 200, response.text
    for user in (root, peer, student):
        db_session.refresh(user)
    assert root.role == UserRole.SUPER_ADMIN
    assert peer.role == UserRole.ADMIN
    assert student.role == UserRole.USER and student.full_name == "Existing"
    fresh = db_session.query(User).filter(User.email == "fresh@nec.edu.in").one()
    assert fresh.role == UserRole.USER


# --- Finding 3: one document shared by several paid orders ---

def _complete(db_session, order_id):
    from app.schemas.agent import AgentJobStatusUpdate
    from app.services.job_service import job_service
    from app.db.models.print_job import PrintJobStatus
    job = db_session.query(PrintJob).filter(PrintJob.order_id == order_id).one()
    order = db_session.get(Order, order_id)
    job.status = PrintJobStatus.PRINTING
    order.status = OrderStatus.PRINTING
    db_session.commit()
    job_service.update_job_status(db_session, job.server_id, job.id,
                                  AgentJobStatusUpdate(status="COMPLETED", cupsJobId="7"))


@pytest.mark.parametrize("finish", ["print", "cancel"])
def test_shared_document_keeps_hold_for_remaining_paid_order(client, test_print_server, gateway, db_session, finish, monkeypatch):
    doc_id = _upload(client)
    orders = []
    for _ in range(2):
        response = client.post("/api/orders", json={"documentId": doc_id, "printServerId": test_print_server.id})
        assert response.status_code == 201, response.text
        order_id = response.json()["id"]
        payload = checkout_payload(client, gateway, order_id)
        assert client.post("/api/payments/verify", json=payload).status_code == 200
        orders.append(order_id)
    first, second = orders

    if finish == "print":
        _complete(db_session, first)
    else:
        assert client.post(f"/api/orders/{first}/cancel").status_code == 200

    document = db_session.get(Document, doc_id)
    assert document.retention_hold is True
    # Well past both the upload and post-print windows, cleanup must keep the file.
    from app.services import document_retention, cleanup_service as cleanup_module
    later = datetime.now(timezone.utc) + timedelta(days=3)

    class Clock(datetime):
        @classmethod
        def now(cls, tz=None):
            return later

    monkeypatch.setattr(document_retention, "datetime", Clock)
    monkeypatch.setattr(cleanup_module, "datetime", Clock)
    cleanup_module.cleanup_service.run_storage_cleanup(db_session)
    db_session.refresh(document)
    assert document.status not in (DocumentStatus.DELETED, DocumentStatus.EXPIRED)
    assert document_retention.document_available(document)
    # The remaining paid order can still be released.
    confirm_printer(client, second)
    assert client.get(f"/api/orders/{second}/otp").json()["otp"]


def test_printed_single_use_document_is_still_released(client, test_print_server, gateway, db_session):
    doc_id = _upload(client)
    response = client.post("/api/orders", json={"documentId": doc_id, "printServerId": test_print_server.id})
    order_id = response.json()["id"]
    assert client.post("/api/payments/verify", json=checkout_payload(client, gateway, order_id)).status_code == 200
    _complete(db_session, order_id)
    document = db_session.get(Document, doc_id)
    assert document.retention_hold is False and document.status == DocumentStatus.CLEANUP_PENDING


# --- Super administrator authority, privacy, and lockout guard ---

def test_super_admin_promotes_and_demotes_admins_and_super_admins(client, db_session):
    root = _staff(db_session, "root@nec.edu.in", UserRole.SUPER_ADMIN)
    other_root = _staff(db_session, "root2@nec.edu.in", UserRole.SUPER_ADMIN)
    admin = _staff(db_session, "admin@nec.edu.in", UserRole.ADMIN)
    headers = _admin_headers(client, root)
    for target, role in [(admin, "SUPER_ADMIN"), (admin, "ADMIN"), (admin, "USER"),
                         (other_root, "ADMIN"), (other_root, "SUPER_ADMIN")]:
        response = client.patch(f"/api/admin/users/{target.id}", headers=headers, json={"role": role})
        assert response.status_code == 200, response.text
        db_session.refresh(target)
        assert target.role.value == role
    created = client.post("/api/admin/users", headers=headers,
                          json={"email": "root3@nec.edu.in", "full_name": "Root 3", "role": "SUPER_ADMIN"})
    assert created.status_code == 201, created.text
    assert client.delete(f"/api/admin/users/{created.json()['id']}", headers=headers).status_code == 200


def test_last_active_super_admin_cannot_be_removed(client, db_session):
    root = _staff(db_session, "root@nec.edu.in", UserRole.SUPER_ADMIN)
    other = _staff(db_session, "root2@nec.edu.in", UserRole.SUPER_ADMIN)
    headers = _admin_headers(client, root)
    # With two, one may be demoted.
    assert client.patch(f"/api/admin/users/{other.id}", headers=headers, json={"role": "ADMIN"}).status_code == 200
    # Now root is the only one left: self-demotion and deactivation are refused.
    for body in ({"role": "ADMIN"}, {"is_active": False}):
        response = client.patch(f"/api/admin/users/{root.id}", headers=headers, json=body)
        assert response.status_code == 409 and response.json()["error"] == "LAST_SUPER_ADMIN", response.text
    db_session.refresh(root)
    assert root.role == UserRole.SUPER_ADMIN and root.is_active


def test_super_admin_accounts_are_hidden_from_regular_admins(client, db_session):
    root = _staff(db_session, "root@nec.edu.in", UserRole.SUPER_ADMIN)
    admin = _staff(db_session, "admin@nec.edu.in", UserRole.ADMIN)
    student = _staff(db_session, "hidden-check@nec.edu.in", UserRole.USER)
    super_headers = _admin_headers(client, root)
    assert client.patch(f"/api/admin/users/{student.id}", headers=super_headers,
                        json={"full_name": "Touched by root"}).status_code == 200

    admin_view = client.get("/api/admin/users?limit=100", headers=_admin_headers(client, admin)).json()
    assert "root@nec.edu.in" not in {u["email"] for u in admin_view["users"]}
    assert "admin@nec.edu.in" in {u["email"] for u in admin_view["users"]}
    logs = client.get("/api/admin/audit-logs", headers=_admin_headers(client, admin)).json()
    assert all(str(entry["user_id"]) != str(root.id) for entry in logs)

    root_view = client.get("/api/admin/users?limit=100", headers=super_headers).json()
    assert "root@nec.edu.in" in {u["email"] for u in root_view["users"]}
    root_logs = client.get("/api/admin/audit-logs", headers=super_headers).json()
    assert any(str(entry["user_id"]) == str(root.id) for entry in root_logs)


def test_staff_password_login_accepts_non_institutional_email(client, db_session):
    _staff(db_session, "staff.member@gmail.com", UserRole.SUPER_ADMIN)
    response = client.post("/api/auth/admin/login",
                           json={"email": "staff.member@gmail.com", "password": "StaffPass123!"})
    assert response.status_code == 200, response.text
    # Student OTP sign-up stays limited to the institutional domain.
    assert client.post("/api/auth/send-otp", json={"email": "someone@gmail.com", "purpose": "signup"}).status_code == 422


def test_unpaid_cancel_keeps_document_for_other_unpaid_order(client, test_print_server):
    doc_id = _upload(client)
    first, second = [client.post("/api/orders", json={"documentId": doc_id, "printServerId": test_print_server.id}).json()["id"]
                     for _ in range(2)]
    assert client.post(f"/api/orders/{first}/cancel").status_code == 200
    assert client.post("/api/payments/create", json={"orderId": second}).status_code == 201


# --- Finding 6: email resend limits are shared across API processes ---

def _forget_process_memory():
    # Another API worker, or a restart, starts with an empty in-memory limiter.
    from app.utils.rate_limit import auth_limiter
    auth_limiter.entries.clear()


def test_order_email_resend_limit_holds_across_processes(client, test_user, test_print_server, db_session, monkeypatch):
    from app.services.email_service import email_service
    sent = []
    monkeypatch.setattr(email_service, "notify_order_status",
                        lambda db, order, status, extra_info=None, force=False: sent.append(order.id) or True)
    for order_id in ("ORD-F6-A", "ORD-F6-B"):
        db_session.add(Order(id=order_id, user_id=test_user.id, document_id="doc_f6",
                             print_server_id=test_print_server.id, print_settings={}, total_pages=1,
                             copies=1, amount=2.00, currency="INR", status=OrderStatus.WAITING_FOR_OTP))
    db_session.commit()
    student, _ = _student_headers(client, test_user)

    assert client.post("/api/orders/ORD-F6-A/resend-email", headers=student).status_code == 200
    _forget_process_memory()
    # Denied: the shared database counter still holds the first send.
    assert client.post("/api/orders/ORD-F6-A/resend-email", headers=student).status_code == 429
    # Allowed: the limit is per order, so another order still sends.
    assert client.post("/api/orders/ORD-F6-B/resend-email", headers=student).status_code == 200
    assert sent == ["ORD-F6-A", "ORD-F6-B"]


def test_report_email_trigger_limit_holds_across_processes(client, db_session, monkeypatch):
    from app.services.schedule_service import schedule_service
    calls = []
    monkeypatch.setattr(schedule_service, "trigger_scheduled_reports",
                        lambda db, period_preset: calls.append(period_preset) or {
                            "success": True, "dispatched_count": 0, "recipients": [],
                            "generated_at": "2026-12-04T00:00:00Z"})
    first = _admin_headers(client, _staff(db_session, "reports-one@nec.edu.in", UserRole.ADMIN))
    second = _admin_headers(client, _staff(db_session, "reports-two@nec.edu.in", UserRole.ADMIN))
    path = "/api/reports/scheduled/trigger?period=last_month"

    assert client.post(path, headers=first).status_code == 200
    _forget_process_memory()
    # Denied: the same administrator again within the window.
    assert client.post(path, headers=first).status_code == 429
    # Allowed: the limit is per administrator.
    assert client.post(path, headers=second).status_code == 200
    assert calls == ["last_month", "last_month"]
