-- ============================================================================
-- PHAN 1: CAC FUNCTION NGHIEP VU
-- ============================================================================

-- 1. fn_search_products
-- Tim kiem va loc san pham theo tu khoa, cay danh muc da cap,
-- khoang gia thuc te cua bien the va diem danh gia toi thieu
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
    total_stock INT,
    avg_rating NUMERIC,
    rating_count INT,
    sold_count INT
) AS
$$
BEGIN
    IF (p_category_id IS NOT NULL) THEN
        RETURN QUERY
        WITH RECURSIVE sub_categories AS (
            SELECT c.category_id
            FROM categories c
            WHERE c.category_id = p_category_id
            UNION ALL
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
            v.avg_rating,
            v.rating_count,
            v.sold_count
        FROM v_product_listing v
        WHERE v.category_id IN (SELECT sc.category_id FROM sub_categories sc)
            AND (p_keyword IS NULL OR LOWER(v.product_name) LIKE LOWER('%' || p_keyword || '%'))
            AND (p_min_rating IS NULL OR v.avg_rating >= p_min_rating)
            AND EXISTS (
                SELECT 1
                FROM variants var
                WHERE var.product_id = v.product_id
                    AND (p_min_price IS NULL OR var.unit_price >= p_min_price)
                    AND (p_max_price IS NULL OR var.unit_price <= p_max_price)
            )
        ORDER BY v.sold_count DESC, v.product_id ASC;
    ELSE
        RETURN QUERY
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
            v.avg_rating,
            v.rating_count,
            v.sold_count
        FROM v_product_listing v
        WHERE (p_keyword IS NULL OR LOWER(v.product_name) LIKE LOWER('%' || p_keyword || '%'))
            AND (p_min_rating IS NULL OR v.avg_rating >= p_min_rating)
            AND EXISTS (
                SELECT 1
                FROM variants var
                WHERE var.product_id = v.product_id
                    AND (p_min_price IS NULL OR var.unit_price >= p_min_price)
                    AND (p_max_price IS NULL OR var.unit_price <= p_max_price)
            )
        ORDER BY v.sold_count DESC, v.product_id ASC;
    END IF;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 2. fn_add_to_cart
-- Them bien the vao gio hang duy nhat (1-1) cua khach va cong don so luong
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
    v_current_qty INT := 0;
BEGIN
    -- Kiem tra so luong hop le
    IF (p_qty IS NULL OR p_qty <= 0) THEN
        RAISE EXCEPTION 'So luong them vao gio phai lon hon 0';
    END IF;

    -- Kiem tra tai khoan khach hang dang hoat dong
    SELECT a.status
    INTO v_acc_status
    FROM accounts a
    WHERE a.account_id = p_customer_id;

    IF (NOT FOUND) THEN
        RAISE EXCEPTION 'Khong tim thay tai khoan khach hang %', p_customer_id;
    END IF;

    IF (v_acc_status <> 'active') THEN
        RAISE EXCEPTION 'Tai khoan khach hang dang bi khoa';
    END IF;

    -- Lay va khoa dong gio hang duy nhat cua khach de tranh xung dot dong thoi
    SELECT c.cart_id
    INTO v_cart_id
    FROM carts c
    WHERE c.customer_id = p_customer_id
    FOR UPDATE;

    IF (NOT FOUND) THEN
        RAISE EXCEPTION 'Khong tim thay gio hang cua tai khoan %', p_customer_id;
    END IF;

    -- Kiem tra bien the, san pham va shop dang mo ban
    SELECT v.stock_quantity, p.status, s.status
    INTO v_stock, v_prod_status, v_shop_status
    FROM variants v
        JOIN products p ON v.product_id = p.product_id
        JOIN shops s ON p.shop_id = s.shop_id
    WHERE v.variant_id = p_variant_id;

    IF (NOT FOUND) THEN
        RAISE EXCEPTION 'Khong tim thay bien the san pham %', p_variant_id;
    END IF;

    IF (v_prod_status <> 'active' OR v_shop_status <> 'active') THEN
        RAISE EXCEPTION 'San pham hoac gian hang hien khong mo ban';
    END IF;

    -- Cong don neu da co trong gio, nguoc lai them moi
    IF EXISTS (
        SELECT 1
        FROM cart_items ci
        WHERE ci.cart_id = v_cart_id
            AND ci.variant_id = p_variant_id
    ) THEN
        SELECT ci.quantity
        INTO v_current_qty
        FROM cart_items ci
        WHERE ci.cart_id = v_cart_id
            AND ci.variant_id = p_variant_id;

        IF (v_current_qty + p_qty > v_stock) THEN
            RAISE EXCEPTION 'Tong so luong trong gio vuot qua ton kho hien co (%)', v_stock;
        END IF;

        UPDATE cart_items
        SET quantity = quantity + p_qty
        WHERE cart_id = v_cart_id
            AND variant_id = p_variant_id;
    ELSE
        IF (p_qty > v_stock) THEN
            RAISE EXCEPTION 'So luong dat vuot qua ton kho hien co (%)', v_stock;
        END IF;

        INSERT INTO cart_items (cart_id, variant_id, quantity)
        VALUES (v_cart_id, p_variant_id, p_qty);
    END IF;

    RETURN v_cart_id;
END;
$$
LANGUAGE plpgsql;


-- 3. fn_place_order
-- Dat tron goi 1 don hang cho 1 shop tu gio hang 1-1 cua khach.
-- Khi gio co nhieu shop, backend goi ham nay cho tung shop trong cung 1 transaction.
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
    v_total_amount NUMERIC(12, 2);
BEGIN
    -- Gan ro gia tri phi van chuyen va kiem tra >= 0
    v_shipping_fee := COALESCE(p_shipping_fee, 0);
    IF (v_shipping_fee < 0) THEN
        RAISE EXCEPTION 'Phi van chuyen khong duoc am';
    END IF;

    -- Kiem tra tai khoan khach hang dang hoat dong
    SELECT a.status
    INTO v_acc_status
    FROM accounts a
    WHERE a.account_id = p_customer_id;

    IF (NOT FOUND) THEN
        RAISE EXCEPTION 'Khong tim thay tai khoan khach hang %', p_customer_id;
    END IF;

    IF (v_acc_status <> 'active') THEN
        RAISE EXCEPTION 'Tai khoan khach hang dang bi khoa, khong the dat hang';
    END IF;

    -- Khoa gio hang duy nhat cua khach de tranh bam dup dat trung don
    SELECT c.cart_id
    INTO v_cart_id
    FROM carts c
    WHERE c.customer_id = p_customer_id
    FOR UPDATE;

    IF (NOT FOUND) THEN
        RAISE EXCEPTION 'Khong tim thay gio hang cua tai khoan %', p_customer_id;
    END IF;

    -- Kiem tra gio hang co it nhat 1 mon thuoc p_shop_id
    IF NOT EXISTS (
        SELECT 1
        FROM cart_items ci
            JOIN variants v ON ci.variant_id = v.variant_id
            JOIN products p ON v.product_id = p.product_id
        WHERE ci.cart_id = v_cart_id
            AND p.shop_id = p_shop_id
    ) THEN
        RAISE EXCEPTION 'Khong co mat hang nao thuoc shop % trong gio hang', p_shop_id;
    END IF;

    -- Xac dinh va kiem tra dia chi giao hang thuoc khach hang
    IF (p_shipping_address IS NULL) THEN
        SELECT ad.address_name
        INTO v_shipping_address
        FROM addresses ad
        WHERE ad.account_id = p_customer_id
            AND ad.is_default = TRUE;

        IF (NOT FOUND) THEN
            RAISE EXCEPTION 'Khach hang chua co dia chi giao hang mac dinh';
        END IF;
    ELSE
        IF NOT EXISTS (
            SELECT 1
            FROM addresses ad
            WHERE ad.account_id = p_customer_id
                AND ad.address_name = p_shipping_address
        ) THEN
            RAISE EXCEPTION 'Dia chi giao hang khong thuoc tai khoan khach hang';
        END IF;

        v_shipping_address := p_shipping_address;
    END IF;

    -- Buoc 1: Tao don hang voi voucher_id = NULL va luu snapshot dia chi
    INSERT INTO orders (
        shop_id,
        customer_id,
        voucher_id,
        shipment_id,
        shipping_address,
        shipping_fee,
        order_status,
        created_at,
        discount_amount,
        total_amount
    )
    VALUES (
        p_shop_id,
        p_customer_id,
        NULL,
        NULL,
        v_shipping_address,
        v_shipping_fee,
        'Pending confirmation',
        CURRENT_TIMESTAMP,
        0,
        v_shipping_fee
    )
    RETURNING order_id INTO v_order_id;

    -- Buoc 2: Chep cac mat hang cua shop vao order_items (sap xep theo variant_id)
    INSERT INTO order_items (order_id, variant_id, quantity, unit_price, rating)
    SELECT
        v_order_id,
        ci.variant_id,
        ci.quantity,
        v.unit_price,
        NULL
    FROM cart_items ci
        JOIN variants v ON ci.variant_id = v.variant_id
        JOIN products p ON v.product_id = p.product_id
    WHERE ci.cart_id = v_cart_id
        AND p.shop_id = p_shop_id
    ORDER BY ci.variant_id ASC;

    -- Buoc 3: Ap dung voucher (neu co) sau khi da co order_items
    IF (p_voucher_code IS NOT NULL AND TRIM(p_voucher_code) <> '') THEN
        SELECT vc.voucher_id
        INTO v_voucher_id
        FROM vouchers vc
        WHERE vc.code = p_voucher_code;

        IF (NOT FOUND) THEN
            RAISE EXCEPTION 'Khong tim thay ma voucher %', p_voucher_code;
        END IF;

        UPDATE orders
        SET voucher_id = v_voucher_id
        WHERE order_id = v_order_id;
    END IF;

    -- Buoc 4: Tao ban ghi thanh toan ban dau o trang thai pending
    SELECT o.total_amount
    INTO v_total_amount
    FROM orders o
    WHERE o.order_id = v_order_id;

    INSERT INTO payments (order_id, method, status, amount, created_at)
    VALUES (v_order_id, p_payment_method, 'pending', v_total_amount, CURRENT_TIMESTAMP);

    -- Buoc 5: Xoa chi cac mat hang vua dat khoi cart_items (khong xoa carts)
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
-- Xac thuc dung chu don hang, sau do cham sao (order_items) va/hoac them binh luan (reviews)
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
BEGIN
    -- Phai truyen it nhat 1 trong 2: so sao hoac binh luan
    IF (p_stars IS NULL AND (p_comment IS NULL OR TRIM(p_comment) = '')) THEN
        RAISE EXCEPTION 'Phai cung cap so sao danh gia hoac noi dung binh luan';
    END IF;

    -- Kiem tra don hang thuoc dung khach hang
    SELECT o.customer_id
    INTO v_owner_id
    FROM orders o
    WHERE o.order_id = p_order_id;

    IF (NOT FOUND) THEN
        RAISE EXCEPTION 'Khong tim thay don hang %', p_order_id;
    END IF;

    IF (v_owner_id <> p_customer_id) THEN
        RAISE EXCEPTION 'Don hang % khong thuoc ve khach hang %', p_order_id, p_customer_id;
    END IF;

    -- Cham sao (neu co)
    IF (p_stars IS NOT NULL) THEN
        UPDATE order_items
        SET rating = p_stars
        WHERE order_id = p_order_id
            AND variant_id = p_variant_id;

        IF (NOT FOUND) THEN
            RAISE EXCEPTION 'Mat hang % khong co trong don hang %', p_variant_id, p_order_id;
        END IF;
    END IF;

    -- Them binh luan (neu co)
    IF (p_comment IS NOT NULL AND TRIM(p_comment) <> '') THEN
        INSERT INTO reviews (order_id, variant_id, created_at, comment)
        VALUES (p_order_id, p_variant_id, CURRENT_TIMESTAMP, p_comment);
    END IF;
END;
$$
LANGUAGE plpgsql;


-- ============================================================================
-- PHAN 2: CAC FUNCTION BAO CAO & THONG KE
-- Thong nhat doanh so hang hoa truoc giam gia, khong gom phi van chuyen
-- ============================================================================

-- 5. fn_revenue_by_shop
-- Thong ke doanh so va so don hoan thanh theo tung shop (sap giam dan kiem Top Shops)
CREATE OR REPLACE FUNCTION fn_revenue_by_shop(
    IN p_from_date DATE,
    IN p_to_date DATE
)
RETURNS TABLE (
    shop_id INT,
    shop_name VARCHAR(150),
    order_count INT,
    total_revenue NUMERIC
) AS
$$
BEGIN
    RETURN QUERY
    SELECT
        s.shop_id,
        s.shop_name,
        CAST(COUNT(v.order_id) AS INT) AS order_count,
        COALESCE(SUM(v.gross_revenue), 0) AS total_revenue
    FROM shops s
        LEFT JOIN v_order_revenue v ON s.shop_id = v.shop_id
            AND CAST(v.created_at AS DATE) BETWEEN p_from_date AND p_to_date
    GROUP BY s.shop_id, s.shop_name
    ORDER BY total_revenue DESC, s.shop_id ASC;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 6. fn_revenue_by_category
-- Thong ke doanh so theo danh muc, cong don de quy tu danh muc con len danh muc cha
CREATE OR REPLACE FUNCTION fn_revenue_by_category(
    IN p_from_date DATE,
    IN p_to_date DATE
)
RETURNS TABLE (
    category_id INT,
    category_name VARCHAR(100),
    total_revenue NUMERIC
) AS
$$
BEGIN
    RETURN QUERY
    WITH RECURSIVE category_tree AS (
        -- Moi danh muc bao gom chinh no
        SELECT c.category_id AS root_id, c.category_id AS sub_id
        FROM categories c
        UNION ALL
        -- Mo rong xuong cac danh muc con chau
        SELECT ct.root_id, c.category_id AS sub_id
        FROM category_tree ct
            JOIN categories c ON c.parent_category_id = ct.sub_id
    ),
    completed_item_revenue AS (
        SELECT
            p.category_id,
            SUM(oi.quantity * oi.unit_price) AS revenue
        FROM orders o
            JOIN order_items oi ON oi.order_id = o.order_id
            JOIN variants v ON v.variant_id = oi.variant_id
            JOIN products p ON p.product_id = v.product_id
        WHERE o.order_status = 'Completed'
            AND CAST(o.created_at AS DATE) BETWEEN p_from_date AND p_to_date
        GROUP BY p.category_id
    )
    SELECT
        c.category_id,
        c.category_name,
        COALESCE(SUM(r.revenue), 0) AS total_revenue
    FROM categories c
        LEFT JOIN category_tree ct ON ct.root_id = c.category_id
        LEFT JOIN completed_item_revenue r ON r.category_id = ct.sub_id
    GROUP BY c.category_id, c.category_name
    ORDER BY total_revenue DESC, c.category_id ASC;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 7. fn_revenue_by_time
-- Chuoi thoi gian doanh so theo ngay ('day') hoac thang ('month'), toan san hoac 1 shop
CREATE OR REPLACE FUNCTION fn_revenue_by_time(
    IN p_from_date DATE,
    IN p_to_date DATE,
    IN p_granularity VARCHAR DEFAULT 'day',
    IN p_shop_id INT DEFAULT NULL
)
RETURNS TABLE (
    period DATE,
    order_count INT,
    total_revenue NUMERIC
) AS
$$
BEGIN
    IF (p_granularity NOT IN ('day', 'month')) THEN
        RAISE EXCEPTION 'p_granularity chi chap nhan day hoac month';
    END IF;

    RETURN QUERY
    SELECT
        CAST(DATE_TRUNC(p_granularity, v.created_at) AS DATE) AS period,
        CAST(COUNT(v.order_id) AS INT) AS order_count,
        COALESCE(SUM(v.gross_revenue), 0) AS total_revenue
    FROM v_order_revenue v
    WHERE CAST(v.created_at AS DATE) BETWEEN p_from_date AND p_to_date
        AND (p_shop_id IS NULL OR v.shop_id = p_shop_id)
    GROUP BY CAST(DATE_TRUNC(p_granularity, v.created_at) AS DATE)
    ORDER BY period ASC;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 8. fn_top_products
-- Top n san pham ban chay nhat (toan san hoac theo 1 shop)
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
    total_sold INT,
    total_revenue NUMERIC
) AS
$$
BEGIN
    IF (p_top_n IS NULL OR p_top_n <= 0) THEN
        RAISE EXCEPTION 'p_top_n phai lon hon 0';
    END IF;

    RETURN QUERY
    SELECT
        p.product_id,
        p.product_name,
        s.shop_name,
        CAST(SUM(oi.quantity) AS INT) AS total_sold,
        SUM(oi.quantity * oi.unit_price) AS total_revenue
    FROM orders o
        JOIN order_items oi ON oi.order_id = o.order_id
        JOIN variants v ON v.variant_id = oi.variant_id
        JOIN products p ON p.product_id = v.product_id
        JOIN shops s ON s.shop_id = p.shop_id
    WHERE o.order_status = 'Completed'
        AND CAST(o.created_at AS DATE) BETWEEN p_from_date AND p_to_date
        AND (p_shop_id IS NULL OR p.shop_id = p_shop_id)
    GROUP BY p.product_id, p.product_name, s.shop_name
    ORDER BY total_sold DESC, total_revenue DESC, p.product_id ASC
    LIMIT p_top_n;
