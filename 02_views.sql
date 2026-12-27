-- ============================================================================
-- CAC VIEW (PHIEN BAN CHINH SUA V1 - KHONG DUNG CAST THUA)
-- ============================================================================

-- 1. v_product_listing
-- Danh sach san pham dang mo ban (product active, shop active)
-- kem khoang gia, tong ton kho, anh dai dien (tu bien the), sao trung binh va luot ban
CREATE OR REPLACE VIEW v_product_listing AS
WITH variant_summary AS (
    SELECT
        v.product_id,
        MIN(v.unit_price) AS min_price,
        MAX(v.unit_price) AS max_price,
        SUM(v.stock_quantity) AS total_stock,
        MIN(v.image_url) AS image_url
    FROM variants v
    GROUP BY v.product_id
),
rating_summary AS (
    SELECT
        v.product_id,
        ROUND(AVG(oi.rating), 2) AS avg_rating,
        COUNT(oi.rating) AS rating_count
    FROM variants v
        JOIN order_items oi ON oi.variant_id = v.variant_id
    WHERE oi.rating IS NOT NULL
    GROUP BY v.product_id
),
sold_summary AS (
    SELECT
        v.product_id,
        SUM(oi.quantity) AS sold_count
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
    vs.image_url,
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
    COUNT(oi.rating) AS rating_count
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
    SUM(oi.quantity * oi.unit_price) AS gross_revenue,
    SUM(oi.quantity * oi.unit_price * oi.commission_rate) AS platform_commission
FROM orders o
    JOIN order_items oi ON o.order_id = oi.order_id
WHERE o.order_status = 'Completed'
GROUP BY o.order_id, o.shop_id, o.created_at;


-- 4. v_revenue_by_shop
-- Tong doanh so hang hoa va so don hoan thanh toan thoi gian theo tung shop
CREATE OR REPLACE VIEW v_revenue_by_shop AS
SELECT
    s.shop_id,
    s.shop_name,
    COUNT(v.order_id) AS order_count,
    COALESCE(SUM(v.gross_revenue), 0) AS total_revenue,
    COALESCE(SUM(v.platform_commission), 0) AS total_commission
FROM shops s
    LEFT JOIN v_order_revenue v ON s.shop_id = v.shop_id
GROUP BY s.shop_id, s.shop_name
ORDER BY total_revenue DESC, s.shop_id ASC;


-- 5. v_revenue_by_category
-- Tong doanh so hang hoa toan thoi gian theo danh muc (cong don de quy danh muc con)
CREATE OR REPLACE VIEW v_revenue_by_category AS
WITH RECURSIVE category_tree AS (
    SELECT c.category_id AS root_id, c.category_name AS root_name, c.category_id AS sub_id
    FROM categories c
    UNION
    SELECT ct.root_id, ct.root_name, c.category_id AS sub_id
    FROM category_tree ct
        JOIN categories c ON c.parent_category_id = ct.sub_id
),
completed_item_revenue AS (
    SELECT
        p.category_id,
        SUM(oi.quantity * oi.unit_price) AS revenue,
        SUM(oi.quantity * oi.unit_price * oi.commission_rate) AS commission
    FROM orders o
        JOIN order_items oi ON oi.order_id = o.order_id
        JOIN variants v ON v.variant_id = oi.variant_id
        JOIN products p ON p.product_id = v.product_id
    WHERE o.order_status = 'Completed'
    GROUP BY p.category_id
)
SELECT
    ct.root_id AS category_id,
    ct.root_name AS category_name,
    COALESCE(SUM(r.revenue), 0) AS total_revenue,
    COALESCE(SUM(r.commission), 0) AS total_commission
FROM category_tree ct
    LEFT JOIN completed_item_revenue r ON r.category_id = ct.sub_id
GROUP BY ct.root_id, ct.root_name
ORDER BY total_revenue DESC, ct.root_id ASC;


-- 6. v_revenue_by_time
-- Tong doanh so hang hoa va so don hoan thanh toan san theo tung ngay
CREATE OR REPLACE VIEW v_revenue_by_time AS
SELECT
    DATE(v.created_at) AS order_date,
    COUNT(v.order_id) AS order_count,
    COALESCE(SUM(v.gross_revenue), 0) AS total_revenue,
    COALESCE(SUM(v.platform_commission), 0) AS total_commission
FROM v_order_revenue v
GROUP BY DATE(v.created_at)
ORDER BY order_date ASC;
