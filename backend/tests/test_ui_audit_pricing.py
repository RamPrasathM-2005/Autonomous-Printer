from app.config.settings import settings
from app.api.routes.print_servers import public_pricing
from app.services.pricing_service import pricing_service


def test_public_rates_match_order_pricing(monkeypatch, db_session):
    monkeypatch.setattr(settings, "PER_PAGE_RATE", 3.25)
    monkeypatch.setattr(settings, "BASE_FEE", 4.0)
    rates = public_pricing(db_session)
    assert rates == {"per_page_rate": 3.25, "color_rate": 10.0, "base_fee": 4.0}
    for color in (True, False):
        rate = rates["color_rate" if color else "per_page_rate"]
        assert pricing_service.calculate_price(3, 2, color) == round(6 * rate + rates["base_fee"], 2)


def test_saved_admin_prices_reach_new_gateway_orders(client, db_session, test_print_server, gateway):
    from app.config.security import hash_password
    from app.db.models.platform_setting import PlatformSetting
    from app.db.models.print_server import PrintServerStatus
    from app.db.models.user import User, UserRole
    from tests.conftest import create_sample_pdf

    credentials = {"email": "pricing@example.invalid", "password": "PricingFixture123!"}
    db_session.add(User(email=credentials["email"], role=UserRole.ADMIN, is_active=True,
                        password_hash=hash_password(credentials["password"])))
    db_session.commit()
    login = client.post("/api/auth/admin/login", json=credentials)
    assert login.status_code == 200
    headers = {"Authorization": "Bearer " + login.json()["access_token"]}

    def save(**prices):
        response = client.patch("/api/admin/settings", headers=headers, json=prices)
        assert response.status_code == 200, response.text
        return response.json()

    def document(filename, pages):
        response = client.post("/api/documents/upload", files={
            "file": (filename, create_sample_pdf(pages), "application/pdf")})
        assert response.status_code == 201, response.text
        return response.json()["documentId"]

    def order(items, rupees):
        response = client.post("/api/orders", json={"printServerId": test_print_server.id, "items": items})
        assert response.status_code == 201, response.text
        assert response.json()["amount"] == rupees
        return response.json()["id"]

    def assert_payment(order_id, paise):
        response = client.post("/api/payments/create", json={"orderId": order_id})
        assert response.status_code == 201, response.text
        payment = response.json()
        assert payment["amountPaise"] == paise
        sent = gateway.orders[payment["razorpayOrderId"]]
        assert (sent["amount"], sent["currency"]) == (paise, "INR")

    from app.db.models.printer import Printer
    db_session.query(Printer).order_by(Printer.id).first().supports_color = True
    db_session.commit()
    save(per_page_rate=2, color_page_rate=10, base_fee=0)
    mono = {"document_id": document("mono.pdf", 3), "settings": {"copies": 2}}
    colour = {"document_id": document("colour.pdf", 1), "settings": {"colour": True}}
    existing = order([colour], 10)
    test_print_server.status = PrintServerStatus.OFFLINE
    db_session.commit()
    save(per_page_rate=1, color_page_rate=1)
    db_session.expire_all()
    assert db_session.get(PlatformSetting, "COLOR_PAGE_RATE").value == 1
    assert client.get("/api/print-servers/pricing").json() == {
        "per_page_rate": 1, "color_rate": 1, "base_fee": 0}
    assert client.get("/api/admin/settings", headers=headers).json()["color_page_rate"] == 1
    blocked = client.post("/api/payments/create", json={"orderId": existing})
    assert blocked.status_code == 409 and blocked.json()["error"] == "PRINTER_UNAVAILABLE"
    assert not gateway.orders
    test_print_server.status = PrintServerStatus.ONLINE
    db_session.commit()
    assert_payment(existing, 1000)
    assert_payment(order([colour], 1), 100)
    assert_payment(order([mono], 6), 600)
    save(color_page_rate=3.75, base_fee=0.50)
    # Colour and black and white are paid as separate orders.
    mixed = client.post("/api/orders", json={"printServerId": test_print_server.id, "items": [mono, colour]})
    assert mixed.json()["error"] == "MIXED_COLOUR"
    assert_payment(order([mono], 6.5), 650)
    assert_payment(order([colour], 4.25), 425)
    # Older admin clients send only the monochrome field.
    assert save(per_page_rate=1.25)["color_page_rate"] == 3.75
    assert client.patch("/api/admin/settings", headers=headers, json={"color_page_rate": -1}).status_code == 422
    assert client.get("/api/print-servers/pricing").json()["color_rate"] == 3.75
