# Phân Chia Công Việc Trình Bày (`Phan_Viec.md`)

> **Dự án:** Hệ thống Quản lý Bán hàng Sàn Thương mại Điện tử (14 bảng, 6 View, 9 Function, 11 Trigger, 10 Index).  
> **Nguồn code chuẩn (nhánh `main`):** `01_schema.sql`, `02_views.sql`, `03_functions.sql`, `04_triggers.sql`, `05_indexes.sql`.  
> **Cấu trúc phân chia:** Mỗi thành viên trình bày **đúng 10 mục** trong cùng 1 phân hệ thống nhất, gồm **5 truy vấn SQL trực tiếp** + **5 đối tượng đã xây dựng** (Function, Trigger, View tiêu biểu nhất). Các Function/Trigger/View phụ trợ còn lại được liệt kê ở cuối file để đối chiếu khi giảng viên hỏi thêm.

---

## Bảng Tổng Quan Phân Công (3 Thành Viên)

| Thành viên | Phần phụ trách (Luồng nghiệp vụ) | 5 Truy vấn SQL trực tiếp | 5 Đối tượng DB (View / Function / Trigger) | Tổng |
|---|---|---|---|---|
| **Người thứ 1 — Thanh** *(Nguyễn Hoàng Việt Thanh)* | **Phần 1:** Tài khoản, Gian hàng, Sản phẩm, Tìm kiếm & Giỏ hàng | 1. Đăng ký & sổ địa chỉ<br>2. Mở & duyệt gian hàng<br>3. Đăng SP + biến thể & ẩn/ngừng bán<br>4. Chi tiết SP & quản lý Giỏ hàng<br>5. Cảnh báo tồn kho thấp | - **View:** `v_product_listing`<br>- **Function:** `fn_search_products`, `fn_add_to_cart`<br>- **Trigger:** `trg_address_single_default`, `trg_product_require_variant` | **10** |
| **Người thứ 2 — Minh** *(Bùi Quang Minh)* | **Phần 2:** Đặt hàng, Áp Voucher, Thanh toán, Vận chuyển & Hủy đơn | 1. Lọc voucher còn hiệu lực cho shop<br>2. Xem chi tiết đầy đủ 1 đơn hàng<br>3. Thanh toán thất bại & thử thanh toán lại<br>4. Quy trình xử lý, vận chuyển & hủy đơn<br>5. Lịch sử đơn của Khách & đơn mới của Shop | - **Function:** `fn_place_order`<br>- **Trigger:** `trg_order_item_before_insert`, `trg_order_apply_voucher`, `trg_order_status_transition`, `trg_order_cancel_restore` | **10** |
| **Người thứ 3 — Khiêm** *(Nguyễn Khắc Khiêm)* | **Phần 3:** Đánh giá sau mua, Quản trị sàn & Báo cáo – Thống kê | 1. Liệt kê món đã mua chưa chấm sao<br>2. Xem bình luận & sao trên trang SP<br>3. Xem bảng xếp hạng doanh thu & uy tín shop<br>4. Quản trị nền tảng (khóa TK, ĐVVC, voucher sàn)<br>5. Quản trị cây danh mục & thống kê SP theo danh mục | - **Trigger:** `trg_order_item_protect_and_rate`<br>- **Function:** `fn_review_item`, `fn_revenue_by_category`, `fn_top_products`<br>- **View:** `v_order_revenue` | **10** |

**Mạch thuyết trình nối tiếp:** Thanh (Phần 1: Chuẩn bị dữ liệu, tìm sản phẩm & thêm vào giỏ) → Minh (Phần 2: Đặt đơn, áp voucher, thanh toán, vận chuyển / hủy đơn) → Khiêm (Phần 3: Đánh giá sau mua, quản trị sàn & báo cáo thống kê).

---

# NGƯỜI THỨ 1 — THANH (Nguyễn Hoàng Việt Thanh)
## Phần 1: Tài khoản, Gian hàng, Sản phẩm, Tìm kiếm & Giỏ hàng
**Cơ cấu:** 5 Truy vấn SQL trực tiếp (1.1–1.5) + 1 View (1.6) + 2 Function (1.7–1.8) + 2 Trigger (1.9–1.10) = **10 mục**.

---

### 1.1. [SQL] Đăng ký tài khoản & thiết lập sổ địa chỉ giao hàng
```sql
-- Đăng ký tài khoản mới (tự động tạo giỏ hàng 1-1 nhờ trg_account_create_cart)
INSERT INTO accounts (username, full_name, password_hash, email, phone_number)
VALUES ('ms_a', 'Nguyen Thi A', 'hashed_pw_123', 'msa@gmail.com', '0912345678')
RETURNING account_id;

-- Thêm địa chỉ giao hàng (địa chỉ đầu tự thành mặc định) và xem sổ địa chỉ
INSERT INTO addresses (account_id, address_name, is_default)
VALUES (1, '12 Tran Dai Nghia, Hai Ba Trung, Ha Noi', FALSE),
       (1, '88 Lang Ha, Dong Da, Ha Noi', FALSE);

SELECT address_name, is_default
FROM addresses
WHERE account_id = 1
ORDER BY is_default DESC, address_name ASC;
```
- **Khi nào?** Khi người dùng mới đăng ký tài khoản và thêm địa chỉ nhận hàng trong trang hồ sơ cá nhân (Step 1, mục 4).
- **Như nào?** Chèn dữ liệu vào `accounts` (giỏ hàng 1–1 được trigger tạo ngầm) rồi thêm các dòng địa chỉ vào `addresses`; khi xem sổ địa chỉ thì tra theo `account_id` (tận dụng cột đầu của `pk_addresses`) và đưa địa chỉ mặc định lên đầu.
- **Tại sao?** Đáp ứng mục 5.2.1 về thông tin tài khoản và sổ nhiều địa chỉ giao hàng, là bước nền bắt buộc trước khi khách có thể đặt hàng.

