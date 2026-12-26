-- =====================================================================
-- 11 TRIGGER - BẢN KẾT HỢP
-- Chạy sau 01_schema.sql. Chạy lại nhiều lần được.
--
-- Nguyên tắc:
--   - BEFORE: kiểm tra hoặc sửa dòng sắp ghi (NEW).
--   - AFTER : cập nhật bảng khác sau khi dòng đã ghi xong.
--   - FOR UPDATE chỉ dùng ở 3 chỗ "đọc -> kiểm tra -> ghi" mà nhiều người
--     có thể làm cùng lúc: tồn kho (4), lượt voucher (6), thanh toán (7).
--   - pg_trigger_depth() chỉ dùng ở trigger 2, vì trigger này tự UPDATE
--     lại chính bảng của nó.
-- =====================================================================

SET client_encoding = 'UTF8';


-- =====================================================================
-- TÀI KHOẢN, ĐỊA CHỈ
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1. trg_account_create_cart
-- Tài khoản mới có ngay 1 giỏ hàng.
-- (UNIQUE(customer_id) trên carts chặn giỏ thứ hai.)
-- ---------------------------------------------------------------------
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


-- ---------------------------------------------------------------------
-- 2. trg_address_single_default
-- Tài khoản đã có địa chỉ thì có đúng 1 địa chỉ mặc định.
--   - Thêm địa chỉ đầu tiên      : tự thành mặc định.
--   - Chọn địa chỉ khác mặc định : tự tắt cờ của địa chỉ cũ.
--   - Bỏ cờ / xóa địa chỉ mặc định khi còn địa chỉ khác: báo lỗi,
--     khách phải chọn địa chỉ mặc định mới trước.
-- Cách đổi mặc định (chỉ cập nhật đúng địa chỉ được chọn):
--   UPDATE addresses SET is_default = TRUE
--   WHERE account_id = ... AND address_name = '...';
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_address_single_default()
RETURNS TRIGGER AS
$$
BEGIN
    IF (TG_OP = 'DELETE') THEN
        IF (OLD.is_default AND EXISTS (
            SELECT 1
            FROM addresses
            WHERE account_id = OLD.account_id
                AND address_name <> OLD.address_name
        )) THEN
            RAISE EXCEPTION 'Hãy chọn địa chỉ mặc định khác trước khi xóa "%"', OLD.address_name;
        END IF;

        RETURN OLD;
    END IF;

    IF (TG_OP = 'UPDATE') THEN
        -- Lệnh tắt cờ do chính trigger này gọi (ở cuối hàm): cho qua
        IF (pg_trigger_depth() > 1) THEN
            RETURN NEW;
        END IF;

        -- Cờ không đổi: không cần làm gì
        IF (NEW.is_default = OLD.is_default) THEN
            RETURN NEW;
        END IF;

        IF (NOT NEW.is_default) THEN
            RAISE EXCEPTION 'Không thể bỏ địa chỉ mặc định, hãy chọn địa chỉ khác làm mặc định';
        END IF;
    END IF;

    -- Địa chỉ đầu tiên luôn là mặc định
    IF (TG_OP = 'INSERT' AND NOT EXISTS (
        SELECT 1
        FROM addresses
        WHERE account_id = NEW.account_id
    )) THEN
        NEW.is_default := TRUE;
    END IF;

    -- Địa chỉ này thành mặc định: tắt cờ của địa chỉ mặc định cũ
    IF (NEW.is_default) THEN
        UPDATE addresses
        SET is_default = FALSE
        WHERE account_id = NEW.account_id
            AND is_default;
    END IF;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_address_single_default ON addresses;
CREATE TRIGGER trg_address_single_default
BEFORE INSERT OR UPDATE OF is_default OR DELETE ON addresses
FOR EACH ROW
EXECUTE FUNCTION fn_trg_address_single_default();


-- =====================================================================
-- SẢN PHẨM
-- =====================================================================

