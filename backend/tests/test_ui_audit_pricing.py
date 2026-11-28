from app.config.settings import settings
from app.api.routes.print_servers import public_pricing
from app.services.pricing_service import pricing_service


def test_public_rates_match_order_pricing(monkeypatch):
    monkeypatch.setattr(settings, "PER_PAGE_RATE", 3.25)
    monkeypatch.setattr(settings, "BASE_FEE", 4.0)
    rates = public_pricing()
    assert rates == {"per_page_rate": 3.25, "color_rate": 10.0, "base_fee": 4.0}
    for color in (True, False):
        rate = rates["color_rate" if color else "per_page_rate"]
        assert pricing_service.calculate_price(3, 2, color) == round(6 * rate + rates["base_fee"], 2)
