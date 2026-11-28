-- =====================================================================
-- SEED DATA  (inventory + orders go through the triggers, so stock levels,
-- totals, movements and low-stock alerts are all derived, not hand-typed)
-- =====================================================================
INSERT INTO suppliers (name, contact_email, phone, city) VALUES
 ('TechNova Distributors', 'sales@technova.example.com',  '+91-20-5550-0101', 'Pune'),
 ('FreshMart Wholesale',   'orders@freshmart.example.com','+91-22-5550-0102', 'Mumbai'),
 ('HomeEase Traders',      'hello@homeease.example.com',  '+91-80-5550-0103', 'Bengaluru'),
 ('UrbanThreads Pvt Ltd',  'b2b@urbanthreads.example.com','+91-11-5550-0104', 'Delhi'),
 ('PaperPlus Supplies',    'team@paperplus.example.com',  '+91-44-5550-0105', 'Chennai');

INSERT INTO categories (name) VALUES
 ('Electronics'), ('Groceries'), ('Home & Kitchen'), ('Apparel'), ('Stationery');

INSERT INTO products (sku, name, category_id, supplier_id, unit_price, cost_price) VALUES
 ('EL-1001', 'Wireless Mouse',          1, 1,  799.00,  450.00),
 ('EL-1002', 'USB-C Charger 20W',       1, 1, 1299.00,  800.00),
 ('EL-1003', 'Bluetooth Speaker',       1, 1, 2499.00, 1500.00),
 ('GR-2001', 'Basmati Rice 5kg',        2, 2,  650.00,  480.00),
 ('GR-2002', 'Green Tea (100 bags)',    2, 2,  420.00,  260.00),
 ('GR-2003', 'Olive Oil 1L',            2, 2,  899.00,  620.00),
 ('HK-3001', 'Non-stick Pan',           3, 3, 1199.00,  700.00),
 ('HK-3002', 'Steel Water Bottle',      3, 3,  549.00,  300.00),
 ('AP-4001', 'Cotton T-Shirt',          4, 4,  499.00,  220.00),
 ('AP-4002', 'Denim Jeans',             4, 4, 1799.00,  950.00),
 ('ST-5001', 'A4 Notebook Pack',        5, 5,  249.00,  120.00),
 ('ST-5002', 'Gel Pen Box',             5, 5,  199.00,   90.00),
 ('HK-3003', 'Ceramic Mug Set',         3, 3,  699.00,  380.00);

-- product_id, quantity_on_hand, reorder_level
INSERT INTO inventory (product_id, quantity_on_hand, reorder_level) VALUES
 (1,  60, 15), (2,  40, 10), (3,  25,  8), (4, 120, 30), (5,  80, 20),
 (6,  35, 10), (7,  30, 10), (8,  70, 15), (9, 150, 40), (10, 45, 12),
 (11,200, 50), (12,180, 40), (13, 20,  5);

INSERT INTO customers (first_name, last_name, email, phone, city) VALUES
 ('Aarav',  'Sharma',  'aarav.sharma@example.com',  '9800000001', 'Pune'),
 ('Priya',  'Iyer',    'priya.iyer@example.com',    '9800000002', 'Mumbai'),
 ('Rohan',  'Mehta',   'rohan.mehta@example.com',   '9800000003', 'Pune'),
 ('Sneha',  'Kulkarni','sneha.k@example.com',       '9800000004', 'Nagpur'),
 ('Vikram', 'Singh',   'vikram.singh@example.com',  '9800000005', 'Delhi'),
 ('Ananya', 'Reddy',   'ananya.reddy@example.com',  '9800000006', 'Hyderabad'),
 ('Karan',  'Patel',   'karan.patel@example.com',   '9800000007', 'Ahmedabad'),
 ('Meera',  'Nair',    'meera.nair@example.com',    '9800000008', 'Kochi'),
 ('Isha',   'Verma',   'isha.verma@example.com',    '9800000009', 'Pune');   -- no orders

-- Orders: inserted as COMPLETED; items are inserted next and the triggers
-- validate/decrement stock and accumulate orders.total_amount.
INSERT INTO orders (customer_id, order_date, status) VALUES
 (1, '2026-06-05 11:20:00', 'COMPLETED'),   -- 1
 (2, '2026-06-18 15:05:00', 'COMPLETED'),   -- 2
 (3, '2026-07-02 10:40:00', 'COMPLETED'),   -- 3
 (1, '2026-07-14 18:10:00', 'COMPLETED'),   -- 4
 (4, '2026-07-22 12:30:00', 'COMPLETED'),   -- 5
 (5, '2026-08-03 09:55:00', 'COMPLETED'),   -- 6
 (2, '2026-08-11 16:45:00', 'COMPLETED'),   -- 7
 (6, '2026-08-25 13:15:00', 'COMPLETED'),   -- 8
 (3, '2026-09-05 17:25:00', 'COMPLETED'),   -- 9
 (7, '2026-09-16 11:00:00', 'COMPLETED'),   -- 10
 (1, '2026-09-28 14:35:00', 'COMPLETED'),   -- 11
 (8, '2026-10-07 10:10:00', 'COMPLETED'),   -- 12
 (4, '2026-10-19 19:20:00', 'COMPLETED'),   -- 13
 (5, '2026-10-30 12:05:00', 'COMPLETED'),   -- 14
 (2, '2026-11-08 15:50:00', 'COMPLETED'),   -- 15
 (6, '2026-11-15 11:45:00', 'COMPLETED'),   -- 16 (cancelled below)
 (3, '2026-11-22 16:30:00', 'COMPLETED');   -- 17

-- (order_id, product_id, quantity, unit_price at time of sale)
INSERT INTO order_items (order_id, product_id, quantity, unit_price) VALUES
 (1, 1,  2,  799.00), (1, 11,  5, 249.00),
 (2, 4,  3,  650.00), (2, 5,   2, 420.00),
 (3, 3,  4, 2499.00), (3, 2,   3,1299.00),
 (4, 9,  5,  499.00), (4, 10,  3,1799.00),
 (5, 6,  6,  899.00), (5, 4,   4, 650.00),
 (6, 3,  5, 2499.00), (6, 8,   4, 549.00),
 (7, 10, 8, 1799.00), (7, 9,   6, 499.00),
 (8, 7,  3, 1199.00), (8, 12, 10, 199.00),
 (9, 3,  6, 2499.00), (9, 6,   8, 899.00),
 (10,10,10, 1799.00), (10, 2,  5,1299.00),
 (11, 1, 4,  799.00), (11, 5,  6, 420.00), (11, 11, 10, 249.00),
 (12, 6, 9,  899.00), (12, 10, 9,1799.00),
 (13, 3, 4, 2499.00), (13, 8,  6, 549.00),
 (14,10, 6, 1799.00), (14, 9, 10, 499.00), (14, 12, 12, 199.00),
 (15, 6, 3,  899.00), (15, 2,  4,1299.00),
 (16, 4,10,  650.00), (16, 5,  8, 420.00),
 (17, 7, 5, 1199.00), (17, 1,  3, 799.00);

-- Customer cancels order 16 -> trigger returns the stock and logs CANCEL_RETURN
UPDATE orders SET status = 'CANCELLED' WHERE order_id = 16;
