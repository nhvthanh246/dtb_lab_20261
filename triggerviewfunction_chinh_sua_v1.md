# Thiết kế Schema, Trigger, View & Function — Phiên bản Chỉnh sửa v1 (`triggerviewfunction_chinh_sua_v1.md`)

> Phiên bản **Chỉnh sửa v1** được tinh gọn từ `triggerviewfunction_v3.md`, khớp 100% với **14 bảng** của `ERD_updated.drawio.html` (`Page-1`) và `topic_proposal_eng_updated.docx` *(giữ nguyên thực thể `Carts` và `cart_id` theo quan hệ 1–1 với `Accounts`, bổ sung thuộc tính `image_url` trên `Variants`)*.
>
> **Nguyên tắc bản Chỉnh sửa v1**: Sát tối đa lý thuyết môn Cơ sở dữ liệu (PostgreSQL chuẩn), loại bỏ hoàn toàn các kỹ thuật nâng cao & phần code overcomplicated (`Partial Unique Index`, `FOR UPDATE`, `NOT FOUND`, `DEFERRABLE INITIALLY DEFERRED`, `CAST` thừa, `NULLIF`, vòng `LOOP` không cần thiết và các truy vấn/kiểm tra trùng lặp), nhưng vẫn bảo toàn đầy đủ mọi quy tắc nghiệp vụ trong Topic Proposal.
>
> **Quy mô tinh gọn**: **14 Bảng** · **11 Trigger** · **6 View** · **9 Function** (sắp xếp theo đúng 8 giai đoạn hoạt động của ứng dụng).

---

## Tổng hợp các chỉnh sửa & rà soát giản lược từ `v3`

| # | Hạng mục | Thay đổi đã áp dụng | Lý do |
|---|---|---|---|
| 1 | Ràng buộc `UNIQUE` & Index | Bỏ **2 Partial Unique Index** (`uq_addresses_default`, `uq_payments_success`); chỉ giữ **7 `UNIQUE` chuẩn** (`accounts.username`, `accounts.email`, `accounts.phone_number`, `shops.owner_id`, `carts.customer_id`, `vouchers.code`, `shipments.shipment_name`) | Partial Unique Index là kỹ thuật PostgreSQL nâng cao ngoài slide môn học; 7 `UNIQUE` còn lại đều là khóa dự tuyển bắt buộc của nghiệp vụ (giữ nguyên `Carts` 1–1). |
| 2 | Loại bỏ `CAST` thừa (`0 CAST`) | Dùng kiểu `BIGINT` trong `RETURNS TABLE`; lọc ngày bằng `created_at >= p_from_date AND created_at < p_to_date + 1`; cắt ngày bằng `DATE(...)` | Đúng kiểu mặc định của `COUNT`/`SUM` trong PostgreSQL, lọc chính xác tới `23:59:59`, thân thiện index, code sạch hơn. |
| 3 | Recursive CTE (`UNION`) | Đổi toàn bộ `UNION ALL` sang `UNION` (`fn_search_products`, `v_revenue_by_category`, `fn_revenue_by_category`) | Cây danh mục nhỏ nên chi phí khử trùng không đáng kể, đồng thời `UNION` tự chặn vòng lặp vô hạn nếu có chu trình mà không cần cú pháp `CYCLE`. |
| 4 | Bỏ `NOT FOUND` | Thay bằng `IF (v_var IS NULL)` và truy vấn trực tiếp | `NOT FOUND` là biến ngầm không có trong slide môn học; kiểm tra `IS NULL` trực quan và dễ giải thích hơn. |
| 5 | Bỏ `FOR UPDATE` | Xóa khỏi `fn_add_to_cart`, `fn_place_order`, `trg_order_item_before_insert`, `trg_order_apply_voucher` | Không có trong slide; bản thân `UPDATE variants`/`UPDATE vouchers` trong PostgreSQL đã tự khóa dòng kết hợp `CHECK (stock_quantity >= 0)` và `CHECK (used_count <= usage_limit)`. |
| 6 | Bỏ `DEFERRABLE INITIALLY DEFERRED` | `trg_address_single_default` chuyển sang `AFTER ... FOR EACH STATEMENT` (đúng slide `Triggers-1.pdf`); `trg_product_require_variant` chuyển sang `AFTER DELETE` trên `Variants` + Backend tạo `Products` cùng `Variants` đầu tiên trong 1 transaction | Loại bỏ hoàn toàn cú pháp `CONSTRAINT TRIGGER DEFERRABLE` ngoài chương trình học mà vẫn giữ chặt nghiệp vụ. |
| 7 | Bổ sung 3 View doanh thu | Thêm `v_revenue_by_shop`, `v_revenue_by_category`, `v_revenue_by_time` (toàn thời gian) bên cạnh view nền `v_order_revenue` | Phục vụ truy vấn báo cáo nhanh không cần tham số; giữ 5 `fn_*` báo cáo để lọc theo khoảng ngày, `'day'/'month'` và `shop_id`. |
| 8 | Rà soát & cắt gọn phần overcomplicated | - `fn_search_products`: gộp 2 nhánh `IF/ELSE` lặp thành 1 truy vấn.<br>- `fn_add_to_cart`: gộp truy vấn `accounts JOIN carts`, chỉ kiểm tra tồn kho 1 lần duy nhất.<br>- `fn_place_order`: gộp `accounts JOIN carts`, tận dụng `DEFAULT` của bảng `orders`/`order_items`/`payments`, bỏ `ORDER BY` thừa khi `INSERT order_items`.<br>- `fn_review_item`: chỉ kiểm tra `p_comment` 1 lần (`v_has_comment`), gộp kiểm tra `orders JOIN order_items` thành 1 truy vấn.<br>- `fn_cancel_rate`: bỏ `NULLIF` & `COALESCE` thừa bằng `COUNT(CASE ...)` + `CASE WHEN COUNT(*) = 0`.<br>- `v_revenue_by_category` & `fn_revenue_by_category`: đưa `root_name` vào CTE `category_tree`, bỏ 1 lần `JOIN categories`.<br>- `trg_order_cancel_restore`: thay vòng `FOR ... LOOP` hoàn kho bằng 1 lệnh `UPDATE variants ... FROM order_items`.<br>- `trg_order_apply_voucher`: chặn trực tiếp `INSERT` có sẵn `voucher_id` thay vì tính tổng vô ích; `trg_order_item_recalc_total` bỏ `COALESCE(discount_amount, 0)` thừa vì cột đã `NOT NULL DEFAULT 0`. | Mọi hàm và trigger ngắn gọn tối đa, không lặp logic, không còn kỹ thuật thừa so với phạm vi bài tập lớn môn CSDL. |
| 9 | Bổ sung `image_url` cho `Variants` | Thêm cột `image_url TEXT` *(cho phép `NULL`)* vào bảng `Variants`; bổ sung `image_url` đại diện (`MIN(v.image_url)`) vào `v_product_listing` và `fn_search_products` | Hỗ trợ hiển thị ảnh theo từng biến thể và ảnh đại diện khi liệt kê/tìm kiếm sản phẩm mà không làm phức tạp thêm trigger hay bảng phụ (`TEXT` khớp trực tiếp kiểu trả về của `MIN`, không cần `CAST`). |