END;
$$
LANGUAGE plpgsql
STABLE;


-- 9. fn_cancel_rate
-- Tinh tong so don, so don huy va ti le huy don (%) toan san hoac theo 1 shop
CREATE OR REPLACE FUNCTION fn_cancel_rate(
    IN p_from_date DATE,
    IN p_to_date DATE,
    IN p_shop_id INT DEFAULT NULL
)
RETURNS TABLE (
    total_orders INT,
    canceled_orders INT,
    cancel_rate_pct NUMERIC
) AS
$$
BEGIN
    RETURN QUERY
    SELECT
        CAST(COUNT(*) AS INT) AS total_orders,
        CAST(
            COALESCE(SUM(CASE WHEN o.order_status = 'Canceled' THEN 1 ELSE 0 END), 0)
            AS INT
        ) AS canceled_orders,
        COALESCE(
            ROUND(
                100.0 * SUM(CASE WHEN o.order_status = 'Canceled' THEN 1 ELSE 0 END)
                / NULLIF(COUNT(*), 0),
                2
            ),
            0
        ) AS cancel_rate_pct
    FROM orders o
    WHERE CAST(o.created_at AS DATE) BETWEEN p_from_date AND p_to_date
        AND (p_shop_id IS NULL OR o.shop_id = p_shop_id);
END;
$$
LANGUAGE plpgsql
STABLE;
