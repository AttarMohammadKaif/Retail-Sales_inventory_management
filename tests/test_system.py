"""
Integration tests - they need a running MySQL 8 server (see .env / env vars).
A throw-away database `retail_test` is created and dropped automatically.
"""
import os
from decimal import Decimal

import mysql.connector
import pytest

os.environ["DB_NAME"] = "retail_test"

from app import db, services  # noqa: E402


@pytest.fixture(scope="module", autouse=True)
def database():
    try:
        db.init_database(seed=True)
    except mysql.connector.Error as exc:
        pytest.skip(f"MySQL not available: {exc}")
    yield
    db.drop_database()


def q(sql, params=()):
    conn = db.connect()
    try:
        cur = conn.cursor(dictionary=True)
        cur.execute(sql, params)
        return cur.fetchall()
    finally:
        conn.close()


def stock(pid):
    return q("SELECT quantity_on_hand AS n FROM inventory WHERE product_id=%s", (pid,))[0]["n"]


def test_seed_loaded_and_stock_derived_from_orders():
    assert q("SELECT COUNT(*) n FROM products")[0]["n"] == 13
    # product 3: 25 initial - (4+5+6+4) sold = 6, below reorder level 8
    assert stock(3) == 6
    assert q("SELECT low_stock_flag f FROM inventory WHERE product_id=3")[0]["f"] == 1
    # order 16 was cancelled -> its stock came back (product 4: 120 - 3 - 4 = 113)
    assert stock(4) == 113


def test_place_order_updates_stock_total_and_audit_log():
    before = stock(1)
    res = services.place_order(1, [(1, 2)])
    assert stock(1) == before - 2
    assert res["total_amount"] == Decimal("1598.00")
    mv = q("SELECT change_qty, reason FROM stock_movements WHERE order_id=%s", (res["order_id"],))
    assert mv == [{"change_qty": -2, "reason": "SALE"}]


def test_insufficient_stock_rolls_back_whole_order():
    orders_before = q("SELECT COUNT(*) n FROM orders")[0]["n"]
    stock1 = stock(1)
    with pytest.raises(services.InsufficientStockError):
        services.place_order(1, [(1, 1), (13, 9999)])      # 2nd line cannot be filled
    assert q("SELECT COUNT(*) n FROM orders")[0]["n"] == orders_before
    assert stock(1) == stock1                              # first line rolled back too


def test_low_stock_flag_alert_and_resolution():
    services.place_order(2, [(13, 16)])                    # 20 -> 4, reorder level 5
    assert q("SELECT low_stock_flag f FROM inventory WHERE product_id=13")[0]["f"] == 1
    open_alerts = q("SELECT COUNT(*) n FROM low_stock_alerts "
                    "WHERE product_id=13 AND resolved_at IS NULL")[0]["n"]
    assert open_alerts == 1
    assert any(r["product_id"] == 13 for r in services.get_low_stock())

    services.restock_product(13, 50)
    assert q("SELECT low_stock_flag f FROM inventory WHERE product_id=13")[0]["f"] == 0
    assert q("SELECT COUNT(*) n FROM low_stock_alerts "
             "WHERE product_id=13 AND resolved_at IS NULL")[0]["n"] == 0


def test_cancel_returns_stock_and_cannot_be_reopened():
    before = stock(2)
    res = services.place_order(3, [(2, 3)])
    assert stock(2) == before - 3
    services.cancel_order(res["order_id"])
    assert stock(2) == before
    with pytest.raises(services.InventoryError):
        services.cancel_order(res["order_id"])             # already cancelled
    with pytest.raises(mysql.connector.Error):             # trigger blocks re-opening
        conn = db.connect()
        conn.cursor().execute("UPDATE orders SET status='PENDING' WHERE order_id=%s",
                              (res["order_id"],))


def test_constraints_reject_bad_data():
    with pytest.raises(mysql.connector.Error):             # price below cost
        services.add_product("BAD-1", "Bad", 1, 1, unit_price=10, cost_price=50)
    with pytest.raises(mysql.connector.Error):             # duplicate e-mail
        services.add_customer("A", "B", "aarav.sharma@example.com")
    with pytest.raises(mysql.connector.Error):             # malformed e-mail
        services.add_customer("A", "B", "not-an-email")
    with pytest.raises(mysql.connector.Error):             # FK: unknown supplier
        services.add_product("BAD-2", "Bad", 1, 999, 100, 50)


def test_add_product_creates_inventory_row_atomically():
    pid = services.add_product("NEW-1", "New Item", 1, 1, 100, 60, initial_stock=3, reorder_level=5)
    row = q("SELECT quantity_on_hand q, low_stock_flag f FROM inventory WHERE product_id=%s", (pid,))[0]
    assert row == {"q": 3, "f": 1}                          # 3 <= 5 -> flagged on insert


def test_reports_all_run():
    from app import reports
    for key in reports.load_reports():
        title, rows = reports.run_report(key)
        assert isinstance(rows, list), key
    first_month = reports.run_report("monthly_revenue_trend")[1][0]
    assert first_month["sales_month"] == "2026-06" and first_month["mom_growth_pct"] is None
