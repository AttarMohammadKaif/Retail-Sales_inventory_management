"""Business operations. Every multi-step write runs inside ONE transaction."""
import time
from collections import defaultdict

import mysql.connector

from .db import connect, transaction

ER_LOCK_DEADLOCK = 1213
ER_SIGNAL_EXCEPTION = 1644          # raised by our triggers via SIGNAL
ER_CHECK_CONSTRAINT_VIOLATED = 3819


class InventoryError(Exception):
    pass


class InsufficientStockError(InventoryError):
    pass


def _merge_items(items):
    """Combine duplicate products and sort by id: a consistent lock order avoids deadlocks."""
    merged = defaultdict(int)
    for product_id, qty in items:
        if qty <= 0:
            raise ValueError(f"Quantity must be positive (product {product_id})")
        merged[int(product_id)] += int(qty)
    return sorted(merged.items())


def _translate(err: mysql.connector.Error):
    msg = getattr(err, "msg", str(err))
    if err.errno == ER_SIGNAL_EXCEPTION and "Insufficient stock" in msg:
        return InsufficientStockError(msg)
    if err.errno == ER_CHECK_CONSTRAINT_VIOLATED and "chk_inventory_qty" in msg:
        return InsufficientStockError("Stock would become negative")
    if err.errno == ER_SIGNAL_EXCEPTION:
        return InventoryError(msg)
    return None


def place_order(customer_id: int, items, retries: int = 3) -> dict:
    """
    Create an order for `items` = [(product_id, qty), ...].
    Atomic: if any line fails (unknown product, not enough stock, ...) the whole
    order - including lines already inserted - is rolled back.
    Triggers do the stock decrement, audit log and order total.
    """
    lines = _merge_items(items)
    if not lines:
        raise ValueError("An order needs at least one item")

    for attempt in range(1, retries + 1):
        try:
            with transaction() as conn:
                cur = conn.cursor(dictionary=True)
                cur.execute("SELECT 1 FROM customers WHERE customer_id = %s", (customer_id,))
                if cur.fetchone() is None:
                    raise ValueError(f"Customer {customer_id} not found")

                cur.execute("INSERT INTO orders (customer_id, status) VALUES (%s, 'PENDING')",
                            (customer_id,))
                order_id = cur.lastrowid

                for product_id, qty in lines:
                    cur.execute("SELECT unit_price FROM products "
                                "WHERE product_id = %s AND is_active = 1", (product_id,))
                    row = cur.fetchone()
                    if row is None:
                        raise ValueError(f"Product {product_id} not found or inactive")
                    cur.execute(
                        "INSERT INTO order_items (order_id, product_id, quantity, unit_price) "
                        "VALUES (%s, %s, %s, %s)",
                        (order_id, product_id, qty, row["unit_price"]))

                cur.execute("UPDATE orders SET status = 'COMPLETED' WHERE order_id = %s", (order_id,))
                cur.execute("SELECT total_amount FROM orders WHERE order_id = %s", (order_id,))
                total = cur.fetchone()["total_amount"]
            return {"order_id": order_id, "customer_id": customer_id,
                    "lines": len(lines), "total_amount": total}
        except mysql.connector.Error as err:
            if err.errno == ER_LOCK_DEADLOCK and attempt < retries:
                time.sleep(0.1 * attempt)       # InnoDB picked us as the victim: retry
                continue
            translated = _translate(err)
            if translated:
                raise translated from err
            raise


def cancel_order(order_id: int) -> None:
    """Cancel an order; the orders trigger returns the stock and logs the movement."""
    with transaction() as conn:
        cur = conn.cursor(dictionary=True)
        cur.execute("SELECT status FROM orders WHERE order_id = %s FOR UPDATE", (order_id,))
        row = cur.fetchone()
        if row is None:
            raise ValueError(f"Order {order_id} not found")
        if row["status"] == "CANCELLED":
            raise InventoryError(f"Order {order_id} is already cancelled")
        cur.execute("UPDATE orders SET status = 'CANCELLED' WHERE order_id = %s", (order_id,))


def restock_product(product_id: int, quantity: int) -> int:
    """Receive stock from a supplier. Returns the new quantity on hand."""
    if quantity <= 0:
        raise ValueError("Restock quantity must be positive")
    with transaction() as conn:
        cur = conn.cursor(dictionary=True)
        cur.execute("UPDATE inventory SET quantity_on_hand = quantity_on_hand + %s "
                    "WHERE product_id = %s", (quantity, product_id))
        if cur.rowcount == 0:
            raise ValueError(f"Product {product_id} not found")
        cur.execute("INSERT INTO stock_movements (product_id, change_qty, reason) "
                    "VALUES (%s, %s, 'RESTOCK')", (product_id, quantity))
        cur.execute("SELECT quantity_on_hand FROM inventory WHERE product_id = %s", (product_id,))
        return cur.fetchone()["quantity_on_hand"]


def add_customer(first_name, last_name, email, phone=None, city=None) -> int:
    with transaction() as conn:
        cur = conn.cursor()
        cur.execute("INSERT INTO customers (first_name, last_name, email, phone, city) "
                    "VALUES (%s, %s, %s, %s, %s)", (first_name, last_name, email, phone, city))
        return cur.lastrowid


def add_product(sku, name, category_id, supplier_id, unit_price, cost_price,
                initial_stock=0, reorder_level=10) -> int:
    """Product + its inventory row are created together or not at all."""
    with transaction() as conn:
        cur = conn.cursor()
        cur.execute("INSERT INTO products (sku, name, category_id, supplier_id, unit_price, cost_price) "
                    "VALUES (%s, %s, %s, %s, %s, %s)",
                    (sku, name, category_id, supplier_id, unit_price, cost_price))
        product_id = cur.lastrowid
        cur.execute("INSERT INTO inventory (product_id, quantity_on_hand, reorder_level) "
                    "VALUES (%s, %s, %s)", (product_id, initial_stock, reorder_level))
        return product_id


def get_low_stock() -> list[dict]:
    conn = connect()
    try:
        cur = conn.cursor(dictionary=True)
        cur.execute("SELECT * FROM v_low_stock_products ORDER BY shortfall DESC")
        return cur.fetchall()
    finally:
        conn.close()