---

### 1.2. [SQL] Đăng ký mở gian hàng & Admin duyệt gian hàng
```sql
-- Khách hàng đăng ký mở shop (DEFAULT status = 'pending')
INSERT INTO shops (shop_name, owner_id)
VALUES ('Shop Thoi Trang A', 2)
RETURNING shop_id, status;

-- Admin xem danh sách shop chờ duyệt
SELECT s.shop_id, s.shop_name, a.username AS owner_username, s.created_at
FROM shops s
    JOIN accounts a ON a.account_id = s.owner_id
WHERE s.status = 'pending'
ORDER BY s.created_at ASC;

-- Admin duyệt cho shop hoạt động (hoặc 'suspended' / 'closed' khi vi phạm)
UPDATE shops SET status = 'active' WHERE shop_id = 1;
```
- **Khi nào?** Khi một tài khoản Customer muốn mở shop trở thành Seller và khi Admin xét duyệt gian hàng (mục 2.3, 4.2, 4.3).
- **Như nào?** Chèn bản ghi mới vào `shops` ở trạng thái `'pending'` (`UNIQUE(owner_id)` đảm bảo mỗi tài khoản tối đa 1 shop); Admin lọc các shop `'pending'` rồi cập nhật `status = 'active'`.
- **Tại sao?** Thực thi Rule 5.2.1 (*"mỗi tài khoản sở hữu tối đa 1 shop"*) và kiểm soát chất lượng sàn: chỉ gian hàng đã duyệt `'active'` mới hiển thị sản phẩm và được phép bán hàng.

---

### 1.3. [SQL] Đăng sản phẩm kèm biến thể (1 Transaction) & ẩn / ngừng bán sản phẩm
```sql
-- Đăng sản phẩm cùng các biến thể màu/size trong 1 transaction nguyên tử
BEGIN;
    INSERT INTO products (shop_id, category_id, product_name, description)
    VALUES (1, 2, 'Ao so mi trang', 'Chat lieu cotton thoang mat');

    INSERT INTO variants (product_id, type, unit_price, stock_quantity, image_url)
    VALUES (currval('products_product_id_seq'), 'Trang - Size M', 250000, 30, 'https://img/ao-m.jpg'),
           (currval('products_product_id_seq'), 'Trang - Size L', 260000, 20, 'https://img/ao-l.jpg');
COMMIT;

-- Ẩn hoặc ngừng bán sản phẩm (không xóa cứng)
UPDATE products
SET status = 'discontinued'
WHERE product_id = 1 AND shop_id = 1;
```
- **Khi nào?** Khi Seller đăng bán sản phẩm mới (kèm giá, tồn kho, ảnh theo từng biến thể) và khi ngừng bán sản phẩm cũ (mục 4.2, Rule 5.2.2).
- **Như nào?** Gói `INSERT products` và `INSERT variants` trong `BEGIN ... COMMIT` để sản phẩm vừa sinh ra đã có ít nhất 1 biến thể; khi ngừng bán thì đổi `products.status` sang `'hidden'` hoặc `'discontinued'`.
- **Tại sao?** Đáp ứng trực tiếp Rule 5.2.2: giá và tồn kho quản lý ở cấp biến thể, đồng thời dùng trạng thái thay vì xóa cứng để giữ nguyên dữ liệu lịch sử đơn hàng cũ.

---

### 1.4. [SQL] Xem chi tiết sản phẩm & quản lý giỏ hàng (gom theo shop, đổi số lượng, xóa món)
```sql
-- 1. Xem chi tiết sản phẩm kèm toàn bộ biến thể
SELECT p.product_id, p.product_name, p.description, s.shop_name,
       v.variant_id, v.type, v.unit_price, v.stock_quantity, v.image_url
FROM products p
    JOIN shops s ON s.shop_id = p.shop_id
    JOIN variants v ON v.product_id = p.product_id
WHERE p.product_id = 1 AND p.status = 'active' AND s.status = 'active'
ORDER BY v.unit_price ASC;

-- 2. Xem giỏ hàng gom theo từng shop (chuẩn bị tách đơn lúc Checkout)
SELECT s.shop_id, s.shop_name, p.product_name, v.variant_id, v.type,
       v.unit_price, ci.quantity, (ci.quantity * v.unit_price) AS line_total
FROM carts c
    JOIN cart_items ci ON ci.cart_id = c.cart_id
    JOIN variants v ON v.variant_id = ci.variant_id
    JOIN products p ON p.product_id = v.product_id
    JOIN shops s ON s.shop_id = p.shop_id
WHERE c.customer_id = 1
ORDER BY s.shop_id, v.variant_id;

-- 3. Đổi số lượng hoặc xóa món trong giỏ (CHECK quantity > 0 tự kiểm tra)
UPDATE cart_items SET quantity = 3
WHERE cart_id = (SELECT cart_id FROM carts WHERE customer_id = 1) AND variant_id = 1;

DELETE FROM cart_items
WHERE cart_id = (SELECT cart_id FROM carts WHERE customer_id = 1) AND variant_id = 1;
```
- **Khi nào?** Khi khách hàng xem thông tin biến thể trên trang sản phẩm và thao tác xem/sửa/xóa sản phẩm trong giỏ hàng (mục 4.1).
- **Như nào?** Lấy biến thể của sản phẩm qua index `idx_variants_product`; đọc giỏ hàng từ `carts` (`uq_carts_customer`) nối `cart_items → variants → products → shops` và sắp theo `shop_id`; sửa/xóa trực tiếp trên `cart_items`.
- **Tại sao?** Đáp ứng mục 4.1 (*"View product details; Manage the shopping cart"*) và gom sẵn danh sách món theo từng shop làm đầu vào trực tiếp cho bước tách đơn của Phần 2.

