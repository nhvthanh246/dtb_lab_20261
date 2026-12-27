-- =====================================================================
-- insert.sql - SINH DỮ LIỆU LỚN ĐỂ TEST HIỆU NĂNG INDEX
-- Mỗi bảng khoảng 50.000 dòng (bảng con như variants, order_items có thể
-- nhiều hơn một chút vì mỗi sản phẩm/đơn hàng phải có ít nhất 1 dòng con).
--
-- Cách chạy: 01_schema -> 02_views -> 03_functions -> 04_triggers -> insert.sql
--   psql -U postgres -d <ten_db> -f insert.sql     (hoặc mở bằng pgAdmin)
--
-- Đặc điểm:
--   - Chỉ chạy trên database RỖNG. Nếu đã có dữ liệu thì báo lỗi và dừng.
--   - Tất cả nằm trong 1 transaction: lỗi ở đâu thì hủy toàn bộ.
--   - Tạm tắt trigger nghiệp vụ khi nạp cho nhanh, rồi bật lại. Khóa ngoại
--     và CHECK vẫn hoạt động. Dữ liệu tự tính đúng những gì trigger bảo đảm
--     (tổng tiền, tiền giảm, lượt voucher...) và được kiểm tra lại ở BƯỚC 9.
--   - Dữ liệu phân bố LỆCH như thực tế: id nhỏ (shop 1, khách 101...) có
--     nhiều dòng, id lớn có ít dòng, để so sánh index ở nhiều độ chọn lọc.
--   - setseed cố định nên mỗi lần chạy lại cho dữ liệu như nhau.
-- =====================================================================

SET client_encoding = 'UTF8';

BEGIN;

-- Muốn nạp lại từ đầu thì bỏ dấu chú thích lệnh dưới (XÓA SẠCH 14 bảng):
-- TRUNCATE accounts, addresses, shops, categories, products, variants, carts,
--          cart_items, vouchers, shipments, orders, order_items, payments, reviews
--          RESTART IDENTITY;

DO $$
DECLARE
    v_table TEXT;
    v_has_row BOOLEAN;
BEGIN
    FOREACH v_table IN ARRAY ARRAY[
        'accounts', 'addresses', 'shops', 'categories', 'products', 'variants', 'carts',
        'cart_items', 'vouchers', 'shipments', 'orders', 'order_items', 'payments', 'reviews'
    ] LOOP
        EXECUTE format('SELECT EXISTS (SELECT 1 FROM %I)', v_table) INTO v_has_row;
        IF v_has_row THEN
            RAISE EXCEPTION 'Bảng % đã có dữ liệu, insert.sql chỉ chạy trên database rỗng', v_table;
        END IF;
    END LOOP;
END;
$$;

SET LOCAL work_mem = '128MB';
SET LOCAL max_parallel_workers_per_gather = 0;
SELECT setseed(0.2026);

ALTER TABLE accounts    DISABLE TRIGGER USER;
ALTER TABLE addresses   DISABLE TRIGGER USER;
ALTER TABLE variants    DISABLE TRIGGER USER;
ALTER TABLE orders      DISABLE TRIGGER USER;
ALTER TABLE order_items DISABLE TRIGGER USER;
ALTER TABLE payments    DISABLE TRIGGER USER;
ALTER TABLE reviews     DISABLE TRIGGER USER;


-- =====================================================================
-- BƯỚC 1. TÀI KHOẢN, GIỎ HÀNG, ĐỊA CHỈ
-- =====================================================================

-- accounts: 50.000 (id 1-100 là admin; khoảng 2% khách bị khóa)
INSERT INTO accounts (account_id, username, full_name, password_hash, email, phone_number, role, status, created_at)
SELECT
    i,
    'user' || LPAD(i::TEXT, 6, '0'),
    (ARRAY['Nguyễn','Trần','Lê','Phạm','Hoàng','Phan','Vũ','Đặng','Bùi','Đỗ'])[1 + FLOOR(random() * 10)::INT]
        || ' ' || (ARRAY['Văn','Thị','Minh','Quang','Ngọc','Đức','Thu','Hữu'])[1 + FLOOR(random() * 8)::INT]
        || ' ' || (ARRAY['An','Bình','Châu','Dũng','Giang','Hà','Khánh','Linh','Nam','Phương','Sơn','Trang'])[1 + FLOOR(random() * 12)::INT],
    md5('password' || i),
    'user' || LPAD(i::TEXT, 6, '0') || '@example.com',
    '09' || LPAD(i::TEXT, 8, '0'),
    CASE WHEN i <= 100 THEN 'admin' ELSE 'customer' END,
    CASE WHEN i > 1000 AND random() < 0.02 THEN 'locked' ELSE 'active' END,
    TIMESTAMP '2022-01-01' + INTERVAL '540 days' * (i / 50000.0)
