-- ============================================================================
-- CAC TRIGGER (PHIEN BAN CHINH SUA V1 - 11 TRIGGER CHUAN)
-- Khop 100% voi 01_schema.sql (14 bang) va triggerviewfunction_chinh_sua_v1.md.
-- Khong dung pg_trigger_depth(), DEFERRABLE INITIALLY DEFERRED, FOR UPDATE,
-- NOT FOUND, %ROWTYPE hay vong LOOP thua.
-- ============================================================================


-- ============================================================================
-- GIAI DOAN 1: TAI KHOAN, GIO HANG (1-1) & DIA CHI
-- ============================================================================

-- 1. trg_account_create_cart
-- Tu dong tao dung 1 gio hang ngay khi dang ky tai khoan moi (quan he 1-1)
CREATE OR REPLACE FUNCTION fn_trg_account_create_cart()
RETURNS TRIGGER AS
$$
BEGIN
    INSERT INTO carts (customer_id)
    VALUES (NEW.account_id);

    RETURN NULL;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_account_create_cart ON accounts;
CREATE TRIGGER trg_account_create_cart
AFTER INSERT ON accounts
FOR EACH ROW
EXECUTE FUNCTION fn_trg_account_create_cart();


-- 2. trg_address_single_default
-- Dam bao tai khoan co luu dia chi thi luon co dung 1 dia chi mac dinh.
-- Doi dia chi mac dinh bang 1 lenh:
--   UPDATE addresses SET is_default = (address_name = 'dia_chi_moi') WHERE account_id = ...;
CREATE OR REPLACE FUNCTION fn_trg_address_single_default()
RETURNS TRIGGER AS
$$
BEGIN
    IF EXISTS (
        SELECT account_id
        FROM addresses
        GROUP BY account_id
        HAVING COUNT(CASE WHEN is_default THEN 1 END) <> 1
    ) THEN
        RAISE EXCEPTION 'Moi tai khoan co dia chi phai co dung 1 dia chi mac dinh';
    END IF;

    RETURN NULL;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_address_single_default ON addresses;
CREATE TRIGGER trg_address_single_default
AFTER INSERT OR UPDATE OF is_default OR DELETE ON addresses
FOR EACH STATEMENT
EXECUTE FUNCTION fn_trg_address_single_default();


-- ============================================================================
-- GIAI DOAN 2: MO GIAN HANG & DANG SAN PHAM
-- ============================================================================

-- 3. trg_product_require_variant
-- Ngan xoa bien the cuoi cung cua mot san pham.
-- (Khi tao san pham moi, backend chen products va bien the dau tien trong cung 1 transaction.)
CREATE OR REPLACE FUNCTION fn_trg_product_require_variant()
RETURNS TRIGGER AS
$$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM variants
        WHERE product_id = OLD.product_id
    ) THEN
        RAISE EXCEPTION 'Khong the xoa bien the cuoi cung cua san pham %', OLD.product_id;
    END IF;

    RETURN NULL;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_product_require_variant ON products;
DROP TRIGGER IF EXISTS trg_product_require_variant ON variants;
CREATE TRIGGER trg_product_require_variant
AFTER DELETE ON variants
FOR EACH ROW
EXECUTE FUNCTION fn_trg_product_require_variant();


-- ============================================================================
-- GIAI DOAN 4: DAT HANG, AP VOUCHER & THANH TOAN
-- ============================================================================

-- 4. trg_order_item_before_insert
-- Kiem tra don cho xac nhan & chua thanh toan, kiem tra shop/trang thai/ton kho,
-- tru ton kho, chot snapshot unit_price va ep rating = NULL
CREATE OR REPLACE FUNCTION fn_trg_order_item_before_insert()
RETURNS TRIGGER AS
$$
DECLARE
    v_order_status VARCHAR(30);
    v_order_shop_id INT;
    v_price NUMERIC(12, 2);
    v_stock INT;
    v_product_shop_id INT;
    v_product_status VARCHAR(20);
    v_shop_status VARCHAR(20);
