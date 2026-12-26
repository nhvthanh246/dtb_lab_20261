-- ============================================================================
-- PHAN 1: CAC FUNCTION NGHIEP VU (DA RA SOAT & HOAN THIEN)
-- Giu nguyen quan he 1-1 Accounts - Carts; dung UNION cho CTE de quy.
-- FOR UPDATE dung o fn_add_to_cart va fn_place_order de khoa gio hang dong bo.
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
-- Them bien the vao gio hang duy nhat (1-1) cua khach va cong don so luong.
-- Tra ve cart_id cua khach hang.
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
    -- Kiem tra so luong hop le
    IF (p_qty IS NULL OR p_qty <= 0) THEN
        RAISE EXCEPTION 'So luong them vao gio phai lon hon 0';
    END IF;

    -- Kiem tra tai khoan, lay va khoa gio hang duy nhat (1-1) de chong bam dup
    -- va dong bo voi fn_place_order
    SELECT a.status, c.cart_id
    INTO v_acc_status, v_cart_id
    FROM accounts a
        JOIN carts c ON c.customer_id = a.account_id
    WHERE a.account_id = p_customer_id
    FOR UPDATE OF c;

    IF (v_cart_id IS NULL) THEN
        RAISE EXCEPTION 'Khong tim thay tai khoan hoac gio hang cua khach hang %', p_customer_id;
    END IF;

    IF (v_acc_status <> 'active') THEN
        RAISE EXCEPTION 'Tai khoan khach hang dang bi khoa';
    END IF;

    -- Kiem tra bien the, san pham va shop dang mo ban
    SELECT v.stock_quantity, p.status, s.status
    INTO v_stock, v_prod_status, v_shop_status
    FROM variants v
        JOIN products p ON v.product_id = p.product_id
        JOIN shops s ON p.shop_id = s.shop_id
    WHERE v.variant_id = p_variant_id;

    IF (v_stock IS NULL) THEN
        RAISE EXCEPTION 'Khong tim thay bien the san pham %', p_variant_id;
    END IF;

    IF (v_prod_status <> 'active' OR v_shop_status <> 'active') THEN
        RAISE EXCEPTION 'San pham hoac gian hang hien khong mo ban';
    END IF;

    -- Kiem tra ton kho 1 lan duy nhat, sau do cong don hoac them moi vao cart_items
    SELECT ci.quantity
    INTO v_current_qty
    FROM cart_items ci
    WHERE ci.cart_id = v_cart_id
        AND ci.variant_id = p_variant_id;

    v_new_qty := COALESCE(v_current_qty, 0) + p_qty;

    IF (v_new_qty > v_stock) THEN
        RAISE EXCEPTION 'So luong trong gio vuot qua ton kho hien co (%)', v_stock;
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
BEGIN
    -- Kiem tra tham so dau vao
    v_shipping_fee := COALESCE(p_shipping_fee, 0);
    IF (v_shipping_fee < 0) THEN
        RAISE EXCEPTION 'Phi van chuyen khong duoc am';
    END IF;

    IF (p_payment_method IS NULL OR TRIM(p_payment_method) = '') THEN
        RAISE EXCEPTION 'Phai cung cap phuong thuc thanh toan';
    END IF;

    -- Kiem tra tai khoan, lay va khoa gio hang (1-1).
    -- Bam dat hang 2 lan: lan sau phai cho lan truoc xong, luc do gio da trong.
    SELECT a.status, c.cart_id
    INTO v_acc_status, v_cart_id
    FROM accounts a
        JOIN carts c ON c.customer_id = a.account_id
    WHERE a.account_id = p_customer_id
    FOR UPDATE OF c;

    IF (v_cart_id IS NULL) THEN
        RAISE EXCEPTION 'Khong tim thay tai khoan hoac gio hang cua khach hang %', p_customer_id;
    END IF;

    IF (v_acc_status <> 'active') THEN
        RAISE EXCEPTION 'Tai khoan khach hang dang bi khoa, khong the dat hang';
    END IF;

    -- Kiem tra gio hang co mat hang thuoc p_shop_id truoc khi tao don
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
    IF (p_shipping_address IS NULL OR TRIM(p_shipping_address) = '') THEN
        SELECT ad.address_name
        INTO v_shipping_address
        FROM addresses ad
        WHERE ad.account_id = p_customer_id
            AND ad.is_default = TRUE;

        IF (v_shipping_address IS NULL) THEN
            RAISE EXCEPTION 'Khach hang chua co dia chi giao hang mac dinh';
        END IF;
    ELSE
        v_shipping_address := TRIM(p_shipping_address);

        IF NOT EXISTS (
            SELECT 1
            FROM addresses ad
            WHERE ad.account_id = p_customer_id
                AND ad.address_name = v_shipping_address
        ) THEN
            RAISE EXCEPTION 'Dia chi giao hang khong thuoc tai khoan khach hang';
        END IF;
    END IF;

    -- Buoc 1: Tao don hang (dung DEFAULT cua bang cho voucher_id, shipment_id, order_status, created_at, discount_amount)
    INSERT INTO orders (shop_id, customer_id, shipping_address, shipping_fee, total_amount)
    VALUES (p_shop_id, p_customer_id, v_shipping_address, v_shipping_fee, v_shipping_fee)
    RETURNING order_id INTO v_order_id;

    -- Buoc 2: Chep cac mat hang cua shop vao order_items theo thu tu variant_id
    -- (khoa cung thu tu trong trigger 4 de tranh deadlock khi nhieu khach dat dong thoi)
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

    -- Buoc 3: Ap dung voucher (neu co) sau khi da co order_items
    IF (p_voucher_code IS NOT NULL AND TRIM(p_voucher_code) <> '') THEN
        SELECT vc.voucher_id
        INTO v_voucher_id
        FROM vouchers vc
        WHERE vc.code = TRIM(p_voucher_code);

        IF (v_voucher_id IS NULL) THEN
            RAISE EXCEPTION 'Khong tim thay ma voucher %', p_voucher_code;
        END IF;

        UPDATE orders
        SET voucher_id = v_voucher_id
        WHERE order_id = v_order_id;
    END IF;

    -- Buoc 4: Tao thanh toan ban dau (trg_payment_validate tu dien amount = total_amount cua don)
    INSERT INTO payments (order_id, method)
    VALUES (v_order_id, TRIM(p_payment_method));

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
-- Xac thuc dung chu don hang & mat hang thuoc don, sau do cham sao va/hoac them binh luan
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
    -- Kiem tra 1 lan duy nhat xem co noi dung binh luan hop le hay khong
    v_has_comment := (p_comment IS NOT NULL AND TRIM(p_comment) <> '');

    -- Phai truyen it nhat 1 trong 2: so sao hoac binh luan
    IF (p_stars IS NULL AND NOT v_has_comment) THEN
        RAISE EXCEPTION 'Phai cung cap so sao danh gia hoac noi dung binh luan';
    END IF;

    -- Kiem tra don hang va mat hang trong 1 truy van duy nhat
    SELECT o.customer_id
    INTO v_owner_id
    FROM orders o
        JOIN order_items oi ON oi.order_id = o.order_id
    WHERE o.order_id = p_order_id
        AND oi.variant_id = p_variant_id;

    IF (v_owner_id IS NULL) THEN
        RAISE EXCEPTION 'Khong tim thay mat hang % trong don hang %', p_variant_id, p_order_id;
    END IF;

    -- Dung IS DISTINCT FROM de chan ca truong hop p_customer_id IS NULL
    IF (v_owner_id IS DISTINCT FROM p_customer_id) THEN
        RAISE EXCEPTION 'Don hang % khong thuoc ve khach hang %', p_order_id, p_customer_id;
    END IF;

    -- Cham sao (neu co)
    IF (p_stars IS NOT NULL) THEN
        UPDATE order_items
        SET rating = p_stars
        WHERE order_id = p_order_id
            AND variant_id = p_variant_id;
    END IF;

    -- Them binh luan (neu co; dung CLOCK_TIMESTAMP de tranh trung PK khi goi 2 lan trong 1 transaction)
    IF (v_has_comment) THEN
        INSERT INTO reviews (order_id, variant_id, created_at, comment)
        VALUES (p_order_id, p_variant_id, CLOCK_TIMESTAMP(), TRIM(p_comment));
    END IF;