FROM generate_series(1, 50000) i;

-- carts: 50.000 (mỗi tài khoản đúng 1 giỏ)
INSERT INTO carts (cart_id, customer_id)
SELECT i, i
FROM generate_series(1, 50000) i;

-- addresses: khoảng 60.000 (địa chỉ 1 là mặc định, khoảng 20% có địa chỉ 2)
INSERT INTO addresses (account_id, address_name, is_default)
SELECT
    i,
    -- Số nhà lẻ cho địa chỉ 1, chẵn cho địa chỉ 2 nên không bao giờ trùng
    'Số ' || (2 * FLOOR(random() * 250)::INT + k)
        || ' ' || (ARRAY['Trần Đại Nghĩa','Láng Hạ','Giải Phóng','Nguyễn Trãi','Lê Lợi','Hai Bà Trưng','Cầu Giấy','Kim Mã'])[1 + FLOOR(random() * 8)::INT]
        || ', ' || (ARRAY['Hà Nội','TP. Hồ Chí Minh','Đà Nẵng','Hải Phòng','Cần Thơ','Huế','Nha Trang'])[1 + FLOOR(random() * 7)::INT],
    k = 1
FROM (SELECT i, random() AS r FROM generate_series(1, 50000) i) t
    JOIN generate_series(1, 2) k ON k = 1 OR t.r < 0.2;


-- =====================================================================
-- BƯỚC 2. GIAN HÀNG, DANH MỤC, ĐƠN VỊ VẬN CHUYỂN
-- =====================================================================

-- shops: 49.900 (mỗi tài khoản không phải admin có 1 shop; shop i của tài khoản i + 100)
INSERT INTO shops (shop_id, shop_name, owner_id, status, created_at)
SELECT
    i,
    'Shop ' || (ARRAY['Thời Trang','Công Nghệ','Gia Dụng','Mỹ Phẩm','Sách','Thể Thao'])[1 + FLOOR(random() * 6)::INT]
        || ' ' || LPAD(i::TEXT, 5, '0'),
    i + 100,
    CASE
        WHEN i <= 100 OR r < 0.92 THEN 'active'
        WHEN r < 0.95 THEN 'pending'
        WHEN r < 0.98 THEN 'suspended'
        ELSE 'closed'
    END,
    TIMESTAMP '2023-07-01' + INTERVAL '180 days' * (i / 49900.0)
FROM (SELECT i, random() AS r FROM generate_series(1, 49900) i) t;

-- categories: 50.000 (cây 5 cấp: 10 danh mục gốc, mỗi danh mục có tối đa 10 con)
CREATE TEMP TABLE tmp_root ON COMMIT DROP AS
SELECT *
FROM (VALUES
    (1,  'Thời trang',        ARRAY['Áo sơ mi','Áo thun','Áo khoác','Quần jean','Váy']),
    (2,  'Điện thoại',        ARRAY['Điện thoại','Ốp lưng','Sạc nhanh','Tai nghe','Cáp sạc']),
    (3,  'Máy tính',          ARRAY['Laptop','Chuột','Bàn phím','Màn hình','Ổ cứng']),
    (4,  'Gia dụng',          ARRAY['Nồi cơm điện','Chảo chống dính','Quạt điện','Máy xay','Ấm siêu tốc']),
    (5,  'Mỹ phẩm',           ARRAY['Son môi','Kem chống nắng','Sữa rửa mặt','Nước hoa','Mặt nạ']),
    (6,  'Sách',              ARRAY['Tiểu thuyết','Sách giáo khoa','Truyện tranh','Từ điển','Sách kỹ năng']),
    (7,  'Thể thao',          ARRAY['Giày chạy bộ','Vợt cầu lông','Bóng đá','Thảm yoga','Tạ tay']),
    (8,  'Đồ chơi',           ARRAY['Xếp hình','Búp bê','Xe mô hình','Rubik','Cờ vua']),
    (9,  'Thực phẩm',         ARRAY['Cà phê','Trà','Bánh quy','Hạt điều','Mật ong']),
    (10, 'Nội thất',          ARRAY['Bàn làm việc','Ghế xoay','Kệ sách','Đèn bàn','Tủ quần áo'])
) AS r (root_id, root_name, product_words);