---

### 1.5. [SQL] Cảnh báo tồn kho thấp cho Seller (Low-stock alerts)
```sql
SELECT p.product_id, p.product_name, v.variant_id, v.type, v.stock_quantity, v.unit_price
FROM products p
    JOIN variants v ON v.product_id = p.product_id
WHERE p.shop_id = 1
    AND p.status = 'active'
    AND v.stock_quantity < 5
ORDER BY v.stock_quantity ASC, p.product_id ASC;
```
- **Khi nào?** Khi Seller mở trang quản lý kho để rà soát các phân loại sắp hết hoặc đã hết hàng (mục 4.2).
- **Như nào?** Lọc các sản phẩm `'active'` thuộc `shop_id` (dùng `idx_products_shop` và `idx_variants_product`), lấy những biến thể có `stock_quantity < ngưỡng` và xếp ít nhất lên đầu.
- **Tại sao?** Đáp ứng trực tiếp yêu cầu *"low-stock alerts"* ở mục 4.2, giúp chủ shop kịp nhập hàng trước khi khách bị báo hết hàng lúc đặt đơn.

---

### 1.6. [View] `v_product_listing` (`02_views.sql`)
```sql
SELECT product_id, product_name, shop_name, min_price, max_price,
       total_stock, avg_rating, sold_count
FROM v_product_listing
ORDER BY sold_count DESC
LIMIT 20;
```
- **Khi nào?** Khi hiển thị trang chủ, trang danh sách sản phẩm đang mở bán và làm nguồn dữ liệu cho `fn_search_products` (mục 4.1).
- **Như nào?** Lọc `products.status = 'active'` và `shops.status = 'active'`; tách 3 CTE độc lập (`variant_summary`, `rating_summary`, `sold_summary` của đơn `'Completed'`) gom theo `product_id` rồi `JOIN`/`LEFT JOIN` để tránh nhân bản dòng khi tổng hợp.
- **Tại sao?** Đóng gói sẵn logic tổng hợp giá min/max, tồn kho, ảnh đại diện, sao trung bình và lượt bán vào một chỗ duy nhất (đúng Rule 5.2.5: điểm đánh giá suy diễn trực tiếp từ dữ liệu).

---

### 1.7. [Function] `fn_search_products` (`03_functions.sql`)
```sql
SELECT * FROM fn_search_products('ao', 1, 100000, 300000, 4.0);
```
- **Khi nào?** Khi khách hàng tìm kiếm sản phẩm theo từ khóa, chọn danh mục (kể cả danh mục cha đa cấp), lọc khoảng giá và số sao tối thiểu (mục 4.1).
- **Như nào?** Dùng `WITH RECURSIVE ... UNION` lấy danh mục `p_category_id` cùng mọi danh mục con cháu → lọc trên `v_product_listing` theo từ khóa (`TRIM` + `POSITION`), danh mục, `avg_rating >= p_min_rating` và `EXISTS` biến thể có `unit_price` nằm trong `[p_min_price, p_max_price]`.
- **Tại sao?** Giải quyết tìm kiếm đa tiêu chí trên cây danh mục phân cấp (Rule 5.2.2) và lọc chính xác theo giá từng biến thể thực tế (không bị sai lệch khi một sản phẩm có biến thể rất rẻ và rất đắt).

---

### 1.8. [Function] `fn_add_to_cart` (`03_functions.sql`)
```sql
SELECT fn_add_to_cart(1, 1, 2);
```
- **Khi nào?** Khi khách hàng bấm *"Thêm vào giỏ hàng"* cho một biến thể (mục 4.1).
- **Như nào?** Kiểm tra `p_qty > 0` → khóa dòng giỏ hàng `FOR UPDATE OF c` và kiểm tra tài khoản `'active'` → kiểm tra biến thể/sản phẩm/shop `'active'` → kiểm tra tổng số lượng sau cộng dồn ≤ tồn kho → `UPDATE` (nếu đã có trong giỏ) hoặc `INSERT` vào `cart_items`.
- **Tại sao?** Đảm bảo kiểm tra sớm tồn kho & trạng thái bán, cộng dồn số lượng mượt mà và khóa `FOR UPDATE OF c` để chống lỗi trùng khóa chính khi bấm đúp hoặc xung đột với lúc đặt hàng.

---

### 1.9. [Trigger] `trg_address_single_default` (`04_triggers.sql`)
```sql
-- Đổi địa chỉ mặc định chỉ bằng 1 câu UPDATE:
UPDATE addresses SET is_default = TRUE
WHERE account_id = 1 AND address_name = '88 Lang Ha, Dong Da, Ha Noi';
```
- **Khi nào?** Chạy `BEFORE INSERT OR UPDATE OF is_default OR DELETE` trên bảng `addresses`.
- **Như nào?** Địa chỉ đầu tiên tự thành mặc định (`TRUE`); khi bật mặc định cho địa chỉ khác thì tự `UPDATE` tắt cờ mặc định cũ (dùng `pg_trigger_depth() > 1` để bỏ qua lần tự gọi đệ quy); chặn bỏ trực tiếp cờ mặc định hoặc xóa địa chỉ mặc định khi vẫn còn địa chỉ khác (xóa địa chỉ duy nhất vẫn được).
- **Tại sao?** Cưỡng chế Rule 5.2.1 (*"có đúng 1 địa chỉ mặc định"*), giữ dữ liệu nhất quán ở mức DB mà backend không cần tự quản lý nhiều câu lệnh phức tạp.

---