-- ---------------------------------------------------------------------
-- 3. trg_product_require_variant
-- Không cho xóa (hoặc chuyển sang sản phẩm khác) biến thể cuối cùng.
-- Khi đăng sản phẩm, ứng dụng phải thêm products và biến thể đầu tiên
-- trong cùng 1 transaction; trigger này không kiểm tra lúc tạo sản phẩm.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_product_require_variant()
RETURNS TRIGGER AS
$$
BEGIN
    IF NOT EXISTS (
        SELECT 1
        FROM variants
        WHERE product_id = OLD.product_id
    ) THEN
        RAISE EXCEPTION 'Sản phẩm % phải còn ít nhất 1 biến thể', OLD.product_id;
    END IF;

    RETURN NULL;
END;
$$
LANGUAGE plpgsql;

-- Xóa cả trigger cũ trên products (nếu đã từng chạy trigger1.sql)
DROP TRIGGER IF EXISTS trg_product_require_variant ON products;
DROP TRIGGER IF EXISTS trg_product_require_variant ON variants;
CREATE TRIGGER trg_product_require_variant
AFTER DELETE OR UPDATE OF product_id ON variants
FOR EACH ROW
EXECUTE FUNCTION fn_trg_product_require_variant();


-- =====================================================================
-- ĐẶT HÀNG, VOUCHER, THANH TOÁN
-- Thứ tự trong fn_place_order:
--   tạo đơn -> thêm món (4, 5) -> áp voucher (6) -> tạo thanh toán (7)
-- =====================================================================

-- ---------------------------------------------------------------------
-- 4. trg_order_item_before_insert
-- Kiểm tra món hàng, trừ tồn kho và lưu giá tại thời điểm đặt.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_item_before_insert()
RETURNS TRIGGER AS
$$
DECLARE
    v_order orders%ROWTYPE;
    v_item RECORD;
BEGIN
    -- Bước 1: đơn phải đang chờ xác nhận và chưa tạo thanh toán
    SELECT *
    INTO v_order
    FROM orders
    WHERE order_id = NEW.order_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Đơn hàng % không tồn tại', NEW.order_id;
    END IF;

    IF (v_order.order_status <> 'Pending confirmation') THEN
        RAISE EXCEPTION 'Chỉ thêm được món khi đơn % đang chờ xác nhận', NEW.order_id;
    END IF;

    IF EXISTS (SELECT 1 FROM payments WHERE order_id = NEW.order_id) THEN
        RAISE EXCEPTION 'Đơn % đã tạo thanh toán, không thêm món được nữa', NEW.order_id;
    END IF;

    -- Bước 2: đọc và khóa dòng biến thể (chỉ khóa variants).
    -- Người mua sau phải chờ người trước xong rồi mới đọc được tồn kho mới.
    SELECT v.unit_price, v.stock_quantity, p.shop_id,
           p.status AS product_status, s.status AS shop_status
    INTO v_item
    FROM variants v
        JOIN products p ON p.product_id = v.product_id
        JOIN shops s ON s.shop_id = p.shop_id
    WHERE v.variant_id = NEW.variant_id
    FOR UPDATE OF v;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Biến thể % không tồn tại', NEW.variant_id;
    END IF;

    IF (v_item.shop_id <> v_order.shop_id) THEN
        RAISE EXCEPTION 'Biến thể % không thuộc shop của đơn %', NEW.variant_id, NEW.order_id;
    END IF;

    IF (v_item.product_status <> 'active' OR v_item.shop_status <> 'active') THEN
        RAISE EXCEPTION 'Biến thể % hiện không được bán', NEW.variant_id;
    END IF;

    IF (v_item.stock_quantity < NEW.quantity) THEN
        RAISE EXCEPTION 'Biến thể % không đủ hàng (còn %, cần %)',
            NEW.variant_id, v_item.stock_quantity, NEW.quantity;
    END IF;

    -- Bước 3: trừ tồn kho
    UPDATE variants
    SET stock_quantity = stock_quantity - NEW.quantity
    WHERE variant_id = NEW.variant_id;

    -- Bước 4: lưu giá hiện tại (bỏ qua giá client gửi), chưa có sao
    NEW.unit_price := v_item.unit_price;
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


-- ---------------------------------------------------------------------
-- 5. trg_order_item_recalc_total
-- Tổng tiền = tổng(số lượng x đơn giá) + phí vận chuyển - giảm giá, >= 0.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_item_recalc_total()
RETURNS TRIGGER AS
$$
DECLARE
    v_items_total NUMERIC(12, 2);