CREATE TEMP TABLE tmp_category ON COMMIT DROP AS
WITH RECURSIVE tree AS (
    SELECT root_id AS category_id, NULL::INT AS parent_id, root_id
    FROM tmp_root
    UNION ALL
    SELECT i, t.category_id, t.root_id
    FROM tree t
        JOIN generate_series(11, 50000) i ON (i - 11) / 10 + 1 = t.category_id
)
SELECT * FROM tree;

INSERT INTO categories (category_id, parent_category_id, category_name)
SELECT
    t.category_id,
    t.parent_id,
    r.root_name || CASE WHEN t.parent_id IS NULL THEN '' ELSE ' - Nhóm ' || t.category_id END
FROM tmp_category t
    JOIN tmp_root r ON r.root_id = t.root_id
ORDER BY t.category_id;

-- shipments: 50.000
INSERT INTO shipments (shipment_id, shipment_name)
SELECT i, 'Đơn vị vận chuyển ' || LPAD(i::TEXT, 5, '0')
FROM generate_series(1, 50000) i;


-- =====================================================================
-- BƯỚC 3. SẢN PHẨM, BIẾN THỂ
-- random() ^ 2 làm dữ liệu dồn về id nhỏ (shop 1 có vài trăm sản phẩm)
-- =====================================================================

CREATE TEMP TABLE tmp_product ON COMMIT DROP AS
SELECT
    i AS product_id,
    1 + FLOOR(49900 * random() ^ 2)::INT AS shop_id,
    1 + FLOOR(50000 * random() ^ 2)::INT AS category_id,
    random() AS r_status,
    random() AS r_variant,
    (20 + FLOOR(2000 * random() ^ 3)) * 1000 AS base_price
FROM generate_series(1, 50000) i;

-- products: 50.000
INSERT INTO products (product_id, shop_id, category_id, product_name, description, status, created_at)
SELECT
    p.product_id,
    p.shop_id,
    p.category_id,
    r.product_words[1 + FLOOR(random() * 5)::INT]
        || ' ' || (ARRAY['cao cấp','chính hãng','giá rẻ','mẫu mới','bền đẹp','nhập khẩu'])[1 + FLOOR(random() * 6)::INT]
        || ' ' || LPAD(p.product_id::TEXT, 5, '0'),
    'Mô tả chi tiết của sản phẩm số ' || p.product_id,
    CASE
        WHEN p.r_status < 0.90 THEN 'active'
        WHEN p.r_status < 0.95 THEN 'hidden'
        ELSE 'discontinued'
    END,
    TIMESTAMP '2024-01-01' + INTERVAL '360 days' * (p.product_id / 50000.0)
FROM tmp_product p
    JOIN tmp_category c ON c.category_id = p.category_id
    JOIN tmp_root r ON r.root_id = c.root_id
ORDER BY p.product_id;

-- variants: khoảng 64.000 (80% sản phẩm có 1 biến thể, 12% có 2, 8% có 3)
INSERT INTO variants (variant_id, product_id, type, unit_price, stock_quantity, image_url)
SELECT
    ROW_NUMBER() OVER (ORDER BY p.product_id, k),
    p.product_id,
    (ARRAY['Đen','Trắng','Đỏ','Xanh','Vàng','Hồng'])[1 + FLOOR(random() * 6)::INT] || ' - Loại ' || k,
    p.base_price + (k - 1) * 10000,
    -- Khoảng 5% biến thể sắp hết hoặc đã hết hàng (stock < 5)
    CASE WHEN random() < 0.05 THEN FLOOR(random() * 5)::INT ELSE 5 + FLOOR(random() * 495)::INT END,
    'https://img.example.com/' || p.product_id || '-' || k || '.jpg'
FROM tmp_product p
    CROSS JOIN generate_series(1, 3) k
WHERE k <= CASE WHEN p.r_variant < 0.80 THEN 1 WHEN p.r_variant < 0.92 THEN 2 ELSE 3 END;


-- =====================================================================
-- BƯỚC 4. MÓN TRONG GIỎ HÀNG
-- =====================================================================

CREATE TEMP TABLE tmp_sellable ON COMMIT DROP AS
SELECT ROW_NUMBER() OVER (ORDER BY v.variant_id) AS idx, v.variant_id, v.stock_quantity
FROM variants v
    JOIN products p ON p.product_id = v.product_id
    JOIN shops s ON s.shop_id = p.shop_id