### 1.10. [Trigger] `trg_product_require_variant` (`04_triggers.sql`)
```sql
-- Thử xóa biến thể cuối cùng của sản phẩm -> bị chặn:
DELETE FROM variants WHERE variant_id = 1;
```
- **Khi nào?** Chạy `AFTER DELETE` trên bảng `variants`.
- **Như nào?** Kiểm tra `NOT EXISTS (SELECT 1 FROM variants WHERE product_id = OLD.product_id)` — nếu không còn biến thể nào thuộc sản phẩm đó thì `RAISE EXCEPTION` để rollback lệnh xóa.
- **Tại sao?** Cưỡng chế Rule 5.2.2 (*"Each product must have at least one variant"*), tránh tình trạng sản phẩm không còn giá bán hay tồn kho nào trên sàn.

---

# NGƯỜI THỨ 2 — MINH (Bùi Quang Minh)
## Phần 2: Đặt hàng, Áp Voucher, Thanh toán, Vận chuyển & Hủy đơn
**Cơ cấu:** 5 Truy vấn SQL trực tiếp (2.1–2.5) + 1 Function (2.6) + 4 Trigger (2.7–2.10) = **10 mục**.

---

### 2.1. [SQL] Xem danh sách Voucher còn hiệu lực áp dụng được cho 1 Shop
```sql
SELECT voucher_id, code, shop_id, discount_value, minimum_order_value,
       (usage_limit - used_count) AS remaining_uses, end_time
FROM vouchers
WHERE (shop_id = 1 OR shop_id IS NULL)
    AND CURRENT_TIMESTAMP BETWEEN start_time AND end_time
    AND used_count < usage_limit
ORDER BY discount_value DESC, minimum_order_value ASC;
```
- **Khi nào?** Khi khách hàng ở bước Checkout chọn mã giảm giá cho đơn hàng của một shop, hoặc Seller xem các mã đang hoạt động của shop (mục 4.1, 4.2).
- **Như nào?** Dùng index `idx_vouchers_shop` lọc voucher của shop (`shop_id = 1`) kèm voucher toàn sàn (`shop_id IS NULL`), lọc còn hạn và còn lượt, sắp theo mức giảm cao nhất.
- **Tại sao?** Áp dụng đúng Rule 5.2.4 về phạm vi voucher shop/toàn sàn, giúp khách chọn đúng mã hợp lệ trước khi gọi `fn_place_order`.

---

### 2.2. [SQL] Xem chi tiết đầy đủ một đơn hàng (món hàng, voucher, thanh toán, vận chuyển)
```sql
-- 1. Thông tin tổng quan đơn hàng, voucher, vận chuyển và trạng thái thanh toán gần nhất
SELECT o.order_id, o.order_status, s.shop_name, o.shipping_address,
       o.shipping_fee, o.discount_amount, o.total_amount,
       vc.code AS voucher_code, sh.shipment_name, o.created_at
FROM orders o
    JOIN shops s ON s.shop_id = o.shop_id
    LEFT JOIN vouchers vc ON vc.voucher_id = o.voucher_id
    LEFT JOIN shipments sh ON sh.shipment_id = o.shipment_id
WHERE o.order_id = 1;

-- 2. Danh sách các món đã chốt giá trong đơn
SELECT p.product_name, v.type, oi.quantity, oi.unit_price,
       (oi.quantity * oi.unit_price) AS subtotal, oi.rating
FROM order_items oi
    JOIN variants v ON v.variant_id = oi.variant_id
    JOIN products p ON p.product_id = v.product_id
WHERE oi.order_id = 1;
```
- **Khi nào?** Khi khách hàng hoặc Seller bấm vào xem chi tiết một đơn hàng cụ thể (mục 4.1, 4.2).
- **Như nào?** Dùng `LEFT JOIN` cho `vouchers` và `shipments` (vì đơn có thể không dùng voucher hoặc chưa bàn giao vận chuyển), và lấy danh sách món theo `pk_order_items (order_id, variant_id)` với giá snapshot `oi.unit_price`.
- **Tại sao?** Thể hiện rõ thiết kế snapshot (`shipping_address`, `unit_price`, `discount_amount`, `total_amount`) giúp hóa đơn giữ nguyên giá trị lịch sử dù sản phẩm/địa chỉ sau này có thay đổi.

---

### 2.3. [SQL] Ghi nhận thanh toán thất bại & thực hiện thử thanh toán lại
```sql
-- Lần 1 (e-wallet) thất bại
UPDATE payments SET status = 'failed' WHERE payment_id = 1;

-- Khách thử thanh toán lại bằng thẻ (trg_payment_validate tự chốt amount = total_amount)
INSERT INTO payments (order_id, method)
VALUES (1, 'card')
RETURNING payment_id, amount, status;

-- Lần 2 thành công
UPDATE payments SET status = 'success' WHERE payment_id = 2;
```
- **Khi nào?** Khi lần thanh toán trực tuyến trước bị lỗi và khách thử thanh toán lại bằng phương thức khác, hoặc khi shipper thu tiền COD thành công (Step 4, Rule 5.2.5).
- **Như nào?** Chuyển lần thử cũ từ `'pending'` sang `'failed'`, tạo bản ghi mới (`'pending'`), rồi cập nhật `'success'` khi hoàn tất; toàn bộ được kiểm soát bởi `trg_payment_validate` và tối ưu bằng `idx_payments_order_status`.
- **Tại sao?** Thể hiện đúng quan hệ `1:n` `Orders — Payments` trong Rule 5.2.5 (lưu lịch sử nhiều lần thử thất bại nhưng đảm bảo tối đa 1 lần thành công và khớp đúng số tiền đơn).

---

