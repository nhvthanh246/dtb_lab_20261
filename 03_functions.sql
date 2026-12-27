-- ============================================================================
-- PHẦN 1: CÁC FUNCTION NGHIỆP VỤ (ĐÃ RÀ SOÁT & HOÀN THIỆN)
-- Giữ nguyên quan hệ 1-1 Accounts - Carts; dùng UNION cho CTE đệ quy.
-- FOR UPDATE dùng ở fn_add_to_cart và fn_place_order để khóa giỏ hàng đồng bộ.
-- ============================================================================

-- 1. fn_search_products
-- Tìm kiếm và lọc sản phẩm theo từ khóa, cây danh mục đa cấp,
-- khoảng giá thực tế của biến thể và điểm đánh giá tối thiểu
CREATE OR REPLACE FUNCTION fn_search_products(
    IN p_keyword VARCHAR DEFAULT NULL,
    IN p_category_id INT DEFAULT NULL,
    IN p_min_price NUMERIC DEFAULT NULL,
    IN p_max_price NUMERIC DEFAULT NULL,
    IN p_min_rating NUMERIC DEFAULT NULL
)
RETURNS TABLE (
    product_id INT,
    product_name VARCHAR(200),
    description TEXT,
    created_at TIMESTAMP,
    shop_id INT,
    shop_name VARCHAR(150),
    category_id INT,
    category_name VARCHAR(100),
    min_price NUMERIC,
    max_price NUMERIC,
    total_stock BIGINT,
    image_url TEXT,
    avg_rating NUMERIC,
    rating_count BIGINT,
    sold_count BIGINT
) AS
$$
BEGIN
    RETURN QUERY
    WITH RECURSIVE sub_categories AS (
        SELECT c.category_id
        FROM categories c
        WHERE c.category_id = p_category_id
        UNION
        SELECT c.category_id
        FROM categories c
            JOIN sub_categories sc ON c.parent_category_id = sc.category_id
    )
    SELECT
        v.product_id,
        v.product_name,
        v.description,
        v.created_at,
        v.shop_id,
        v.shop_name,
        v.category_id,
        v.category_name,
        v.min_price,
        v.max_price,
        v.total_stock,
        v.image_url,
        v.avg_rating,
        v.rating_count,
        v.sold_count
    FROM v_product_listing v
    WHERE (p_category_id IS NULL OR v.category_id IN (SELECT sc.category_id FROM sub_categories sc))
        AND (
            p_keyword IS NULL
            OR TRIM(p_keyword) = ''
            OR POSITION(LOWER(TRIM(p_keyword)) IN LOWER(v.product_name)) > 0
        )
        AND (p_min_rating IS NULL OR v.avg_rating >= p_min_rating)
        AND (
            (p_min_price IS NULL AND p_max_price IS NULL)
            OR EXISTS (
                SELECT 1
                FROM variants var
                WHERE var.product_id = v.product_id
                    AND (p_min_price IS NULL OR var.unit_price >= p_min_price)
                    AND (p_max_price IS NULL OR var.unit_price <= p_max_price)
            )
        )
    ORDER BY v.sold_count DESC, v.product_id ASC;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 2. fn_add_to_cart
-- Thêm biến thể vào giỏ hàng duy nhất (1-1) của khách và cộng dồn số lượng.
-- Trả về cart_id của khách hàng.
CREATE OR REPLACE FUNCTION fn_add_to_cart(
    IN p_customer_id INT,
    IN p_variant_id INT,
    IN p_qty INT
)
RETURNS INT AS
$$
DECLARE
    v_acc_status VARCHAR(20);
    v_cart_id INT;
    v_stock INT;
    v_prod_status VARCHAR(20);
    v_shop_status VARCHAR(20);
    v_current_qty INT;
    v_new_qty INT;