BEGIN
    SELECT SUM(quantity * unit_price)
    INTO v_items_total
    FROM order_items
    WHERE order_id = NEW.order_id;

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


-- ---------------------------------------------------------------------
-- 6. trg_order_apply_voucher
-- Kiểm tra voucher, ghi nhận 1 lượt dùng, tính tiền giảm và tổng tiền.
-- Mỗi đơn tối đa 1 voucher; đã áp thì không đổi, không gỡ.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_apply_voucher()
RETURNS TRIGGER AS
$$
DECLARE
    v_voucher vouchers%ROWTYPE;
    v_items_total NUMERIC(12, 2);
BEGIN
    -- Voucher không đổi: không làm gì (tránh cộng lượt dùng lần nữa)
    IF (TG_OP = 'UPDATE' AND NEW.voucher_id IS NOT DISTINCT FROM OLD.voucher_id) THEN
        RETURN NEW;
    END IF;

    IF (TG_OP = 'UPDATE' AND OLD.voucher_id IS NOT NULL) THEN
        RAISE EXCEPTION 'Đơn % đã áp voucher, không được đổi hoặc gỡ', OLD.order_id;
    END IF;

    -- Tạo đơn không kèm voucher
    IF (NEW.voucher_id IS NULL) THEN
        RETURN NEW;
    END IF;

    -- Bước 1: kiểm tra đơn hàng
    IF (NEW.order_status <> 'Pending confirmation') THEN
        RAISE EXCEPTION 'Chỉ áp voucher khi đơn đang chờ xác nhận';
    END IF;

    IF EXISTS (SELECT 1 FROM payments WHERE order_id = NEW.order_id) THEN
        RAISE EXCEPTION 'Đơn % đã tạo thanh toán, không áp voucher được nữa', NEW.order_id;
    END IF;

    SELECT SUM(quantity * unit_price)
    INTO v_items_total
    FROM order_items
    WHERE order_id = NEW.order_id;

    IF (v_items_total IS NULL) THEN
        RAISE EXCEPTION 'Phải thêm món vào đơn trước khi áp voucher';
    END IF;

    -- Bước 2: đọc và khóa voucher, để 2 đơn không cùng dùng lượt cuối
    SELECT *
    INTO v_voucher
    FROM vouchers
    WHERE voucher_id = NEW.voucher_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Voucher % không tồn tại', NEW.voucher_id;
    END IF;

    IF (CURRENT_TIMESTAMP NOT BETWEEN v_voucher.start_time AND v_voucher.end_time) THEN
        RAISE EXCEPTION 'Voucher % không trong thời gian hiệu lực', v_voucher.code;
    END IF;

    -- shop_id NULL là voucher toàn sàn, dùng được cho mọi shop
    IF (v_voucher.shop_id IS NOT NULL AND v_voucher.shop_id <> NEW.shop_id) THEN
        RAISE EXCEPTION 'Voucher % không áp dụng cho shop này', v_voucher.code;
    END IF;

    IF (v_voucher.used_count >= v_voucher.usage_limit) THEN
        RAISE EXCEPTION 'Voucher % đã hết lượt sử dụng', v_voucher.code;
    END IF;

    IF (v_items_total < v_voucher.minimum_order_value) THEN
        RAISE EXCEPTION 'Đơn chưa đạt giá trị tối thiểu % để dùng voucher %',
            v_voucher.minimum_order_value, v_voucher.code;
    END IF;

    -- Bước 3: ghi nhận lượt dùng, tính tiền (không giảm quá tiền hàng)
    UPDATE vouchers
    SET used_count = used_count + 1
    WHERE voucher_id = NEW.voucher_id;

    NEW.discount_amount := LEAST(v_voucher.discount_value, v_items_total);
    NEW.total_amount := v_items_total + NEW.shipping_fee - NEW.discount_amount;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_apply_voucher ON orders;
CREATE TRIGGER trg_order_apply_voucher
BEFORE INSERT OR UPDATE OF voucher_id ON orders
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_apply_voucher();


