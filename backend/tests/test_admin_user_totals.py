from app.config.security import hash_password
from app.db.models.order import Order, OrderStatus
from app.db.models.user import User, UserRole
from app.services.admin_service import AdminService


def _user(email, active=True):
    return User(email=email, password_hash=hash_password("Pass123!"),
                role=UserRole.USER, is_active=active)


def _order(oid, user, server, status, pages, copies, amount):
    return Order(id=oid, user_id=user.id, document_id="doc_totals", print_server_id=server.id,
                 print_settings={}, total_pages=pages, copies=copies, amount=amount,
                 currency="INR", status=status)


def test_user_list_totals_cover_every_matching_user_not_just_the_page(db_session, test_print_server):
    a, b, c = _user("totals_a@example.com"), _user("totals_b@example.com"), _user("totals_c@example.com", active=False)
    db_session.add_all([a, b, c])
    db_session.commit()
    db_session.add_all([
        _order("ord_tot_1", a, test_print_server, OrderStatus.COMPLETED, 5, 2, 12.50),   # 10 pages, paid
        _order("ord_tot_2", b, test_print_server, OrderStatus.PAID, 4, 1, 6.00),         # paid, not yet printed
        _order("ord_tot_3", c, test_print_server, OrderStatus.COMPLETED, 3, 1, 4.50),    # 3 pages, paid
        _order("ord_tot_4", b, test_print_server, OrderStatus.CREATED, 9, 1, 99.00),     # abandoned: excluded
        _order("ord_tot_5", a, test_print_server, OrderStatus.REFUNDED, 7, 1, 50.00),    # refunded: excluded
    ])
    db_session.commit()

    # One row per page: the summary must still count all three users.
    res = AdminService.get_users(db_session, page=1, limit=1, search="totals_")
    assert len(res.users) == 1
    assert res.total == 3
    assert res.active_total == 2
    assert res.pages_printed_total == 13
    assert res.spent_total == 23.00

    # Filters narrow the totals the same way they narrow the rows.
    active_only = AdminService.get_users(db_session, page=1, limit=1, search="totals_", is_active=True)
    assert active_only.active_total == 2
    assert active_only.pages_printed_total == 10
    assert active_only.spent_total == 18.50