BEGIN
    -- Kiem tra don hang
    SELECT o.order_status, o.shop_id
    INTO v_order_status, v_order_shop_id
    FROM orders o
    WHERE o.order_id = NEW.order_id;

    IF (v_order_status IS NULL) THEN
        RAISE EXCEPTION 'Don hang % khong ton tai', NEW.order_id;
    END IF;

    IF (v_order_status <> 'Pending confirmation') THEN
        RAISE EXCEPTION 'Chi them duoc mat hang khi don % dang cho xac nhan', NEW.order_id;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM payments p
        WHERE p.order_id = NEW.order_id
    ) THEN
        RAISE EXCEPTION 'Don % da tao thanh toan, khong the them mat hang', NEW.order_id;
    END IF;

    -- Kiem tra bien the, san pham, shop va ton kho
    SELECT v.unit_price, v.stock_quantity, p.shop_id, p.status, s.status
    INTO v_price, v_stock, v_product_shop_id, v_product_status, v_shop_status
    FROM variants v
        JOIN products p ON p.product_id = v.product_id
        JOIN shops s ON s.shop_id = p.shop_id
    WHERE v.variant_id = NEW.variant_id;

    IF (v_stock IS NULL) THEN
        RAISE EXCEPTION 'Bien the % khong ton tai', NEW.variant_id;
    END IF;

    IF (v_product_shop_id <> v_order_shop_id) THEN
        RAISE EXCEPTION 'Bien the % khong thuoc shop cua don %', NEW.variant_id, NEW.order_id;
    END IF;

    IF (v_product_status <> 'active' OR v_shop_status <> 'active') THEN
        RAISE EXCEPTION 'Bien the % hien khong duoc mo ban', NEW.variant_id;
    END IF;

    IF (v_stock < NEW.quantity) THEN
        RAISE EXCEPTION 'Bien the % khong du ton kho (con %, can %)', NEW.variant_id, v_stock, NEW.quantity;
    END IF;

    -- Tru ton kho (CHECK stock_quantity >= 0 bao ve khong am kho)
    UPDATE variants
    SET stock_quantity = stock_quantity - NEW.quantity
    WHERE variant_id = NEW.variant_id;

    -- Chot gia tai thoi diem dat va chua cham sao
    NEW.unit_price := v_price;
    NEW.rating := NULL;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_item_before_insert ON order_items;
CREATE TRIGGER trg_order_item_before_insert
BEFORE INSERT ON order_items
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_item_before_insert();


-- 5. trg_order_item_recalc_total
-- Cap nhat orders.total_amount sau khi them mat hang vao don
CREATE OR REPLACE FUNCTION fn_trg_order_item_recalc_total()
RETURNS TRIGGER AS
$$
DECLARE
    v_items_total NUMERIC(12, 2);
BEGIN
    SELECT COALESCE(SUM(oi.quantity * oi.unit_price), 0)
    INTO v_items_total
    FROM order_items oi
    WHERE oi.order_id = NEW.order_id;

    UPDATE orders
    SET total_amount = GREATEST(0, v_items_total + shipping_fee - discount_amount)
    WHERE order_id = NEW.order_id;

    RETURN NULL;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_item_recalc_total ON order_items;
CREATE TRIGGER trg_order_item_recalc_total
AFTER INSERT ON order_items
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_item_recalc_total();


-- 6. trg_order_apply_voucher
-- Kiem tra & ap voucher giam phang (flat value), cam doi/go voucher da ap,
-- chong cong trung used_count va cam ap sau khi da tao thanh toan
CREATE OR REPLACE FUNCTION fn_trg_order_apply_voucher()
RETURNS TRIGGER AS
$$
DECLARE
    v_items_total NUMERIC(12, 2);
    v_code VARCHAR(50);
    v_shop_id INT;
    v_start_time TIMESTAMP;
    v_end_time TIMESTAMP;
    v_min_order NUMERIC(12, 2);
    v_usage_limit INT;
    v_used_count INT;
    v_discount_value NUMERIC(12, 2);