WHERE p.status = 'active' AND s.status = 'active' AND v.stock_quantity > 0;

-- cart_items: khoảng 50.000 (chỉ món đang bán, số lượng không vượt tồn kho)
INSERT INTO cart_items (cart_id, variant_id, quantity)
SELECT t.cart_id, s.variant_id, MIN(LEAST(t.qty, s.stock_quantity))
FROM (
    SELECT
        101 + FLOOR(49900 * random() ^ 1.5)::INT AS cart_id,
        1 + FLOOR((SELECT COUNT(*) FROM tmp_sellable) * random())::BIGINT AS idx,
        1 + FLOOR(5 * random() ^ 2)::INT AS qty
    FROM generate_series(1, 50000)
) t
    JOIN tmp_sellable s ON s.idx = t.idx
GROUP BY t.cart_id, s.variant_id;


-- =====================================================================
-- BƯỚC 5. CHUẨN BỊ ĐƠN HÀNG (tính trong bảng tạm để chỉ ghi 1 lần,
-- không phải UPDATE nên bảng thật không bị phình)
-- =====================================================================

-- Biến thể có thể nằm trong đơn, đánh số trong từng shop (shop chưa duyệt thì chưa có đơn)
CREATE TEMP TABLE tmp_pool ON COMMIT DROP AS
SELECT
    ROW_NUMBER() OVER (ORDER BY md5(v.variant_id::TEXT)) AS idx,
    v.variant_id,
    v.unit_price,
    p.shop_id,
    ROW_NUMBER() OVER (PARTITION BY p.shop_id ORDER BY v.variant_id) AS shop_idx,
    COUNT(*) OVER (PARTITION BY p.shop_id) AS shop_count
FROM variants v
    JOIN products p ON p.product_id = v.product_id
    JOIN shops s ON s.shop_id = p.shop_id
WHERE s.status <> 'pending';
ANALYZE tmp_pool;

-- Đơn trải từ 01/01/2025 đến 27/12/2026, order_id tăng dần theo thời gian
CREATE TEMP TABLE tmp_order ON COMMIT DROP AS
SELECT
    t.*,
    pl.shop_id,
    pl.shop_idx,
    pl.shop_count,
    -- Trạng thái phụ thuộc tuổi đơn: đơn mới đang xử lý, đơn cũ đã kết thúc
    CASE
        WHEN t.created_at >= TIMESTAMP '2026-12-24' THEN
            CASE WHEN r_status < 0.60 THEN 'Pending confirmation'
                 WHEN r_status < 0.90 THEN 'Confirmed'
                 ELSE 'Canceled' END
        WHEN t.created_at >= TIMESTAMP '2026-12-13' THEN
            CASE WHEN r_status < 0.10 THEN 'Pending confirmation'
                 WHEN r_status < 0.25 THEN 'Confirmed'
                 WHEN r_status < 0.65 THEN 'In Transit'
                 WHEN r_status < 0.90 THEN 'Delivered'
                 ELSE 'Canceled' END
        ELSE
            CASE WHEN r_status < 0.78 THEN 'Completed'
                 WHEN r_status < 0.90 THEN 'Canceled'
                 WHEN r_status < 0.95 THEN 'Failed'
                 ELSE 'Delivered' END
    END AS order_status
FROM (
    SELECT
        i AS order_id,
        101 + FLOOR(49900 * random() ^ 2)::INT AS customer_id,
        1 + FLOOR((SELECT COUNT(*) FROM tmp_pool) * random() ^ 1.5)::BIGINT AS pool_idx,
        TIMESTAMP '2025-01-01' + INTERVAL '725 days' * ((i - random()) / 50000.0) AS created_at,
        (15 + FLOOR(random() * 30)) * 1000 AS shipping_fee,
        random() AS r_status,
        random() AS r_item,
        random() AS r_voucher
    FROM generate_series(1, 50000) i
) t
    JOIN tmp_pool pl ON pl.idx = t.pool_idx;
ANALYZE tmp_order;

-- Món trong đơn: 1-3 biến thể khác nhau, đều thuộc shop của đơn.
-- Giá chốt bằng 90-100% giá hiện tại (giá có thể đã tăng sau khi đặt).
CREATE TEMP TABLE tmp_order_item ON COMMIT DROP AS
SELECT
    o.order_id,
    pl.variant_id,
    1 + FLOOR(5 * random() ^ 3)::INT AS quantity,
    ROUND((pl.unit_price * (0.9 + 0.1 * random()))::NUMERIC, -3) AS unit_price,
    CASE WHEN o.order_status = 'Completed' AND random() < 0.7
         THEN (ARRAY[1,2,3,4,4,4,5,5,5,5])[1 + FLOOR(random() * 10)::INT] END AS rating
