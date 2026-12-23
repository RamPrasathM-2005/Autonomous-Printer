import uuid
from datetime import datetime, timezone
from app.db.models.user import User, UserRole
from app.db.models.order import Order, OrderStatus
from app.db.models.print_server import PrintServer, PrintServerStatus
from app.services.auth_service import AuthService
from app.config.security import create_access_token, hash_password
from tests.conftest import sign_out, create_sample_pdf


def test_public_station_and_department_catalogs_omit_agent_version(client, test_print_server, db_session):
    test_print_server.software_version = "2.9.1-secret-internal"
    db_session.commit()

    # Customer landing pages and APKs load departments and stations before creating a session.
    from fastapi.testclient import TestClient
    from app.main import app

    anon = TestClient(app)
    assert anon.get("/health").status_code == 200
    assert anon.get("/api/departments/public").status_code == 200
    assert anon.get("/api/auth/departments").status_code == 200

    servers_res = anon.get("/api/print-servers")
    assert servers_res.status_code == 200
    servers = servers_res.json()
    assert len(servers) >= 1
    for item in servers:
        assert "software_version" not in item
        assert "device_token_hash" not in item
        assert "ip_address" not in item

    printers_res = anon.get("/api/print-servers/printers")
    assert printers_res.status_code == 200
    for p in printers_res.json():
        assert "ip_address" not in p
        assert "device_uri" not in p

    single_res = anon.get(f"/api/print-servers/{test_print_server.id}")
    assert single_res.status_code == 200
    assert "software_version" not in single_res.json()


def test_admin_maintenance_reports_and_agent_require_auth(db_session):
    from fastapi.testclient import TestClient
    from app.main import app
    from app.db.session import get_db

    app.dependency_overrides[get_db] = lambda: db_session
    try:
        anon = TestClient(app)
        protected_gets = [
            "/api/admin/dashboard",
            "/api/admin/printers",
            "/api/admin/print-agents",
            "/api/admin/discovered-printers",
            "/api/admin/users",
            "/api/admin/settings",
            "/api/admin/database/status",
            "/api/admin/audit-logs",
            "/api/departments",
            "/api/reports/analytics",
            "/api/reports/department",
            "/api/reports/printers",
            "/api/reports/jobs",
            "/api/reports/export/csv",
            "/api/agent/jobs",
            "/api/auth/me",
            "/api/auth/admin/me",
            "/api/orders",
            "/api/orders/active",
            "/api/orders/my",
        ]
        for path in protected_gets:
            assert anon.get(path).status_code == 401, f"Expected 401 for unauthenticated GET {path}"

        protected_posts = [
            "/api/admin/printers",
            "/api/admin/print-agents",
            "/api/admin/users",
            "/api/maintenance/cleanup",
            "/api/reports/scheduled/trigger",
            "/api/agent/heartbeat",
            "/api/agent/release",
            "/api/documents/upload",
            "/api/orders",
            "/api/payments/create",
            "/api/payments/verify",
            "/api/payments/reconcile",
        ]
        for path in protected_posts:
            assert anon.post(path, json={}).status_code in (401, 422), f"Expected auth failure on POST {path}"
    finally:
        app.dependency_overrides.clear()


