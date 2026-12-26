-- ============================================================================
-- CAC INDEX BO SUNG (10 INDEX B-TREE)
-- Chay sau 01_schema.sql. Chay lai nhieu lan duoc (IF NOT EXISTS).
-- PostgreSQL tu tao index cho PRIMARY KEY va UNIQUE (da phu addresses(account_id),
-- cart_items(cart_id), order_items(order_id), carts(customer_id), shops(owner_id),
-- vouchers(code)), nhung KHONG tu tao index cho FOREIGN KEY.
-- ============================================================================

-- 1. Tim thanh toan theo don & trang thai: trigger 4, 6, 7, 8, 10
CREATE INDEX IF NOT EXISTS idx_payments_order_status
    ON payments (order_id, status);

-- 2. Tim bien the theo san pham: trang chi tiet, trigger 3, v_product_listing, fn_search_products
CREATE INDEX IF NOT EXISTS idx_variants_product
    ON variants (product_id);

-- 3. Tim luot mua theo bien the: sao trung binh, luot ban, kiem tra FK khi xoa variant
--    (PK (order_id, variant_id) khong ho tro tim theo rieng variant_id)
CREATE INDEX IF NOT EXISTS idx_order_items_variant
    ON order_items (variant_id);

-- 4. Lich su mua hang cua khach, moi nhat truoc
CREATE INDEX IF NOT EXISTS idx_orders_customer_created
    ON orders (customer_id, created_at DESC);

-- 5. Don hang va bao cao theo 1 shop trong khoang thoi gian, v_shop_rating
CREATE INDEX IF NOT EXISTS idx_orders_shop_created
    ON orders (shop_id, created_at);

-- 6. Bao cao toan san theo khoang ngay (5 ham bao cao Admin khi p_shop_id IS NULL)
CREATE INDEX IF NOT EXISTS idx_orders_created
    ON orders (created_at);

-- 7. San pham cua 1 shop: trang gian hang, quan ly san pham, fn_place_order
CREATE INDEX IF NOT EXISTS idx_products_shop
    ON products (shop_id);

-- 8. Loc san pham theo danh muc: fn_search_products, fn_revenue_by_category, FK category_id
CREATE INDEX IF NOT EXISTS idx_products_category
    ON products (category_id);

-- 9. Doc binh luan cua 1 bien the tren trang chi tiet san pham, moi nhat truoc
--    (PK (order_id, variant_id, created_at) khong ho tro tim theo rieng variant_id)
CREATE INDEX IF NOT EXISTS idx_reviews_variant
    ON reviews (variant_id, created_at DESC);

-- 10. Quan ly voucher cua shop & xem danh sach voucher theo shop luc dat hang
CREATE INDEX IF NOT EXISTS idx_vouchers_shop
    ON vouchers (shop_id);