---

## Tổng quan luồng ứng dụng & Kỹ thuật sử dụng

```mermaid
flowchart LR
    G0["Giai đoạn 0: Admin thiết lập sàn"] --> G1["Giai đoạn 1: Tài khoản, Giỏ 1-1 & Địa chỉ"]
    G0 --> G2["Giai đoạn 2: Mở Shop & Đăng sản phẩm"]
    G1 --> G3["Giai đoạn 3: Tìm kiếm & Giỏ hàng"]
    G2 --> G3
    G3 --> G4["Giai đoạn 4: Đặt hàng (1 shop/lần) & Thanh toán"]
    G4 --> G5["Giai đoạn 5: Xử lý đơn, Giao hàng & Hủy đơn"]
    G5 --> G6["Giai đoạn 6: Đánh giá sau mua"]
    G5 --> G7["Giai đoạn 7: Báo cáo & Thống kê"]
    G6 --> G3
```

### Kỹ thuật duy nhất ngoài SQL cơ bản được giữ lại
| Kỹ thuật | Nơi dùng | Lý do ngắn gọn |
|---|---|---|
| **`WITH RECURSIVE ... UNION`** | `fn_search_products`, `v_revenue_by_category`, `fn_revenue_by_category` | Bắt buộc để duyệt cây danh mục đa cấp tự tham chiếu `Categories(parent_category_id)`. Dùng `UNION` để tự an toàn nếu có chu trình. |

> **Thứ tự chạy script**: `01_schema.sql` (14 bảng + Constraints chuẩn) → `02_views.sql` (6 View) → `03_functions.sql` (9 Function) → *(script Trigger sẽ triển khai sau từ thiết kế 11 Trigger bên dưới)*.

---

## Ràng buộc chuẩn (`PK` / `FK` / `UNIQUE` / `CHECK`) PostgreSQL tự xử lý

Toàn bộ ràng buộc dưới đây dùng cú pháp SQL chuẩn (không dùng Partial Unique Index):

| Bảng | Ràng buộc chuẩn |
|---|---|
| `Accounts` | `PK(account_id)`, `UNIQUE(username)`, `UNIQUE(email)`, `UNIQUE(phone_number)`, `CHECK (role IN ('customer', 'admin'))`, `CHECK (status IN ('active', 'locked'))` |
| `Addresses` | `PK(account_id, address_name)`, `FK(account_id)` |
| `Shops` | `PK(shop_id)`, `UNIQUE(owner_id)`, `FK(owner_id)`, `CHECK (status IN ('pending', 'active', 'suspended', 'closed'))` |
| `Categories` | `PK(category_id)`, `FK(parent_category_id)`, `CHECK (parent_category_id IS NULL OR parent_category_id <> category_id)` |
| `Products` | `PK(product_id)`, `FK(shop_id)`, `FK(category_id)`, `CHECK (status IN ('active', 'hidden', 'discontinued'))` |
| `Variants` | `PK(variant_id)`, `FK(product_id)`, `CHECK (unit_price > 0)`, `CHECK (stock_quantity >= 0)` |
| `Carts` | `PK(cart_id)`, `UNIQUE(customer_id)`, `FK(customer_id)` *(cưỡng chế quan hệ 1–1 với `Accounts`)* |
| `CartItems` | `PK(cart_id, variant_id)`, `FK(cart_id)`, `FK(variant_id)`, `CHECK (quantity > 0)` |
| `Vouchers` | `PK(voucher_id)`, `UNIQUE(code)`, `FK(shop_id)`, `CHECK (end_time > start_time)`, `CHECK (discount_value > 0)`, `CHECK (minimum_order_value >= 0)`, `CHECK (usage_limit > 0)`, `CHECK (used_count >= 0 AND used_count <= usage_limit)` |
| `Shipments` | `PK(shipment_id)`, `UNIQUE(shipment_name)` |
| `Orders` | `PK(order_id)`, `FK(shop_id, customer_id, voucher_id, shipment_id)`, `CHECK (shipping_fee >= 0)`, `CHECK (discount_amount >= 0)`, `CHECK (total_amount >= 0)`, `CHECK (order_status IN ('Pending confirmation', 'Confirmed', 'In Transit', 'Delivered', 'Completed', 'Canceled', 'Failed'))`, `CHECK (order_status NOT IN ('In Transit', 'Delivered', 'Completed', 'Failed') OR shipment_id IS NOT NULL)` |
| `OrderItems` | `PK(order_id, variant_id)`, `FK(order_id, variant_id)`, `CHECK (quantity > 0)`, `CHECK (unit_price > 0)`, `CHECK (rating IS NULL OR rating BETWEEN 1 AND 5)` |
| `Payments` | `PK(payment_id)`, `FK(order_id)`, `CHECK (amount >= 0)`, `CHECK (method IN ('COD', 'bank_transfer', 'e-wallet', 'card'))`, `CHECK (status IN ('pending', 'success', 'failed'))` |
| `Reviews` | `PK(order_id, variant_id, created_at)`, `FK(order_id, variant_id) REFERENCES OrderItems(order_id, variant_id)` |

---

## Giai đoạn 0: Thiết lập dữ liệu nền của sàn (Admin)