-- ---------------------------------------------------------------------
-- 7. trg_payment_validate
-- Một đơn có thể thanh toán nhiều lần nhưng chỉ 1 lần thành công.
-- Trạng thái chỉ đi 1 chiều: pending -> success hoặc failed.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_payment_validate()
RETURNS TRIGGER AS
$$
DECLARE
    v_order orders%ROWTYPE;
BEGIN
    -- Khóa đơn hàng: 2 thanh toán của cùng 1 đơn phải xử lý lần lượt,
    -- và đơn không thể bị hủy trong lúc đang ghi nhận thanh toán
    SELECT *
    INTO v_order
    FROM orders
    WHERE order_id = NEW.order_id
    FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Đơn hàng % không tồn tại', NEW.order_id;
    END IF;

    IF (TG_OP = 'INSERT') THEN
        IF (NEW.status <> 'pending') THEN
            RAISE EXCEPTION 'Thanh toán mới phải ở trạng thái pending';
        END IF;

        -- Số tiền luôn lấy từ đơn hàng (bỏ qua số tiền client gửi)
        NEW.amount := v_order.total_amount;
    ELSE
        IF (NEW.order_id <> OLD.order_id
            OR NEW.amount <> OLD.amount
            OR NEW.method <> OLD.method) THEN
            RAISE EXCEPTION 'Không được sửa đơn hàng, số tiền hoặc phương thức thanh toán';
        END IF;

        IF (NEW.status = OLD.status) THEN
            RETURN NEW;
        END IF;

        IF (OLD.status <> 'pending') THEN
            RAISE EXCEPTION 'Thanh toán đã %, không đổi trạng thái được nữa', OLD.status;
        END IF;

        -- Ghi nhận thất bại thì không cần kiểm tra thêm
        IF (NEW.status = 'failed') THEN
            RETURN NEW;
        END IF;
    END IF;

    -- Đến đây là: tạo thanh toán mới, hoặc ghi nhận thành công
    IF (v_order.order_status IN ('Canceled', 'Failed')) THEN
        RAISE EXCEPTION 'Đơn % đã %, không thanh toán được', NEW.order_id, v_order.order_status;
    END IF;

    IF EXISTS (
        SELECT 1
        FROM payments
        WHERE order_id = NEW.order_id
            AND status = 'success'
    ) THEN
        RAISE EXCEPTION 'Đơn % đã được thanh toán thành công', NEW.order_id;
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


-- =====================================================================
-- XỬ LÝ ĐƠN, HỦY ĐƠN
-- =====================================================================