FROM tmp_order o
    CROSS JOIN generate_series(0, 2) k
    JOIN tmp_pool pl ON pl.shop_id = o.shop_id
        AND pl.shop_idx = (o.shop_idx - 1 + k) % o.shop_count + 1
WHERE k < LEAST(o.shop_count, CASE WHEN o.r_item < 0.75 THEN 1 WHEN o.r_item < 0.92 THEN 2 ELSE 3 END);

CREATE TEMP TABLE tmp_order_total ON COMMIT DROP AS
SELECT order_id, SUM(quantity * unit_price) AS items_total
FROM tmp_order_item
GROUP BY order_id;
ANALYZE tmp_order_total;


-- =====================================================================
-- BƯỚC 6. VOUCHER
-- =====================================================================

-- voucher_id chia hết cho 10: voucher toàn sàn, thời điểm bắt đầu rải đều.
-- Còn lại: voucher của 1 shop.
CREATE TEMP TABLE tmp_voucher ON COMMIT DROP AS
SELECT
    voucher_id,
    shop_id,
    start_time,
    start_time + INTERVAL '1 day' * (30 + FLOOR(random() * 60)::INT) AS end_time,
    (ARRAY[0, 0, 50000, 100000, 200000, 500000])[1 + FLOOR(random() * 6)::INT] AS minimum_order_value,
    (1 + FLOOR(random() * 10)) * 10000 AS discount_value
FROM (
    SELECT
        i AS voucher_id,
        CASE WHEN i % 10 <> 0 THEN 1 + FLOOR(49900 * random() ^ 2)::INT END AS shop_id,
        CASE WHEN i % 10 = 0
             THEN TIMESTAMP '2024-12-01' + INTERVAL '800 days' * (i / 50000.0)
             ELSE TIMESTAMP '2024-12-01' + INTERVAL '800 days' * random() END AS start_time
    FROM generate_series(1, 50000) i
) t;
ANALYZE tmp_voucher;

-- Khoảng một nửa số đơn thử dùng voucher; chỉ giữ voucher hợp lệ với đơn đó
-- (đúng shop, còn hạn lúc đặt, đủ giá trị tối thiểu). Ưu tiên voucher của shop.
CREATE TEMP TABLE tmp_order_voucher ON COMMIT DROP AS
SELECT DISTINCT ON (c.order_id)
    c.order_id,
    c.voucher_id,
    LEAST(c.discount_value, c.items_total) AS discount_amount
FROM (
    SELECT o.order_id, v.voucher_id, v.discount_value, ot.items_total, 1 AS priority
    FROM tmp_order o
        JOIN tmp_order_total ot ON ot.order_id = o.order_id
        JOIN tmp_voucher v ON v.shop_id = o.shop_id
    WHERE o.r_voucher < 0.5
        AND o.created_at BETWEEN v.start_time AND v.end_time
        AND ot.items_total >= v.minimum_order_value
    UNION ALL
    -- Voucher toàn sàn bắt đầu trong vòng 30 ngày trước lúc đặt
    SELECT o.order_id, v.voucher_id, v.discount_value, ot.items_total, 2
    FROM tmp_order o
        JOIN tmp_order_total ot ON ot.order_id = o.order_id
        JOIN tmp_voucher v ON v.voucher_id = 10 * FLOOR(
            EXTRACT(EPOCH FROM o.created_at - INTERVAL '30 days' * o.r_item - TIMESTAMP '2024-12-01')
            / 86400 / 800 * 5000)::INT
    WHERE o.r_voucher < 0.5
        AND o.created_at BETWEEN v.start_time AND v.end_time
        AND ot.items_total >= v.minimum_order_value
) c
ORDER BY c.order_id, c.priority, c.voucher_id;

-- vouchers: 50.000 (used_count = số đơn đang dùng voucher, không tính đơn đã hủy)
INSERT INTO vouchers (voucher_id, code, shop_id, start_time, end_time, minimum_order_value, usage_limit, used_count, discount_value)
SELECT
    v.voucher_id,
    CASE WHEN v.shop_id IS NULL THEN 'SAN' ELSE 'SHOP' END || LPAD(v.voucher_id::TEXT, 6, '0'),
    v.shop_id,
    v.start_time,
    v.end_time,
    v.minimum_order_value,
    -- Khoảng 10% voucher đã được dùng thì hết sạch lượt
    CASE WHEN u.used_count > 0 AND random() < 0.1
         THEN u.used_count
         ELSE COALESCE(u.used_count, 0) + 10 + FLOOR(random() * 490)::INT END,
    COALESCE(u.used_count, 0),
    v.discount_value