Chạy **SQL trực tiếp** trên `Categories`, `Shipments`, `Vouchers` (`shop_id IS NULL`, giảm giá cố định `discount_value`), `Accounts` (`status = 'locked'/'active'`). Backend kiểm tra quyền Admin và tránh tạo chu trình danh mục đa cấp khi cập nhật `parent_category_id`.

---

## Giai đoạn 1: Đăng ký tài khoản, Giỏ hàng 1–1 & Địa chỉ (All Users / Customer)

- **SQL trực tiếp**: Đăng ký/đăng nhập/đổi mật khẩu/sửa hồ sơ trên `Accounts`; thêm/sửa/xóa trên `Addresses`.
- **Đổi địa chỉ mặc định**: Backend chạy 1 câu lệnh SQL duy nhất:
  `UPDATE addresses SET is_default = (address_name = p_new_default) WHERE account_id = p_account_id;`

### Trigger 1: `trg_account_create_cart`
- **Mục đích**: Tự động tạo đúng 1 giỏ hàng ngay khi đăng ký tài khoản (quan hệ 1–1).
- **Bảng liên quan**: `Accounts`, `Carts`.
- **Thời điểm**: `Accounts` — `AFTER INSERT FOR EACH ROW`.
- **Logic**: `INSERT INTO carts (customer_id) VALUES (NEW.account_id); RETURN NULL;`.

### Trigger 2: `trg_address_single_default`
- **Mục đích**: Đảm bảo mọi tài khoản có lưu địa chỉ thì luôn có **đúng 1 địa chỉ mặc định** (Rule 5.2.1), dùng đúng cú pháp `FOR EACH STATEMENT` trong slide môn học (không cần `DEFERRABLE` hay Partial Unique Index).
- **Bảng liên quan**: `Addresses`.
- **Thời điểm**: `Addresses` — `AFTER INSERT OR UPDATE OF is_default OR DELETE FOR EACH STATEMENT`.
- **Logic**:
  - `IF EXISTS (SELECT account_id FROM addresses GROUP BY account_id HAVING COUNT(CASE WHEN is_default THEN 1 END) <> 1) THEN RAISE EXCEPTION ...; END IF;`
  - `RETURN NULL;`.

---

## Giai đoạn 2: Mở gian hàng, Đăng sản phẩm & Tạo voucher shop (Seller & Admin)

- **SQL trực tiếp**: Mở/sửa/duyệt/tạm ngưng/đóng shop (`Shops`), sửa giá/tồn kho/ảnh biến thể (`Variants.unit_price`, `stock_quantity`, `image_url`), ẩn/ngừng bán (`Products.status`), tạo voucher shop (`Vouchers`), xem cảnh báo tồn kho thấp. Khi đăng sản phẩm mới, Backend luôn chạy trong 1 transaction `BEGIN; INSERT INTO products ...; INSERT INTO variants ...; COMMIT;`.

### Trigger 3: `trg_product_require_variant`
- **Mục đích**: Ngăn xóa biến thể cuối cùng của một sản phẩm (Rule 5.2.2), dùng trigger `AFTER DELETE` chuẩn (không cần `DEFERRABLE`).
- **Bảng liên quan**: `Variants`.
- **Thời điểm**: `Variants` — `AFTER DELETE FOR EACH ROW`.
- **Logic**:
  - `IF NOT EXISTS (SELECT 1 FROM variants WHERE product_id = OLD.product_id) THEN RAISE EXCEPTION ...; END IF;`
  - `RETURN NULL;`.

---

## Giai đoạn 3: Tìm kiếm sản phẩm, Xem Shop & Giỏ hàng (Customer)

### View 1: `v_product_listing`
- **Mục đích**: Hiển thị danh sách sản phẩm đang bán kèm khoảng giá, tổng tồn kho, ảnh đại diện (từ biến thể), sao trung bình và lượt bán.
- **Bảng liên quan**: `Products`, `Shops`, `Categories`, `Variants`, `OrderItems`, `Orders`.
- **Logic**: Lọc `Products.status = 'active'` và `Shops.status = 'active'`; dùng 3 CTE (`variant_summary` với `MIN(unit_price)`, `MAX(unit_price)`, `SUM(stock_quantity)`, `MIN(image_url)`, `rating_summary`, `sold_summary`) nhóm theo `product_id` để tránh nhân bản dòng khi ghép bảng (không dùng `CAST`).

### View 2: `v_shop_rating`
- **Mục đích**: Suy diễn điểm đánh giá trung bình và số lượt đánh giá của mỗi shop (Rule 5.2.5).
- **Bảng liên quan**: `Shops`, `Orders`, `OrderItems`.
- **Logic**: `LEFT JOIN` từ `Shops` sang `Orders` và `OrderItems`, `GROUP BY shop_id, shop_name`, trả về `shop_id`, `shop_name`, `avg_rating = ROUND(AVG(rating), 2)`, `rating_count = COUNT(rating)`.

### Function 1: `fn_search_products`
- **Mục đích**: Tìm kiếm và lọc sản phẩm theo từ khóa, cây danh mục đa cấp, khoảng giá thực của biến thể và điểm sao tối thiểu (trả về đầy đủ thông tin kèm `image_url` đại diện).
- **Nguồn liên quan**: `v_product_listing`, `Categories`, `Variants`.
- **Tham số**: `p_keyword VARCHAR`, `p_category_id INT`, `p_min_price NUMERIC`, `p_max_price NUMERIC`, `p_min_rating NUMERIC` *(đều mặc định `NULL`)*.
- **Logic**: 1 truy vấn duy nhất dùng `WITH RECURSIVE sub_categories AS (... UNION ...)`, lọc trên `v_product_listing` theo `(p_category_id IS NULL OR v.category_id IN (...))`, từ khóa, `avg_rating >= p_min_rating`, và `EXISTS` biến thể có `unit_price` trong `[p_min_price, p_max_price]`.