BEGIN
    -- Kiểm tra số lượng hợp lệ
    IF (p_qty IS NULL OR p_qty <= 0) THEN
        RAISE EXCEPTION 'Số lượng thêm vào giỏ phải lớn hơn 0';
    END IF;

    -- Kiểm tra tài khoản, lấy và khóa giỏ hàng duy nhất (1-1) để chống bấm đúp
    -- và đồng bộ với fn_place_order
    SELECT a.status, c.cart_id
    INTO v_acc_status, v_cart_id
    FROM accounts a
        JOIN carts c ON c.customer_id = a.account_id
    WHERE a.account_id = p_customer_id
    FOR UPDATE OF c;

    IF (v_cart_id IS NULL) THEN
        RAISE EXCEPTION 'Không tìm thấy tài khoản hoặc giỏ hàng của khách hàng %', p_customer_id;
    END IF;

    IF (v_acc_status <> 'active') THEN
        RAISE EXCEPTION 'Tài khoản khách hàng đang bị khóa';
    END IF;

    -- Kiểm tra biến thể, sản phẩm và shop đang mở bán
    SELECT v.stock_quantity, p.status, s.status
    INTO v_stock, v_prod_status, v_shop_status
    FROM variants v
        JOIN products p ON v.product_id = p.product_id
        JOIN shops s ON p.shop_id = s.shop_id
    WHERE v.variant_id = p_variant_id;

    IF (v_stock IS NULL) THEN
        RAISE EXCEPTION 'Không tìm thấy biến thể sản phẩm %', p_variant_id;
    END IF;

    IF (v_prod_status <> 'active' OR v_shop_status <> 'active') THEN
        RAISE EXCEPTION 'Sản phẩm hoặc gian hàng hiện không mở bán';
    END IF;

    -- Kiểm tra tồn kho 1 lần duy nhất, sau đó cộng dồn hoặc thêm mới vào cart_items
    SELECT ci.quantity
    INTO v_current_qty
    FROM cart_items ci
    WHERE ci.cart_id = v_cart_id
        AND ci.variant_id = p_variant_id;

    v_new_qty := COALESCE(v_current_qty, 0) + p_qty;

    IF (v_new_qty > v_stock) THEN
        RAISE EXCEPTION 'Số lượng trong giỏ vượt quá tồn kho hiện có (%)', v_stock;
    END IF;

    IF (v_current_qty IS NOT NULL) THEN
        UPDATE cart_items
        SET quantity = v_new_qty
        WHERE cart_id = v_cart_id
            AND variant_id = p_variant_id;
    ELSE
        INSERT INTO cart_items (cart_id, variant_id, quantity)
        VALUES (v_cart_id, p_variant_id, v_new_qty);
    END IF;

    RETURN v_cart_id;
END;
$$
LANGUAGE plpgsql;


-- 3. fn_place_order
-- Đặt trọn gói 1 đơn hàng cho 1 shop từ giỏ hàng 1-1 của khách.
-- Khi giỏ có nhiều shop, backend gọi hàm này cho từng shop trong cùng 1 transaction.
CREATE OR REPLACE FUNCTION fn_place_order(
    IN p_customer_id INT,
    IN p_shop_id INT,
    IN p_shipping_address VARCHAR DEFAULT NULL,
    IN p_voucher_code VARCHAR DEFAULT NULL,
    IN p_payment_method VARCHAR DEFAULT 'COD',
    IN p_shipping_fee NUMERIC DEFAULT 0
)
RETURNS INT AS
$$
DECLARE
    v_acc_status VARCHAR(20);
    v_cart_id INT;
    v_shipping_address VARCHAR(255);
    v_shipping_fee NUMERIC(12, 2);
    v_order_id INT;
    v_voucher_id INT;