### 2.4. [SQL] Quy trình Seller xử lý, giao hàng, hoàn tất & hủy đơn hàng
```sql
-- Luồng thành công:
UPDATE orders SET order_status = 'Confirmed' WHERE order_id = 1 AND shop_id = 1;
UPDATE orders SET shipment_id = 1, order_status = 'In Transit' WHERE order_id = 1 AND shop_id = 1;
UPDATE orders SET order_status = 'Delivered' WHERE order_id = 1;
UPDATE orders SET order_status = 'Completed' WHERE order_id = 1;

-- Hoặc luồng hủy đơn (chỉ hợp lệ khi Pending confirmation / Confirmed):
UPDATE orders SET order_status = 'Canceled' WHERE order_id = 2;
```
- **Khi nào?** Trong suốt quá trình Seller xác nhận, đóng gói, bàn giao đơn vị vận chuyển, cập nhật giao hàng, hoặc khi Customer/Seller hủy đơn (Step 5–6, mục 4.1, 4.2).
- **Như nào?** Thực thi tuần tự các lệnh `UPDATE orders` — mỗi bước được kiểm soát bởi `trg_order_status_transition`, `chk_orders_shipment_required` và `trg_order_cancel_restore`.
- **Tại sao?** Hiện thực hóa đúng vòng đời đơn hàng mục 5.2.5, ngăn chuyển sai thứ tự và tự động hoàn kho/voucher ngay khi hủy.

---

### 2.5. [SQL] Tra cứu lịch sử mua hàng của Customer & danh sách đơn mới của Seller
```sql
-- Lịch sử đơn hàng của khách hàng (mới nhất trước, dùng idx_orders_customer_created)
SELECT o.order_id, s.shop_name, o.order_status, o.total_amount,
       sh.shipment_name, o.created_at
FROM orders o
    JOIN shops s ON s.shop_id = o.shop_id
    LEFT JOIN shipments sh ON sh.shipment_id = o.shipment_id
WHERE o.customer_id = 1
ORDER BY o.created_at DESC;

-- Danh sách đơn đang chờ xác nhận của Shop 1 (dùng idx_orders_shop_created)
SELECT o.order_id, a.full_name AS customer_name, o.shipping_address,
       o.total_amount, o.created_at
FROM orders o
    JOIN accounts a ON a.account_id = o.customer_id
WHERE o.shop_id = 1 AND o.order_status = 'Pending confirmation'
ORDER BY o.created_at ASC;
```
- **Khi nào?** Khi khách theo dõi trạng thái đơn mua (mục 4.1) và khi Seller mở màn hình xử lý đơn hàng mới (mục 4.2).
- **Như nào?** Lọc theo `customer_id` hoặc `shop_id` kết hợp sắp xếp theo `created_at`, khai thác trực tiếp 2 index ghép trong `05_indexes.sql`.
- **Tại sao?** Là hai truy vấn có tần suất gọi cao nhất trong vận hành thực tế của cả người mua và người bán.

---

### 2.6. [Function] `fn_place_order` (`03_functions.sql`)
```sql
-- Khi giỏ có nhiều shop, backend gọi lần lượt cho từng shop trong cùng 1 transaction:
BEGIN;
    SELECT fn_place_order(1, 1, NULL, 'SHOPA20', 'e-wallet', 20000);
    SELECT fn_place_order(1, 2, '88 Lang Ha, Dong Da, Ha Noi', NULL, 'COD', 30000);
COMMIT;
```
- **Khi nào?** Khi khách bấm *"Đặt hàng"* tại màn hình Checkout (Step 3–4, mục 4.1).
- **Như nào?** Khóa giỏ `FOR UPDATE OF c` → kiểm tra tài khoản `'active'`, giỏ có món của `p_shop_id` và xác thực địa chỉ giao hàng → chạy trọn gói 5 bước: `INSERT orders` → `INSERT order_items` (theo `ORDER BY ci.variant_id` tránh deadlock) → áp voucher nếu có → tạo thanh toán `'pending'` → xóa chỉ các món vừa đặt khỏi `cart_items`.
- **Tại sao?** Thực hiện quy tắc tách đơn theo từng shop (Rule 5.2.3) một cách nguyên tử (lỗi bất kỳ bước nào đều rollback sạch tồn kho & voucher), đồng thời chống bấm đúp đặt trùng đơn.

---

### 2.7. [Trigger] `trg_order_item_before_insert` (`04_triggers.sql`)
```sql
-- Tự động chạy khi chèn từng món vào order_items (trong fn_place_order hoặc SQL trực tiếp)
INSERT INTO order_items (order_id, variant_id, quantity, unit_price)
VALUES (1, 1, 2, 250000);
```
- **Khi nào?** Chạy `BEFORE INSERT` trên `order_items`.
- **Như nào?** Chặn nếu đơn không còn `'Pending confirmation'`, đã áp voucher hoặc đã có thanh toán → khóa dòng biến thể `FOR UPDATE OF v` → kiểm tra đúng `shop_id` của đơn, sản phẩm & shop `'active'`, đủ tồn kho → trừ `variants.stock_quantity` → ép `NEW.unit_price := giá hiện tại` và `NEW.rating := NULL`.
- **Tại sao?** Bảo vệ cùng lúc 4 quy tắc cốt lõi (Rule 2.2 & 5.2.3): đúng shop, chống bán vượt tồn kho khi nhiều người mua đồng thời, chốt cứng giá lịch sử tại thời điểm đặt và không cho chèn sẵn điểm sao.

---

### 2.8. [Trigger] `trg_order_apply_voucher` (`04_triggers.sql`)
```sql
-- Áp, đổi hoặc gỡ (SET voucher_id = NULL) trước khi đơn có thanh toán:
UPDATE orders SET voucher_id = 1 WHERE order_id = 1;
```
- **Khi nào?** Chạy `BEFORE INSERT OR UPDATE OF voucher_id` trên bảng `orders`.
- **Như nào?** Chặn gán voucher khi mới `INSERT orders` (chưa có món) và khóa chặt sau khi đã có thanh toán/rời `'Pending confirmation'`. Khi áp/đổi trước thanh toán: khóa voucher mới `FOR UPDATE` → kiểm tra thời hạn, shop/toàn sàn, `used_count < usage_limit`, `minimum_order_value` → tăng `used_count + 1` (hoàn `- 1` cho voucher cũ nếu đổi/gỡ) → tính `discount_amount = LEAST(discount_value, v_items_total)` và `total_amount`.
- **Tại sao?** Cưỡng chế đầy đủ Rule 5.2.4 (giảm phẳng, tối đa 1 voucher/đơn, chống 2 đơn tranh lượt cuối, không giảm âm tiền hàng) mà vẫn linh hoạt cho phép đổi/gỡ voucher trước khi tạo thanh toán.