BEGIN
    -- Phai tao don va them order_items truoc khi ap voucher
    IF (TG_OP = 'INSERT') THEN
        IF (NEW.voucher_id IS NOT NULL) THEN
            RAISE EXCEPTION 'Phai them mat hang vao don truoc khi ap voucher';
        END IF;

        RETURN NEW;
    END IF;

    -- Don da ap voucher: giu nguyen ma cu thi bo qua, doi hoac go thi bao loi
    IF (OLD.voucher_id IS NOT NULL) THEN
        IF (NEW.voucher_id = OLD.voucher_id) THEN
            RETURN NEW;
        END IF;

        RAISE EXCEPTION 'Don % da ap voucher, khong duoc doi hoac go', OLD.order_id;
    END IF;

    -- Khong ap voucher
    IF (NEW.voucher_id IS NULL) THEN
        RETURN NEW;
    END IF;

    -- Kiem tra trang thai don va chua tao thanh toan
    IF (NEW.order_status <> 'Pending confirmation') THEN
        RAISE EXCEPTION 'Chi ap voucher khi don dang cho xac nhan';
    END IF;

    IF EXISTS (
        SELECT 1
        FROM payments p
        WHERE p.order_id = NEW.order_id
    ) THEN
        RAISE EXCEPTION 'Don % da tao thanh toan, khong the ap voucher', NEW.order_id;
    END IF;

    -- Tinh tong tien hang
    SELECT COALESCE(SUM(oi.quantity * oi.unit_price), 0)
    INTO v_items_total
    FROM order_items oi
    WHERE oi.order_id = NEW.order_id;

    IF (v_items_total <= 0) THEN
        RAISE EXCEPTION 'Don chua co mat hang, khong the ap voucher';
    END IF;

    -- Kiem tra dieu kien voucher
    SELECT vc.code, vc.shop_id, vc.start_time, vc.end_time,
           vc.minimum_order_value, vc.usage_limit, vc.used_count, vc.discount_value
    INTO v_code, v_shop_id, v_start_time, v_end_time,
         v_min_order, v_usage_limit, v_used_count, v_discount_value
    FROM vouchers vc
    WHERE vc.voucher_id = NEW.voucher_id;

    IF (v_code IS NULL) THEN
        RAISE EXCEPTION 'Voucher % khong ton tai', NEW.voucher_id;
    END IF;

    IF (CURRENT_TIMESTAMP < v_start_time OR CURRENT_TIMESTAMP > v_end_time) THEN
        RAISE EXCEPTION 'Voucher % khong trong thoi gian hieu luc', v_code;
    END IF;

    IF (v_shop_id IS NOT NULL AND v_shop_id <> NEW.shop_id) THEN
        RAISE EXCEPTION 'Voucher % khong ap dung cho shop nay', v_code;
    END IF;

    IF (v_used_count >= v_usage_limit) THEN
        RAISE EXCEPTION 'Voucher % da het luot su dung', v_code;
    END IF;

    IF (v_items_total < v_min_order) THEN
        RAISE EXCEPTION 'Don chua dat gia tri toi thieu (%) de dung voucher %', v_min_order, v_code;
    END IF;

    -- Ghi nhan luot dung va tinh tien giam / tong tien don
    UPDATE vouchers
    SET used_count = used_count + 1
    WHERE voucher_id = NEW.voucher_id;

    NEW.discount_amount := LEAST(v_discount_value, v_items_total);
    NEW.total_amount := GREATEST(0, v_items_total + NEW.shipping_fee - NEW.discount_amount);

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_apply_voucher ON orders;
CREATE TRIGGER trg_order_apply_voucher
BEFORE INSERT OR UPDATE OF voucher_id ON orders
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_apply_voucher();


-- 7. trg_payment_validate
-- Bat buoc thanh toan moi o trang thai pending, chot amount = orders.total_amount,
-- chan qua 1 giao dich success cho cung 1 don va khoa luong trang thai 1 chieu
CREATE OR REPLACE FUNCTION fn_trg_payment_validate()
RETURNS TRIGGER AS
$$
DECLARE
    v_order_status VARCHAR(30);
    v_total_amount NUMERIC(12, 2);
