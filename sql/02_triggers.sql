-- =====================================================================
-- TRIGGERS
--  inventory   : keep low_stock_flag correct, raise / resolve alerts
--  order_items : validate stock, decrement stock, log movement, add to total
--  orders      : forbid re-opening cancelled orders, restock on cancellation
-- =====================================================================
DELIMITER $$

-- ---------------------------- inventory ------------------------------
DROP TRIGGER IF EXISTS trg_inventory_bi$$
CREATE TRIGGER trg_inventory_bi BEFORE INSERT ON inventory FOR EACH ROW
BEGIN
    SET NEW.low_stock_flag = (NEW.quantity_on_hand <= NEW.reorder_level);
END$$

DROP TRIGGER IF EXISTS trg_inventory_bu$$
CREATE TRIGGER trg_inventory_bu BEFORE UPDATE ON inventory FOR EACH ROW
BEGIN
    SET NEW.low_stock_flag = (NEW.quantity_on_hand <= NEW.reorder_level);
END$$

DROP TRIGGER IF EXISTS trg_inventory_ai$$
CREATE TRIGGER trg_inventory_ai AFTER INSERT ON inventory FOR EACH ROW
BEGIN
    IF NEW.quantity_on_hand > 0 THEN
        INSERT INTO stock_movements (product_id, change_qty, reason)
        VALUES (NEW.product_id, NEW.quantity_on_hand, 'INITIAL');
    END IF;
    IF NEW.low_stock_flag = 1 THEN
        INSERT INTO low_stock_alerts (product_id, quantity_at_alert, reorder_level)
        VALUES (NEW.product_id, NEW.quantity_on_hand, NEW.reorder_level);
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_inventory_au$$
CREATE TRIGGER trg_inventory_au AFTER UPDATE ON inventory FOR EACH ROW
BEGIN
    IF NEW.low_stock_flag = 1 AND OLD.low_stock_flag = 0 THEN
        -- crossed below the reorder level -> raise an alert
        INSERT INTO low_stock_alerts (product_id, quantity_at_alert, reorder_level)
        VALUES (NEW.product_id, NEW.quantity_on_hand, NEW.reorder_level);
    ELSEIF NEW.low_stock_flag = 0 AND OLD.low_stock_flag = 1 THEN
        -- replenished -> close open alerts
        UPDATE low_stock_alerts
           SET resolved_at = CURRENT_TIMESTAMP
         WHERE product_id = NEW.product_id AND resolved_at IS NULL;
    END IF;
END$$

-- ---------------------------- order_items ----------------------------
DROP TRIGGER IF EXISTS trg_order_items_bi$$
CREATE TRIGGER trg_order_items_bi BEFORE INSERT ON order_items FOR EACH ROW
BEGIN
    DECLARE v_stock  INT;
    DECLARE v_status VARCHAR(20);

    SELECT status INTO v_status FROM orders WHERE order_id = NEW.order_id;
    IF v_status = 'CANCELLED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'Cannot add items to a cancelled order';
    END IF;

    -- row lock on the inventory row so two buyers cannot both take the last unit
    SELECT quantity_on_hand INTO v_stock
      FROM inventory WHERE product_id = NEW.product_id FOR UPDATE;

    IF v_stock IS NULL THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'No inventory record for product';
    ELSEIF v_stock < NEW.quantity THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = CONCAT(
            'Insufficient stock for product ', NEW.product_id,
            ': requested ', NEW.quantity, ', available ', v_stock);
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_order_items_ai$$
CREATE TRIGGER trg_order_items_ai AFTER INSERT ON order_items FOR EACH ROW
BEGIN
    UPDATE inventory
       SET quantity_on_hand = quantity_on_hand - NEW.quantity
     WHERE product_id = NEW.product_id;

    INSERT INTO stock_movements (product_id, order_id, change_qty, reason)
    VALUES (NEW.product_id, NEW.order_id, -NEW.quantity, 'SALE');

    UPDATE orders
       SET total_amount = total_amount + (NEW.quantity * NEW.unit_price)
     WHERE order_id = NEW.order_id;
END$$

-- ------------------------------ orders -------------------------------
DROP TRIGGER IF EXISTS trg_orders_bu$$
CREATE TRIGGER trg_orders_bu BEFORE UPDATE ON orders FOR EACH ROW
BEGIN
    IF OLD.status = 'CANCELLED' AND NEW.status <> 'CANCELLED' THEN
        SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT = 'A cancelled order cannot be re-opened';
    END IF;
END$$

DROP TRIGGER IF EXISTS trg_orders_au$$
CREATE TRIGGER trg_orders_au AFTER UPDATE ON orders FOR EACH ROW
BEGIN
    IF OLD.status <> 'CANCELLED' AND NEW.status = 'CANCELLED' THEN
        UPDATE inventory i
          JOIN order_items oi ON oi.product_id = i.product_id
           SET i.quantity_on_hand = i.quantity_on_hand + oi.quantity
         WHERE oi.order_id = NEW.order_id;

        INSERT INTO stock_movements (product_id, order_id, change_qty, reason)
        SELECT product_id, order_id, quantity, 'CANCEL_RETURN'
          FROM order_items WHERE order_id = NEW.order_id;
    END IF;
END$$

DELIMITER ;