---

### 2.9. [Trigger] `trg_order_status_transition` (`04_triggers.sql`)
```sql
-- Chuyển trạng thái sai quy trình (VD: từ Pending nhảy thẳng Completed) -> bị chặn:
UPDATE orders SET order_status = 'Completed' WHERE order_id = 1;
```
- **Khi nào?** Chạy `BEFORE INSERT OR UPDATE OF order_status, shipment_id` trên bảng `orders`.
- **Như nào?** Buộc đơn mới bắt đầu ở `'Pending confirmation'`; cấm đổi `shipment_id` sau khi đã `In Transit`/`Delivered`/`Completed`/`Failed`/`Canceled`; chỉ cho đi đúng 4 nhánh chuyển trạng thái hợp lệ; chặn `Confirmed` đơn rỗng và chặn `Completed` khi chưa có thanh toán `'success'`.
- **Tại sao?** Cưỡng chế máy trạng thái đơn hàng (Rule 5.2.5): không cho hủy sau khi đã giao vận chuyển, không nhảy cóc trạng thái và đảm bảo đơn hoàn thành phải đã thanh toán thành công.

---

### 2.10. [Trigger] `trg_order_cancel_restore` (`04_triggers.sql`)
```sql
-- Khi trạng thái chuyển sang Canceled hoặc Failed -> tự động hoàn kho (& hoàn voucher nếu Canceled):
UPDATE orders SET order_status = 'Canceled' WHERE order_id = 2;
```
- **Khi nào?** Chạy `AFTER UPDATE OF order_status` trên `orders` khi trạng thái thực sự đổi sang `'Canceled'` hoặc `'Failed'`.
- **Như nào?** Cộng trả tồn kho cho toàn bộ biến thể trong đơn bằng 1 lệnh `UPDATE variants ... FROM order_items`; nếu là `'Canceled'` và có `voucher_id` thì giảm `vouchers.used_count - 1`.
- **Tại sao?** Đáp ứng trực tiếp Rule 5.2.3 & 5.2.4: tự động hoàn trả hàng tồn và lượt voucher ở tầng DB, tránh thất thoát tồn kho hay mất lượt khuyến mãi khi hủy đơn.

---

# NGƯỜI THỨ 3 — KHIÊM (Nguyễn Khắc Khiêm)
## Phần 3: Đánh giá sau mua, Quản trị sàn & Báo cáo – Thống kê kinh doanh
**Cơ cấu:** 5 Truy vấn SQL trực tiếp (3.1–3.5) + 1 Trigger (3.6) + 3 Function (3.7, 3.9, 3.10) + 1 View (3.8) = **10 mục**.

---

### 3.1. [SQL] Liệt kê các món đã mua (đơn `Completed`) chưa chấm sao của khách hàng
```sql
SELECT o.order_id, o.created_at AS order_date, s.shop_name,
       p.product_name, v.variant_id, v.type, oi.quantity, oi.unit_price
FROM orders o
    JOIN order_items oi ON oi.order_id = o.order_id
    JOIN variants v ON v.variant_id = oi.variant_id
    JOIN products p ON p.product_id = v.product_id
    JOIN shops s ON s.shop_id = o.shop_id
WHERE o.customer_id = 1
    AND o.order_status = 'Completed'
    AND oi.rating IS NULL
ORDER BY o.created_at DESC;
```
- **Khi nào?** Khi khách hàng vào tab *"Chờ đánh giá"* sau khi nhận hàng thành công (Step 7, mục 4.1).
- **Như nào?** Lọc đơn hàng `'Completed'` của khách (dùng `idx_orders_customer_created`) nối sang `order_items` có `rating IS NULL`.
- **Tại sao?** Chỉ hiển thị đúng các món đủ điều kiện đánh giá theo Rule 5.2.5 (đơn đã hoàn thành và chưa từng chấm sao), làm đầu vào trực tiếp cho `fn_review_item`.

---

### 3.2. [SQL] Xem danh sách bình luận và điểm sao trên trang chi tiết sản phẩm
```sql
SELECT a.full_name AS reviewer_name, v.type AS variant_type,
       oi.rating, r.comment, r.created_at
FROM variants v
    JOIN reviews r ON r.variant_id = v.variant_id
    JOIN order_items oi ON oi.order_id = r.order_id AND oi.variant_id = r.variant_id
    JOIN orders o ON o.order_id = oi.order_id
    JOIN accounts a ON a.account_id = o.customer_id
WHERE v.product_id = 1
ORDER BY r.created_at DESC;
```
- **Khi nào?** Khi khách hàng đọc phần nhận xét của người mua trước trên trang chi tiết sản phẩm (mục 4.1).
- **Như nào?** Từ `variants` của sản phẩm nối sang `reviews` (dùng trực tiếp index `idx_reviews_variant (variant_id, created_at DESC)`), lấy kèm `oi.rating` và tên khách hàng từ `accounts`.
- **Tại sao?** Minh họa cách mô hình `order_items.rating` kết hợp thuộc tính đa trị `reviews(comment, created_at)` truy xuất nhanh bình luận theo sản phẩm dù PK của `reviews` bắt đầu bằng `order_id`.

