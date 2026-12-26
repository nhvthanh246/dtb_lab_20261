# Phân Chia Công Việc Trình Bày Truy Vấn, Function & Trigger (`Phan_Viec.md`)

> **Dự án:** Hệ thống Quản lý Bán hàng Sàn Thương mại Điện tử (14 bảng, 6 View, 9 Function, 11 Trigger, 10 Index).  
> **Nguồn code chuẩn (nhánh `main`):** `01_schema.sql`, `02_views.sql`, `03_functions.sql`, `04_triggers.sql`, `05_indexes.sql`.  
> **Nguyên tắc phân chia:** Chia theo đúng **3 giai đoạn nối tiếp của vòng đời sàn TMĐT** để các Trigger, Function và Truy vấn SQL của cùng một người gắn kết chặt chẽ với nhau. Mỗi thành viên trình bày **11 mục** (vượt mức tối thiểu 10 truy vấn/người), phủ trọn **11/11 Trigger**, **9/9 Function**, **6/6 View** và **13 truy vấn nghiệp vụ thường dùng**.

---

## Bảng Tổng Quan Phân Công (3 Thành Viên)

| Thành viên | Phần phụ trách (Luồng nghiệp vụ) | Trigger phụ trách | Function phụ trách | Truy vấn SQL bổ sung | Tổng |
|---|---|---|---|---|---|
| **Người thứ 1** | **Phần 1:** Tài khoản, Địa chỉ, Gian hàng, Sản phẩm, Tìm kiếm & Giỏ hàng *(Chuẩn bị & trước khi đặt đơn)* | **3 Trigger:** `trg_account_create_cart`, `trg_address_single_default`, `trg_product_require_variant` | **2 Function:** `fn_search_products`, `fn_add_to_cart` | **6 truy vấn** *(Tài khoản/Địa chỉ, Shop, Đăng/Ẩn SP, Chi tiết SP & Shop, Quản lý Giỏ hàng, Cảnh báo tồn kho thấp)* | **11** |
| **Người thứ 2** | **Phần 2:** Đặt hàng, Áp Voucher, Thanh toán, Xử lý vận chuyển & Hủy đơn *(Toàn bộ vòng đời Đơn hàng)* | **6 Trigger:** `trg_order_item_before_insert`, `trg_order_item_recalc_total`, `trg_order_apply_voucher`, `trg_payment_validate`, `trg_order_status_transition`, `trg_order_cancel_restore` | **1 Function:** `fn_place_order` | **4 truy vấn** *(Lọc Voucher khả dụng, Xử lý/Thử lại Thanh toán, Cập nhật trạng thái & Hủy đơn, Lịch sử đơn Customer & Seller)* | **11** |
| **Người thứ 3** | **Phần 3:** Bảo vệ Chi tiết đơn, Đánh giá sau mua & Báo cáo – Thống kê kinh doanh *(Hậu mãi & Quản trị)* | **2 Trigger:** `trg_order_item_protect_and_rate`, `trg_review_check_completed` | **6 Function:** `fn_review_item`, `fn_revenue_by_shop`, `fn_revenue_by_category`, `fn_revenue_by_time`, `fn_top_products`, `fn_cancel_rate` | **3 truy vấn** *(Xem bình luận SP, Liệt kê món chưa chấm sao, Truy vấn 4 View báo cáo tổng quan & Quản trị Admin)* | **11** |

**Mạch thuyết trình nối tiếp:** Người 1 trình bày từ lúc người dùng đăng ký, mở shop, đăng & tìm sản phẩm, bỏ vào giỏ → Người 2 nối tiếp đặt đơn từ giỏ, áp voucher, thanh toán, giao hàng / hủy đơn → Người 3 kết lại bằng đánh giá sau mua và toàn bộ hệ thống báo cáo thống kê.

---

# NGƯỜI THỨ 1: Tài khoản, Gian hàng, Sản phẩm, Tìm kiếm & Giỏ hàng

- **Phạm vi phụ trách:** Toàn bộ thao tác nền tảng trước bước đặt hàng (Giai đoạn 1–3 trong Topic Proposal: Đăng ký tài khoản & sổ địa chỉ, mở/duyệt shop, quản lý sản phẩm/biến thể, tìm kiếm – lọc sản phẩm, xem trang sản phẩm/shop và quản lý giỏ hàng).
- **Tổng số mục:** **11 mục** (3 Trigger + 2 Function + 6 Truy vấn SQL thường dùng).

---

### 1.1. Trigger `trg_account_create_cart` (`04_triggers.sql`)
```sql
-- Kích hoạt ngầm khi chạy:
INSERT INTO accounts (username, full_name, password_hash, email, phone_number)
VALUES ('nguyenvana', 'Nguyen Van A', 'hash_abc', 'a@example.com', '0901234567');
```
- **Khi nào?** Tự động kích hoạt ngay sau mỗi lệnh `INSERT` thêm một tài khoản mới vào bảng `accounts` (`AFTER INSERT FOR EACH ROW`).
- **Như nào?** Trigger tự động chạy `INSERT INTO carts (customer_id) VALUES (NEW.account_id);` để tạo ngay một giỏ hàng rỗng gắn với `account_id` vừa tạo. Ràng buộc `UNIQUE(customer_id)` trên bảng `carts` đảm bảo không thể có giỏ thứ hai.
- **Tại sao?** Đáp ứng quy tắc 5.2.3 trong Proposal (*"Each account has exactly one shopping cart"*). Nếu không có trigger này, backend phải luôn nhớ tạo thêm bản ghi `carts` ở mọi nơi đăng ký tài khoản hoặc nạp dữ liệu mẫu; chỉ cần quên một chỗ là `fn_add_to_cart` và `fn_place_order` sẽ lỗi vì không tìm thấy giỏ.

---

### 1.2. Trigger `trg_address_single_default` (`04_triggers.sql`)
```sql
-- Ví dụ đổi địa chỉ mặc định (trigger tự tắt cờ mặc định cũ):
UPDATE addresses
SET is_default = TRUE
WHERE account_id = 1 AND address_name = '456 Le Loi, Q1, TP.HCM';
```
- **Khi nào?** Kích hoạt trước mọi thao tác thêm, đổi cờ mặc định hoặc xóa trên bảng `addresses` (`BEFORE INSERT OR UPDATE OF is_default OR DELETE FOR EACH ROW`).
- **Như nào?**
  - Nếu là địa chỉ đầu tiên của tài khoản (`INSERT`): tự gán `NEW.is_default := TRUE`.
  - Nếu chọn một địa chỉ làm mặc định (`is_default = TRUE`): tự chạy `UPDATE addresses SET is_default = FALSE` để tắt cờ của địa chỉ mặc định cũ (dùng `pg_trigger_depth() > 1` để bỏ qua lần tự gọi đệ quy của chính câu `UPDATE` này).
  - Nếu cố tắt cờ mặc định trực tiếp về `FALSE`, hoặc xóa địa chỉ mặc định khi vẫn còn địa chỉ khác: gọi `RAISE EXCEPTION` yêu cầu chọn mặc định mới trước. Nếu đó là địa chỉ duy nhất thì vẫn cho xóa (về trạng thái 0 địa chỉ).