FROM tmp_voucher v
    LEFT JOIN (
        SELECT ov.voucher_id, COUNT(*)::INT AS used_count
        FROM tmp_order_voucher ov
            JOIN tmp_order o ON o.order_id = ov.order_id
        WHERE o.order_status <> 'Canceled'
        GROUP BY ov.voucher_id
    ) u ON u.voucher_id = v.voucher_id
ORDER BY v.voucher_id;


-- =====================================================================
-- BƯỚC 7. ĐƠN HÀNG, MÓN TRONG ĐƠN, THANH TOÁN, BÌNH LUẬN
-- =====================================================================

-- orders: 50.000 (giao tới địa chỉ mặc định của khách)
INSERT INTO orders (order_id, shop_id, customer_id, voucher_id, shipment_id, shipping_address,
                    shipping_fee, order_status, created_at, discount_amount, total_amount)
SELECT
    o.order_id,
    o.shop_id,
    o.customer_id,
    ov.voucher_id,
    CASE WHEN o.order_status IN ('In Transit', 'Delivered', 'Completed', 'Failed')
         THEN 1 + FLOOR(50000 * random() ^ 2)::INT END,
    ad.address_name,
    o.shipping_fee,
    o.order_status,
    o.created_at,
    COALESCE(ov.discount_amount, 0),
    ot.items_total + o.shipping_fee - COALESCE(ov.discount_amount, 0)
FROM tmp_order o
    JOIN tmp_order_total ot ON ot.order_id = o.order_id
    JOIN addresses ad ON ad.account_id = o.customer_id AND ad.is_default
    LEFT JOIN tmp_order_voucher ov ON ov.order_id = o.order_id
ORDER BY o.order_id;

-- order_items: khoảng 60.000 - 65.000
INSERT INTO order_items (order_id, variant_id, quantity, unit_price, rating)
SELECT order_id, variant_id, quantity, unit_price, rating
FROM tmp_order_item
ORDER BY order_id, variant_id;

-- payments: khoảng 57.000 (mỗi đơn có 1 lần thanh toán cuối, trước đó có 0-2 lần thất bại)
INSERT INTO payments (payment_id, order_id, method, status, amount, created_at)
SELECT
    ROW_NUMBER() OVER (ORDER BY t.order_id, t.attempt),
    t.order_id,
    -- Lần thất bại trước đó luôn là thanh toán trực tuyến
    CASE WHEN t.is_last THEN t.last_method
         ELSE (ARRAY['bank_transfer','e-wallet','card'])[1 + FLOOR(random() * 3)::INT] END,
    CASE
        WHEN NOT t.is_last THEN 'failed'
        WHEN t.order_status = 'Completed' THEN 'success'
        WHEN t.order_status IN ('Canceled', 'Failed') THEN 'failed'
        WHEN t.last_method = 'COD' OR t.order_status = 'Pending confirmation' THEN 'pending'
        ELSE 'success'
    END,
    t.total_amount,
    t.created_at + INTERVAL '5 minutes' * (t.attempt - 1)
FROM (
    SELECT
        a.order_id, a.order_status, a.total_amount, a.created_at, a.last_method,
        k AS attempt,
        k = a.attempts AS is_last
    FROM (
        SELECT
            o.order_id, o.order_status, o.total_amount, o.created_at,
            (ARRAY['COD','COD','COD','bank_transfer','e-wallet','card'])[1 + FLOOR(random() * 6)::INT] AS last_method,
            (ARRAY[1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,1,2,2,3])[1 + FLOOR(random() * 20)::INT] AS attempts
        FROM orders o
    ) a
        JOIN generate_series(1, 3) k ON k <= a.attempts
) t;

-- reviews: 50.000 (chỉ món thuộc đơn Completed; 1 món có thể có nhiều bình luận)
CREATE TEMP TABLE tmp_reviewable ON COMMIT DROP AS
SELECT ROW_NUMBER() OVER (ORDER BY oi.order_id, oi.variant_id) AS idx,
       oi.order_id, oi.variant_id, o.created_at
FROM tmp_order_item oi
    JOIN tmp_order o ON o.order_id = oi.order_id
