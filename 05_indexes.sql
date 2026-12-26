-- ============================================================================
-- CAC INDEX BO SUNG (6 INDEX B-TREE)
-- Chay sau 01_schema.sql. PostgreSQL tu tao index cho PRIMARY KEY va UNIQUE,
-- nhung KHONG tu tao index cho FOREIGN KEY.
-- ============================================================================

-- 1. Tim thanh toan theo don: trigger 4, 6, 7, 8 (trigger 4 chay cho tung mat hang khi dat)
CREATE INDEX idx_payments_order ON payments (order_id);

-- 2. Tim bien the theo san pham: trang chi tiet, trigger 3, v_product_listing
CREATE INDEX idx_variants_product ON variants (product_id);

-- 3. Tim luot mua theo bien the: sao trung binh, luot ban, binh luan cua san pham.
--    PK (order_id, variant_id) khong ho tro tim theo rieng variant_id
CREATE INDEX idx_order_items_variant ON order_items (variant_id);

-- 4. Lich su mua hang cua khach, moi nhat truoc
CREATE INDEX idx_orders_customer_created ON orders (customer_id, created_at);

-- 5. Don hang va thong ke cua 1 shop theo thoi gian, v_shop_rating
CREATE INDEX idx_orders_shop_created ON orders (shop_id, created_at);

-- 6. San pham cua 1 shop: trang gian hang, quan ly san pham, canh bao sap het hang
CREATE INDEX idx_products_shop ON products (shop_id);

-- Tuy chon: chi bat neu admin thuong xuyen xem bao cao toan san theo khoang ngan (ngay/tuan)
-- CREATE INDEX idx_orders_created ON orders (created_at);