- **Tại sao?** Đáp ứng quy tắc 5.2.1 (*"mỗi khách hàng có nhiều địa chỉ, trong đó có đúng 1 địa chỉ mặc định"*). Giúp backend đổi mặc định chỉ bằng 1 câu `UPDATE` ngắn gọn, không lo phát sinh 2 địa chỉ mặc định song song hay 0 địa chỉ mặc định khi khách vẫn còn lưu địa chỉ.

---

### 1.3. Trigger `trg_product_require_variant` (`04_triggers.sql`)
```sql
-- Kích hoạt khi Seller xóa 1 biến thể của sản phẩm:
DELETE FROM variants WHERE variant_id = 10;
```
- **Khi nào?** Kích hoạt ngay sau khi xóa một dòng trong bảng `variants` (`AFTER DELETE FOR EACH ROW`).
- **Như nào?** Kiểm tra `NOT EXISTS (SELECT 1 FROM variants WHERE product_id = OLD.product_id)`. Nếu không còn biến thể nào thuộc sản phẩm đó thì `RAISE EXCEPTION` để rollback lệnh xóa.
- **Tại sao?** Đáp ứng quy tắc 5.2.2 (*"Each product must have at least one variant"* vì giá bán và tồn kho được quản lý ở cấp biến thể chứ không nằm ở bảng `products`). Một sản phẩm không còn biến thể nào sẽ không có giá bán, không hiển thị được trên `v_product_listing` và không thể mua được.

---

### 1.4. Function `fn_search_products` (`03_functions.sql` — dùng View `v_product_listing`)
```sql
-- Tìm sản phẩm chứa từ khóa 'ao', thuộc danh mục 1 (gồm cả danh mục con),
-- có ít nhất 1 biến thể giá từ 100.000 đến 300.000 và điểm đánh giá >= 4.0:
SELECT * FROM fn_search_products('ao', 1, 100000, 300000, 4.0);
```
- **Khi nào?** Khi khách hàng tìm kiếm trên thanh search, bấm vào danh mục (kể cả danh mục cha nhiều cấp) hoặc áp dụng bộ lọc giá/sao trên trang danh sách sản phẩm (mục 4.1).
- **Như nào?** Dùng `WITH RECURSIVE ... UNION` duyệt toàn bộ cây danh mục con cháu từ `p_category_id` → lọc trên view `v_product_listing` (chỉ gồm sản phẩm & shop đang `'active'`, kèm giá min/max, tồn kho, ảnh đại diện, sao TB và lượt bán) theo từ khóa (`TRIM` + `POSITION`), danh mục, `avg_rating >= p_min_rating`, và `EXISTS` biến thể thực tế có `unit_price` nằm trong `[p_min_price, p_max_price]` → sắp giảm dần theo lượt bán `sold_count`.
- **Tại sao?** Đáp ứng chức năng tìm kiếm đa tiêu chí (mục 4.1) và cây danh mục đa cấp (Rule 5.2.2). Lọc giá bằng `EXISTS` trên từng biến thể thực chính xác hơn lọc theo `min_price`/`max_price` (tránh trường hợp sản phẩm có biến thể 50k và 500k bị lọt nhầm khi lọc 200k–300k); dùng `POSITION` tránh lỗi ký tự `%`/`_` của `LIKE`.

---

### 1.5. Function `fn_add_to_cart` (`03_functions.sql`)
```sql
-- Khách hàng 1 thêm 2 chiếc biến thể 5 vào giỏ hàng:
SELECT fn_add_to_cart(1, 5, 2);
```
- **Khi nào?** Khi khách hàng bấm nút *"Thêm vào giỏ hàng"* trên trang chi tiết sản phẩm (mục 4.1).
- **Như nào?** Kiểm tra `p_qty > 0` → khóa giỏ hàng duy nhất (`FOR UPDATE OF c`) và kiểm tra tài khoản đang `'active'` → kiểm tra biến thể tồn tại, sản phẩm và shop đều `'active'` → tính tổng số lượng sau cộng dồn (`COALESCE(hiện_có, 0) + p_qty`) ≤ tồn kho hiện tại → nếu biến thể đã có trong `cart_items` thì `UPDATE` cộng dồn, chưa có thì `INSERT` mới → trả về `cart_id`.
- **Tại sao?** Gộp toàn bộ bước kiểm tra và cộng dồn vào 1 lời gọi nguyên tử: báo lỗi sớm nếu sản phẩm ngừng bán hoặc vượt tồn kho, đồng thời khóa `FOR UPDATE OF c` chống lỗi trùng khóa chính khi người dùng bấm đúp nút thêm giỏ và đồng bộ an toàn với lúc đặt hàng (`fn_place_order`).

---

### 1.6. Truy vấn SQL: Đăng ký tài khoản & thiết lập sổ địa chỉ giao hàng
```sql
-- 1. Đăng ký tài khoản mới (tự kích hoạt trg_account_create_cart tạo giỏ 1-1)
INSERT INTO accounts (username, full_name, password_hash, email, phone_number)
VALUES ('ms_a', 'Nguyen Thi A', 'hashed_pw_123', 'msa@gmail.com', '0912345678')
RETURNING account_id;

-- 2. Lưu 2 địa chỉ giao hàng (địa chỉ đầu tự thành mặc định nhờ trg_address_single_default)
INSERT INTO addresses (account_id, address_name, is_default)
VALUES (1, '12 Tran Dai Nghia, Hai Ba Trung, Ha Noi', FALSE),
       (1, '88 Lang Ha, Dong Da, Ha Noi', FALSE);

-- 3. Xem sổ địa chỉ của khách hàng (địa chỉ mặc định lên đầu)
SELECT address_name, is_default
FROM addresses
WHERE account_id = 1
ORDER BY is_default DESC, address_name ASC;
```
- **Khi nào?** Ở bước đầu tiên khi người dùng tạo tài khoản mới và thiết lập địa chỉ nhận hàng (Step 1 trong Usage Scenario, mục 4).
- **Như nào?** Chèn bản ghi vào `accounts` rồi chèn các địa chỉ vào `addresses`; khi hiển thị thì lọc theo `account_id` (dùng trực tiếp cột đầu của `pk_addresses`) và đưa địa chỉ mặc định lên đầu.
- **Tại sao?** Minh họa trọn vẹn luồng người dùng mới và cách 2 trigger `trg_account_create_cart` + `trg_address_single_default` tự vận hành ngầm mà ứng dụng không phải viết logic phụ.

---

