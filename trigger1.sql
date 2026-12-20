

-- =====================================================================
-- GIAI ĐOẠN 1: TÀI KHOẢN, GIỎ HÀNG, ĐỊA CHỈ
-- =====================================================================

-- ---------------------------------------------------------------------
-- Trigger 1: trg_account_create_cart
-- Mỗi tài khoản vừa tạo có ngay đúng 1 giỏ hàng.
-- (UNIQUE(customer_id) trên Carts chặn giỏ thứ hai.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_account_create_cart()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    INSERT INTO Carts (customer_id) VALUES (NEW.account_id);
    RETURN NULL;  -- AFTER trigger: giá trị trả về bị bỏ qua
END;
$$;

DROP TRIGGER IF EXISTS trg_account_create_cart ON Accounts;
CREATE TRIGGER trg_account_create_cart
AFTER INSERT ON Accounts
FOR EACH ROW
EXECUTE FUNCTION fn_trg_account_create_cart();


-- ---------------------------------------------------------------------
-- Trigger 2: trg_address_single_default
-- Tài khoản đã có địa chỉ thì luôn có ĐÚNG 1 địa chỉ mặc định.
-- Việc hệ thống tự làm được -> trigger tự điều chỉnh cờ is_default:
--   - thêm địa chỉ đầu tiên        -> tự thành mặc định
--   - chọn địa chỉ X làm mặc định  -> tự tắt cờ địa chỉ mặc định cũ
--                                     (backend chỉ cần 1 lệnh UPDATE ... SET is_default = true)
-- Việc người dùng phải tự quyết -> RAISE EXCEPTION kèm lý do:
--   - bỏ cờ địa chỉ mặc định
--   - xóa địa chỉ mặc định
--     Muốn xóa: chọn địa chỉ khác làm mặc định trước, rồi mới xóa địa chỉ cũ:
--       UPDATE Addresses SET is_default = true WHERE account_id = .. AND address_name = 'mới';
--       DELETE FROM Addresses WHERE account_id = .. AND address_name = 'cũ';
-- (Partial unique index trên is_default vẫn giữ làm lớp chặn cuối.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_address_single_default()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    -- ===== DELETE =====
    IF TG_OP = 'DELETE' THEN
        -- Xóa tài khoản (địa chỉ bị xóa theo nhờ ON DELETE CASCADE):
        -- lúc này tài khoản đã mất rồi -> cho xóa hết địa chỉ.
        IF NOT EXISTS (SELECT 1 FROM Accounts WHERE account_id = OLD.account_id) THEN
            RETURN OLD;
        END IF;

        -- Không cho xóa địa chỉ mặc định
        IF OLD.is_default THEN
            RAISE EXCEPTION 'Không thể xóa địa chỉ mặc định "%". Hãy chọn địa chỉ khác làm mặc định trước.',
                            OLD.address_name;
        END IF;

        RETURN OLD;  -- BEFORE DELETE: trả về OLD thì dòng mới bị xóa
    END IF;

    -- ===== INSERT / UPDATE OF is_default =====

    -- Lệnh UPDATE Addresses do chính trigger này chạy (tắt cờ địa chỉ cũ)
    -- thì cho qua luôn, nếu không trigger sẽ tự chặn lệnh của chính nó.
    IF pg_trigger_depth() > 1 THEN
        RETURN NEW;
    END IF;

    IF TG_OP = 'INSERT' THEN
        IF NOT EXISTS (SELECT 1 FROM Addresses WHERE account_id = NEW.account_id) THEN
            NEW.is_default := true;          -- địa chỉ đầu tiên luôn là mặc định
        ELSIF NEW.is_default THEN
            UPDATE Addresses                 -- địa chỉ mới làm mặc định: tắt cờ cũ
               SET is_default = false
             WHERE account_id = NEW.account_id
               AND is_default;
        END IF;

    ELSE  -- UPDATE OF is_default
        IF OLD.is_default AND NOT NEW.is_default THEN
            RAISE EXCEPTION 'Không thể bỏ địa chỉ mặc định "%". Hãy chọn địa chỉ khác làm mặc định.',
                            OLD.address_name;
        END IF;

        IF NEW.is_default AND NOT OLD.is_default THEN
            UPDATE Addresses                 -- chọn địa chỉ này làm mặc định: tắt cờ cũ
               SET is_default = false
             WHERE account_id = NEW.account_id
               AND is_default;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_address_single_default ON Addresses;
CREATE TRIGGER trg_address_single_default
BEFORE INSERT OR UPDATE OF is_default OR DELETE ON Addresses
FOR EACH ROW
EXECUTE FUNCTION fn_trg_address_single_default();


-- =====================================================================
-- GIAI ĐOẠN 2: SẢN PHẨM
-- =====================================================================

-- ---------------------------------------------------------------------
-- Trigger 3: trg_product_require_variant
-- Mỗi sản phẩm luôn có ít nhất 1 biến thể. Một function, gắn vào 2 bảng:
--   Products  AFTER INSERT, kiểm tra lúc COMMIT
--             -> sản phẩm tạo xong mà không có biến thể nào: RAISE EXCEPTION
--   Variants  BEFORE DELETE
--             -> xóa biến thể CUỐI CÙNG của sản phẩm còn tồn tại: RAISE EXCEPTION
--             (Xóa cả sản phẩm thì vẫn được: lúc đó sản phẩm đã mất, biến thể xóa theo.)
--
-- Đăng sản phẩm phải nằm trong 1 transaction, kể cả trong file seed:
--   BEGIN; INSERT INTO Products ...; INSERT INTO Variants ...; COMMIT;
-- (Không có BEGIN thì mỗi lệnh tự COMMIT ngay, sản phẩm bị kiểm tra khi chưa có biến thể.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_product_require_variant()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    -- ===== Products: AFTER INSERT, chạy lúc COMMIT =====
    IF TG_OP = 'INSERT' THEN
        -- Sản phẩm vẫn còn (chưa bị xóa trong cùng transaction) mà không có biến thể
        IF EXISTS (SELECT 1 FROM Products WHERE product_id = NEW.product_id)
           AND NOT EXISTS (SELECT 1 FROM Variants WHERE product_id = NEW.product_id)
        THEN
            RAISE EXCEPTION 'Sản phẩm % phải có ít nhất 1 biến thể.', NEW.product_id;
        END IF;

        RETURN NULL;  -- AFTER trigger: giá trị trả về bị bỏ qua
    END IF;

    -- ===== Variants: BEFORE DELETE =====
    IF EXISTS (SELECT 1 FROM Products WHERE product_id = OLD.product_id)
       AND NOT EXISTS (SELECT 1 FROM Variants
                        WHERE product_id = OLD.product_id
                          AND variant_id <> OLD.variant_id)
    THEN
        RAISE EXCEPTION 'Không thể xóa biến thể cuối cùng của sản phẩm %.', OLD.product_id;
        return null;
    END IF;

    RETURN OLD;       -- BEFORE DELETE: trả về OLD thì dòng mới bị xóa
END;
$$;

DROP TRIGGER IF EXISTS trg_product_require_variant ON Products;
CREATE CONSTRAINT TRIGGER trg_product_require_variant
AFTER INSERT ON Products
DEFERRABLE INITIALLY DEFERRED
FOR EACH ROW
EXECUTE FUNCTION fn_trg_product_require_variant();

DROP TRIGGER IF EXISTS trg_product_require_variant ON Variants;
CREATE TRIGGER trg_product_require_variant
BEFORE DELETE ON Variants
FOR EACH ROW
EXECUTE FUNCTION fn_trg_product_require_variant();


-- =====================================================================
-- GIAI ĐOẠN 4: ĐẶT HÀNG, VOUCHER, THANH TOÁN
-- Thứ tự trong fn_place_order (mỗi shop một đơn):
--   (1) INSERT Orders (voucher_id = NULL)
--   (2) INSERT OrderItems             -> Trigger 4, 5
--   (3) UPDATE Orders SET voucher_id  -> Trigger 6
--   (4) INSERT Payments 'pending'     -> Trigger 7
-- Một bước báo lỗi: cả transaction bị hủy, tồn kho đã trừ ở các món trước được hoàn lại.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Trigger 4: trg_order_item_before_insert
-- Chỉ thêm món vào đơn khi:
--   - đơn còn 'Pending confirmation' và chưa có thanh toán
--   - biến thể thuộc đúng shop của đơn, sản phẩm và shop đang 'active'
--   - đủ tồn kho
-- Khi đó: trừ tồn kho (khóa dòng biến thể để chống bán vượt),
--         chốt unit_price = giá hiện tại, rating = NULL.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_item_before_insert()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_status   VARCHAR;
    v_order_shop_id  INT;
    v_price          NUMERIC;
    v_stock          INT;
    v_product_shop   INT;
    v_product_status VARCHAR;
    v_shop_status    VARCHAR;
BEGIN
    -- 1. Kiểm tra đơn hàng
    SELECT order_status, shop_id
      INTO v_order_status, v_order_shop_id
      FROM Orders
     WHERE order_id = NEW.order_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Đơn hàng % không tồn tại.', NEW.order_id;
        return null;
    END IF;

    IF v_order_status <> 'Pending confirmation' THEN
        RAISE EXCEPTION 'Chỉ thêm được sản phẩm khi đơn % đang chờ xác nhận (hiện: %).',
                        NEW.order_id, v_order_status;
        return null;
    END IF;

    IF EXISTS (SELECT 1 FROM Payments WHERE order_id = NEW.order_id) THEN
        RAISE EXCEPTION 'Đơn % đã tạo thanh toán, không thêm sản phẩm được nữa.', NEW.order_id;
        return null;
    END IF;

    -- 2. Đọc và KHÓA dòng biến thể (chỉ khóa Variants, không khóa Products/Shops).
    --    Người mua thứ hai phải chờ đến khi người thứ nhất xong, rồi đọc lại tồn kho mới.
    SELECT v.unit_price, v.stock_quantity, p.shop_id, p.status, s.status
      INTO v_price, v_stock, v_product_shop, v_product_status, v_shop_status
      FROM Variants v
      JOIN Products p ON p.product_id = v.product_id
      JOIN Shops    s ON s.shop_id    = p.shop_id
     WHERE v.variant_id = NEW.variant_id
       FOR UPDATE OF v;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Biến thể % không tồn tại.', NEW.variant_id;
        return null;
    END IF;

    IF v_product_shop <> v_order_shop_id THEN
        RAISE EXCEPTION 'Biến thể % không thuộc shop của đơn %.', NEW.variant_id, NEW.order_id;
        return null;
    END IF;

    IF v_product_status <> 'active' OR v_shop_status <> 'active' THEN
        RAISE EXCEPTION 'Biến thể % hiện không được bán (sản phẩm hoặc shop ngừng hoạt động).',
                        NEW.variant_id;
        return null;
    END IF;

    IF v_stock < NEW.quantity THEN
        RAISE EXCEPTION 'Biến thể % không đủ hàng: còn %, cần %.',
                        NEW.variant_id, v_stock, NEW.quantity;
        return null;
    END IF;

    -- 3. Trừ tồn kho
    UPDATE Variants
       SET stock_quantity = stock_quantity - NEW.quantity
     WHERE variant_id = NEW.variant_id;

    -- 4. Chốt giá tại thời điểm đặt (bỏ qua giá client gửi) và chưa chấm sao
    NEW.unit_price := v_price;
    NEW.rating     := NULL;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_order_item_before_insert ON OrderItems;
CREATE TRIGGER trg_order_item_before_insert
BEFORE INSERT ON OrderItems
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_item_before_insert();


-- ---------------------------------------------------------------------
-- Trigger 5: trg_order_item_recalc_total
-- Sau khi thêm món: total_amount = Σ(quantity × unit_price) + shipping_fee − discount_amount
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_item_recalc_total()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_items_total NUMERIC;
BEGIN
    SELECT COALESCE(SUM(quantity * unit_price), 0)
      INTO v_items_total
      FROM OrderItems
     WHERE order_id = NEW.order_id;

    UPDATE Orders
       SET total_amount = GREATEST(0, v_items_total + shipping_fee - COALESCE(discount_amount, 0))
     WHERE order_id = NEW.order_id;

    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_order_item_recalc_total ON OrderItems;
CREATE TRIGGER trg_order_item_recalc_total
AFTER INSERT ON OrderItems
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_item_recalc_total();


-- ---------------------------------------------------------------------
-- Trigger 6: trg_order_apply_voucher
-- Áp voucher (giảm số tiền cố định) cho đơn. Báo lỗi khi:
--   - đơn đã có voucher mà muốn đổi hoặc gỡ
--   - đơn không còn 'Pending confirmation', đã có thanh toán, hoặc chưa có món
--   - voucher không tồn tại, hết hạn, sai shop, hết lượt, chưa đủ giá trị tối thiểu
-- Hợp lệ: used_count + 1, tính discount_amount và total_amount.
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_apply_voucher()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_voucher     Vouchers%ROWTYPE;
    v_items_total NUMERIC;
BEGIN
    -- 1. Đơn đã có voucher
    IF TG_OP = 'UPDATE' AND OLD.voucher_id IS NOT NULL THEN
        IF NEW.voucher_id = OLD.voucher_id THEN
            RETURN NEW;  -- ghi lại đúng mã cũ: bỏ qua, không cộng lượt lần nữa
        END IF;
        -- NEW.voucher_id là NULL hoặc là voucher khác
        RAISE EXCEPTION 'Đơn % đã áp voucher, không được đổi hoặc gỡ.', OLD.order_id;
        return null;
    END IF;

    -- 2. Không áp voucher thì không cần làm gì
    IF NEW.voucher_id IS NULL THEN
        RETURN NEW;
    END IF;

    -- 3. Điều kiện của đơn
    IF NEW.order_status <> 'Pending confirmation' THEN
        RAISE EXCEPTION 'Chỉ áp voucher khi đơn đang chờ xác nhận.';
        return null;
    END IF;

    IF EXISTS (SELECT 1 FROM Payments WHERE order_id = NEW.order_id) THEN
        RAISE EXCEPTION 'Đơn % đã tạo thanh toán, không áp voucher được nữa.', NEW.order_id;
        return null;
    END IF;

    -- 4. Tiền hàng của đơn (phải thêm sản phẩm trước rồi mới áp voucher)
    SELECT COALESCE(SUM(quantity * unit_price), 0)
      INTO v_items_total
      FROM OrderItems
     WHERE order_id = NEW.order_id;

    IF v_items_total <= 0 THEN
        RAISE EXCEPTION 'Đơn chưa có sản phẩm, không áp voucher được.';
        return null;
    END IF;

    -- 5. Đọc và KHÓA voucher để 2 người không cùng dùng lượt cuối
    SELECT * INTO v_voucher
      FROM Vouchers
     WHERE voucher_id = NEW.voucher_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Voucher % không tồn tại.', NEW.voucher_id;
        return null;
    END IF;

    IF CURRENT_TIMESTAMP < v_voucher.start_time OR CURRENT_TIMESTAMP > v_voucher.end_time THEN
        RAISE EXCEPTION 'Voucher % không trong thời gian hiệu lực.', v_voucher.code;
        return null;
    END IF;

    -- shop_id IS NULL = voucher toàn sàn, áp cho mọi shop
    IF v_voucher.shop_id IS NOT NULL AND v_voucher.shop_id <> NEW.shop_id THEN
        RAISE EXCEPTION 'Voucher % không áp dụng cho shop này.', v_voucher.code;
        return null;
    END IF;

    IF v_voucher.used_count >= v_voucher.usage_limit THEN
        RAISE EXCEPTION 'Voucher % đã hết lượt sử dụng.', v_voucher.code;
        return null;
    END IF;

    IF v_items_total < v_voucher.minimum_order_value THEN
        RAISE EXCEPTION 'Đơn chưa đạt giá trị tối thiểu % để dùng voucher %.',
                        v_voucher.minimum_order_value, v_voucher.code;
        return null;
    END IF;

    -- 6. Hợp lệ: ghi nhận lượt dùng, tính tiền giảm (không vượt tiền hàng) và tổng tiền
    UPDATE Vouchers
       SET used_count = used_count + 1
     WHERE voucher_id = NEW.voucher_id;

    NEW.discount_amount := LEAST(v_voucher.discount_value, v_items_total);
    NEW.total_amount    := GREATEST(0, v_items_total + NEW.shipping_fee - NEW.discount_amount);

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_order_apply_voucher ON Orders;
CREATE TRIGGER trg_order_apply_voucher
BEFORE INSERT OR UPDATE OF voucher_id ON Orders
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_apply_voucher();

-- ---------------------------------------------------------------------
-- Trigger 7: trg_payment_validate
-- INSERT: status phải là 'pending'; tự gán amount = total_amount của đơn;
--         báo lỗi nếu đơn đã kết thúc hoặc đã thanh toán thành công.
-- UPDATE: báo lỗi nếu sửa amount/method, đổi status khi đã khác 'pending',
--         hoặc ghi 'success' cho đơn đã hủy / giao thất bại.
-- (2 thanh toán 'success' cho 1 đơn do partial unique index chặn.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_payment_validate()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_status VARCHAR;
    v_total_amount NUMERIC;
BEGIN
    SELECT order_status, total_amount
      INTO v_order_status, v_total_amount
      FROM Orders
     WHERE order_id = NEW.order_id;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'Đơn hàng % không tồn tại.', NEW.order_id;
        return null;
    END IF;

    IF TG_OP = 'INSERT' THEN
        IF NEW.status <> 'pending' THEN
            RAISE EXCEPTION 'Thanh toán mới phải ở trạng thái pending.';
            return null;
        END IF;

        IF v_order_status IN ('Canceled', 'Failed', 'Completed') THEN
            RAISE EXCEPTION 'Không tạo thanh toán cho đơn đang ở trạng thái %.', v_order_status;
            return null;
        END IF;

        IF EXISTS (SELECT 1 FROM Payments
                    WHERE order_id = NEW.order_id AND status = 'success') THEN
            RAISE EXCEPTION 'Đơn % đã được thanh toán thành công.', NEW.order_id;
            return null;
        END IF;

        NEW.amount := v_total_amount;  -- bỏ qua số tiền client gửi

    ELSE  -- UPDATE
        IF NEW.amount IS DISTINCT FROM OLD.amount
           OR NEW.method IS DISTINCT FROM OLD.method THEN
            RAISE EXCEPTION 'Không được sửa số tiền hoặc phương thức của thanh toán.';
            return null;
        END IF;

        IF NEW.status <> OLD.status THEN
            IF OLD.status <> 'pending' THEN
                RAISE EXCEPTION 'Thanh toán đã %, không đổi trạng thái được nữa.', OLD.status;
                return null;
            END IF;

            IF NEW.status = 'success' AND v_order_status IN ('Canceled', 'Failed') THEN
                RAISE EXCEPTION 'Đơn đã %, không ghi nhận thanh toán thành công.', v_order_status;
                return null;
            END IF;
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_payment_validate ON Payments;
CREATE TRIGGER trg_payment_validate
BEFORE INSERT OR UPDATE ON Payments
FOR EACH ROW
EXECUTE FUNCTION fn_trg_payment_validate();



-- =====================================================================
-- GIAI ĐOẠN 5: XỬ LÝ ĐƠN, GIAO HÀNG, HỦY ĐƠN
-- =====================================================================

-- ---------------------------------------------------------------------
-- Trigger 8: trg_order_status_transition
-- Báo lỗi khi:
--   - chuyển trạng thái không đúng các bước cho phép
--   - chuyển 'Completed' mà đơn chưa có thanh toán 'success'
--   - đổi shipment_id sau khi đã giao cho đơn vị vận chuyển
-- Lệnh bị hủy thì Trigger 9 (AFTER) cũng không chạy -> không hoàn kho nhầm.
-- (Từ 'In Transit' trở đi bắt buộc có shipment_id: do CHECK của bảng Orders.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_status_transition()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
    -- 1. Kiểm tra bước chuyển trạng thái
    IF NEW.order_status <> OLD.order_status THEN
        IF NOT (
               (OLD.order_status = 'Pending confirmation' AND NEW.order_status IN ('Confirmed', 'Canceled'))
            OR (OLD.order_status = 'Confirmed'            AND NEW.order_status IN ('In Transit', 'Canceled'))
            OR (OLD.order_status = 'In Transit'           AND NEW.order_status IN ('Delivered', 'Failed'))
            OR (OLD.order_status = 'Delivered'            AND NEW.order_status = 'Completed')
        ) THEN
            RAISE EXCEPTION 'Không được chuyển đơn % từ "%" sang "%".',
                            OLD.order_id, OLD.order_status, NEW.order_status;
            return null;
        END IF;

        -- 2. Hoàn thành đơn: phải có thanh toán thành công (COD: cập nhật payment trước)
        IF NEW.order_status = 'Completed'
           AND NOT EXISTS (SELECT 1 FROM Payments
                            WHERE order_id = NEW.order_id AND status = 'success') THEN
            RAISE EXCEPTION 'Đơn % chưa được thanh toán thành công, chưa thể hoàn thành.',
                            NEW.order_id;
            return null;
        END IF;
    END IF;

    -- 3. Đã bàn giao vận chuyển thì không đổi đơn vị vận chuyển
    IF OLD.order_status IN ('In Transit', 'Delivered', 'Completed', 'Failed')
       AND NEW.shipment_id IS DISTINCT FROM OLD.shipment_id THEN
        RAISE EXCEPTION 'Đơn % đã giao cho đơn vị vận chuyển, không đổi được.', OLD.order_id;
        return null;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_order_status_transition ON Orders;
CREATE TRIGGER trg_order_status_transition
BEFORE UPDATE OF order_status, shipment_id ON Orders
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_status_transition();


-- ---------------------------------------------------------------------
-- Trigger 9: trg_order_cancel_restore
--   - đơn 'Canceled' hoặc 'Failed': cộng trả tồn kho cho từng món
--   - đơn 'Canceled' có voucher: hoàn 1 lượt voucher
-- Chỉ chạy khi trạng thái thực sự đổi sang Canceled/Failed (xem WHEN).
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_cancel_restore()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    rec RECORD;
BEGIN
    -- Duyệt theo variant_id để các giao dịch luôn khóa dòng cùng thứ tự (tránh deadlock)
    FOR rec IN
        SELECT variant_id, quantity
          FROM OrderItems
         WHERE order_id = NEW.order_id
         ORDER BY variant_id
    LOOP
        UPDATE Variants
           SET stock_quantity = stock_quantity + rec.quantity
         WHERE variant_id = rec.variant_id;
    END LOOP;

    IF NEW.order_status = 'Canceled' AND NEW.voucher_id IS NOT NULL THEN
        UPDATE Vouchers
           SET used_count = GREATEST(0, used_count - 1)
         WHERE voucher_id = NEW.voucher_id;
    END IF;

    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_order_cancel_restore ON Orders;
CREATE TRIGGER trg_order_cancel_restore
AFTER UPDATE OF order_status ON Orders
FOR EACH ROW
WHEN (OLD.order_status <> NEW.order_status
      AND NEW.order_status IN ('Canceled', 'Failed'))
EXECUTE FUNCTION fn_trg_order_cancel_restore();


-- =====================================================================
-- GIAI ĐOẠN 6: BẢO VỆ CHI TIẾT ĐƠN, ĐÁNH GIÁ
-- =====================================================================

-- ---------------------------------------------------------------------
-- Trigger 10: trg_order_item_protect_and_rate
-- Báo lỗi khi:
--   - xóa món đã đặt
--   - sửa order_id, variant_id, quantity, unit_price
--   - chấm sao lần hai / xóa sao, hoặc chấm khi đơn chưa 'Completed'
-- (Muốn xóa sạch dữ liệu để nạp lại seed: dùng TRUNCATE, không qua trigger này.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_order_item_protect_and_rate()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_status VARCHAR;
BEGIN
    IF TG_OP = 'DELETE' THEN
        RAISE EXCEPTION 'Không được xóa sản phẩm đã đặt khỏi đơn %.', OLD.order_id;
        RETURN NULL;        
    END IF;

    -- UPDATE: chỉ được đổi cột rating
    IF NEW.order_id   IS DISTINCT FROM OLD.order_id
       OR NEW.variant_id IS DISTINCT FROM OLD.variant_id
       OR NEW.quantity   IS DISTINCT FROM OLD.quantity
       OR NEW.unit_price IS DISTINCT FROM OLD.unit_price THEN
        RAISE EXCEPTION 'Không được sửa sản phẩm, số lượng hoặc đơn giá của đơn đã đặt.';
        RETURN NULL;        
    END IF;

    IF NEW.rating IS DISTINCT FROM OLD.rating THEN
        IF OLD.rating IS NOT NULL THEN
            RAISE EXCEPTION 'Sản phẩm này đã được chấm sao, không chấm lại hoặc xóa sao được.';
            RETURN NULL;        
        END IF;

        SELECT order_status INTO v_order_status
          FROM Orders
         WHERE order_id = NEW.order_id;

        IF v_order_status <> 'Completed' THEN
            RAISE EXCEPTION 'Chỉ chấm sao khi đơn đã hoàn thành (hiện: %).', v_order_status;
            RETURN NULL;        
        END IF;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_order_item_protect_and_rate ON OrderItems;
CREATE TRIGGER trg_order_item_protect_and_rate
BEFORE UPDATE OR DELETE ON OrderItems
FOR EACH ROW
EXECUTE FUNCTION fn_trg_order_item_protect_and_rate();

-- ---------------------------------------------------------------------
-- Trigger 11: trg_review_check_completed
--   - INSERT: chỉ thêm bình luận khi đơn đã 'Completed'
--   - UPDATE: chỉ được sửa nội dung comment; đổi order_id / variant_id / created_at
--             (chuyển bình luận sang món hoặc đơn khác) thì báo lỗi
--   - DELETE: không chặn, người dùng được xóa bình luận của mình
-- (Món phải có trong đơn: do khóa ngoại ghép Reviews -> OrderItems.)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION fn_trg_review_check_completed()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
    v_order_status VARCHAR;
BEGIN
    -- ===== UPDATE: chỉ được sửa comment =====
    IF TG_OP = 'UPDATE' THEN
        IF NEW.order_id      IS DISTINCT FROM OLD.order_id
           OR NEW.variant_id IS DISTINCT FROM OLD.variant_id
           OR NEW.created_at IS DISTINCT FROM OLD.created_at THEN
            RAISE EXCEPTION 'Chỉ được sửa nội dung bình luận, không được chuyển sang đơn hoặc sản phẩm khác.';
            return null;
        END IF;

        RETURN NEW;
    END IF;

    -- ===== INSERT: đơn phải đã hoàn thành =====
    SELECT order_status INTO v_order_status
      FROM Orders
     WHERE order_id = NEW.order_id;

    IF v_order_status IS DISTINCT FROM 'Completed' THEN
        RAISE EXCEPTION 'Chỉ bình luận khi đơn % đã hoàn thành.', NEW.order_id;
        return null;
    END IF;

    RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_review_check_completed ON Reviews;
CREATE TRIGGER trg_review_check_completed
BEFORE INSERT OR UPDATE ON Reviews
FOR EACH ROW
EXECUTE FUNCTION fn_trg_review_check_completed();