BEGIN
    -- Gán mặc định phí vận chuyển = 0 nếu truyền NULL
    -- (Ràng buộc shipping_fee >= 0 và method hợp lệ do CHECK/NOT NULL của bảng tự kiểm tra)
    v_shipping_fee := COALESCE(p_shipping_fee, 0);

    -- Kiểm tra tài khoản, lấy và khóa giỏ hàng (1-1).
    -- Bấm đặt hàng 2 lần: lần sau phải chờ lần trước xong, lúc đó giỏ đã trống.
    SELECT a.status, c.cart_id
    INTO v_acc_status, v_cart_id
    FROM accounts a
        JOIN carts c ON c.customer_id = a.account_id
    WHERE a.account_id = p_customer_id
    FOR UPDATE OF c;

    IF (v_cart_id IS NULL) THEN
        RAISE EXCEPTION 'Không tìm thấy tài khoản hoặc giỏ hàng của khách hàng %', p_customer_id;
    END IF;

    IF (v_acc_status <> 'active') THEN
        RAISE EXCEPTION 'Tài khoản khách hàng đang bị khóa, không thể đặt hàng';
    END IF;

    -- Kiểm tra giỏ hàng có mặt hàng thuộc p_shop_id trước khi tạo đơn
    IF NOT EXISTS (
        SELECT 1
        FROM cart_items ci
            JOIN variants v ON ci.variant_id = v.variant_id
            JOIN products p ON v.product_id = p.product_id
        WHERE ci.cart_id = v_cart_id
            AND p.shop_id = p_shop_id
    ) THEN
        RAISE EXCEPTION 'Không có mặt hàng nào thuộc shop % trong giỏ hàng', p_shop_id;
    END IF;

    -- Xác định và kiểm tra địa chỉ giao hàng thuộc khách hàng
    IF (p_shipping_address IS NULL OR TRIM(p_shipping_address) = '') THEN
        SELECT ad.address_name
        INTO v_shipping_address
        FROM addresses ad
        WHERE ad.account_id = p_customer_id
            AND ad.is_default = TRUE;

        IF (v_shipping_address IS NULL) THEN
            RAISE EXCEPTION 'Khách hàng chưa có địa chỉ giao hàng mặc định';
        END IF;
    ELSE
        v_shipping_address := TRIM(p_shipping_address);

        IF NOT EXISTS (
            SELECT 1
            FROM addresses ad
            WHERE ad.account_id = p_customer_id
                AND ad.address_name = v_shipping_address
        ) THEN
            RAISE EXCEPTION 'Địa chỉ giao hàng không thuộc tài khoản khách hàng';
        END IF;
    END IF;

    -- Bước 1: Tạo đơn hàng (DEFAULT bảng + trg_order_apply_voucher tự gán discount_amount = 0, total_amount = shipping_fee)
    INSERT INTO orders (shop_id, customer_id, shipping_address, shipping_fee)
    VALUES (p_shop_id, p_customer_id, v_shipping_address, v_shipping_fee)
    RETURNING order_id INTO v_order_id;

    -- Bước 2: Chép các mặt hàng của shop vào order_items theo thứ tự variant_id
    -- (khóa cùng thứ tự trong trigger 4 để tránh deadlock khi nhiều khách đặt đồng thời)
    INSERT INTO order_items (order_id, variant_id, quantity, unit_price)
    SELECT
        v_order_id,
        ci.variant_id,
        ci.quantity,
        v.unit_price
    FROM cart_items ci
        JOIN variants v ON ci.variant_id = v.variant_id
        JOIN products p ON v.product_id = p.product_id
    WHERE ci.cart_id = v_cart_id
        AND p.shop_id = p_shop_id
    ORDER BY ci.variant_id;

    -- Bước 3: Áp dụng voucher (nếu có) sau khi đã có order_items
    IF (p_voucher_code IS NOT NULL AND TRIM(p_voucher_code) <> '') THEN
        SELECT vc.voucher_id
        INTO v_voucher_id
        FROM vouchers vc
        WHERE vc.code = TRIM(p_voucher_code);

        IF (v_voucher_id IS NULL) THEN
            RAISE EXCEPTION 'Không tìm thấy mã voucher %', p_voucher_code;
        END IF;

        UPDATE orders
        SET voucher_id = v_voucher_id
        WHERE order_id = v_order_id;
    END IF;

    -- Bước 4: Tạo thanh toán ban đầu (trg_payment_validate tự điền amount = total_amount của đơn)
    INSERT INTO payments (order_id, method)
    VALUES (v_order_id, TRIM(p_payment_method));

    -- Bước 5: Xóa chỉ các mặt hàng vừa đặt khỏi cart_items (không xóa carts)
    DELETE FROM cart_items
    WHERE cart_id = v_cart_id
        AND variant_id IN (
            SELECT oi.variant_id
            FROM order_items oi
            WHERE oi.order_id = v_order_id
        );

    RETURN v_order_id;
END;
$$
LANGUAGE plpgsql;


-- 4. fn_review_item
-- Xác thực đúng chủ đơn hàng & mặt hàng thuộc đơn, sau đó chấm sao và/hoặc thêm bình luận
CREATE OR REPLACE FUNCTION fn_review_item(
    IN p_customer_id INT,
    IN p_order_id INT,
    IN p_variant_id INT,
    IN p_stars INT DEFAULT NULL,
    IN p_comment TEXT DEFAULT NULL
)
RETURNS VOID AS
$$
DECLARE
    v_owner_id INT;
    v_has_comment BOOLEAN;