### 1.7. Truy vấn SQL: Đăng ký mở gian hàng & Admin duyệt / tạm ngưng gian hàng
```sql
-- 1. Khách hàng đăng ký mở shop (mặc định status = 'pending')
INSERT INTO shops (shop_name, owner_id)
VALUES ('Shop Thoi Trang A', 2)
RETURNING shop_id, status;

-- 2. Admin xem danh sách các gian hàng đang chờ duyệt
SELECT s.shop_id, s.shop_name, a.username AS owner_username, s.created_at
FROM shops s
    JOIN accounts a ON a.account_id = s.owner_id
WHERE s.status = 'pending'
ORDER BY s.created_at ASC;

-- 3. Admin duyệt gian hàng (hoặc 'suspended' / 'closed' khi vi phạm)
UPDATE shops
SET status = 'active'
WHERE shop_id = 1;
```
- **Khi nào?** Khi một tài khoản Customer đăng ký trở thành Seller mở gian hàng, và khi Admin duyệt hoặc tạm ngưng/đóng gian hàng (mục 2.3, 4.2, 4.3).
- **Như nào?** `INSERT` vào `shops` với `DEFAULT status = 'pending'` (ràng buộc `UNIQUE(owner_id)` đảm bảo mỗi tài khoản sở hữu tối đa 1 shop); sau đó Admin lọc danh sách `pending` và `UPDATE shops SET status = 'active'`.
- **Tại sao?** Đảm bảo quy tắc 5.2.1 (*"mỗi tài khoản sở hữu tối đa 1 shop, mỗi shop thuộc đúng 1 tài khoản"*) và kiểm soát chất lượng sàn: chỉ shop đã được Admin duyệt (`'active'`) mới hiển thị sản phẩm trên `v_product_listing` và cho phép khách thêm giỏ/đặt hàng.

---

### 1.8. Truy vấn SQL: Đăng sản phẩm mới kèm biến thể (1 Transaction) & ẩn / ngừng bán sản phẩm
```sql
-- 1. Đăng sản phẩm mới kèm các biến thể màu/size trong 1 transaction nguyên tử
BEGIN;
    INSERT INTO products (shop_id, category_id, product_name, description)
    VALUES (1, 2, 'Ao so mi trang', 'Chat lieu cotton thoang mat');

    INSERT INTO variants (product_id, type, unit_price, stock_quantity, image_url)
    VALUES (currval('products_product_id_seq'), 'Trang - Size M', 250000, 30, 'https://img/ao-m.jpg'),
           (currval('products_product_id_seq'), 'Trang - Size L', 260000, 20, 'https://img/ao-l.jpg');
COMMIT;

-- 2. Ẩn hoặc ngừng bán sản phẩm (không xóa cứng để bảo toàn lịch sử đơn hàng)
UPDATE products
SET status = 'discontinued'
WHERE product_id = 1 AND shop_id = 1;
```
- **Khi nào?** Khi Seller tạo mới sản phẩm cùng các phân loại hàng (màu, size, giá, tồn kho, ảnh) và khi muốn ẩn hoặc ngừng bán sản phẩm cũ (mục 4.2, Rule 5.2.2).
- **Như nào?** Bọc `INSERT products` và `INSERT variants` trong cùng khối `BEGIN ... COMMIT` để sản phẩm luôn sinh ra cùng ít nhất 1 biến thể; khi ngừng kinh doanh thì cập nhật `products.status` sang `'hidden'` hoặc `'discontinued'`.
- **Tại sao?** Đáp ứng trực tiếp Rule 5.2.2: sản phẩm luôn có ít nhất 1 biến thể (phối hợp với `trg_product_require_variant`), đồng thời dùng soft-delete qua `status` để không làm mất dữ liệu lịch sử các đơn hàng cũ đã mua sản phẩm đó.

---

### 1.9. Truy vấn SQL: Xem chi tiết sản phẩm & xem trang gian hàng (kèm View `v_shop_rating`)
```sql
-- 1. Lấy thông tin tổng quan sản phẩm + danh sách biến thể trên trang chi tiết
SELECT p.product_id, p.product_name, p.description, s.shop_name, c.category_name,
       v.variant_id, v.type, v.unit_price, v.stock_quantity, v.image_url
FROM products p
    JOIN shops s ON s.shop_id = p.shop_id
    JOIN categories c ON c.category_id = p.category_id
    JOIN variants v ON v.product_id = p.product_id
WHERE p.product_id = 1
    AND p.status = 'active'
    AND s.status = 'active'
ORDER BY v.unit_price ASC;

-- 2. Xem thông tin shop kèm điểm đánh giá trung bình & tổng lượt đánh giá (View v_shop_rating)
SELECT s.shop_id, s.shop_name, s.created_at,
       r.avg_rating, r.rating_count,
       COUNT(p.product_id) AS active_products
FROM shops s
    JOIN v_shop_rating r ON r.shop_id = s.shop_id
    LEFT JOIN products p ON p.shop_id = s.shop_id AND p.status = 'active'
WHERE s.shop_id = 1
GROUP BY s.shop_id, s.shop_name, s.created_at, r.avg_rating, r.rating_count;
```
- **Khi nào?** Khi khách hàng bấm vào xem một sản phẩm cụ thể hoặc ghé thăm trang gian hàng của một shop (mục 4.1).
- **Như nào?** Truy vấn 1 dùng index `idx_variants_product` để lấy nhanh tất cả phân loại (giá, tồn kho, ảnh) của sản phẩm; Truy vấn 2 kết hợp view `v_shop_rating` và index `idx_products_shop` để hiển thị uy tín shop và số sản phẩm đang bán.
- **Tại sao?** Đáp ứng mục 4.1 (*"View product and shop details"*) và Rule 5.2.5 (*"điểm đánh giá trung bình của shop được suy diễn trực tiếp từ dữ liệu đánh giá"*), đảm bảo điểm sao luôn cập nhật tức thì mỗi khi có đánh giá mới mà không cần lưu dư thừa.

---

### 1.10. Truy vấn SQL: Xem giỏ hàng gom theo shop, đổi số lượng & xóa món khỏi giỏ
```sql
-- 1. Hiển thị giỏ hàng của khách (gom theo từng shop để chuẩn bị tách đơn lúc Checkout)
SELECT s.shop_id, s.shop_name, p.product_name, v.variant_id, v.type,
       v.unit_price, ci.quantity, (ci.quantity * v.unit_price) AS line_total,
       v.stock_quantity
FROM carts c
    JOIN cart_items ci ON ci.cart_id = c.cart_id
    JOIN variants v ON v.variant_id = ci.variant_id
    JOIN products p ON p.product_id = v.product_id
    JOIN shops s ON s.shop_id = p.shop_id
WHERE c.customer_id = 1
ORDER BY s.shop_id, v.variant_id;

-- 2. Cập nhật số lượng 1 món trong giỏ (CHECK quantity > 0 tự chặn số <= 0)
UPDATE cart_items
SET quantity = 3
WHERE cart_id = (SELECT cart_id FROM carts WHERE customer_id = 1)
    AND variant_id = 5;

-- 3. Xóa 1 món khỏi giỏ hàng
DELETE FROM cart_items
WHERE cart_id = (SELECT cart_id FROM carts WHERE customer_id = 1)
    AND variant_id = 5;
```
- **Khi nào?** Khi khách hàng mở trang Giỏ hàng để rà soát sản phẩm từ nhiều shop, chỉnh tăng/giảm số lượng hoặc bỏ bớt món trước khi thanh toán (mục 4.1).
- **Như nào?** Từ `carts` (tra theo `uq_carts_customer`) nối `cart_items` → `variants` → `products` → `shops`, sắp theo `s.shop_id` để giao diện nhóm sản phẩm theo từng gian hàng và lấy danh sách `shop_id` cần tách đơn.
- **Tại sao?** Đáp ứng mục 4.1 (*"Manage the shopping cart: add, change quantities, remove"*) và là bước chuẩn bị trực tiếp cho bước tách giỏ theo từng shop của Người thứ 2.