WHERE o.order_status = 'Completed';

INSERT INTO reviews (order_id, variant_id, created_at, comment)
SELECT
    r.order_id,
    r.variant_id,
    r.created_at + INTERVAL '7 days' * (1 + t.r_time),
    (ARRAY[
        'Hàng đẹp, đúng mô tả', 'Giao hàng nhanh, đóng gói cẩn thận', 'Chất lượng tốt so với giá tiền',
        'Dùng ổn, sẽ mua lại', 'Màu hơi khác so với ảnh', 'Giao hơi chậm nhưng hàng tốt',
        'Chưa hài lòng lắm về chất lượng', 'Shop tư vấn nhiệt tình'
    ])[t.comment_idx]
FROM (
    SELECT
        1 + FLOOR((SELECT COUNT(*) FROM tmp_reviewable) * random())::BIGINT AS idx,
        random() AS r_time,
        1 + FLOOR(random() * 8)::INT AS comment_idx
    FROM generate_series(1, 50000)
) t
    JOIN tmp_reviewable r ON r.idx = t.idx
ORDER BY 3;


-- =====================================================================
-- BƯỚC 8. BẬT LẠI TRIGGER, ĐẶT LẠI SEQUENCE
-- =====================================================================

ALTER TABLE accounts    ENABLE TRIGGER USER;
ALTER TABLE addresses   ENABLE TRIGGER USER;
ALTER TABLE variants    ENABLE TRIGGER USER;
ALTER TABLE orders      ENABLE TRIGGER USER;
ALTER TABLE order_items ENABLE TRIGGER USER;
ALTER TABLE payments    ENABLE TRIGGER USER;
ALTER TABLE reviews     ENABLE TRIGGER USER;

-- Ở trên chèn id tường minh, nên phải cho SERIAL chạy tiếp từ id lớn nhất
SELECT
    setval(pg_get_serial_sequence('accounts',   'account_id'),  (SELECT MAX(account_id)  FROM accounts)),
    setval(pg_get_serial_sequence('shops',      'shop_id'),     (SELECT MAX(shop_id)     FROM shops)),
    setval(pg_get_serial_sequence('categories', 'category_id'), (SELECT MAX(category_id) FROM categories)),
    setval(pg_get_serial_sequence('products',   'product_id'),  (SELECT MAX(product_id)  FROM products)),
    setval(pg_get_serial_sequence('variants',   'variant_id'),  (SELECT MAX(variant_id)  FROM variants)),
    setval(pg_get_serial_sequence('carts',      'cart_id'),     (SELECT MAX(cart_id)     FROM carts)),
    setval(pg_get_serial_sequence('vouchers',   'voucher_id'),  (SELECT MAX(voucher_id)  FROM vouchers)),
    setval(pg_get_serial_sequence('shipments',  'shipment_id'), (SELECT MAX(shipment_id) FROM shipments)),
    setval(pg_get_serial_sequence('orders',     'order_id'),    (SELECT MAX(order_id)    FROM orders)),
    setval(pg_get_serial_sequence('payments',   'payment_id'),  (SELECT MAX(payment_id)  FROM payments));

-- Cập nhật thống kê để bộ tối ưu chọn đúng kế hoạch khi EXPLAIN ANALYZE
ANALYZE accounts, addresses, shops, categories, products, variants, carts,
        cart_items, vouchers, shipments, orders, order_items, payments, reviews;


-- =====================================================================
-- BƯỚC 9. KIỂM TRA CÁC QUY TẮC MÀ TRIGGER BẢO ĐẢM
-- Sai bất kỳ quy tắc nào thì báo lỗi và hủy toàn bộ dữ liệu vừa nạp.
-- =====================================================================

-- Các câu kiểm tra phải quét hết bảng nên dùng hash join, tránh nested loop rất chậm
-- (SET LOCAL chỉ có hiệu lực đến COMMIT, không ảnh hưởng việc đo index sau này)
SET LOCAL enable_nestloop = off;