def test_query_and_alias_idor_cannot_bypass_customer_access(client, test_print_server, db_session):
    from tests.conftest import customer_token
    sess_a, sess_b = ({"Authorization": "Bearer " + customer_token(db_session, email),
                       "X-Customer-Session": client.post("/api/sessions").json()["token"]}
                      for email in ("first@nec.edu.in", "second@nec.edu.in"))

    doc_a = client.post(
        "/api/documents/upload",
        headers=sess_a,
        files={"file": ("a.pdf", create_sample_pdf(1), "application/pdf")},
    ).json()["documentId"]
    doc_b = client.post(
        "/api/documents/upload",
        headers=sess_b,
        files={"file": ("b.pdf", create_sample_pdf(1), "application/pdf")},
    ).json()["documentId"]

    ord_a = client.post(
        "/api/orders",
        headers=sess_a,
        json={"documentId": doc_a, "printServerId": test_print_server.id},
    ).json()["id"]
    ord_b = client.post(
        "/api/orders",
        headers=sess_b,
        json={"documentId": doc_b, "printServerId": test_print_server.id},
    ).json()["id"]

    # Query param owning ord_a must not shadow body orderId referencing ord_b.
    bypass = client.post(
        f"/api/payments/reconcile?order_id={ord_a}",
        headers=sess_a,
        json={"orderId": ord_b},
    )
    assert bypass.status_code == 404

    # Conflicting orderId / order_id aliases in body must all belong to caller.
    alias_bypass = client.post(
        "/api/payments/reconcile",
        headers=sess_a,
        json={"orderId": ord_a, "order_id": ord_b},
    )
    assert alias_bypass.status_code == 404

    # Conflicting document aliases in order creation must be rejected.
    doc_alias_bypass = client.post(
        "/api/orders",
        headers=sess_a,
        json={"documentId": doc_a, "document_id": doc_b, "printServerId": test_print_server.id},
    )
    assert doc_alias_bypass.status_code == 404

    # Preview / metadata / resend / cancel on another customer's ID fail with 404.
    assert client.get(f"/api/documents/{doc_b}/preview", headers=sess_a).status_code == 404
    assert client.post(f"/api/orders/{ord_b}/resend-email", headers=sess_a).status_code == 404
    assert client.post(f"/api/orders/{ord_b}/cancel", headers=sess_a).status_code == 404


def test_signed_in_user_cannot_access_other_users_order_via_shared_browser_session(client, test_print_server, db_session):
    user_a = User(email="student_a@example.com", password_hash=hash_password("PassA123456!"), role=UserRole.USER, is_active=True)
    user_b = User(email="student_b@example.com", password_hash=hash_password("PassB123456!"), role=UserRole.USER, is_active=True)
    db_session.add_all([user_a, user_b])
    db_session.commit()

    token_a = AuthService._issue_tokens(db_session, user_a)[1]
    token_b = AuthService._issue_tokens(db_session, user_b)[1]
    shared_guest_session = client.post("/api/sessions").json()["token"]

    doc = client.post(
        "/api/documents/upload",
        headers={"Authorization": f"Bearer {token_a}", "X-Customer-Session": shared_guest_session},
        files={"file": ("priv.pdf", create_sample_pdf(1), "application/pdf")},
    ).json()["documentId"]

    order_id = client.post(
        "/api/orders",
        headers={"Authorization": f"Bearer {token_a}", "X-Customer-Session": shared_guest_session},
        json={"documentId": doc, "printServerId": test_print_server.id},
    ).json()["id"]

    # Student B logging in on the same shared browser must not inherit Student A's personal order.
    res = client.get(
        f"/api/orders/{order_id}",
        headers={"Authorization": f"Bearer {token_b}", "X-Customer-Session": shared_guest_session},
    )
    assert res.status_code == 404
    headers = {"Authorization": f"Bearer {token_b}", "X-Customer-Session": shared_guest_session}
    active = client.get("/api/orders/active", headers=headers)
    assert active.status_code == 200
    assert active.json()["order"] is None
    listed = client.get("/api/orders", headers=headers)
    assert listed.status_code == 200
    assert all(item["id"] != order_id for item in listed.json())


def test_orders_my_rejects_guest_session_and_customer_access_rejects_expired_admin(client, db_session):
    sign_out(client)
    assert client.get("/api/orders/my").status_code == 401

    admin = User(email="expired_adm@example.com", role=UserRole.ADMIN, is_active=True)
    db_session.add(admin)
    db_session.commit()

    stale_admin_jwt = create_access_token({
        "sub": str(admin.id),
        "role": "ADMIN",
        "admin_session_exp": int(datetime.now(timezone.utc).timestamp()) - 60,
    })
    res = client.get("/api/orders", headers={"Authorization": f"Bearer {stale_admin_jwt}"})
    assert res.status_code == 401


def test_upload_rate_limit_blocks_excessive_uploads(client):
    pdf = create_sample_pdf(1)
    for _ in range(60):
        r = client.post("/api/documents/upload", files={"file": ("ok.pdf", pdf, "application/pdf")})
        assert r.status_code == 201
    blocked = client.post("/api/documents/upload", files={"file": ("ok.pdf", pdf, "application/pdf")})
    assert blocked.status_code == 429
    assert blocked.json()["error"] == "RATE_LIMIT_EXCEEDED"