---

### 1.11. Truy vấn SQL: Cảnh báo sản phẩm sắp hết hàng cho Seller (Low-stock alerts)
```sql
-- Liệt kê các biến thể đang bán có tồn kho nhỏ hơn ngưỡng cảnh báo (VD: < 5)
SELECT p.product_id, p.product_name, v.variant_id, v.type, v.stock_quantity, v.unit_price
FROM products p
    JOIN variants v ON v.product_id = p.product_id
WHERE p.shop_id = 1
    AND p.status = 'active'
    AND v.stock_quantity < 5
ORDER BY v.stock_quantity ASC, p.product_id ASC;
```
- **Khi nào?** Khi Seller mở trang quản lý kho hàng để theo dõi các phân loại sắp hết hoặc đã hết hàng (`stock_quantity = 0`) nhằm nhập thêm hàng kịp thời (mục 4.2).
- **Như nào?** Lọc các sản phẩm `'active'` của shop (dùng index `idx_products_shop` và `idx_variants_product`), lấy những biến thể có `stock_quantity < ngưỡng` và xếp hàng ít nhất lên đầu.
- **Tại sao?** Đáp ứng trực tiếp yêu cầu *"low-stock alerts"* ở mục 4.2 trong Topic Proposal; giúp người bán chủ động nhập kho trước khi khách bị chặn đặt hàng do hết tồn kho.

---

# NGƯỜI THỨ 2: Đặt hàng, Áp Voucher, Thanh toán, Vận chuyển & Hủy đơn

- **Phạm vi phụ trách:** Toàn bộ vòng đời của một đơn hàng từ khoảnh khắc bấm đặt hàng, trừ kho, áp/đổi voucher, tạo & xác nhận thanh toán, cho tới xử lý giao hàng và hoàn kho/voucher khi hủy đơn (Giai đoạn 4–5 trong Topic Proposal).
- **Tổng số mục:** **11 mục** (6 Trigger + 1 Function + 4 Truy vấn SQL thường dùng).

---

### 2.1. Function `fn_place_order` (`03_functions.sql`)
```sql
-- Đặt hàng cho 1 shop từ giỏ hàng (nếu giỏ có 2 shop, backend gọi 2 lần trong 1 transaction):
BEGIN;
    SELECT fn_place_order(1, 1, '12 Tran Dai Nghia, Hai Ba Trung, Ha Noi', 'SHOPA20', 'e-wallet', 20000);
    SELECT fn_place_order(1, 2, NULL, NULL, 'COD', 30000); -- NULL địa chỉ -> tự lấy địa chỉ mặc định
COMMIT;
```
- **Khi nào?** Khi khách hàng bấm *"Đặt hàng"* tại màn hình Checkout (Step 3–4 trong Usage Scenario, mục 4.1).
- **Như nào?**
  1. Khóa giỏ hàng (`FOR UPDATE OF c`), kiểm tra tài khoản `'active'` và giỏ có ít nhất 1 món thuộc `p_shop_id`.
  2. Lấy địa chỉ mặc định (nếu không truyền) hoặc xác thực địa chỉ truyền vào thuộc về khách hàng.
  3. Chạy tuần tự 5 bước: `INSERT orders` → `INSERT order_items` (theo `ORDER BY ci.variant_id` chống deadlock, kích hoạt Trigger 4 & 5) → `UPDATE orders.voucher_id` nếu có mã (kích hoạt Trigger 6) → `INSERT payments` (kích hoạt Trigger 7) → `DELETE` đúng các món vừa đặt khỏi `cart_items` (giữ nguyên `carts`).
- **Tại sao?** Đáp ứng Rule 5.2.3 (tách giỏ hàng thành từng đơn theo từng shop, lưu snapshot địa chỉ, trừ kho, áp voucher, tạo thanh toán nguyên tử — chỉ cần 1 bước lỗi là rollback toàn bộ transaction). Khóa `FOR UPDATE OF c` còn chống bấm đúp đặt trùng 2 đơn.

---

### 2.2. Trigger `trg_order_item_before_insert` (`04_triggers.sql`)
```sql
-- Kích hoạt tự động mỗi dòng khi chèn vào order_items (trong fn_place_order hoặc SQL trực tiếp):
INSERT INTO order_items (order_id, variant_id, quantity, unit_price)
VALUES (10, 5, 2, 250000);
```
- **Khi nào?** Chạy trước khi chèn từng mặt hàng vào bảng `order_items` (`BEFORE INSERT FOR EACH ROW`).
- **Như nào?** Kiểm tra đơn đang `'Pending confirmation'`, chưa áp voucher và chưa có thanh toán → khóa dòng biến thể (`FOR UPDATE OF v`) → kiểm tra biến thể đúng `shop_id` của đơn, sản phẩm và shop đều `'active'`, và `stock_quantity >= NEW.quantity` → trừ tồn kho `variants.stock_quantity` → ép `NEW.unit_price := giá hiện tại` và `NEW.rating := NULL`.
- **Tại sao?** Cưỡng chế cùng lúc 4 quy tắc cốt lõi của Proposal (mục 2.2 & 5.2.3): mọi món trong đơn phải cùng shop, không bán vượt tồn kho kể cả khi nhiều người mua đồng thời (`FOR UPDATE`), chốt cứng giá tại thời điểm đặt (không bị ảnh hưởng nếu sau này shop đổi giá), và không cho chèn sẵn điểm sao lúc đặt hàng.

---

### 2.3. Trigger `trg_order_item_recalc_total` (`04_triggers.sql`)
```sql
-- Tự động chạy sau mỗi lệnh thêm, đổi số lượng hoặc xóa dòng trong order_items:
UPDATE order_items SET quantity = 3 WHERE order_id = 10 AND variant_id = 5;
```
- **Khi nào?** Chạy ngay sau khi thêm, cập nhật `quantity` hoặc xóa dòng trên `order_items` (`AFTER INSERT OR UPDATE OF quantity OR DELETE FOR EACH ROW`).
- **Như nào?** Tính tổng tiền hàng `COALESCE(SUM(quantity * unit_price), 0)` của đơn rồi cập nhật `orders.total_amount = GREATEST(0, v_items_total + shipping_fee - discount_amount)`.
- **Tại sao?** Đáp ứng công thức tính tổng tiền đơn hàng tại Rule 5.2.4 (*`Total Order Amount = Total Item Value + Shipping Fee − Voucher Discount ≥ 0`*), đảm bảo cột suy diễn `total_amount` luôn tự động khớp với chi tiết đơn mà không sợ ứng dụng tính nhầm.

---