END;
$$
LANGUAGE plpgsql;


-- ============================================================================
-- PHAN 2: CAC FUNCTION BAO CAO & THONG KE THEO KHOANG THOI GIAN
-- Thong nhat doanh so hang hoa truoc giam gia, khong gom phi van chuyen
-- ============================================================================

-- 5. fn_revenue_by_shop
-- Thong ke doanh so va so don hoan thanh theo tung shop trong khoang ngay (kiem Top Shops)
CREATE OR REPLACE FUNCTION fn_revenue_by_shop(
    IN p_from_date DATE,
    IN p_to_date DATE
)
RETURNS TABLE (
    shop_id INT,
    shop_name VARCHAR(150),
    order_count BIGINT,
    total_revenue NUMERIC
) AS
$$
BEGIN
    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phai cung cap day du ngay bat dau va ngay ket thuc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngay bat dau khong duoc lon hon ngay ket thuc';
    END IF;

    RETURN QUERY
    SELECT
        s.shop_id,
        s.shop_name,
        COUNT(v.order_id) AS order_count,
        COALESCE(SUM(v.gross_revenue), 0) AS total_revenue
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
-- Thong ke doanh so theo danh muc trong khoang ngay, cong don de quy danh muc con len cha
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
    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phai cung cap day du ngay bat dau va ngay ket thuc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngay bat dau khong duoc lon hon ngay ket thuc';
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
            SUM(oi.quantity * oi.unit_price) AS revenue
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
        COALESCE(SUM(r.revenue), 0) AS total_revenue
    FROM category_tree ct
        LEFT JOIN completed_item_revenue r ON r.category_id = ct.sub_id
    GROUP BY ct.root_id, ct.root_name
    ORDER BY total_revenue DESC, ct.root_id ASC;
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
    order_count BIGINT,
    total_revenue NUMERIC
) AS
$$
BEGIN
    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phai cung cap day du ngay bat dau va ngay ket thuc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngay bat dau khong duoc lon hon ngay ket thuc';
    END IF;

    IF (p_granularity IS NULL OR p_granularity NOT IN ('day', 'month')) THEN
        RAISE EXCEPTION 'p_granularity chi chap nhan day hoac month';
    END IF;

    RETURN QUERY
    SELECT
        DATE(DATE_TRUNC(p_granularity, v.created_at)) AS period,
        COUNT(v.order_id) AS order_count,
        COALESCE(SUM(v.gross_revenue), 0) AS total_revenue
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
-- Top n san pham ban chay nhat (toan san hoac theo 1 shop) trong khoang ngay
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
        RAISE EXCEPTION 'p_top_n phai lon hon 0';
    END IF;

    IF (p_from_date IS NULL OR p_to_date IS NULL) THEN
        RAISE EXCEPTION 'Phai cung cap day du ngay bat dau va ngay ket thuc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngay bat dau khong duoc lon hon ngay ket thuc';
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
-- Tinh tong so don, so don huy va ti le huy don (%) toan san hoac theo 1 shop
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
        RAISE EXCEPTION 'Phai cung cap day du ngay bat dau va ngay ket thuc';
    END IF;

    IF (p_from_date > p_to_date) THEN
        RAISE EXCEPTION 'Ngay bat dau khong duoc lon hon ngay ket thuc';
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
