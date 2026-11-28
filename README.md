# Retail Sales & Inventory Management System

A complete **Python + MySQL** project: normalised schema with integrity constraints, trigger-driven
stock control, transactional order processing, analytical SQL (joins, subqueries, window functions)
and indexes backed by a reproducible benchmark.

| Resume bullet | Where it lives |
|---|---|
| Normalised schema (customers, orders, products, inventory, suppliers) with constraints | `sql/01_schema.sql` |
| Triggers that auto-update stock and flag low inventory | `sql/02_triggers.sql` |
| Transactions for consistent order processing | `app/services.py` (`place_order`, `cancel_order`, `restock_product`), `sql/07_transaction_demo.sql` |
| Join / subquery / window-function reports | `sql/06_reports.sql` (15 reports) |
| Indexes to speed up queries | `sql/03_indexes.sql`, `app/benchmark.py` |

## Requirements
* **MySQL 8.0.16+** (CHECK constraints are only enforced from 8.0.16; window functions/CTEs need 8.0)
* Python 3.10+

## Quick start
```bash
pip install -r requirements.txt
cp .env.example .env          # put your MySQL user / password in it

python main.py init           # creates DB, tables, triggers, indexes, views + sample data
python main.py report list    # see all reports
python main.py report all     # run every report
python main.py low-stock

python main.py order --customer 1 --item 1:2 --item 12:5     # PRODUCT_ID:QTY, repeatable
python main.py order --customer 1 --item 3:100               # fails: insufficient stock, nothing saved
python main.py cancel 18                                     # stock returns automatically
python main.py restock --product 3 --qty 40                  # clears the low-stock alert

python main.py benchmark --orders 50000    # before/after index timings
pytest                                     # integration tests (creates & drops `retail_test`)
```
You can also run the SQL by hand: `mysql -u root -p < sql/00_create_database.sql` then
`source` files `01` … `05` in order inside the `retail_db` database.

## Project layout
```
retail_inventory/
├── main.py                 CLI (init, order, cancel, restock, report, low-stock, benchmark)
├── app/
│   ├── config.py           env-based settings
│   ├── db.py               connections, transaction() context manager, DELIMITER-aware SQL runner
│   ├── services.py         business logic (transactions, retry on deadlock, error translation)
│   ├── reports.py          loads named reports from sql/06_reports.sql
│   └── benchmark.py        index speed-up measurement on synthetic data
├── sql/
│   ├── 01_schema.sql   02_triggers.sql   03_indexes.sql   04_views.sql
│   ├── 05_seed_data.sql   06_reports.sql   07_transaction_demo.sql
└── tests/test_system.py
```

## Data model
```mermaid
erDiagram
    SUPPLIERS  ||--o{ PRODUCTS : supplies
    CATEGORIES ||--o{ PRODUCTS : groups
    PRODUCTS   ||--|| INVENTORY : "stock of"
    CUSTOMERS  ||--o{ ORDERS : places
    ORDERS     ||--|{ ORDER_ITEMS : contains
    PRODUCTS   ||--o{ ORDER_ITEMS : "sold as"
    PRODUCTS   ||--o{ STOCK_MOVEMENTS : "audit trail"
    ORDERS     |o--o{ STOCK_MOVEMENTS : causes
    PRODUCTS   ||--o{ LOW_STOCK_ALERTS : triggers
```
**Normalisation (3NF):** supplier and category data live in their own tables; stock is separated from the
product catalogue (1:1) because it changes constantly; orders are split into header + line items.
`order_items.unit_price` is deliberately a *snapshot* of the price at sale time so history is not rewritten
when prices change.

**Integrity constraints:** PK/FK everywhere (`RESTRICT` for business data, `CASCADE` only for owned rows),
`UNIQUE` (sku, e-mail, one line per product per order), `CHECK` (qty > 0, stock ≥ 0, price ≥ cost,
valid e-mail shape), `ENUM` order status, `NOT NULL` on required columns.

## Triggers
| Trigger | Event | What it does |
|---|---|---|
| `trg_inventory_bi / bu` | BEFORE INSERT/UPDATE `inventory` | sets `low_stock_flag = (qty <= reorder_level)` |
| `trg_inventory_ai` | AFTER INSERT `inventory` | logs `INITIAL` movement; raises alert if already low |
| `trg_inventory_au` | AFTER UPDATE `inventory` | opens an alert when stock **crosses below** reorder level, resolves it when replenished |
| `trg_order_items_bi` | BEFORE INSERT `order_items` | locks the inventory row (`FOR UPDATE`), rejects the line with `SIGNAL` if stock is insufficient or the order is cancelled |
| `trg_order_items_ai` | AFTER INSERT `order_items` | decrements stock, writes `SALE` movement, adds to `orders.total_amount` |
| `trg_orders_bu` | BEFORE UPDATE `orders` | forbids re-opening a cancelled order |
| `trg_orders_au` | AFTER UPDATE `orders` | on cancellation returns stock and writes `CANCEL_RETURN` movements |

## Transactions
`place_order()` opens one transaction: insert the order → insert every line (triggers validate and
decrement stock) → mark `COMPLETED` → `COMMIT`. Any failure (unknown product, insufficient stock, constraint
violation) triggers `ROLLBACK`, so partial orders and half-decremented stock can never exist.
Details worth mentioning in an interview:
* lines are sorted by product id → consistent lock order → fewer deadlocks, plus an automatic retry on error 1213;
* the trigger takes a row lock with `SELECT … FOR UPDATE`, and the `CHECK (quantity_on_hand >= 0)` is a second safety net against overselling under concurrency;
* triggers run inside the caller's transaction, so their writes roll back together with it.

## Reports (`sql/06_reports.sql`)
* **Joins:** `order_details` (4 tables), `stock_status`, `revenue_by_category` (GROUP BY/HAVING), `revenue_by_supplier`, `open_low_stock_alerts`, `recent_stock_movements`
* **Subqueries:** `customers_above_average` (scalar subquery in HAVING), `unsold_products` (NOT EXISTS), `inactive_customers` (NOT IN), `premium_priced_products` (correlated)
* **Window functions / CTEs:** `product_rank_in_category` (RANK, SUM OVER PARTITION), `monthly_revenue_trend` (running total, LAG, moving average), `customer_segments` (DENSE_RANK, NTILE), `best_seller_per_month` (ROW_NUMBER), `reorder_suggestions` (sales velocity, days of cover)

## Indexes
See comments in `sql/03_indexes.sql`. Composite indexes put the equality column first and the range column
second (`(customer_id, order_date)`, `(status, order_date)`); `order_items(product_id, quantity, unit_price)`
is a *covering* index for sales aggregation; `inventory(low_stock_flag, …)` makes the low-stock list instant.
Run `python main.py benchmark` to see full table scans turn into `ref`/`range` lookups and the timing drop;
use `EXPLAIN` on any report to inspect the plan yourself.

## Ideas to extend
Purchase orders & goods receipt, returns/partial refunds, user roles with `GRANT`s, a Flask/FastAPI layer,
table partitioning of `orders` by month, scheduled `EVENT` to e-mail the low-stock list.