### 2.4. Trigger `trg_order_apply_voucher` (`04_triggers.sql`)
```sql
-- Áp voucher (hoặc đổi sang voucher khác / gỡ bằng SET voucher_id = NULL trước khi thanh toán):
UPDATE orders SET voucher_id = 3 WHERE order_id = 10;
```
- **Khi nào?** Chạy trước khi tạo đơn hoặc thay đổi cột `voucher_id` trên bảng `orders` (`BEFORE INSERT OR UPDATE OF voucher_id FOR EACH ROW`).
- **Như nào?**
  - Khi `INSERT`: chặn gán sẵn `voucher_id` (phải có `order_items` trước), chốt `discount_amount = 0`, `total_amount = shipping_fee`.
  - Khi `UPDATE` đổi/gỡ `voucher_id`: chỉ cho phép khi đơn đang `'Pending confirmation'` và chưa có `payments`. Nếu gỡ (`NULL`) thì hoàn 1 lượt cho voucher cũ và reset `discount_amount = 0`. Nếu áp/đổi thì khóa voucher mới (`FOR UPDATE`), kiểm tra thời hạn, shop/toàn sàn (`shop_id IS NULL`), còn lượt (`used_count < usage_limit`), đạt `minimum_order_value` → tăng `used_count + 1` (và giảm `- 1` voucher cũ nếu đổi) → gán `discount_amount = LEAST(discount_value, v_items_total)` và tính lại `total_amount`.
- **Tại sao?** Cưỡng chế trọn vẹn Rule 5.2.4 (voucher giảm phẳng, tối đa 1 voucher/đơn, phân biệt voucher shop & toàn sàn, khóa `FOR UPDATE` để 2 đơn không tranh nhau lượt cuối, giảm không vượt tiền hàng) đồng thời vẫn cho phép đổi/gỡ linh hoạt trước khi chốt thanh toán.

---

### 2.5. Trigger `trg_payment_validate` (`04_triggers.sql`)
```sql
-- Tạo thanh toán ban đầu (trigger tự chốt amount = orders.total_amount):
INSERT INTO payments (order_id, method) VALUES (10, 'e-wallet');
-- Cập nhật kết quả từ cổng thanh toán:
UPDATE payments SET status = 'success' WHERE payment_id = 1;
```
- **Khi nào?** Chạy trước mọi lệnh `INSERT` hoặc `UPDATE` trên bảng `payments` (`BEFORE INSERT OR UPDATE FOR EACH ROW`).
- **Như nào?** Khóa dòng đơn hàng tương ứng (`FOR UPDATE` để đồng bộ với việc hủy đơn và các giao dịch thanh toán đồng thời):
  - `INSERT`: buộc `status = 'pending'`; chặn nếu đơn đã kết thúc (`Canceled`/`Failed`/`Completed`), chưa có món nào, hoặc đã có giao dịch `'success'` / `'pending'`; tự gán `NEW.amount := v_order.total_amount`.
  - `UPDATE`: cấm sửa `amount` và `method`; chỉ cho đổi `status` khi đang `'pending'` (1 chiều `pending → success / failed`); nếu chuyển `'success'` thì chặn đơn đã `Canceled`/`Failed` và chặn trùng giao dịch `'success'` thứ hai.
- **Tại sao?** Đáp ứng Rule 5.2.5 (*"một đơn có thể có nhiều lần thử thanh toán gồm thất bại và thành công"*), đảm bảo số tiền thanh toán luôn khớp chính xác tổng tiền đơn hàng, tối đa 1 lần thanh toán thành công và không bị sai lệch nếu đơn bị hủy đúng lúc cổng thanh toán phản hồi.

---

### 2.6. Trigger `trg_order_status_transition` (`04_triggers.sql`)
```sql
-- Chuyển trạng thái hợp lệ (bàn giao vận chuyển kèm shipment_id):
UPDATE orders
SET shipment_id = 1, order_status = 'In Transit'
WHERE order_id = 10;
```
- **Khi nào?** Chạy trước khi tạo đơn hoặc cập nhật `order_status` / `shipment_id` trên bảng `orders` (`BEFORE INSERT OR UPDATE OF order_status, shipment_id FOR EACH ROW`).
- **Như nào?**
  - `INSERT`: buộc đơn mới bắt đầu ở `'Pending confirmation'`.
  - `UPDATE`: cấm đổi `shipment_id` sau khi đơn đã ở `In Transit`, `Delivered`, `Completed`, `Failed` hoặc `Canceled`.
  - Chỉ cho phép đúng 4 nhánh chuyển: `Pending confirmation → Confirmed/Canceled`, `Confirmed → In Transit/Canceled`, `In Transit → Delivered/Failed`, `Delivered → Completed` (ràng buộc bắt buộc có `shipment_id` từ `'In Transit'` do `CHECK` bảng `orders` tự kiểm tra).
  - Chặn `Confirmed` nếu đơn chưa có sản phẩm; chặn `Completed` nếu đơn chưa có thanh toán `'success'`.
- **Tại sao?** Cưỡng chế nghiêm ngặt máy trạng thái đơn hàng ở Rule 5.2.5: ngăn nhảy cóc trạng thái, ngăn hủy đơn sau khi hàng đã giao cho vận chuyển, và ngăn hoàn tất đơn hàng chưa thu được tiền (đặc biệt với đơn COD).

---

### 2.7. Trigger `trg_order_cancel_restore` (`04_triggers.sql`)
```sql
-- Khi khách hoặc shop hủy đơn (trước In Transit), trigger tự hoàn tồn kho & voucher:
UPDATE orders SET order_status = 'Canceled' WHERE order_id = 10;
```
- **Khi nào?** Tự động chạy ngay sau khi `orders.order_status` chuyển đổi sang `'Canceled'` hoặc `'Failed'` (`AFTER UPDATE OF order_status FOR EACH ROW WHEN ...`).
- **Như nào?** Chạy 1 câu `UPDATE variants ... FROM order_items` cộng trả toàn bộ `quantity` của các món trong đơn vào `variants.stock_quantity`; nếu trạng thái là `'Canceled'` và đơn có `voucher_id` thì giảm `vouchers.used_count = used_count - 1`.
- **Tại sao?** Đáp ứng trực tiếp Rule 5.2.3 (hoàn tồn kho khi hủy đơn, và hoàn kho khi giao thất bại trả hàng về shop) cùng Rule 5.2.4 (hoàn lượt dùng voucher khi đơn bị hủy), loại bỏ nguy cơ "mất hàng ảo" hay mất lượt khuyến mãi do quên hoàn trả ở tầng ứng dụng.

---

### 2.8. Truy vấn SQL: Xem danh sách Voucher còn hiệu lực áp dụng được cho 1 Shop
```sql
-- Hiển thị voucher của shop (shop_id = 1) và voucher toàn sàn (shop_id IS NULL) còn dùng được
SELECT voucher_id, code, shop_id, discount_value, minimum_order_value,
       (usage_limit - used_count) AS remaining_uses, end_time
FROM vouchers
WHERE (shop_id = 1 OR shop_id IS NULL)
    AND CURRENT_TIMESTAMP BETWEEN start_time AND end_time
    AND used_count < usage_limit
ORDER BY discount_value DESC, minimum_order_value ASC;
```
- **Khi nào?** Khi khách hàng ở màn hình Checkout chọn mã giảm giá cho đơn của một shop, hoặc Seller kiểm tra các mã khuyến mãi đang chạy của shop mình (mục 4.1, 4.2).
- **Như nào?** Dùng index `idx_vouchers_shop` lọc voucher thuộc shop đó hoặc toàn sàn (`shop_id IS NULL`), lọc còn trong thời hạn và còn lượt dùng, sắp mức giảm cao nhất lên trước.
- **Tại sao?** Giúp người dùng nhìn thấy các mã giảm giá hợp lệ theo đúng Rule 5.2.4 trước khi truyền `p_voucher_code` vào `fn_place_order`, tránh phải nhập thử nhiều mã đã hết hạn/hết lượt.

