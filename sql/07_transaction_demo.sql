-- =====================================================================
-- TRANSACTION DEMO  (run in MySQL Workbench / mysql CLI, line by line)
-- =====================================================================

-- 1) Successful multi-item order: all-or-nothing
START TRANSACTION;
INSERT INTO orders (customer_id, status) VALUES (1, 'PENDING');
SET @oid = LAST_INSERT_ID();
INSERT INTO order_items (order_id, product_id, quantity, unit_price) VALUES (@oid, 1, 2, 799.00);
INSERT INTO order_items (order_id, product_id, quantity, unit_price) VALUES (@oid, 12, 3, 199.00);
UPDATE orders SET status = 'COMPLETED' WHERE order_id = @oid;
SELECT * FROM v_order_summary WHERE order_id = @oid;
COMMIT;

-- 2) Failing order: second line asks for more stock than exists.
--    The trigger raises an error; ROLLBACK undoes the first line too.
START TRANSACTION;
INSERT INTO orders (customer_id, status) VALUES (2, 'PENDING');
SET @oid = LAST_INSERT_ID();
INSERT INTO order_items (order_id, product_id, quantity, unit_price) VALUES (@oid, 1, 1, 799.00);
INSERT INTO order_items (order_id, product_id, quantity, unit_price) VALUES (@oid, 13, 9999, 699.00);  -- ERROR 1644
ROLLBACK;
SELECT quantity_on_hand FROM inventory WHERE product_id = 1;   -- unchanged by the failed order

-- 3) Cancel an order -> stock is returned by trigger
UPDATE orders SET status = 'CANCELLED' WHERE order_id = 1;
SELECT * FROM stock_movements WHERE order_id = 1;