BEGIN
    -- Kiểm tra 1 lần duy nhất xem có nội dung bình luận hợp lệ hay không
    v_has_comment := (p_comment IS NOT NULL AND TRIM(p_comment) <> '');

    -- Phải truyền ít nhất 1 trong 2: số sao hoặc bình luận
    IF (p_stars IS NULL AND NOT v_has_comment) THEN
        RAISE EXCEPTION 'Phải cung cấp số sao đánh giá hoặc nội dung bình luận';
    END IF;

    -- Kiểm tra đơn hàng và mặt hàng trong 1 truy vấn duy nhất
    SELECT o.customer_id
    INTO v_owner_id
    FROM orders o
        JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.order_id = p_order_id
        AND oi.variant_id = p_variant_id;

    IF (v_owner_id IS NULL) THEN
        RAISE EXCEPTION 'Không tìm thấy mặt hàng % trong đơn hàng %', p_variant_id, p_order_id;
    END IF;

    -- Dùng IS DISTINCT FROM để chặn cả trường hợp p_customer_id IS NULL
    IF (v_owner_id IS DISTINCT FROM p_customer_id) THEN
        RAISE EXCEPTION 'Đơn hàng % không thuộc về khách hàng %', p_order_id, p_customer_id;
    END IF;

    -- Chấm sao (nếu có)
    IF (p_stars IS NOT NULL) THEN
        UPDATE order_items
        SET rating = p_stars
        WHERE order_id = p_order_id
            AND variant_id = p_variant_id;
    END IF;

    -- Thêm bình luận (nếu có; dùng CLOCK_TIMESTAMP để tránh trùng PK khi gọi 2 lần trong 1 transaction)
    IF (v_has_comment) THEN
        INSERT INTO reviews (order_id, variant_id, created_at, comment)
        VALUES (p_order_id, p_variant_id, CLOCK_TIMESTAMP(), TRIM(p_comment));
    END IF;
END;
$$
LANGUAGE plpgsql;


-- ============================================================================
-- PHẦN 2: CÁC FUNCTION BÁO CÁO & THỐNG KÊ THEO KHOẢNG THỜI GIAN
-- Thống nhất doanh số hàng hóa trước giảm giá, không gồm phí vận chuyển
-- ============================================================================

-- 5. fn_revenue_by_shop
-- Thống kê doanh số và số đơn hoàn thành theo từng shop trong khoảng ngày (kiêm Top Shops)
CREATE OR REPLACE FUNCTION fn_revenue_by_shop(
    IN p_from_date DATE,
    IN p_to_date DATE
)
RETURNS TABLE (
    shop_id INT,
    shop_name VARCHAR(150),
    order_count BIGINT,
    total_revenue NUMERIC,
    total_commission NUMERIC
) AS
$$
BEGIN
    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phải cung cấp đầy đủ ngày bắt đầu và ngày kết thúc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngày bắt đầu không được lớn hơn ngày kết thúc';
    END IF;

    RETURN QUERY
    SELECT
        s.shop_id,
        s.shop_name,
        COUNT(v.order_id) AS order_count,
        COALESCE(SUM(v.gross_revenue), 0) AS total_revenue,
        COALESCE(SUM(v.platform_commission), 0) AS total_commission
    FROM shops s
        LEFT JOIN v_order_revenue v ON s.shop_id = v.shop_id
            AND v.created_at >= p_from_date
            AND v.created_at < p_to_date + 1
    GROUP BY s.shop_id, s.shop_name
    ORDER BY total_revenue DESC, s.shop_id ASC;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 6. fn_revenue_by_category
-- Thống kê doanh số theo danh mục trong khoảng ngày, cộng dồn đệ quy danh mục con lên cha
CREATE OR REPLACE FUNCTION fn_revenue_by_category(
    IN p_from_date DATE,
    IN p_to_date DATE
)
RETURNS TABLE (
    category_id INT,
    category_name VARCHAR(100),
    total_revenue NUMERIC,
    total_commission NUMERIC
) AS
$$
BEGIN
    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phải cung cấp đầy đủ ngày bắt đầu và ngày kết thúc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngày bắt đầu không được lớn hơn ngày kết thúc';
    END IF;

    RETURN QUERY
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
            AND o.created_at >= p_from_date
            AND o.created_at < p_to_date + 1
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
END;
$$
LANGUAGE plpgsql
STABLE;