---

### 2.9. Truy vấn SQL: Ghi nhận thanh toán thất bại & thực hiện thử thanh toán lại
```sql
-- 1. Thanh toán lần đầu (e-wallet) bị lỗi -> ghi nhận failed
UPDATE payments
SET status = 'failed'
WHERE payment_id = 1;

-- 2. Khách thử thanh toán lại bằng thẻ (trg_payment_validate tự gán amount = total_amount)
INSERT INTO payments (order_id, method)
VALUES (10, 'card')
RETURNING payment_id, amount, status;

-- 3. Cổng thanh toán báo thành công -> cập nhật success
UPDATE payments
SET status = 'success'
WHERE payment_id = 2;
```
- **Khi nào?** Khi lần thanh toán trực tuyến đầu tiên thất bại (lỗi mạng, không đủ số dư) và khách chọn thanh toán lại bằng phương thức khác, hoặc khi shipper thu tiền COD thành công (Step 4, Rule 5.2.5).
- **Như nào?** Đánh dấu bản ghi `pending` cũ thành `'failed'`, chèn bản ghi thử mới (đang `'pending'`) rồi cập nhật sang `'success'` khi hoàn tất; toàn bộ được kiểm soát bởi `trg_payment_validate` và tối ưu tra cứu qua `idx_payments_order_status`.
- **Tại sao?** Thể hiện rõ quan hệ `1:n` giữa `Orders` và `Payments` trong Proposal (một đơn lưu đầy đủ lịch sử các lần thanh toán thất bại lẫn lần thành công duy nhất).

---

### 2.10. Truy vấn SQL: Quy trình Seller xử lý, bàn giao vận chuyển & hoàn tất đơn hàng
```sql
-- Bước 1: Seller xác nhận đơn hàng
UPDATE orders SET order_status = 'Confirmed' WHERE order_id = 10 AND shop_id = 1;

-- Bước 2: Seller đóng gói & bàn giao cho đơn vị vận chuyển (ví dụ shipment_id = 1)
UPDATE orders
SET shipment_id = 1, order_status = 'In Transit'
WHERE order_id = 10 AND shop_id = 1;

-- Bước 3: Đơn vị vận chuyển giao hàng thành công
UPDATE orders SET order_status = 'Delivered' WHERE order_id = 10;

-- Bước 4: (Với COD cập nhật payment = 'success' trước) Hoàn tất đơn hàng
UPDATE orders SET order_status = 'Completed' WHERE order_id = 10;
```
- **Khi nào?** Trong suốt quá trình vận hành đơn hàng của Seller và vận chuyển sau khi khách đặt hàng (Step 5–6 trong Usage Scenario, mục 4.2).
- **Như nào?** Thực hiện từng lệnh `UPDATE orders` theo đúng trình tự chuyển trạng thái; mỗi bước đều đi qua `trg_order_status_transition` và ràng buộc `chk_orders_shipment_required`.
- **Tại sao?** Minh họa toàn bộ chuỗi xử lý đơn chuẩn `Pending confirmation → Confirmed → In Transit → Delivered → Completed` (và nhánh `Canceled`/`Failed` kích hoạt hoàn kho), đảm bảo tính minh bạch trạng thái cho cả người mua lẫn người bán.

---

### 2.11. Truy vấn SQL: Tra cứu lịch sử đơn hàng của Khách hàng & danh sách đơn của Shop
```sql
-- 1. Khách hàng xem lịch sử đơn hàng của mình (mới nhất trước, dùng idx_orders_customer_created)
SELECT o.order_id, s.shop_name, o.order_status, o.total_amount,
       sh.shipment_name, o.created_at
FROM orders o
    JOIN shops s ON s.shop_id = o.shop_id
    LEFT JOIN shipments sh ON sh.shipment_id = o.shipment_id
WHERE o.customer_id = 1
ORDER BY o.created_at DESC;

-- 2. Seller xem các đơn đang chờ xác nhận của shop (dùng idx_orders_shop_created)
SELECT o.order_id, a.full_name AS customer_name, o.shipping_address,
       o.total_amount, o.created_at
FROM orders o
    JOIN accounts a ON a.account_id = o.customer_id
WHERE o.shop_id = 1
    AND o.order_status = 'Pending confirmation'
ORDER BY o.created_at ASC;
```
- **Khi nào?** Khi Customer vào mục *"Đơn mua"* theo dõi trạng thái/lịch sử mua hàng (mục 4.1) và khi Seller vào bảng điều khiển xử lý đơn mới (mục 4.2).
- **Như nào?** Dùng `LEFT JOIN shipments` (vì đơn mới chưa gán đơn vị vận chuyển) và tận dụng trực tiếp 2 index ghép `idx_orders_customer_created (customer_id, created_at DESC)` và `idx_orders_shop_created (shop_id, created_at)`.
- **Tại sao?** Là truy vấn đọc có tần suất cao nhất của cả Customer và Seller trong hệ thống; thể hiện trực tiếp hiệu quả thiết kế index của `05_indexes.sql`.

---

# NGƯỜI THỨ 3: Bảo vệ Chi tiết đơn, Đánh giá sau mua & Báo cáo – Thống kê kinh doanh

- **Phạm vi phụ trách:** Giai đoạn sau khi đơn hàng hoàn tất — bảo vệ dữ liệu chi tiết đơn hàng, chấm sao & bình luận sản phẩm, và toàn bộ hệ thống View/Function báo cáo thống kê kinh doanh cho Seller & Admin (Giai đoạn 6–7 trong Topic Proposal).
- **Tổng số mục:** **11 mục** (2 Trigger + 6 Function + 3 Truy vấn SQL thường dùng).

---

### 3.1. Trigger `trg_order_item_protect_and_rate` (`04_triggers.sql`)
```sql
-- Sửa/xóa món khi đơn nháp (chưa voucher, chưa thanh toán) -> hợp lệ; sau chốt -> bị chặn
-- Chấm sao 1 lần duy nhất khi đơn đã Completed:
UPDATE order_items SET rating = 5 WHERE order_id = 10 AND variant_id = 5;
```
- **Khi nào?** Chạy trước mọi thao tác `UPDATE` hoặc `DELETE` trên bảng `order_items` (`BEFORE UPDATE OR DELETE FOR EACH ROW`).
- **Như nào?**
  - `DELETE` và `UPDATE quantity`: chỉ cho phép khi đơn đang `'Pending confirmation'`, chưa áp voucher và chưa có thanh toán (tự hoàn/điều chỉnh tồn kho `variants` có khóa `FOR UPDATE`); sau khi đơn đã chốt thì chặn hoàn toàn.
  - Luôn cấm sửa `order_id`, `variant_id` và `unit_price` (bảo vệ snapshot giá).
  - Chấm sao: chặn nếu `OLD.rating IS NOT NULL` (không cho chấm lại, sửa hoặc xóa sao), và chặn nếu `NEW.rating IS NOT NULL` mà đơn chưa `'Completed'` (khoảng `1..5` do `CHECK` bảng tự kiểm tra).