BEGIN
    SELECT o.order_status, o.total_amount
    INTO v_order_status, v_total_amount
    FROM orders o
    WHERE o.order_id = NEW.order_id;

    IF (v_order_status IS NULL) THEN
        RAISE EXCEPTION 'Don hang % khong ton tai', NEW.order_id;
    END IF;

    IF (TG_OP = 'INSERT') THEN
        IF (NEW.status <> 'pending') THEN
            RAISE EXCEPTION 'Thanh toan moi phai o trang thai pending';
        END IF;

        IF (v_order_status IN ('Canceled', 'Failed', 'Completed')) THEN
            RAISE EXCEPTION 'Khong tao thanh toan cho don dang o trang thai %', v_order_status;
        END IF;

        IF EXISTS (
            SELECT 1
            FROM payments p
            WHERE p.order_id = NEW.order_id
                AND p.status = 'success'
        ) THEN
            RAISE EXCEPTION 'Don % da co thanh toan thanh cong', NEW.order_id;
        END IF;

        NEW.amount := v_total_amount;
    ELSE
        IF (NEW.order_id <> OLD.order_id OR NEW.amount <> OLD.amount OR NEW.method <> OLD.method) THEN
            RAISE EXCEPTION 'Khong duoc sua don hang, so tien hoac phuong thuc thanh toan';
        END IF;

        IF (NEW.status <> OLD.status) THEN
            IF (OLD.status <> 'pending') THEN
                RAISE EXCEPTION 'Thanh toan da %, khong the doi trang thai', OLD.status;
            END IF;

            IF (NEW.status = 'success') THEN
                IF (v_order_status IN ('Canceled', 'Failed')) THEN
                    RAISE EXCEPTION 'Don da %, khong the ghi nhan thanh toan thanh cong', v_order_status;
                END IF;

                IF EXISTS (
                    SELECT 1
                    FROM payments p
                    WHERE p.order_id = NEW.order_id
                        AND p.status = 'success'
                        AND p.payment_id <> NEW.payment_id
                ) THEN
                    RAISE EXCEPTION 'Don % da co giao dich thanh toan thanh cong khac', NEW.order_id;
                END IF;
            END IF;
        END IF;
    END IF;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_payment_validate ON payments;
CREATE TRIGGER trg_payment_validate
BEFORE INSERT OR UPDATE ON payments
FOR EACH ROW
EXECUTE FUNCTION fn_trg_payment_validate();


-- ============================================================================
-- GIAI DOAN 5: XU LY DON HANG, GIAO HANG & HUY DON
-- ============================================================================

-- 8. trg_order_status_transition
-- Cuong che may trang thai don hang, khoa shipment_id khi da giao van chuyen
-- va bat buoc co thanh toan success truoc khi Completed
CREATE OR REPLACE FUNCTION fn_trg_order_status_transition()
RETURNS TRIGGER AS
$$
BEGIN
    IF (NEW.order_status <> OLD.order_status) THEN
        IF NOT (
               (OLD.order_status = 'Pending confirmation' AND NEW.order_status IN ('Confirmed', 'Canceled'))
            OR (OLD.order_status = 'Confirmed'            AND NEW.order_status IN ('In Transit', 'Canceled'))
            OR (OLD.order_status = 'In Transit'           AND NEW.order_status IN ('Delivered', 'Failed'))
            OR (OLD.order_status = 'Delivered'            AND NEW.order_status = 'Completed')
        ) THEN
            RAISE EXCEPTION 'Khong the chuyen don % tu % sang %',
                OLD.order_id, OLD.order_status, NEW.order_status;
        END IF;

        IF (NEW.order_status = 'Completed' AND NOT EXISTS (
            SELECT 1
            FROM payments p
            WHERE p.order_id = NEW.order_id
                AND p.status = 'success'
        )) THEN
            RAISE EXCEPTION 'Don % chua thanh toan thanh cong, chua the hoan thanh', NEW.order_id;
        END IF;
    END IF;

    IF (OLD.order_status IN ('In Transit', 'Delivered', 'Completed', 'Failed')
        AND NEW.shipment_id IS DISTINCT FROM OLD.shipment_id) THEN
        RAISE EXCEPTION 'Don % da giao van chuyen, khong the doi don vi van chuyen', OLD.order_id;
    END IF;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_status_transition ON orders;