### Function 2: `fn_add_to_cart`
- **Mục đích**: Thêm biến thể vào giỏ hàng duy nhất (1–1) của khách và cộng dồn số lượng; trả về `cart_id`.
- **Bảng liên quan**: `Accounts`, `Carts`, `CartItems`, `Variants`, `Products`, `Shops`.
- **Tham số**: `p_customer_id INT`, `p_variant_id INT`, `p_qty INT` → trả về `INT` (`cart_id`).
- **Logic**:
  1. Kiểm tra `p_qty > 0`; gộp 1 truy vấn `Accounts JOIN Carts` lấy `v_acc_status`, `v_cart_id` (kiểm tra tồn tại và `active`).
  2. Kiểm tra biến thể tồn tại (`v_stock IS NOT NULL`), `Products.status = 'active'` và `Shops.status = 'active'`.
  3. Lấy `v_current_qty` từ `CartItems`, tính `v_new_qty := COALESCE(v_current_qty, 0) + p_qty`, kiểm tra `<= v_stock` **1 lần duy nhất**, rồi `UPDATE` (nếu đã có) hoặc `INSERT` (nếu chưa có).
  4. Trả về `v_cart_id`.

- **Đổi số lượng / Xóa món trong giỏ**: SQL trực tiếp `UPDATE` / `DELETE CartItems`.

---

## Giai đoạn 4: Đặt hàng (1 Shop / lần gọi), Áp Voucher & Thanh toán (Customer)

```mermaid
sequenceDiagram
    actor BE as Backend (1 Transaction cho nhiều Shop)
    participant Fn as fn_place_order (1 Shop)
    participant T_OI as trg_order_item_before_insert
    participant T_TOT as trg_order_item_recalc_total
    participant T_VCH as trg_order_apply_voucher
    participant T_PAY as trg_payment_validate

    Note over BE: BEGIN; Lấy danh sách shop_id trong cart_items (ORDER BY shop_id)
    loop Với từng shop_id
        BE->>Fn: fn_place_order(customer_id, shop_id, shipping_address, voucher_code, payment_method, shipping_fee)
        Fn->>Fn: Kiểm tra tài khoản + giỏ 1-1, món thuộc shop & địa chỉ
        Fn->>Fn: (1) INSERT Orders (DEFAULT voucher_id=NULL, Pending confirmation)
        Fn->>T_OI: (2) INSERT OrderItems (rating = NULL)
        T_OI->>T_TOT: AFTER INSERT -> cập nhật Orders.total_amount
        opt Nếu có voucher_code
            Fn->>T_VCH: (3) UPDATE Orders SET voucher_id = ...
        end
        Fn->>T_PAY: (4) INSERT Payments (DEFAULT pending) -> chốt amount = Orders.total_amount
        Fn->>Fn: (5) DELETE món vừa đặt khỏi CartItems (giữ nguyên Carts)
        Fn-->>BE: Trả về order_id
    end
    Note over BE: Tất cả thành công -> COMMIT (1 shop lỗi -> ROLLBACK toàn bộ)
```

### Function 3: `fn_place_order`
- **Mục đích**: Đặt 1 đơn hàng nguyên tử cho **1 shop** từ giỏ hàng 1–1 của khách, áp voucher (nếu có), tạo thanh toán `pending` và xóa các món đã đặt khỏi `CartItems` (giữ nguyên `Carts`).
- **Bảng liên quan**: `Accounts`, `Addresses`, `Carts`, `CartItems`, `Variants`, `Products`, `Vouchers`, `Orders`, `OrderItems`, `Payments`.
- **Tham số**: `p_customer_id INT`, `p_shop_id INT`, `p_shipping_address VARCHAR`, `p_voucher_code VARCHAR`, `p_payment_method VARCHAR`, `p_shipping_fee NUMERIC` → trả về `INT` (`order_id`).
- **Logic**:
  1. Gán `v_shipping_fee := COALESCE(p_shipping_fee, 0)`; kiểm tra `v_shipping_fee >= 0`; gộp 1 truy vấn `Accounts JOIN Carts` kiểm tra tài khoản `active` và lấy `v_cart_id`.
  2. Kiểm tra `CartItems` của `v_cart_id` có ít nhất 1 món thuộc `p_shop_id`.
  3. Xác định & kiểm tra địa chỉ thuộc `Addresses` của `p_customer_id` (lấy địa chỉ `is_default = TRUE` nếu `p_shipping_address IS NULL`).
  4. **(1)** `INSERT INTO Orders (shop_id, customer_id, shipping_address, shipping_fee, total_amount)` *(tận dụng `DEFAULT` của bảng)* → `v_order_id`.
  5. **(2)** `INSERT INTO OrderItems (order_id, variant_id, quantity, unit_price)` các món của `p_shop_id` từ `CartItems` → kích hoạt Trigger 4 & Trigger 5.
  6. **(3)** Nếu có `p_voucher_code`: tìm `v_voucher_id` (`IF v_voucher_id IS NULL THEN RAISE EXCEPTION`), rồi `UPDATE Orders SET voucher_id = v_voucher_id` → kích hoạt Trigger 6.
  7. **(4)** Đọc `Orders.total_amount` rồi `INSERT INTO Payments (order_id, method, amount)` *(tận dụng `DEFAULT status = 'pending'`)* → kích hoạt Trigger 7.
  8. **(5)** `DELETE FROM CartItems` chỉ các `variant_id` vừa đặt trong `v_order_id` *(giữ nguyên `Carts`)*.
  9. Trả về `v_order_id`.

### Trigger 4: `trg_order_item_before_insert`
- **Mục đích**: Kiểm tra điều kiện thêm mặt hàng, trừ tồn kho, chốt snapshot `unit_price` và ép `rating = NULL`.
- **Bảng liên quan**: `OrderItems`, `Orders`, `Variants`, `Products`, `Shops`, `Payments`.
- **Thời điểm**: `OrderItems` — `BEFORE INSERT FOR EACH ROW`.
- **Logic**:
  1. Chặn nếu `Orders.order_status <> 'Pending confirmation'` hoặc đã tồn tại `Payments` cho `NEW.order_id`.
  2. Đọc `v.unit_price, v.stock_quantity, p.shop_id, p.status, s.status`: chặn nếu khác `Orders.shop_id`, sản phẩm/shop không `active`, hoặc `v.stock_quantity < NEW.quantity`.
  3. Trừ tồn kho: `UPDATE Variants SET stock_quantity = stock_quantity - NEW.quantity WHERE variant_id = NEW.variant_id` *(PostgreSQL tự khóa dòng và `CHECK (stock_quantity >= 0)` chống âm kho)*.
  4. Gán `NEW.unit_price := v_unit_price; NEW.rating := NULL;`.