- **Tại sao?** Cưỡng chế đồng thời 3 quy tắc quan trọng của Proposal: bảo toàn lịch sử & giá lúc mua (mục 2.2, 5.2.3), vẫn linh hoạt cho phép chỉnh sửa đơn nháp trước khi thanh toán, và thực thi đúng Rule 5.2.5 (*"mỗi dòng chi tiết đơn chỉ được chấm sao tối đa 1 lần sau khi đơn hoàn thành"*).

---

### 3.2. Trigger `trg_review_check_completed` (`04_triggers.sql`)
```sql
-- Kích hoạt khi thêm bình luận cho 1 món đã mua:
INSERT INTO reviews (order_id, variant_id, comment)
VALUES (10, 5, 'Vai dep, form chuan, giao hang nhanh!');
```
- **Khi nào?** Chạy trước mỗi lệnh `INSERT` vào bảng `reviews` (`BEFORE INSERT FOR EACH ROW`).
- **Như nào?** Đọc `orders.order_status` của `NEW.order_id`; nếu khác `'Completed'` thì `RAISE EXCEPTION`. Việc món hàng có thực sự nằm trong đơn hay không đã được khóa ngoại ghép `(order_id, variant_id) → order_items` của PostgreSQL tự kiểm tra.
- **Tại sao?** Đáp ứng Rule 5.2.5 (*"khách chỉ được bình luận sản phẩm thuộc đơn hàng đã hoàn thành"*), ngăn bình luận giả mạo trên các đơn chưa giao hoặc đơn đã bị hủy, đồng thời vẫn cho phép 1 khách viết nhiều bình luận bổ sung theo thời gian (`created_at` trong khóa chính).

---

### 3.3. Function `fn_review_item` (`03_functions.sql`)
```sql
-- Khách 1 chấm 5 sao và viết bình luận cho biến thể 5 của đơn 10:
SELECT fn_review_item(1, 10, 5, 5, 'Ao rat dep, dung mo ta!');
-- Khách 1 viết thêm bình luận bổ sung sau 1 tuần (không chấm sao lại):
SELECT fn_review_item(1, 10, 5, NULL, 'Giat xong van giu form tot!');
```
- **Khi nào?** Khi khách hàng gửi đánh giá sao và/hoặc viết bình luận trên trang chi tiết đơn hàng đã hoàn thành (Step 7 trong Usage Scenario, mục 4.1).
- **Như nào?** Kiểm tra có ít nhất 1 trong 2 (`p_stars` hoặc `p_comment` không rỗng) → truy vấn `orders JOIN order_items` xác thực món thuộc đơn và đúng chủ đơn (`v_owner_id IS NOT DISTINCT FROM p_customer_id`) → nếu có sao thì `UPDATE order_items.rating` (kích hoạt Trigger 10) → nếu có bình luận thì `INSERT INTO reviews` dùng `CLOCK_TIMESTAMP()` và `TRIM(p_comment)` (kích hoạt Trigger 11).
- **Tại sao?** Trigger không biết ai là người đang đăng nhập, nên function chịu trách nhiệm xác thực đúng chủ sở hữu đơn hàng (Rule 5.2.5: *"only products included in their own completed orders"*), đồng thời gộp gọn thao tác chấm sao + bình luận trong 1 transaction (dùng `CLOCK_TIMESTAMP()` tránh trùng khóa chính nếu viết 2 bình luận liên tiếp).

---

### 3.4. Function `fn_revenue_by_shop` (`03_functions.sql` — dùng View `v_order_revenue`)
```sql
-- Admin xem doanh số và xếp hạng Top Shops trong tháng 12/2026:
SELECT * FROM fn_revenue_by_shop('2026-12-01', '2026-12-31');
```
- **Khi nào?** Khi Admin xem báo cáo doanh thu theo từng gian hàng và bảng xếp hạng Top Shops theo khoảng ngày tùy chọn (Step 8, mục 4.3).
- **Như nào?** Kiểm tra `p_from_date`, `p_to_date` hợp lệ → `shops LEFT JOIN v_order_revenue` trong `[p_from_date, p_to_date + 1)` → đếm số đơn hoàn thành `COUNT(v.order_id)` và tính `COALESCE(SUM(v.gross_revenue), 0)` (doanh số hàng hóa trước giảm giá, không gồm phí ship) → sắp giảm dần theo doanh thu.
- **Tại sao?** Đáp ứng trực tiếp yêu cầu *"revenue by shop"* và *"top shops"* ở mục 2.2 & 4.3; dùng `LEFT JOIN` để những shop chưa có doanh thu vẫn hiện `0` thay vì bị ẩn mất, và dùng lọc `< p_to_date + 1` để tận dụng index `idx_orders_created` và bao trọn tới `23:59:59`.

---

### 3.5. Function `fn_revenue_by_category` (`03_functions.sql`)
```sql
-- Admin xem doanh số theo cây danh mục (danh mục cha tự cộng dồn doanh số danh mục con):
SELECT * FROM fn_revenue_by_category('2026-12-01', '2026-12-31');
```
- **Khi nào?** Khi Admin phân tích doanh thu theo từng ngành hàng / danh mục trong một khoảng thời gian (Step 8, mục 4.3).
- **Như nào?** Kiểm tra khoảng ngày → dùng CTE đệ quy `category_tree` (`UNION`) ánh xạ mọi danh mục con cháu lên từng danh mục cha + CTE `completed_item_revenue` tính tổng `quantity * unit_price` của các đơn `'Completed'` theo `p.category_id` → `LEFT JOIN` và `SUM` theo từng `root_id`, sắp giảm dần.
- **Tại sao?** Đáp ứng yêu cầu *"revenue by category"* (mục 2.2, 4.3) với cấu trúc cây đa cấp (Rule 5.2.2). Nếu chỉ `GROUP BY p.category_id` thông thường thì danh mục cha như *"Thời trang"* sẽ bị bằng 0 khi sản phẩm nằm ở danh mục con *"Áo nữ"*.

---

### 3.6. Function `fn_revenue_by_time` (`03_functions.sql` — dùng View `v_order_revenue`)
```sql
-- Admin xem doanh thu toàn sàn theo từng ngày trong tháng 12:
SELECT * FROM fn_revenue_by_time('2026-12-01', '2026-12-31', 'day', NULL);
-- Seller shop 1 xem doanh thu của riêng shop theo từng tháng trong năm 2026:
SELECT * FROM fn_revenue_by_time('2026-01-01', '2026-12-31', 'month', 1);
```
- **Khi nào?** Khi Admin vẽ biểu đồ doanh thu toàn sàn hoặc Seller xem biểu đồ doanh thu của shop mình theo ngày/tháng (mục 4.2, 4.3).
- **Như nào?** Kiểm tra khoảng ngày và `p_granularity IN ('day', 'month')` → lọc trên `v_order_revenue` theo khoảng thời gian và `p_shop_id` (nếu có) → nhóm theo `DATE(DATE_TRUNC(p_granularity, v.created_at))`, tính số đơn & tổng doanh thu, sắp tăng dần theo thời gian.
- **Tại sao?** Tái sử dụng 1 hàm duy nhất cho cả hai vai trò Admin (truyền `NULL`) và Seller (truyền `shop_id`), đồng nhất 100% quy tắc tính doanh thu qua view nền `v_order_revenue`.

