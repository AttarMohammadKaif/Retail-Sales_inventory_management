-- =====================================================================
-- INDEXES  (PK / UNIQUE / FK indexes already exist; these are for queries)
-- Verify with:  EXPLAIN <query>;   or   python main.py benchmark
-- =====================================================================

-- Orders by customer + date range (customer history); also serves FK on customer_id
CREATE INDEX idx_orders_customer_date ON orders (customer_id, order_date);
-- Date-range reporting (monthly revenue, last-90-days velocity)
CREATE INDEX idx_orders_status_date   ON orders (status, order_date);
CREATE INDEX idx_orders_date          ON orders (order_date);

-- Product sales aggregation: covering index (no table lookup needed)
CREATE INDEX idx_items_product_cover  ON order_items (product_id, quantity, unit_price);

-- Catalogue browsing / category price comparisons
CREATE INDEX idx_products_category_price ON products (category_id, unit_price);
CREATE INDEX idx_products_supplier       ON products (supplier_id);

-- "Show me low-stock items" without scanning the whole inventory table
CREATE INDEX idx_inventory_low_stock  ON inventory (low_stock_flag, quantity_on_hand);

-- Customer search
CREATE INDEX idx_customers_name       ON customers (last_name, first_name);
CREATE INDEX idx_customers_city       ON customers (city);

-- Audit / alert look-ups
CREATE INDEX idx_movements_product_time ON stock_movements (product_id, created_at);
CREATE INDEX idx_alerts_open            ON low_stock_alerts (product_id, resolved_at);