---

### 3.3. [SQL] Xem bảng xếp hạng doanh thu & điểm uy tín các gian hàng (từ Views)
```sql
SELECT r.shop_id, r.shop_name, r.order_count, r.total_revenue,
       sr.avg_rating, sr.rating_count
FROM v_revenue_by_shop r
    JOIN v_shop_rating sr ON sr.shop_id = r.shop_id
ORDER BY r.total_revenue DESC, sr.avg_rating DESC NULLS LAST
LIMIT 10;
```
- **Khi nào?** Khi Admin xem nhanh bảng xếp hạng Top Shops toàn thời gian kèm độ uy tín trên trang quản trị (mục 4.3).
- **Như nào?** Ghép 2 view `v_revenue_by_shop` và `v_shop_rating` (cả hai đều suy diễn động từ dữ liệu đơn hàng & đánh giá) rồi lấy Top 10 shop dẫn đầu.
- **Tại sao?** Đáp ứng Rule 5.2.5 (*"điểm đánh giá và doanh thu đều được suy diễn từ dữ liệu gốc"*) và minh họa sự tiện lợi của lớp View cho các truy vấn tổng quan không cần tham số.

---

### 3.4. [SQL] Quản trị nền tảng của Admin (Khóa tài khoản, thêm ĐVVC, tạo voucher toàn sàn)
```sql
-- 1. Khóa (hoặc mở khóa 'active') tài khoản vi phạm
UPDATE accounts SET status = 'locked' WHERE account_id = 5;

-- 2. Thêm đơn vị vận chuyển mới vào danh sách của sàn
INSERT INTO shipments (shipment_name) VALUES ('Giao Hang Nhanh');

-- 3. Tạo voucher toàn sàn (shop_id IS NULL)
INSERT INTO vouchers (code, shop_id, start_time, end_time, minimum_order_value, usage_limit, discount_value)
VALUES ('SAN50K', NULL, '2026-12-01 00:00:00', '2026-12-31 23:59:59', 200000, 1000, 50000);
```
- **Khi nào?** Khi Admin thiết lập dữ liệu nền tảng sàn hoặc xử lý tài khoản vi phạm (Giai đoạn 0, mục 4.3).
- **Như nào?** Chạy trực tiếp các lệnh `INSERT`/`UPDATE` chuẩn — mọi ràng buộc hợp lệ (`UNIQUE`, `CHECK` thời hạn/giảm giá/trạng thái) đều do `01_schema.sql` tự kiểm soát. Voucher toàn sàn được phân biệt bằng `shop_id IS NULL`.
- **Tại sao?** Bao phủ đầy đủ các chức năng quản trị cốt lõi của vai trò Admin trong mục 4.3 và Rule 5.2.4.

---

### 3.5. [SQL] Quản trị cây danh mục đa cấp & thống kê số sản phẩm đang bán theo danh mục
```sql
-- 1. Admin thêm danh mục cha và danh mục con
INSERT INTO categories (parent_category_id, category_name) VALUES (NULL, 'Thoi Trang') RETURNING category_id;
INSERT INTO categories (parent_category_id, category_name) VALUES (1, 'Ao Nu');

-- 2. Xem cây danh mục kèm tên danh mục cha và số sản phẩm đang bán trực tiếp
SELECT c.category_id, c.category_name, p_cat.category_name AS parent_name,
       COUNT(pr.product_id) AS active_product_count
FROM categories c
    LEFT JOIN categories p_cat ON p_cat.category_id = c.parent_category_id
    LEFT JOIN products pr ON pr.category_id = c.category_id AND pr.status = 'active'
GROUP BY c.category_id, c.category_name, p_cat.category_name
ORDER BY c.parent_category_id NULLS FIRST, c.category_id ASC;
```
- **Khi nào?** Khi Admin quản lý cây danh mục đa cấp trên sàn và kiểm tra phân bố sản phẩm trong từng danh mục (mục 4.3, Rule 5.2.2).
- **Như nào?** Tự nối `categories` (`LEFT JOIN`) để hiển thị danh mục gốc lẫn danh mục con, kết hợp `LEFT JOIN products` (tận dụng index `idx_products_category`) để đếm sản phẩm `'active'`.
- **Tại sao?** Minh họa rõ cấu trúc tự tham chiếu `parent_category_id` của `Categories` (chặn tự trỏ qua `CHECK (parent_category_id <> category_id)`) — nền tảng cho các truy vấn đệ quy `fn_search_products` và `fn_revenue_by_category`.

---

### 3.6. [Trigger] `trg_order_item_protect_and_rate` (`04_triggers.sql`)
```sql
-- Chấm sao 1 lần duy nhất sau khi đơn Completed (chấm lần 2 hoặc sửa/xóa món đã chốt -> bị chặn):
UPDATE order_items SET rating = 5 WHERE order_id = 1 AND variant_id = 1;
```
- **Khi nào?** Chạy `BEFORE UPDATE OR DELETE` trên bảng `order_items`.
- **Như nào?** Chỉ cho sửa `quantity` hoặc xóa món khi đơn còn `'Pending confirmation'`, chưa áp voucher và chưa thanh toán (tự bù/hoàn tồn kho `variants`); sau khi đơn chốt thì khóa chặt. Luôn cấm sửa `unit_price`. Với cột `rating`: chặn nếu đã từng chấm (`OLD.rating IS NOT NULL`) hoặc đơn chưa `'Completed'`.
- **Tại sao?** Đảm bảo hợp lí cả hai mặt: cho phép chỉnh sửa đơn nháp trước thanh toán nhưng bảo toàn tuyệt đối dữ liệu hóa đơn đã chốt, đồng thời thực thi chặt Rule 5.2.5 (chấm sao tối đa 1 lần khi đơn hoàn thành).

---