### Trigger 5: `trg_order_item_recalc_total`
- **Mục đích**: Cập nhật `Orders.total_amount` theo công thức mục 5.2.4 khi thêm món vào đơn.
- **Bảng liên quan**: `OrderItems`, `Orders`.
- **Thời điểm**: `OrderItems` — `AFTER INSERT FOR EACH ROW`.
- **Logic**: Tính `v_items_total = COALESCE(SUM(quantity * unit_price), 0)` của `NEW.order_id` rồi `UPDATE Orders SET total_amount = GREATEST(0, v_items_total + shipping_fee - discount_amount)`.

### Trigger 6: `trg_order_apply_voucher`
- **Mục đích**: Kiểm tra & áp voucher phẳng (flat value), cấm đổi/gỡ voucher đã áp, cấm áp sau khi đã tạo thanh toán và không cộng trùng `used_count`.
- **Bảng liên quan**: `Orders`, `OrderItems`, `Vouchers`, `Payments`.
- **Thời điểm**: `Orders` — `BEFORE INSERT OR UPDATE OF voucher_id FOR EACH ROW`.
- **Logic**:
  1. Khi `TG_OP = 'INSERT'` và `NEW.voucher_id IS NOT NULL` → `RAISE EXCEPTION` *(phải tạo đơn và thêm `OrderItems` trước khi áp voucher)*.
  2. Khi `TG_OP = 'UPDATE'` và `OLD.voucher_id IS NOT NULL`:
     - Nếu `NEW.voucher_id = OLD.voucher_id` → `RETURN NEW` *(tránh cộng trùng `used_count`)*.
     - Ngược lại → `RAISE EXCEPTION` *(cấm đổi hoặc gỡ voucher)*.
  3. Nếu `NEW.voucher_id IS NULL` → `RETURN NEW`.
  4. Chặn nếu `NEW.order_status <> 'Pending confirmation'` hoặc đã tồn tại `Payments` cho `NEW.order_id`.
  5. Tính `v_items_total` từ `OrderItems`; chặn nếu `v_items_total <= 0`.
  6. Đọc `Vouchers`: kiểm tra còn hạn (`CURRENT_TIMESTAMP BETWEEN start_time AND end_time`), đúng shop/toàn sàn (`shop_id IS NULL OR shop_id = NEW.shop_id`), còn lượt (`used_count < usage_limit`) và `v_items_total >= minimum_order_value`.
  7. `UPDATE Vouchers SET used_count = used_count + 1 WHERE voucher_id = NEW.voucher_id` *(PostgreSQL tự khóa dòng và `CHECK (used_count <= usage_limit)` chống vượt lượt)*.
  8. Gán `NEW.discount_amount := LEAST(v_discount_value, v_items_total)` và `NEW.total_amount := GREATEST(0, v_items_total + NEW.shipping_fee - NEW.discount_amount)`.

### Trigger 7: `trg_payment_validate`
- **Mục đích**: Bắt buộc thanh toán mới ở `'pending'`, tự chốt `amount = Orders.total_amount`, chặn có hơn 1 lần thanh toán `'success'` cho cùng 1 đơn (thay thế Partial Unique Index đã bỏ) và khóa luồng trạng thái 1 chiều.
- **Bảng liên quan**: `Payments`, `Orders`.
- **Thời điểm**: `Payments` — `BEFORE INSERT OR UPDATE FOR EACH ROW`.
- **Logic**:
  - **Khi `INSERT`**:
    1. Bắt buộc `NEW.status = 'pending'`.
    2. Chặn nếu `Orders.order_status IN ('Canceled', 'Failed', 'Completed')` hoặc `EXISTS (SELECT 1 FROM payments WHERE order_id = NEW.order_id AND status = 'success')`.
    3. Tự chốt `NEW.amount := v_order_total`.
  - **Khi `UPDATE`**:
    1. Chặn sửa `order_id` (`NEW.order_id <> OLD.order_id`), `amount` (`NEW.amount <> OLD.amount`) hoặc `method` (`NEW.method <> OLD.method`).
    2. Chỉ cho đổi `status` khi `OLD.status = 'pending'`.
    3. Nếu `NEW.status = 'success'`: chặn nếu `Orders.order_status IN ('Canceled', 'Failed')` hoặc `EXISTS (SELECT 1 FROM payments WHERE order_id = NEW.order_id AND status = 'success' AND payment_id <> NEW.payment_id)`.

---

## Giai đoạn 5: Xử lý đơn hàng, Giao hàng & Hủy đơn (Seller & Customer)

- **SQL trực tiếp**: Seller cập nhật `Confirmed`, gán `shipment_id` + `In Transit`, `Delivered`, `Failed`, `Completed` *(với COD: cập nhật `Payments.status = 'success'` trước khi chuyển `Completed`)*; Customer/Seller hủy đơn (`Canceled`); Customer xem lịch sử đơn hàng.

### Trigger 8: `trg_order_status_transition`
- **Mục đích**: Cưỡng chế đúng máy trạng thái đơn hàng, khóa `shipment_id` khi đã giao vận chuyển và chỉ cho `Completed` khi đã thanh toán thành công.
- **Bảng liên quan**: `Orders`, `Payments`.
- **Thời điểm**: `Orders` — `BEFORE UPDATE OF order_status, shipment_id FOR EACH ROW`.
- **Logic**:
  1. Nếu `NEW.order_status <> OLD.order_status`, chỉ cho phép: `Pending confirmation → Confirmed / Canceled`; `Confirmed → In Transit / Canceled`; `In Transit → Delivered / Failed`; `Delivered → Completed`. *(Ràng buộc `shipment_id IS NOT NULL` do `CHECK` bảng `Orders` xử lý).*
  2. Nếu `OLD.order_status IN ('In Transit', 'Delivered', 'Completed', 'Failed')` và `NEW.shipment_id IS DISTINCT FROM OLD.shipment_id` → `RAISE EXCEPTION`.
  3. Nếu `NEW.order_status = 'Completed'`: chặn nếu `NOT EXISTS (SELECT 1 FROM payments WHERE order_id = NEW.order_id AND status = 'success')`.

