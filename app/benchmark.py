"""
Index benchmark: builds throw-away tables with synthetic data, times typical
queries WITHOUT secondary indexes, adds the indexes, then times them again.
Uses its own bench_* tables (no triggers) so your real data is untouched.
"""
import random
import time
from datetime import datetime, timedelta

from tabulate import tabulate

from .db import connect

QUERIES = {
    "customer history (customer + date range)":
        "SELECT COUNT(*), SUM(total_amount) FROM bench_orders "
        "WHERE customer_id = 777 AND order_date >= '2026-01-01'",
    "revenue by product for one month (join + range)":
        "SELECT i.product_id, SUM(i.quantity * i.unit_price) AS rev "
        "FROM bench_orders o JOIN bench_items i ON i.order_id = o.order_id "
        "WHERE o.order_date BETWEEN '2026-03-01' AND '2026-03-31 23:59:59' "
        "GROUP BY i.product_id",
    "units sold for one product":
        "SELECT SUM(quantity) FROM bench_items WHERE product_id = 42",
}

INDEXES = [
    "CREATE INDEX b_orders_cust_date ON bench_orders (customer_id, order_date)",
    "CREATE INDEX b_orders_date ON bench_orders (order_date)",
    "CREATE INDEX b_items_order ON bench_items (order_id)",
    "CREATE INDEX b_items_product ON bench_items (product_id, quantity)",
]


def _plan_types(cur, sql):
    cur.execute("EXPLAIN " + sql)
    return ", ".join(f"{r[2]}={r[4]}" for r in cur.fetchall())      # table=access type


def run(n_orders: int = 50_000, items_per_order: int = 3) -> None:
    conn = connect()
    cur = conn.cursor()
    cur.execute("DROP TABLE IF EXISTS bench_items")
    cur.execute("DROP TABLE IF EXISTS bench_orders")
    cur.execute("CREATE TABLE bench_orders (order_id INT PRIMARY KEY, customer_id INT NOT NULL, "
                "order_date DATETIME NOT NULL, status VARCHAR(12) NOT NULL, "
                "total_amount DECIMAL(12,2) NOT NULL) ENGINE=InnoDB")
    cur.execute("CREATE TABLE bench_items (item_id INT AUTO_INCREMENT PRIMARY KEY, order_id INT NOT NULL, "
                "product_id INT NOT NULL, quantity INT NOT NULL, unit_price DECIMAL(10,2) NOT NULL) "
                "ENGINE=InnoDB")

    print(f"Generating {n_orders:,} orders and ~{n_orders * items_per_order:,} items ...")
    rnd, start = random.Random(7), datetime(2025, 1, 1)
    batch = 5000
    for lo in range(1, n_orders + 1, batch):
        hi = min(lo + batch, n_orders + 1)
        orders, items = [], []
        for oid in range(lo, hi):
            d = start + timedelta(minutes=rnd.randint(0, 700 * 24 * 60))
            orders.append((oid, rnd.randint(1, 2000), d, "COMPLETED", 0))
            for pid in rnd.sample(range(1, 201), items_per_order):
                items.append((oid, pid, rnd.randint(1, 5), round(rnd.uniform(50, 3000), 2)))
        cur.executemany("INSERT INTO bench_orders VALUES (%s,%s,%s,%s,%s)", orders)
        cur.executemany("INSERT INTO bench_items (order_id, product_id, quantity, unit_price) "
                        "VALUES (%s,%s,%s,%s)", items)
        conn.commit()

    results = {}
    cur.execute("ANALYZE TABLE bench_orders, bench_items"); cur.fetchall()
    for name, sql in QUERIES.items():
        results[name] = {"before_plan": _plan_types(cur, sql)}
        t = min(_timed(cur, sql) for _ in range(5))
        results[name]["before_ms"] = t

    print("Creating indexes ...")
    for ddl in INDEXES:
        cur.execute(ddl)
    cur.execute("ANALYZE TABLE bench_orders, bench_items"); cur.fetchall()

    rows = []
    for name, sql in QUERIES.items():
        after = min(_timed(cur, sql) for _ in range(5))
        b = results[name]
        rows.append([name, f"{b['before_ms']:.1f}", f"{after:.1f}",
                     f"{b['before_ms'] / max(after, 0.01):.0f}x",
                     b["before_plan"], _plan_types(cur, sql)])
    print(tabulate(rows, headers=["query", "no index (ms)", "indexed (ms)", "speed-up",
                                  "plan before", "plan after"], tablefmt="github"))

    cur.execute("DROP TABLE bench_items")
    cur.execute("DROP TABLE bench_orders")
    conn.commit()
    conn.close()


def _timed(cur, sql):
    t = time.perf_counter()
    cur.execute(sql)
    cur.fetchall()
    return (time.perf_counter() - t) * 1000