DO $$
BEGIN
    IF EXISTS (SELECT 1 FROM accounts a WHERE NOT EXISTS (
        SELECT 1 FROM carts c WHERE c.customer_id = a.account_id)) THEN
        RAISE EXCEPTION 'Có tài khoản chưa có giỏ hàng';
    END IF;

    IF EXISTS (SELECT 1 FROM addresses GROUP BY account_id
               HAVING COUNT(*) FILTER (WHERE is_default) <> 1) THEN
        RAISE EXCEPTION 'Có tài khoản không có đúng 1 địa chỉ mặc định';
    END IF;

    IF EXISTS (SELECT 1 FROM products p WHERE NOT EXISTS (
        SELECT 1 FROM variants v WHERE v.product_id = p.product_id)) THEN
        RAISE EXCEPTION 'Có sản phẩm không có biến thể';
    END IF;

    IF EXISTS (SELECT 1 FROM order_items oi
                   JOIN orders o ON o.order_id = oi.order_id
                   JOIN variants v ON v.variant_id = oi.variant_id
                   JOIN products p ON p.product_id = v.product_id
               WHERE p.shop_id <> o.shop_id) THEN
        RAISE EXCEPTION 'Có món không thuộc shop của đơn';
    END IF;

    IF EXISTS (SELECT 1 FROM orders o
                   LEFT JOIN (SELECT order_id, SUM(quantity * unit_price) AS items_total
                              FROM order_items GROUP BY order_id) t ON t.order_id = o.order_id
                   LEFT JOIN vouchers v ON v.voucher_id = o.voucher_id
               WHERE t.items_total IS NULL
                   OR o.discount_amount <> CASE WHEN o.voucher_id IS NULL THEN 0
                                            ELSE LEAST(v.discount_value, t.items_total) END
                   OR o.total_amount <> t.items_total + o.shipping_fee - o.discount_amount
                   OR t.items_total < v.minimum_order_value
                   OR v.shop_id <> o.shop_id
                   OR o.created_at NOT BETWEEN v.start_time AND v.end_time) THEN
        RAISE EXCEPTION 'Có đơn trống, sai tổng tiền hoặc dùng voucher không hợp lệ';
    END IF;

    IF EXISTS (SELECT 1 FROM vouchers v
                   LEFT JOIN (SELECT voucher_id, COUNT(*) AS n FROM orders
                              WHERE order_status <> 'Canceled' GROUP BY voucher_id) t
                       ON t.voucher_id = v.voucher_id
               WHERE v.used_count <> COALESCE(t.n, 0)) THEN
        RAISE EXCEPTION 'Có voucher sai số lượt đã dùng';
    END IF;

    IF EXISTS (SELECT 1 FROM orders o
                   JOIN payments p ON p.order_id = o.order_id
               GROUP BY o.order_id
               HAVING COUNT(*) FILTER (WHERE p.status = 'success') > 1
                   OR COUNT(*) FILTER (WHERE p.status = 'pending') > 1
                   OR BOOL_OR(p.amount <> o.total_amount)
                   OR (o.order_status = 'Completed' AND NOT BOOL_OR(p.status = 'success'))) THEN
        RAISE EXCEPTION 'Có đơn sai quy tắc thanh toán';
    END IF;

    IF EXISTS (SELECT 1 FROM order_items oi JOIN orders o ON o.order_id = oi.order_id
               WHERE oi.rating IS NOT NULL AND o.order_status <> 'Completed')
       OR EXISTS (SELECT 1 FROM reviews r JOIN orders o ON o.order_id = r.order_id
                  WHERE o.order_status <> 'Completed') THEN
        RAISE EXCEPTION 'Có đánh giá thuộc đơn chưa hoàn thành';
    END IF;
END;
$$;

COMMIT;

-- Nên chạy riêng lệnh sau 1 lần trước khi đo index (cần cho Index Only Scan):
-- VACUUM ANALYZE;

-- Số dòng của từng bảng
SELECT 'accounts' AS table_name, COUNT(*) AS row_count FROM accounts
UNION ALL SELECT 'addresses',   COUNT(*) FROM addresses
UNION ALL SELECT 'shops',       COUNT(*) FROM shops
UNION ALL SELECT 'categories',  COUNT(*) FROM categories
UNION ALL SELECT 'products',    COUNT(*) FROM products
UNION ALL SELECT 'variants',    COUNT(*) FROM variants
UNION ALL SELECT 'carts',       COUNT(*) FROM carts
UNION ALL SELECT 'cart_items',  COUNT(*) FROM cart_items
UNION ALL SELECT 'vouchers',    COUNT(*) FROM vouchers
UNION ALL SELECT 'shipments',   COUNT(*) FROM shipments
UNION ALL SELECT 'orders',      COUNT(*) FROM orders
UNION ALL SELECT 'order_items', COUNT(*) FROM order_items
UNION ALL SELECT 'payments',    COUNT(*) FROM payments
UNION ALL SELECT 'reviews',     COUNT(*) FROM reviews;