### Trigger 9: `trg_order_cancel_restore`
- **Mục đích**: Hoàn tồn kho khi đơn bị hủy/giao thất bại và hoàn 1 lượt dùng voucher khi đơn bị hủy.
- **Bảng liên quan**: `Orders`, `OrderItems`, `Variants`, `Vouchers`.
- **Thời điểm**: `Orders` — `AFTER UPDATE OF order_status FOR EACH ROW`, điều kiện `WHEN (OLD.order_status <> NEW.order_status AND NEW.order_status IN ('Canceled', 'Failed'))`.
- **Logic**:
  1. Hoàn tồn kho bằng **1 câu lệnh `UPDATE ... FROM` duy nhất** *(không cần vòng `LOOP`)*:
     `UPDATE variants v SET stock_quantity = v.stock_quantity + oi.quantity FROM order_items oi WHERE oi.order_id = NEW.order_id AND v.variant_id = oi.variant_id;`
  2. Nếu `NEW.order_status = 'Canceled'` và `NEW.voucher_id IS NOT NULL` → `UPDATE vouchers SET used_count = GREATEST(0, used_count - 1) WHERE voucher_id = NEW.voucher_id;`.

---

## Giai đoạn 6: Bảo vệ chi tiết đơn & Đánh giá sau mua (Customer)

### Trigger 10: `trg_order_item_protect_and_rate`
- **Mục đích**: Cấm xóa hoặc sửa mặt hàng đã chốt trong đơn; chỉ cho chấm `rating` 1 lần duy nhất khi đơn đã `Completed`.
- **Bảng liên quan**: `OrderItems`, `Orders`.
- **Thời điểm**: `OrderItems` — `BEFORE UPDATE OR DELETE FOR EACH ROW`.
- **Logic**:
  - **Khi `DELETE`**: `RAISE EXCEPTION`.
  - **Khi `UPDATE`**:
    1. Chặn nếu sửa `variant_id`, `quantity` hoặc `unit_price`.
    2. Nếu `OLD.rating IS NOT NULL` → `RAISE EXCEPTION`.
    3. Nếu `NEW.rating IS NOT NULL` → chặn nếu `Orders.order_status <> 'Completed'`.

### Trigger 11: `trg_review_check_completed`
- **Mục đích**: Chỉ cho viết bình luận khi đơn hàng đã `Completed`.
- **Bảng liên quan**: `Reviews`, `Orders`.
- **Thời điểm**: `Reviews` — `BEFORE INSERT FOR EACH ROW`.
- **Logic**: Chặn nếu `Orders.order_status <> 'Completed'`.

### Function 4: `fn_review_item`
- **Mục đích**: Xác thực đúng chủ đơn và mặt hàng thuộc đơn rồi chấm sao (`OrderItems`) và/hoặc thêm bình luận (`Reviews`).
- **Bảng liên quan**: `Orders`, `OrderItems`, `Reviews`.
- **Tham số**: `p_customer_id INT`, `p_order_id INT`, `p_variant_id INT`, `p_stars INT`, `p_comment TEXT`.
- **Logic**:
  1. Khai báo 1 lần: `v_has_comment := (p_comment IS NOT NULL AND TRIM(p_comment) <> '');`. Chặn nếu `p_stars IS NULL AND NOT v_has_comment`.
  2. Gộp 1 truy vấn `Orders JOIN OrderItems` kiểm tra mặt hàng thuộc đơn (`v_owner_id IS NOT NULL`) và đúng chủ đơn (`v_owner_id = p_customer_id`).
  3. Nếu `p_stars IS NOT NULL` → `UPDATE OrderItems SET rating = p_stars` (kích hoạt Trigger 10).
  4. Nếu `v_has_comment` → `INSERT INTO Reviews (order_id, variant_id, comment)` (kích hoạt Trigger 11).

---

## Giai đoạn 7: Báo cáo & Thống kê kinh doanh (Seller & Admin)

> **Quy ước thống nhất**: Toàn bộ báo cáo doanh thu tính **doanh số hàng hóa trước giảm giá, không gồm phí vận chuyển**: `SUM(OrderItems.quantity * OrderItems.unit_price)` trên các đơn `Completed`.
>
> **Phân biệt View và Function báo cáo**:
> - **View** (`v_revenue_by_shop`, `v_revenue_by_category`, `v_revenue_by_time`) dùng để xem báo cáo tổng quan toàn thời gian không cần truyền tham số.
> - **Function** (`fn_revenue_by_*`, `fn_top_products`, `fn_cancel_rate`) dùng khi cần lọc theo khoảng ngày (`p_from_date`, `p_to_date`), độ chia `'day'/'month'` hoặc `p_shop_id`.

### View 3: `v_order_revenue`
- **Mục đích**: View nền tính sẵn doanh số hàng hóa (`gross_revenue`) cho từng đơn hàng `Completed`.
- **Bảng liên quan**: `Orders`, `OrderItems`.
- **Logic**: `JOIN Orders` và `OrderItems`, lọc `order_status = 'Completed'`, `GROUP BY order_id, shop_id, created_at`, trả về `order_id`, `shop_id`, `created_at`, `gross_revenue`.

### View 4: `v_revenue_by_shop`
- **Mục đích**: Báo cáo tổng doanh số hàng hóa và số đơn hoàn thành toàn thời gian theo từng shop.
- **Nguồn liên quan**: `Shops`, `v_order_revenue`.
- **Logic**: `Shops LEFT JOIN v_order_revenue`, `GROUP BY shop_id, shop_name`, trả về `shop_id`, `shop_name`, `order_count`, `total_revenue`, sắp giảm dần theo `total_revenue`.

### View 5: `v_revenue_by_category`
- **Mục đích**: Báo cáo tổng doanh số hàng hóa toàn thời gian theo từng danh mục (cộng dồn đệ quy từ danh mục con lên cha).
- **Bảng liên quan**: `Categories`, `Products`, `Variants`, `OrderItems`, `Orders`.
- **Logic**: `WITH RECURSIVE category_tree(root_id, root_name, sub_id) AS (... UNION ...)` ghép `LEFT JOIN completed_item_revenue`, `GROUP BY root_id, root_name`, sắp giảm dần theo `total_revenue`.