---

### 3.7. Function `fn_top_products` (`03_functions.sql`)
```sql
-- Top 10 sản phẩm bán chạy nhất toàn sàn trong tháng 12:
SELECT * FROM fn_top_products(10, '2026-12-01', '2026-12-31', NULL);
-- Top 5 sản phẩm bán chạy nhất của riêng Shop 1:
SELECT * FROM fn_top_products(5, '2026-12-01', '2026-12-31', 1);
```
- **Khi nào?** Khi Admin xem Top sản phẩm bán chạy toàn sàn hoặc Seller xem sản phẩm chủ lực của shop mình trong kỳ báo cáo (Step 8, mục 4.2, 4.3).
- **Như nào?** Kiểm tra `p_top_n > 0` và khoảng ngày → nối `orders` (`Completed`) → `order_items` → `variants` → `products` → `shops`, lọc theo khoảng ngày và `o.shop_id` (ăn trực tiếp index `idx_orders_shop_created` hoặc `idx_orders_created`) → tính tổng số lượng bán `SUM(oi.quantity)` và doanh thu → sắp giảm dần và cắt `LIMIT p_top_n`.
- **Tại sao?** Đáp ứng trực tiếp yêu cầu *"best-selling products"* / *"top products"* ở mục 2.2, 4.2, 4.3; gom số lượng bán từ tất cả các biến thể về cấp sản phẩm để xếp hạng chính xác.

---

### 3.8. Function `fn_cancel_rate` (`03_functions.sql`)
```sql
-- Tỉ lệ hủy đơn toàn sàn trong tháng 12:
SELECT * FROM fn_cancel_rate('2026-12-01', '2026-12-31', NULL);
-- Tỉ lệ hủy đơn riêng của Shop 1:
SELECT * FROM fn_cancel_rate('2026-12-01', '2026-12-31', 1);
```
- **Khi nào?** Khi Admin giám sát chất lượng vận hành toàn sàn hoặc đánh giá tỉ lệ hủy đơn bất thường của từng gian hàng (Step 8, mục 4.3).
- **Như nào?** Kiểm tra khoảng ngày → lọc bảng `orders` theo ngày và `p_shop_id` → đếm tổng số đơn `COUNT(*)`, đếm đơn `'Canceled'` bằng `COUNT(CASE WHEN ... THEN 1 END)` → tính `%` làm tròn 2 chữ số thập phân (trả về `0` nếu tổng số đơn bằng `0`, tránh lỗi chia cho 0).
- **Tại sao?** Đáp ứng trực tiếp yêu cầu *"order cancellation rates"* ở mục 2.2 & 4.3, giúp phát hiện shop xử lý đơn kém hoặc thường xuyên hết hàng phải hủy đơn.

---

### 3.9. Truy vấn SQL: Xem danh sách bình luận & điểm sao trên trang chi tiết sản phẩm
```sql
-- Lấy tất cả bình luận của sản phẩm 1 (mới nhất trước, dùng index idx_reviews_variant)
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
- **Khi nào?** Khi khách hàng kéo xuống phần *"Đánh giá sản phẩm"* trên trang chi tiết sản phẩm để tham khảo nhận xét của người mua trước (mục 4.1).
- **Như nào?** Đi từ `variants` của `product_id` nối sang `reviews` (dùng trực tiếp index `idx_reviews_variant (variant_id, created_at DESC)`), lấy kèm số sao đã chấm từ `order_items` và tên người mua từ `accounts`.
- **Tại sao?** Cho thấy rõ cách thiết kế mô hình `rating` trên `order_items` kết hợp thuộc tính đa trị `reviews(comment, created_at)` hiển thị đầy đủ tên người mua, phân loại đã mua, số sao và từng bình luận theo thứ tự mới nhất.

---

### 3.10. Truy vấn SQL: Liệt kê các món đã mua (đơn `Completed`) chưa chấm sao của khách hàng
```sql
-- Danh sách mặt hàng thuộc các đơn đã hoàn thành nhưng khách hàng 1 chưa chấm sao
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
- **Khi nào?** Khi khách hàng mở tab *"Chờ đánh giá"* trong trang cá nhân để chấm sao cho những sản phẩm đã nhận hàng thành công (mục 4.1, Step 7).
- **Như nào?** Lọc các đơn hàng của khách đang ở trạng thái `'Completed'` (dùng `idx_orders_customer_created`) nối sang `order_items` có `oi.rating IS NULL`.
- **Tại sao?** Là đầu vào tự nhiên dẫn trực tiếp vào `fn_review_item` và `trg_order_item_protect_and_rate`: chỉ hiển thị đúng những món đủ điều kiện chấm sao (đơn đã hoàn thành và chưa từng chấm sao), giúp giao diện tránh gọi nhầm vào món chưa hoàn thành hoặc đã chấm rồi.

---

### 3.11. Truy vấn SQL: Xem báo cáo tổng quan toàn thời gian qua Views (`02_views.sql`) & Quản trị nền tảng (Admin)
```sql
-- 1. Dashboard tổng quan toàn thời gian không cần tham số (sử dụng 3 View báo cáo)
SELECT * FROM v_revenue_by_shop LIMIT 10;
SELECT * FROM v_revenue_by_category;
SELECT * FROM v_revenue_by_time ORDER BY order_date DESC LIMIT 30;

-- 2. Admin quản trị nền tảng: khóa tài khoản vi phạm, thêm đơn vị vận chuyển, tạo voucher toàn sàn
UPDATE accounts SET status = 'locked' WHERE account_id = 5;

INSERT INTO shipments (shipment_name) VALUES ('Giao Hang Nhanh');

INSERT INTO vouchers (code, shop_id, start_time, end_time, minimum_order_value, usage_limit, discount_value)
VALUES ('SAN50K', NULL, '2026-12-01 00:00:00', '2026-12-31 23:59:59', 200000, 1000, 50000);
```
- **Khi nào?** Khi Admin mở màn hình Dashboard tổng quan toàn thời gian hoặc thực hiện các thao tác quản trị sàn (khóa/mở tài khoản, thêm danh sách vận chuyển, tạo voucher toàn sàn — mục 4.3).
- **Như nào?** Đọc trực tiếp 3 View tổng hợp (`v_revenue_by_shop`, `v_revenue_by_category`, `v_revenue_by_time`, đều xây dựng trên view nền `v_order_revenue`) và thực thi các câu `INSERT`/`UPDATE` chuẩn được bảo vệ bởi `UNIQUE`/`CHECK` của Schema (ví dụ voucher toàn sàn có `shop_id IS NULL`).
- **Tại sao?** Phân biệt rõ vai trò giữa **View** (xem tổng quan nhanh toàn thời gian, không tham số) với **Function báo cáo** (lọc linh hoạt theo khoảng ngày, `'day'/'month'`, `shop_id`), đồng thời phủ đủ các chức năng quản trị của vai trò Admin trong mục 4.3 của Topic Proposal.
