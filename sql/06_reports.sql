-- =====================================================================
-- ANALYTICAL REPORTS  (joins, subqueries, window functions, CTEs)
-- Format: "-- name:" starts a report, "-- title:" is its heading.
-- Parsed by app/reports.py - can also be run directly in MySQL Workbench.
-- Revenue reports only count COMPLETED orders.
-- =====================================================================

-- name: order_details
-- title: [JOIN] Latest order lines with customer and product (4-table join)
SELECT o.order_id, DATE(o.order_date) AS order_date,
       CONCAT(c.first_name, ' ', c.last_name) AS customer,
       p.name AS product, oi.quantity, oi.unit_price,
       oi.quantity * oi.unit_price AS line_total, o.status
FROM orders o
JOIN customers   c  ON c.customer_id = o.customer_id
JOIN order_items oi ON oi.order_id   = o.order_id
JOIN products    p  ON p.product_id  = oi.product_id
ORDER BY o.order_date DESC, o.order_id, p.name
LIMIT 15;

-- name: stock_status
-- title: [JOIN] Stock position by product with supplier and stock value
SELECT p.sku, p.name AS product, c.name AS category, s.name AS supplier,
       i.quantity_on_hand, i.reorder_level,
       IF(i.low_stock_flag = 1, 'LOW', 'ok') AS stock_state,
       i.quantity_on_hand * p.cost_price AS stock_value_at_cost
FROM products p
JOIN inventory  i ON i.product_id  = p.product_id
JOIN categories c ON c.category_id = p.category_id
JOIN suppliers  s ON s.supplier_id = p.supplier_id
ORDER BY i.low_stock_flag DESC, stock_value_at_cost DESC;

-- name: revenue_by_category
-- title: [JOIN + GROUP BY + HAVING] Revenue and gross profit by category
SELECT c.name AS category,
       COUNT(DISTINCT o.order_id) AS orders,
       SUM(oi.quantity) AS units_sold,
       SUM(oi.quantity * oi.unit_price) AS revenue,
       SUM(oi.quantity * (oi.unit_price - p.cost_price)) AS gross_profit
FROM order_items oi
JOIN orders     o ON o.order_id    = oi.order_id AND o.status = 'COMPLETED'
JOIN products   p ON p.product_id  = oi.product_id
JOIN categories c ON c.category_id = p.category_id
GROUP BY c.category_id, c.name
HAVING SUM(oi.quantity * oi.unit_price) > 0
ORDER BY revenue DESC;

-- name: revenue_by_supplier
-- title: [JOIN] Which suppliers' products generate the most revenue
SELECT s.name AS supplier, COUNT(DISTINCT p.product_id) AS products_sold,
       SUM(oi.quantity) AS units_sold,
       SUM(oi.quantity * oi.unit_price) AS revenue
FROM suppliers s
JOIN products    p  ON p.supplier_id = s.supplier_id
JOIN order_items oi ON oi.product_id = p.product_id
JOIN orders      o  ON o.order_id = oi.order_id AND o.status = 'COMPLETED'
GROUP BY s.supplier_id, s.name
ORDER BY revenue DESC;

-- name: customers_above_average
-- title: [SUBQUERY] Customers who spent more than the average customer
SELECT c.customer_id, CONCAT(c.first_name, ' ', c.last_name) AS customer,
       COUNT(*) AS orders, SUM(o.total_amount) AS total_spent
FROM customers c
JOIN orders o ON o.customer_id = c.customer_id AND o.status = 'COMPLETED'
GROUP BY c.customer_id, c.first_name, c.last_name
HAVING SUM(o.total_amount) > (
        SELECT AVG(t.spent)
        FROM (SELECT SUM(total_amount) AS spent
              FROM orders WHERE status = 'COMPLETED'
              GROUP BY customer_id) AS t)
ORDER BY total_spent DESC;

-- name: unsold_products
-- title: [SUBQUERY - NOT EXISTS] Products that have never been sold
SELECT p.sku, p.name, p.unit_price, i.quantity_on_hand
FROM products p
JOIN inventory i ON i.product_id = p.product_id
WHERE NOT EXISTS (
        SELECT 1
        FROM order_items oi
        JOIN orders o ON o.order_id = oi.order_id AND o.status = 'COMPLETED'
        WHERE oi.product_id = p.product_id);

-- name: inactive_customers
-- title: [SUBQUERY - NOT IN] Customers who have never placed a completed order
SELECT customer_id, CONCAT(first_name, ' ', last_name) AS customer, city, created_at
FROM customers
WHERE customer_id NOT IN (SELECT customer_id FROM orders WHERE status = 'COMPLETED');

-- name: premium_priced_products
-- title: [CORRELATED SUBQUERY] Products priced above their category average
SELECT p.sku, p.name, p.unit_price,
       (SELECT ROUND(AVG(p2.unit_price), 2) FROM products p2
         WHERE p2.category_id = p.category_id) AS category_avg_price
FROM products p
WHERE p.unit_price > (SELECT AVG(p2.unit_price) FROM products p2
                       WHERE p2.category_id = p.category_id)
ORDER BY p.category_id, p.unit_price DESC;