### View 6: `v_revenue_by_time`
- **Mục đích**: Báo cáo tổng doanh số hàng hóa và số đơn hoàn thành toàn sàn theo từng ngày.
- **Nguồn liên quan**: `v_order_revenue`.
- **Logic**: `GROUP BY DATE(created_at)` trên `v_order_revenue`, trả về `order_date`, `order_count`, `total_revenue`, sắp tăng dần theo `order_date`.

### Function 5: `fn_revenue_by_shop`
- **Mục đích**: Doanh số và số đơn hoàn thành theo từng shop trong khoảng ngày (sắp giảm dần kiêm **Top Shops**).
- **Nguồn liên quan**: `v_order_revenue`, `Shops`.
- **Tham số**: `p_from_date DATE`, `p_to_date DATE`.
- **Logic**: `Shops LEFT JOIN v_order_revenue` lọc `created_at >= p_from_date AND created_at < p_to_date + 1`, trả về `shop_id`, `shop_name`, `order_count BIGINT`, `total_revenue NUMERIC`.

### Function 6: `fn_revenue_by_category`
- **Mục đích**: Doanh số theo danh mục trong khoảng ngày có cộng dồn đệ quy từ danh mục con lên cha.
- **Bảng liên quan**: `Categories`, `Products`, `Variants`, `OrderItems`, `Orders`.
- **Tham số**: `p_from_date DATE`, `p_to_date DATE`.
- **Logic**: `WITH RECURSIVE category_tree(root_id, root_name, sub_id) AS (... UNION ...)` + lọc đơn `Completed` trong `[p_from_date, p_to_date + 1)`, trả về `category_id`, `category_name`, `total_revenue NUMERIC`.

### Function 7: `fn_revenue_by_time`
- **Mục đích**: Chuỗi thời gian doanh số theo ngày (`'day'`) hoặc tháng (`'month'`) cho toàn sàn hoặc 1 shop.
- **Nguồn liên quan**: `v_order_revenue`.
- **Tham số**: `p_from_date DATE`, `p_to_date DATE`, `p_granularity VARCHAR`, `p_shop_id INT`.
- **Logic**: Kiểm tra `p_granularity IN ('day', 'month')`, lọc ngày & `p_shop_id`, nhóm theo `DATE(DATE_TRUNC(p_granularity, created_at))`, trả về `period DATE`, `order_count BIGINT`, `total_revenue NUMERIC`.

### Function 8: `fn_top_products`
- **Mục đích**: Top `n` sản phẩm bán chạy nhất toàn sàn hoặc của 1 shop trong khoảng ngày.
- **Bảng liên quan**: `Products`, `Shops`, `Variants`, `OrderItems`, `Orders`.
- **Tham số**: `p_top_n INT`, `p_from_date DATE`, `p_to_date DATE`, `p_shop_id INT`.
- **Logic**: Lọc đơn `Completed`, khoảng ngày & `p_shop_id`, trả về `product_id`, `product_name`, `shop_name`, `total_sold BIGINT`, `total_revenue NUMERIC`, `LIMIT p_top_n`.

### Function 9: `fn_cancel_rate`
- **Mục đích**: Tỉ lệ hủy đơn (%) toàn sàn hoặc theo 1 shop trong khoảng ngày.
- **Bảng liên quan**: `Orders`.
- **Tham số**: `p_from_date DATE`, `p_to_date DATE`, `p_shop_id INT`.
- **Logic**: Dùng `COUNT(*)` và `COUNT(CASE WHEN order_status = 'Canceled' THEN 1 END)` cùng `CASE WHEN COUNT(*) = 0 THEN 0 ELSE ROUND(...) END` (không dùng `CAST` hay `NULLIF`).

---

## Phân công trách nhiệm Database ↔ Backend

| Hạng mục | Database (`Chỉnh sửa v1`) | Backend |
|---|---|---|
| Tạo sản phẩm mới | `trg_product_require_variant` chặn xóa biến thể cuối cùng | Chạy 1 transaction: `INSERT INTO products` + `INSERT INTO variants` (ít nhất 1 biến thể) |
| Đổi địa chỉ mặc định | `trg_address_single_default` (`FOR EACH STATEMENT`) đảm bảo đúng 1 mặc định | Chạy 1 lệnh `UPDATE addresses SET is_default = (address_name = p_new) WHERE account_id = ...` |
| Đặt hàng nhiều shop | `fn_place_order` xử lý trọn gói **1 shop** | Gom `shop_id` trong `cart_items` (`ORDER BY shop_id`), gọi tuần tự `fn_place_order` trong 1 transaction; khóa nút bấm chống bấm đúp ở UI/API |
| Phân quyền & sở hữu CRUD | Bảo vệ toàn vẹn quan hệ (và chủ đơn trong `fn_review_item`) | Kiểm tra quyền Admin/Seller/Customer cho các thao tác SQL trực tiếp |
| Chu trình danh mục đa cấp | `CHECK (parent_category_id <> category_id)` + `UNION` chống lặp vô hạn khi truy vấn | Duyệt cây kiểm tra vòng lặp đa cấp trước khi Admin sửa `parent_category_id` |
| Phí vận chuyển | `Orders.shipping_fee >= 0` | Tính hoặc áp mức phí cố định rồi truyền vào `fn_place_order` |

---

## Bảng tra cứu nhanh 11 Trigger, 6 View & 9 Function (`Chỉnh sửa v1`)

