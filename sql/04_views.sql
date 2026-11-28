DROP VIEW IF EXISTS v_low_stock_products;
CREATE VIEW v_low_stock_products AS
SELECT p.product_id, p.sku, p.name AS product, i.quantity_on_hand, i.reorder_level,
       (i.reorder_level - i.quantity_on_hand) AS shortfall,
       s.name AS supplier, s.contact_email AS supplier_email
FROM inventory i
JOIN products  p ON p.product_id  = i.product_id
JOIN suppliers s ON s.supplier_id = p.supplier_id
WHERE i.low_stock_flag = 1 AND p.is_active = 1;

DROP VIEW IF EXISTS v_order_summary;
CREATE VIEW v_order_summary AS
SELECT o.order_id, o.order_date, o.status,
       CONCAT(c.first_name, ' ', c.last_name) AS customer,
       COUNT(oi.order_item_id)  AS line_items,
       COALESCE(SUM(oi.quantity), 0) AS units,
       o.total_amount
FROM orders o
JOIN customers c ON c.customer_id = o.customer_id
LEFT JOIN order_items oi ON oi.order_id = o.order_id
GROUP BY o.order_id, o.order_date, o.status, c.first_name, c.last_name, o.total_amount;