-- name: product_rank_in_category
-- title: [WINDOW] RANK() and share of revenue within each category
WITH product_sales AS (
    SELECT p.product_id, p.name AS product, c.name AS category,
           SUM(oi.quantity * oi.unit_price) AS revenue
    FROM products p
    JOIN categories  c  ON c.category_id = p.category_id
    JOIN order_items oi ON oi.product_id = p.product_id
    JOIN orders      o  ON o.order_id = oi.order_id AND o.status = 'COMPLETED'
    GROUP BY p.product_id, p.name, c.name
)
SELECT category, product, revenue,
       RANK() OVER (PARTITION BY category ORDER BY revenue DESC) AS rank_in_category,
       ROUND(100 * revenue / SUM(revenue) OVER (PARTITION BY category), 1) AS pct_of_category
FROM product_sales
ORDER BY category, rank_in_category;

-- name: monthly_revenue_trend
-- title: [WINDOW] Monthly revenue: running total, LAG growth, 3-month moving average
WITH monthly AS (
    SELECT DATE_FORMAT(order_date, '%Y-%m') AS sales_month,
           COUNT(*) AS orders, SUM(total_amount) AS revenue
    FROM orders
    WHERE status = 'COMPLETED'
    GROUP BY DATE_FORMAT(order_date, '%Y-%m')
)
SELECT sales_month, orders, revenue,
       SUM(revenue) OVER (ORDER BY sales_month) AS running_revenue,
       LAG(revenue) OVER (ORDER BY sales_month) AS prev_month,
       ROUND(100 * (revenue - LAG(revenue) OVER (ORDER BY sales_month))
                 / LAG(revenue) OVER (ORDER BY sales_month), 1) AS mom_growth_pct,
       ROUND(AVG(revenue) OVER (ORDER BY sales_month
                                ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2) AS moving_avg_3m
FROM monthly
ORDER BY sales_month;

-- name: customer_segments
-- title: [WINDOW] Customers ranked and split into spend quartiles (NTILE)
WITH spend AS (
    SELECT c.customer_id, CONCAT(c.first_name, ' ', c.last_name) AS customer,
           SUM(o.total_amount) AS total_spent, COUNT(*) AS orders
    FROM customers c
    JOIN orders o ON o.customer_id = c.customer_id AND o.status = 'COMPLETED'
    GROUP BY c.customer_id, c.first_name, c.last_name
)
SELECT customer, orders, total_spent,
       DENSE_RANK() OVER (ORDER BY total_spent DESC) AS spend_rank,
       NTILE(4)     OVER (ORDER BY total_spent DESC) AS spend_quartile
FROM spend
ORDER BY spend_rank;

-- name: best_seller_per_month
-- title: [WINDOW] Top product of each month (ROW_NUMBER + filter)
WITH month_product AS (
    SELECT DATE_FORMAT(o.order_date, '%Y-%m') AS sales_month,
           p.name AS product, SUM(oi.quantity * oi.unit_price) AS revenue
    FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN products    p  ON p.product_id = oi.product_id
    WHERE o.status = 'COMPLETED'
    GROUP BY DATE_FORMAT(o.order_date, '%Y-%m'), p.product_id, p.name
), ranked AS (
    SELECT sales_month, product, revenue,
           ROW_NUMBER() OVER (PARTITION BY sales_month ORDER BY revenue DESC) AS rn
    FROM month_product
)
SELECT sales_month, product, revenue FROM ranked WHERE rn = 1 ORDER BY sales_month;

-- name: reorder_suggestions
-- title: [CTE + SUBQUERY] Sales velocity, days of cover and suggested reorder quantity
WITH recent AS (
    SELECT oi.product_id, SUM(oi.quantity) AS units_90d
    FROM order_items oi
    JOIN orders o ON o.order_id = oi.order_id AND o.status = 'COMPLETED'
    WHERE o.order_date >= (SELECT MAX(order_date) FROM orders) - INTERVAL 90 DAY
    GROUP BY oi.product_id
)
SELECT p.sku, p.name AS product, i.quantity_on_hand, i.reorder_level,
       COALESCE(r.units_90d, 0) AS units_sold_90d,
       ROUND(COALESCE(r.units_90d, 0) / 90, 2) AS avg_daily_sales,
       CASE WHEN COALESCE(r.units_90d, 0) = 0 THEN NULL
            ELSE ROUND(i.quantity_on_hand / (r.units_90d / 90), 0) END AS days_of_cover,
       GREATEST(CEILING(COALESCE(r.units_90d, 0) / 90 * 30)
                + i.reorder_level - i.quantity_on_hand, 0) AS suggested_order_qty,
       s.name AS supplier
FROM products p
JOIN inventory i ON i.product_id  = p.product_id
JOIN suppliers s ON s.supplier_id = p.supplier_id
LEFT JOIN recent r ON r.product_id = p.product_id
WHERE p.is_active = 1
ORDER BY days_of_cover IS NULL, days_of_cover;

-- name: open_low_stock_alerts
-- title: [JOIN] Open low-stock alerts raised by triggers
SELECT a.alert_id, p.sku, p.name AS product, a.quantity_at_alert,
       a.reorder_level, a.created_at
FROM low_stock_alerts a
JOIN products p ON p.product_id = a.product_id
WHERE a.resolved_at IS NULL
ORDER BY a.created_at DESC, a.alert_id DESC;

-- name: recent_stock_movements
-- title: [JOIN] Latest stock movements (audit trail written by triggers)
SELECT m.movement_id, p.sku, p.name AS product, m.change_qty, m.reason,
       m.order_id, m.created_at
FROM stock_movements m
JOIN products p ON p.product_id = m.product_id
ORDER BY m.movement_id DESC
LIMIT 15;