| # | Tên đối tượng | Loại | Bảng / Nguồn chính | Giai đoạn | Giải thích ngắn gọn |
|---|---|---|---|---|---|
| 1 | `trg_account_create_cart` | Trigger | `Accounts` → `Carts` | Giai đoạn 1 | Tự động tạo đúng 1 giỏ hàng khi đăng ký tài khoản (1–1) |
| 2 | `trg_address_single_default` | Trigger (`STATEMENT`) | `Addresses` | Giai đoạn 1 | Đảm bảo tài khoản có địa chỉ thì luôn có đúng 1 địa chỉ mặc định |
| 3 | `trg_product_require_variant` | Trigger (`AFTER DELETE`) | `Variants` | Giai đoạn 2 | Ngăn xóa biến thể cuối cùng của một sản phẩm |
| 4 | `v_product_listing` | View | `Products`, `Shops`, `Categories`, `Variants`, `OrderItems`, `Orders` | Giai đoạn 3 & 6 | Danh sách sản phẩm đang bán kèm giá min/max, tồn kho, `image_url` đại diện, sao TB, lượt bán |
| 5 | `v_shop_rating` | View | `Shops`, `Orders`, `OrderItems` | Giai đoạn 3 & 6 | Tính điểm đánh giá trung bình và số lượt đánh giá của mỗi shop |
| 6 | `fn_search_products` | Function | `v_product_listing`, `Categories`, `Variants` | Giai đoạn 3 | Tìm sản phẩm theo tên, danh mục đệ quy (`UNION`), khoảng giá biến thể thực và sao tối thiểu |
| 7 | `fn_add_to_cart` | Function | `Accounts`, `Carts`, `CartItems`, `Variants`, `Products`, `Shops` | Giai đoạn 3 | Kiểm tra tồn kho và cộng dồn biến thể vào giỏ 1–1 của khách |
| 8 | `fn_place_order` | Function | `Accounts`, `Addresses`, `Carts`, `CartItems`, `Orders`, `OrderItems`, `Vouchers`, `Payments` | Giai đoạn 4 | Đặt trọn gói 1 đơn cho 1 shop từ giỏ 1–1, áp voucher, tạo thanh toán và dọn `CartItems` |
| 9 | `trg_order_item_before_insert` | Trigger | `OrderItems`, `Orders`, `Variants`, `Products`, `Shops`, `Payments` | Giai đoạn 4 | Kiểm tra shop/trạng thái/chưa thanh toán, trừ tồn kho, chốt `unit_price`, ép `rating = NULL` |
| 10 | `trg_order_item_recalc_total` | Trigger | `OrderItems` → `Orders` | Giai đoạn 4 | Cập nhật `Orders.total_amount` mỗi khi thêm mặt hàng vào đơn |
| 11 | `trg_order_apply_voucher` | Trigger | `Orders`, `OrderItems`, `Vouchers`, `Payments` | Giai đoạn 4 | Kiểm tra & áp voucher phẳng, cấm đổi/gỡ, chống cộng trùng `used_count`, cấm áp sau thanh toán |
| 12 | `trg_payment_validate` | Trigger | `Payments`, `Orders` | Giai đoạn 4 | Bắt buộc tạo ở `pending`, chốt `amount = total_amount`, chặn >1 `success`, khóa `amount`/`method` và luồng trạng thái |
| 13 | `trg_order_status_transition` | Trigger | `Orders`, `Payments` | Giai đoạn 5 | Ép chuyển trạng thái đúng trình tự, khóa `shipment_id` khi đang giao, bắt buộc đã `success` mới được `Completed` |
| 14 | `trg_order_cancel_restore` | Trigger | `Orders`, `OrderItems`, `Variants`, `Vouchers` | Giai đoạn 5 | Hoàn tồn kho bằng 1 lệnh `UPDATE ... FROM` khi `Canceled`/`Failed` và hoàn lượt voucher khi `Canceled` |
| 15 | `trg_order_item_protect_and_rate` | Trigger | `OrderItems`, `Orders` | Giai đoạn 6 | Cấm xóa hoặc sửa mặt hàng đã đặt; chỉ cho chấm `rating` 1 lần khi đơn `Completed` |
| 16 | `trg_review_check_completed` | Trigger | `Reviews`, `Orders` | Giai đoạn 6 | Chỉ cho thêm bình luận sản phẩm khi đơn hàng đã `Completed` |
| 17 | `fn_review_item` | Function | `Orders`, `OrderItems`, `Reviews` | Giai đoạn 6 | Kiểm tra chủ đơn & mặt hàng, kiểm tra `p_comment` 1 lần rồi chấm sao và/hoặc viết bình luận |
| 18 | `v_order_revenue` | View | `Orders`, `OrderItems` | Giai đoạn 7 | View nền tính doanh số hàng hóa (`gross_revenue`) cho từng đơn `Completed` |
| 19 | `v_revenue_by_shop` | View | `Shops`, `v_order_revenue` | Giai đoạn 7 | Báo cáo tổng doanh số và số đơn hoàn thành toàn thời gian theo từng shop |
| 20 | `v_revenue_by_category` | View | `Categories`, `Products`, `Variants`, `OrderItems`, `Orders` | Giai đoạn 7 | Báo cáo tổng doanh số toàn thời gian theo danh mục có cộng dồn đệ quy (`UNION`) |
| 21 | `v_revenue_by_time` | View | `v_order_revenue` | Giai đoạn 7 | Báo cáo tổng doanh số và số đơn hoàn thành toàn sàn theo từng ngày |
| 22 | `fn_revenue_by_shop` | Function | `v_order_revenue`, `Shops` | Giai đoạn 7 | Thống kê doanh số và số đơn hoàn thành theo shop trong khoảng ngày (kiêm Top Shops) |
| 23 | `fn_revenue_by_category` | Function | `Categories`, `Products`, `Variants`, `OrderItems`, `Orders` | Giai đoạn 7 | Thống kê doanh số theo danh mục trong khoảng ngày, cộng dồn đệ quy (`UNION`) |
| 24 | `fn_revenue_by_time` | Function | `v_order_revenue` | Giai đoạn 7 | Thống kê doanh số theo ngày hoặc tháng trong khoảng ngày (toàn sàn hoặc 1 shop) |
| 25 | `fn_top_products` | Function | `Products`, `Shops`, `Variants`, `OrderItems`, `Orders` | Giai đoạn 7 | Liệt kê top `n` sản phẩm bán chạy nhất trong khoảng ngày (toàn sàn hoặc 1 shop) |
| 26 | `fn_cancel_rate` | Function | `Orders` | Giai đoạn 7 | Tính tổng đơn, đơn hủy và tỉ lệ hủy đơn (%) trong khoảng ngày (toàn sàn hoặc 1 shop) |