-- ---------------------------------------------------------------------
-- 8. trg_order_status_transition
-- Chờ xác nhận -> Đã xác nhận -> Đang giao -> Đã giao -> Hoàn thành.
-- Chỉ hủy được trước khi 'In Transit'; đang giao có thể thành 'Failed'.
-- (CHECK trên orders đã bắt buộc có shipment_id từ 'In Transit'.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_status_transition()
RETURNS TRIGGER AS
$$
BEGIN
    IF (TG_OP = 'INSERT') THEN
        IF (NEW.order_status <> 'Pending confirmation') THEN
            RAISE EXCEPTION 'Đơn mới phải ở trạng thái chờ xác nhận';
        END IF;

        RETURN NEW;
    END IF;

    -- Đã bàn giao vận chuyển thì không đổi đơn vị vận chuyển
    IF (OLD.order_status IN ('In Transit', 'Delivered', 'Completed', 'Failed')
        AND NEW.shipment_id IS DISTINCT FROM OLD.shipment_id) THEN
        RAISE EXCEPTION 'Đơn % đã giao vận chuyển, không đổi đơn vị vận chuyển được', OLD.order_id;
    END IF;

    IF (NEW.order_status = OLD.order_status) THEN
        RETURN NEW;
    END IF;

    IF NOT (
           (OLD.order_status = 'Pending confirmation' AND NEW.order_status IN ('Confirmed', 'Canceled'))
        OR (OLD.order_status = 'Confirmed'            AND NEW.order_status IN ('In Transit', 'Canceled'))
        OR (OLD.order_status = 'In Transit'           AND NEW.order_status IN ('Delivered', 'Failed'))
        OR (OLD.order_status = 'Delivered'            AND NEW.order_status = 'Completed')
    ) THEN
        RAISE EXCEPTION 'Không thể chuyển đơn % từ % sang %',
            OLD.order_id, OLD.order_status, NEW.order_status;
    END IF;

    IF (NEW.order_status = 'Completed' AND NOT EXISTS (
        SELECT 1
        FROM payments
        WHERE order_id = NEW.order_id
            AND status = 'success'
    )) THEN
        RAISE EXCEPTION 'Đơn % chưa thanh toán thành công, chưa thể hoàn thành', NEW.order_id;
    END IF;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_order_status_transition ON orders;
CREATE TRIGGER trg_order_status_transition
BEFORE INSERT OR UPDATE OF order_status, shipment_id ON orders
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_status_transition();


-- ---------------------------------------------------------------------
-- 9. trg_order_cancel_restore
--   - Đơn bị hủy hoặc giao thất bại: trả lại tồn kho.
--   - Đơn bị hủy có voucher: trả lại 1 lượt dùng.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_cancel_restore()
RETURNS TRIGGER AS
$$
BEGIN
    UPDATE variants v
    SET stock_quantity = v.stock_quantity + oi.quantity
    FROM order_items oi
    WHERE oi.order_id = NEW.order_id
        AND v.variant_id = oi.variant_id;

    -- Đơn không có voucher thì voucher_id là NULL, lệnh này không sửa dòng nào
    IF (NEW.order_status = 'Canceled') THEN
        UPDATE vouchers
        SET used_count = used_count - 1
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


-- =====================================================================
-- CHI TIẾT ĐƠN, ĐÁNH GIÁ
-- =====================================================================

-- ---------------------------------------------------------------------
-- 10. trg_order_item_protect_and_rate
-- Món đã đặt không được xóa hay sửa, chỉ được chấm sao 1 lần
-- sau khi đơn hoàn thành.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_item_protect_and_rate()
RETURNS TRIGGER AS
$$
BEGIN
    IF (TG_OP = 'DELETE') THEN
        RAISE EXCEPTION 'Không được xóa món đã đặt khỏi đơn %', OLD.order_id;
    END IF;

    IF (NEW.order_id <> OLD.order_id
        OR NEW.variant_id <> OLD.variant_id
        OR NEW.quantity <> OLD.quantity
        OR NEW.unit_price <> OLD.unit_price) THEN
        RAISE EXCEPTION 'Không được sửa món đã đặt trong đơn %', OLD.order_id;
    END IF;

    IF (NEW.rating IS DISTINCT FROM OLD.rating) THEN
        IF (OLD.rating IS NOT NULL) THEN
            RAISE EXCEPTION 'Món này đã được chấm sao, không sửa hoặc xóa sao được';
        END IF;

        IF NOT EXISTS (
            SELECT 1
            FROM orders
            WHERE order_id = NEW.order_id
                AND order_status = 'Completed'
        ) THEN
            RAISE EXCEPTION 'Chỉ được chấm sao khi đơn % đã hoàn thành', NEW.order_id;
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


-- ---------------------------------------------------------------------
-- 11. trg_review_check_completed
-- Chỉ bình luận khi đơn đã hoàn thành (được bình luận nhiều lần).
-- Sửa thì chỉ sửa nội dung, không chuyển sang đơn hoặc món khác.
-- (Khóa ngoại tới order_items đảm bảo món có trong đơn;
--  fn_review_item kiểm tra đơn là của chính khách đó.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_review_check_completed()
RETURNS TRIGGER AS
$$
BEGIN
    IF (TG_OP = 'UPDATE') THEN
        IF (NEW.order_id <> OLD.order_id OR NEW.variant_id <> OLD.variant_id) THEN
            RAISE EXCEPTION 'Không được chuyển bình luận sang đơn hoặc món khác';
        END IF;

        RETURN NEW;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM orders
        WHERE order_id = NEW.order_id
            AND order_status = 'Completed'
    ) THEN
        RAISE EXCEPTION 'Chỉ được bình luận khi đơn % đã hoàn thành', NEW.order_id;
    END IF;

    RETURN NEW;
END;
$$
LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_review_check_completed ON reviews;
CREATE TRIGGER trg_review_check_completed
BEFORE INSERT OR UPDATE ON reviews
FOR EACH ROW
EXECUTE FUNCTION fn_trg_review_check_completed();