-- 7. fn_revenue_by_time
-- Chuỗi thời gian doanh số theo ngày ('day') hoặc tháng ('month'), toàn sàn hoặc 1 shop
CREATE OR REPLACE FUNCTION fn_revenue_by_time(
    IN p_from_date DATE,
    IN p_to_date DATE,
    IN p_granularity VARCHAR DEFAULT 'day',
    IN p_shop_id INT DEFAULT NULL
)
RETURNS TABLE (
    period DATE,
    order_count BIGINT,
    total_revenue NUMERIC,
    total_commission NUMERIC
) AS
$$
BEGIN
    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phải cung cấp đầy đủ ngày bắt đầu và ngày kết thúc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngày bắt đầu không được lớn hơn ngày kết thúc';
    END IF;

    IF (p_granularity IS NULL OR p_granularity NOT IN ('day', 'month')) THEN
        RAISE EXCEPTION 'p_granularity chỉ chấp nhận day hoặc month';
    END IF;

    RETURN QUERY
    SELECT
        DATE(DATE_TRUNC(p_granularity, v.created_at)) AS period,
        COUNT(v.order_id) AS order_count,
        COALESCE(SUM(v.gross_revenue), 0) AS total_revenue,
        COALESCE(SUM(v.platform_commission), 0) AS total_commission
    FROM v_order_revenue v
    WHERE v.created_at >= p_from_date
        AND v.created_at < p_to_date + 1
        AND (p_shop_id IS NULL OR v.shop_id = p_shop_id)
    GROUP BY DATE(DATE_TRUNC(p_granularity, v.created_at))
    ORDER BY period ASC;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 8. fn_top_products
-- Top n sản phẩm bán chạy nhất (toàn sàn hoặc theo 1 shop) trong khoảng ngày
CREATE OR REPLACE FUNCTION fn_top_products(
    IN p_top_n INT,
    IN p_from_date DATE,
    IN p_to_date DATE,
    IN p_shop_id INT DEFAULT NULL
)
RETURNS TABLE (
    product_id INT,
    product_name VARCHAR(200),
    shop_name VARCHAR(150),
    total_sold BIGINT,
    total_revenue NUMERIC
) AS
$$
BEGIN
    IF (p_top_n IS NULL OR p_top_n <= 0) THEN
        RAISE EXCEPTION 'p_top_n phải lớn hơn 0';
    END IF;

    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phải cung cấp đầy đủ ngày bắt đầu và ngày kết thúc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngày bắt đầu không được lớn hơn ngày kết thúc';
    END IF;

    RETURN QUERY
    SELECT
        p.product_id,
        p.product_name,
        s.shop_name,
        SUM(oi.quantity) AS total_sold,
        SUM(oi.quantity * oi.unit_price) AS total_revenue
    FROM orders o
        JOIN order_items oi ON oi.order_id = o.order_id
        JOIN variants v ON v.variant_id = oi.variant_id
        JOIN products p ON p.product_id = v.product_id
        JOIN shops s ON s.shop_id = p.shop_id
    WHERE o.order_status = 'Completed'
        AND o.created_at >= p_from_date
        AND o.created_at < p_to_date + 1
        AND (p_shop_id IS NULL OR o.shop_id = p_shop_id)
    GROUP BY p.product_id, p.product_name, s.shop_name
    ORDER BY total_sold DESC, total_revenue DESC, p.product_id ASC
    LIMIT p_top_n;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 9. fn_cancel_rate
-- Tính tổng số đơn, số đơn hủy và tỉ lệ hủy đơn (%) toàn sàn hoặc theo 1 shop
CREATE OR REPLACE FUNCTION fn_cancel_rate(
    IN p_from_date DATE,
    IN p_to_date DATE,
    IN p_shop_id INT DEFAULT NULL
)
RETURNS TABLE (
    total_orders BIGINT,
    canceled_orders BIGINT,
    cancel_rate_pct NUMERIC
) AS
$$
BEGIN
    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phải cung cấp đầy đủ ngày bắt đầu và ngày kết thúc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngày bắt đầu không được lớn hơn ngày kết thúc';
    END IF;

    RETURN QUERY
    SELECT
        COUNT(*) AS total_orders,
        COUNT(CASE WHEN o.order_status = 'Canceled' THEN 1 END) AS canceled_orders,
        CASE
            WHEN COUNT(*) = 0 THEN 0
            ELSE ROUND(
                100.0 * COUNT(CASE WHEN o.order_status = 'Canceled' THEN 1 END) / COUNT(*),
                2
            )
        END AS cancel_rate_pct
    FROM orders o
    WHERE o.created_at >= p_from_date
        AND o.created_at < p_to_date + 1
        AND (p_shop_id IS NULL OR o.shop_id = p_shop_id);
END;
$$
LANGUAGE plpgsql
STABLE;