### 3.7. [Function] `fn_review_item` (`03_functions.sql`)
```sql
-- Khách 1 chấm 5 sao và viết bình luận; sau đó có thể gọi lại với p_stars = NULL để thêm bình luận:
SELECT fn_review_item(1, 1, 1, 5, 'Ao rat dep, dung mo ta!');
SELECT fn_review_item(1, 1, 1, NULL, 'Giat xong van giu form tot!');
```
- **Khi nào?** Khi khách hàng gửi đánh giá sao và/hoặc bình luận cho món hàng đã mua (Step 7, mục 4.1).
- **Như nào?** Kiểm tra có ít nhất sao hoặc bình luận → xác thực món thuộc đơn và đúng chủ đơn (`v_owner_id IS NOT DISTINCT FROM p_customer_id`) → nếu có sao thì `UPDATE order_items.rating` (Trigger 10 kiểm tra) → nếu có bình luận thì `INSERT reviews` với `CLOCK_TIMESTAMP()` và `TRIM(p_comment)` (Trigger 11 kiểm tra).
- **Tại sao?** Xác thực quyền sở hữu đơn hàng (Rule 5.2.5: chỉ khách mua đơn đó mới được đánh giá) — việc mà trigger không tự biết được — và hỗ trợ viết nhiều bình luận trên cùng 1 món đã mua.

---

### 3.8. [View] `v_order_revenue` (`02_views.sql`)
```sql
SELECT * FROM v_order_revenue
WHERE created_at >= '2026-12-01' AND created_at < '2027-01-01';
```
- **Khi nào?** Làm view nền chung cho toàn bộ các view (`v_revenue_by_shop`, `v_revenue_by_time`) và function báo cáo doanh thu (`fn_revenue_by_shop`, `fn_revenue_by_time`) (mục 4.2, 4.3).
- **Như nào?** Nối `orders` với `order_items`, lọc đúng `order_status = 'Completed'`, tính `gross_revenue = SUM(oi.quantity * oi.unit_price)` cho từng đơn hàng.
- **Tại sao?** Thống nhất một nguồn định nghĩa doanh số hàng hóa duy nhất (trước giảm giá, không gồm phí vận chuyển, chỉ tính đơn đã hoàn thành) để mọi báo cáo theo shop, danh mục và thời gian không bao giờ lệch số nhau.

---

### 3.9. [Function] `fn_revenue_by_category` (`03_functions.sql`)
```sql
SELECT * FROM fn_revenue_by_category('2026-12-01', '2026-12-31');
```
- **Khi nào?** Khi Admin xem báo cáo doanh thu theo từng ngành hàng / danh mục trong một khoảng ngày (Step 8, mục 4.3).
- **Như nào?** Kiểm tra khoảng ngày hợp lệ → dùng CTE đệ quy `category_tree` (`WITH RECURSIVE ... UNION`) gom mọi danh mục con cháu lên từng danh mục cha + CTE tính doanh số đơn `'Completed'` theo `p.category_id` → `LEFT JOIN` và `SUM` theo từng danh mục gốc.
- **Tại sao?** Đáp ứng *"revenue by category"* (mục 2.2, 4.3) trên cây danh mục nhiều cấp: danh mục cha tự cộng dồn doanh số từ toàn bộ các danh mục con, không bị sót hay bằng 0.

---

### 3.10. [Function] `fn_top_products` (`03_functions.sql`)
```sql
-- Top 10 sản phẩm bán chạy toàn sàn trong tháng 12:
SELECT * FROM fn_top_products(10, '2026-12-01', '2026-12-31', NULL);
-- Top 5 sản phẩm bán chạy của riêng Shop 1:
SELECT * FROM fn_top_products(5, '2026-12-01', '2026-12-31', 1);
```
- **Khi nào?** Khi Admin xem sản phẩm bán chạy toàn sàn hoặc Seller xem sản phẩm chủ lực của shop trong khoảng thời gian (Step 8, mục 4.2, 4.3).
- **Như nào?** Kiểm tra `p_top_n > 0` và khoảng ngày → nối `orders` (`Completed`) → `order_items` → `variants` → `products` → `shops`, lọc ngày & `o.shop_id` (dùng `idx_orders_shop_created` hoặc `idx_orders_created`) → gom theo `product_id`, tính `SUM(quantity)` và `SUM(quantity * unit_price)` → sắp giảm dần và `LIMIT p_top_n`.
- **Tại sao?** Đáp ứng trực tiếp yêu cầu *"best-selling products"* / *"top products"* cho cả hai vai trò Admin và Seller chỉ bằng 1 hàm gọn nhẹ.

---

## Phụ lục: Các đối tượng phụ trợ đã cài sẵn trong DB (nhắc nhanh nếu giảng viên hỏi thêm)

| Thành viên phụ trách nắm | Các đối tượng đã có trong SQL nhưng không cần trình bày sâu | Vai trò ngắn gọn |
|---|---|---|
| **Thanh (Phần 1)** | `trg_account_create_cart`, `v_shop_rating` | Tự tạo giỏ hàng 1–1 khi đăng ký tài khoản; view tính điểm đánh giá trung bình của shop |
| **Minh (Phần 2)** | `trg_order_item_recalc_total`, `trg_payment_validate` | Tự cập nhật lại `orders.total_amount` khi đổi chi tiết đơn; kiểm soát luồng thanh toán `pending → success/failed` và tối đa 1 `success` |
| **Khiêm (Phần 3)** | `trg_review_check_completed`, `fn_revenue_by_shop`, `fn_revenue_by_time`, `fn_cancel_rate`, `v_revenue_by_shop`, `v_revenue_by_category`, `v_revenue_by_time` | Chặn bình luận khi đơn chưa `Completed`; các hàm & view báo cáo theo shop, chuỗi ngày/tháng và tỉ lệ hủy đơn |