CREATE TRIGGER trg_order_status_transition
BEFORE UPDATE OF order_status, shipment_id ON orders
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_status_transition();


-- 9. trg_order_cancel_restore
-- Hoan ton kho khi don Canceled/Failed (bang 1 lenh UPDATE ... FROM)
-- va hoan 1 luot dung voucher khi don Canceled
CREATE OR REPLACE FUNCTION fn_trg_order_cancel_restore()
RETURNS TRIGGER AS
$$
BEGIN
    UPDATE variants v
    SET stock_quantity = v.stock_quantity + oi.quantity
    FROM order_items oi
    WHERE oi.order_id = NEW.order_id
        AND v.variant_id = oi.variant_id;

    IF (NEW.order_status = 'Canceled' AND NEW.voucher_id IS NOT NULL) THEN
        UPDATE vouchers
        SET used_count = GREATEST(0, used_count - 1)
        WHERE voucher_id = NEW.voucher_id;
    END IF;

    RETURN NULL;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_cancel_restore ON orders;
CREATE TRIGGER trg_order_cancel_restore
AFTER UPDATE OF order_status ON orders
FOR EACH ROW
WHEN (OLD.order_status <> NEW.order_status
      AND NEW.order_status IN ('Canceled', 'Failed'))
EXECUTE FUNCTION fn_trg_order_cancel_restore();


-- ============================================================================
-- GIAI DOAN 6: BAO VE CHI TIET DON & DANH GIA SAU MUA
-- ============================================================================

-- 10. trg_order_item_protect_and_rate
-- Cam xoa hoac sua mat hang da dat; chi cho cham rating 1 lan duy nhat khi don Completed
CREATE OR REPLACE FUNCTION fn_trg_order_item_protect_and_rate()
RETURNS TRIGGER AS
$$
DECLARE
    v_order_status VARCHAR(30);
BEGIN
    IF (TG_OP = 'DELETE') THEN
        RAISE EXCEPTION 'Khong duoc xoa mat hang da dat khoi don %', OLD.order_id;
    END IF;

    IF (NEW.order_id <> OLD.order_id
        OR NEW.variant_id <> OLD.variant_id
        OR NEW.quantity <> OLD.quantity
        OR NEW.unit_price <> OLD.unit_price) THEN
        RAISE EXCEPTION 'Khong duoc sua thong tin mat hang da chot trong don';
    END IF;

    IF (NEW.rating IS DISTINCT FROM OLD.rating) THEN
        IF (OLD.rating IS NOT NULL) THEN
            RAISE EXCEPTION 'Mat hang nay da duoc cham sao, khong the sua hoac go';
        END IF;

        SELECT o.order_status
        INTO v_order_status
        FROM orders o
        WHERE o.order_id = NEW.order_id;

        IF (v_order_status <> 'Completed') THEN
            RAISE EXCEPTION 'Chi duoc cham sao khi don hang da hoan thanh';
        END IF;
    END IF;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_item_protect_and_rate ON order_items;
CREATE TRIGGER trg_order_item_protect_and_rate
BEFORE UPDATE OR DELETE ON order_items
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_item_protect_and_rate();


-- 11. trg_review_check_completed
-- Chi cho phep viet binh luan khi don hang da Completed
CREATE OR REPLACE FUNCTION fn_trg_review_check_completed()
RETURNS TRIGGER AS
$$
DECLARE
    v_order_status VARCHAR(30);
BEGIN
    SELECT o.order_status
    INTO v_order_status
    FROM orders o
    WHERE o.order_id = NEW.order_id;

    IF (v_order_status IS NULL OR v_order_status <> 'Completed') THEN
        RAISE EXCEPTION 'Chi duoc binh luan khi don % da hoan thanh', NEW.order_id;
    END IF;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_review_check_completed ON reviews;
CREATE TRIGGER trg_review_check_completed
BEFORE INSERT ON reviews
FOR EACH ROW
EXECUTE FUNCTION fn_trg_review_check_completed();
