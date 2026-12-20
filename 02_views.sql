-- 1. v_product_listing
-- Danh sach san pham dang mo ban (product active, shop active)
-- kem khoang gia, tong ton kho, diem danh gia trung binh va so luong da ban
CREATE OR REPLACE VIEW v_product_listing AS
WITH variant_summary AS (
    SELECT
        v.product_id,
        MIN(v.unit_price) AS min_price,
        MAX(v.unit_price) AS max_price,
        CAST(SUM(v.stock_quantity) AS INT) AS total_stock
    FROM variants v
    GROUP BY v.product_id
),
rating_summary AS (
    SELECT
        v.product_id,
        ROUND(AVG(oi.rating), 2) AS avg_rating,
        CAST(COUNT(oi.rating) AS INT) AS rating_count
    FROM variants v
        JOIN order_items oi ON oi.variant_id = v.variant_id
    WHERE oi.rating IS NOT NULL
    GROUP BY v.product_id
),
sold_summary AS (
    SELECT
        v.product_id,
        CAST(SUM(oi.quantity) AS INT) AS sold_count
    FROM variants v
        JOIN order_items oi ON oi.variant_id = v.variant_id
        JOIN orders o ON o.order_id = oi.order_id
    WHERE o.order_status = 'Completed'
    GROUP BY v.product_id
)
SELECT
    p.product_id,
    p.product_name,
    p.description,
    p.created_at,
    s.shop_id,
    s.shop_name,
    c.category_id,
    c.category_name,
    vs.min_price,
    vs.max_price,
    vs.total_stock,
    rs.avg_rating,
    COALESCE(rs.rating_count, 0) AS rating_count,
    COALESCE(ss.sold_count, 0) AS sold_count
FROM products p
    JOIN shops s ON p.shop_id = s.shop_id
    JOIN categories c ON p.category_id = c.category_id
    JOIN variant_summary vs ON p.product_id = vs.product_id
    LEFT JOIN rating_summary rs ON p.product_id = rs.product_id
    LEFT JOIN sold_summary ss ON p.product_id = ss.product_id
WHERE p.status = 'active'
    AND s.status = 'active';

-- 2. v_shop_rating
-- Diem danh gia trung binh va so luot danh gia cua moi shop (suy dien tu du lieu)
CREATE OR REPLACE VIEW v_shop_rating AS
SELECT
    s.shop_id,
    s.shop_name,
    ROUND(AVG(oi.rating), 2) AS avg_rating,
    CAST(COUNT(oi.rating) AS INT) AS rating_count
FROM shops s
    LEFT JOIN orders o ON s.shop_id = o.shop_id
    LEFT JOIN order_items oi ON o.order_id = oi.order_id
GROUP BY s.shop_id, s.shop_name;

-- 3. v_order_revenue
-- Doanh so hang hoa truoc giam gia (khong gom phi van chuyen) cho tung don Completed
CREATE OR REPLACE VIEW v_order_revenue AS
SELECT
    o.order_id,
    o.shop_id,
    o.created_at,
    SUM(oi.quantity * oi.unit_price) AS gross_revenue
FROM orders o
    JOIN order_items oi ON o.order_id = oi.order_id
WHERE o.order_status = 'Completed'
GROUP BY o.order_id, o.shop_id, o.created_at;
