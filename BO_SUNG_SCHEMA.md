# Những gì đã bổ sung vào schema

Tài liệu này liệt kê các cột được thêm vào schema "Chỉnh sửa v1", cho biết mỗi cột có thuộc quy tắc nghiệp vụ không, nằm ở đâu trong quy tắc nghiệp vụ, và ERD hiện tại đã có chưa.

Nguồn đối chiếu:

- **Đề bài:** `docs/topic proposal_vi.docx` (mục 4, 5.2, 6.1, 6.4, 6.5).
- **Báo cáo:** `d:\DTB_LAB_FINAL\dtb_lab.zip`, gồm `main.tex`, `ERD-Page-1.drawio.png` và `relational_schema_pgadmin.png`.
- **Schema chuẩn:** `docs/database/01_schema.sql` … `05_indexes.sql`.

Không có bảng mới. Schema vẫn là **14 bảng**, chỉ thêm cột và ràng buộc.

## 1. Tổng quan


| # | Bổ sung                                                        | Thuộc quy tắc nghiệp vụ?                        | Vị trí trong đề bài              | ERD hiện tại có chưa?               |
| - | --------------------------------------------------------------- | --------------------------------------------------- | ------------------------------------- | --------------------------------------- |
| 1 | `variants.sku` + `UNIQUE`                                       | **Có**                                             | Quy tắc**5.2.2**                     | **Chưa**                               |
| 2 | `variants.color`, `variants.size`                               | Không (chỉ là thuộc tính)                      | Mục 4.2, 6.1, 6.5; kịch bản B2     | **Chưa** (ERD của đề bài thì có) |
| 3 | `orders.tracking_code` + `UNIQUE` + bắt buộc từ "In Transit" | **Có**                                             | Quy tắc**5.2.5**; kịch bản B5      | **Chưa**                               |
| 4 | `categories.commission_rate` (0–1)                             | **Có**, nhưng đề bài không ghi trong mục 5.2 | Chức năng**4.3**; kịch bản **B8** | **Chưa**                               |
| 5 | `order_items.commission_rate` (chốt lúc đặt hàng)          | **Có**, mở rộng từ quy tắc 5.2.3               | Quy tắc**5.2.3** (chốt giá); B8    | **Chưa**                               |

"ERD hiện tại" là `ERD-Page-1.drawio.png` trong báo cáo. Sơ đồ quan hệ `relational_schema_pgadmin.png` và bảng thực thể trong `main.tex` cũng **chưa có** cột nào trong 5 mục trên.

---

## 2. Chi tiết từng bổ sung

### 2.1. `variants.sku`: mã SKU duy nhất

- **Trong schema:**
  - `sku VARCHAR(64) NOT NULL`
  - `CONSTRAINT uq_variants_sku UNIQUE (sku)`
- **Quy tắc nghiệp vụ:** Có.
  - Đề bài, quy tắc 5.2.2 *Danh mục và sản phẩm*: "Mỗi biến thể có **SKU duy nhất**, giá bán lớn hơn 0 và số lượng tồn kho không âm."
  - Mục 4.2 (Người bán): "Quản lý sản phẩm và biến thể (màu, size, **SKU**, giá, tồn kho)".
  - Mục 5.1, nhóm Sản phẩm: "biến thể (**SKU**, giá, tồn kho)".
- **Trong báo cáo hiện tại:** chương *Business Rules*, mục *Categories and Products*, ghi là "Each variant has a **unique identifier**…". Cụm này đang hiểu là `variant_id`, không phải SKU. Nên sửa thành "Each variant has a **unique SKU**…".
- **Ràng buộc bằng:** `UNIQUE` và `NOT NULL`. Không cần trigger.
- **ERD:** chưa có, cả ERD báo cáo lẫn ERD đề bài.

### 2.2. `variants.color`, `variants.size`: màu và kích cỡ

- **Trong schema:**
  - `color VARCHAR(50)`, `size VARCHAR(20)`, đều cho phép `NULL`.
  - Cột `type` cũ vẫn giữ làm nhãn hiển thị.
- **Quy tắc nghiệp vụ:** Không. Đây là thuộc tính mô tả sản phẩm, không có điều kiện nào phải kiểm tra.
- **Vị trí trong đề bài:**
  - Mục 6.1: "Product Variants: … các thuộc tính (**bao gồm màu, kích cỡ**)…".
  - Mục 6.5: `ProductVariants(product_id, variant_id, color, size, price, stock_quantity)`.
  - Mục 4.2 và kịch bản B2 ("áo sơ mi màu trắng size M").
- **ERD:**
  - **ERD đề bài có** `size` và `color`.
  - **ERD báo cáo chưa có**, vì đã gộp thành một thuộc tính `type`.

### 2.3. `orders.tracking_code`: mã vận đơn

- **Trong schema:**
  - `tracking_code VARCHAR(50)`
  - `CONSTRAINT uq_orders_tracking_code UNIQUE (tracking_code)`
  - CHECK `chk_orders_shipment_required` mở rộng: từ "In Transit" trở đi phải có **cả** `shipment_id` **và** `tracking_code`.
- **Quy tắc nghiệp vụ:** Có.
  - Đề bài, quy tắc 5.2.5 *Đặt hàng và đánh giá*: "Một đơn hàng … chỉ có một vận đơn. **Mã vận đơn phải là duy nhất.**"
  - Kịch bản B5: "hệ thống tạo vận đơn **kèm mã theo dõi**".
  - Mục 4.1: "Theo dõi trạng thái đơn và vận đơn".
- **Trong báo cáo hiện tại:** chương *Business Rules*, mục *Payments, Shipping and Reviews*, có hai chỗ mới nhắc đến đơn vị vận chuyển, chưa nhắc mã vận đơn:
  - Đoạn **Shipping**: "An order has at most one shipping carrier, which cannot be changed after the package has been handed over."
  - Bảng *Allowed changes of order status*, dòng Confirmed → In Transit: "A shipping carrier has been chosen."
- **Ràng buộc bằng:**
  - `UNIQUE` và CHECK `chk_orders_shipment_required`.
  - **Trigger 8** `trg_order_status_transition`: từ "In Transit" trở đi cấm đổi `shipment_id` hoặc `tracking_code`.
- **ERD:** chưa có, cả ERD báo cáo lẫn ERD đề bài.

### 2.4. `categories.commission_rate`: tỉ lệ hoa hồng của danh mục

- **Trong schema:**
  - `commission_rate NUMERIC(5,4) NOT NULL DEFAULT 0`
  - `CONSTRAINT chk_categories_commission CHECK (commission_rate BETWEEN 0 AND 1)`
- **Quy tắc nghiệp vụ:** Có, vì có miền giá trị phải kiểm tra (0–1). Tuy nhiên **đề bài không ghi trong mục 5.2**, chỉ nêu ở phần chức năng và kịch bản:
  - Mục 4.3 (Quản trị viên): "Quản lý cây danh mục nhiều cấp và **tỉ lệ hoa hồng của từng danh mục**."
  - Mục 4.3: "Báo cáo toàn sàn: … **hoa hồng thu được** …"
  - Kịch bản B8: "tính **hoa hồng sàn thu từ mỗi shop**."
- **Trong báo cáo hiện tại:** chưa có.
- **Ràng buộc bằng:** `CHECK`.
- **ERD:** chưa có.

### 2.5. `order_items.commission_rate`: hoa hồng chốt lúc đặt hàng

- **Trong schema:**
  - `commission_rate NUMERIC(5,4) NOT NULL DEFAULT 0`
  - `CONSTRAINT chk_order_items_commission CHECK (commission_rate BETWEEN 0 AND 1)`
- **Quy tắc nghiệp vụ:** Có. Đây là phần mở rộng của quy tắc chốt giá.
  - Đề bài, quy tắc 5.2.3: "Chi tiết đơn hàng phải lưu **đơn giá tại thời điểm đặt hàng** để các thay đổi giá sau này không ảnh hưởng đến đơn hàng cũ."
  - Hoa hồng được chốt theo cùng cách: admin đổi tỉ lệ của danh mục thì đơn cũ không bị tính lại.
- **Trong báo cáo hiện tại:** chương *Business Rules*, mục *Carts and Orders*, có câu "An order keeps the item prices and the delivery address from the time of ordering…". Câu này chưa nhắc tỉ lệ hoa hồng.
- **Ràng buộc bằng:**
  - **Trigger 4** `trg_order_item_before_insert`: tự lấy `categories.commission_rate` và gán vào dòng mới, bỏ qua giá trị app gửi lên.
  - **Trigger 10** `trg_order_item_protect_and_rate`: cấm sửa `commission_rate` sau khi đã chốt.
- **Dùng trong báo cáo doanh thu:**
  - View `v_order_revenue` thêm `platform_commission = SUM(quantity × unit_price × commission_rate)`.
  - View `v_revenue_by_shop`, `v_revenue_by_category`, `v_revenue_by_time` và function `fn_revenue_by_shop`, `fn_revenue_by_category`, `fn_revenue_by_time` thêm cột `total_commission`.
- **ERD:** chưa có. Trong ERD báo cáo, quan hệ *Orders has Variants* chỉ có `quantity`, `unit_price`, `rating`, `{reviews}`.

---

## 3. Đề xuất bổ sung vào chương *Business Rules* của báo cáo


| Mục trong`main.tex`                                           | Câu hiện tại                                                                                                | Đề xuất                                                                                                                                                     |
| -------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| *Categories and Products*                                      | "Each variant has a unique identifier, a price greater than zero and a stock quantity that is never negative." | "Each variant has a**unique SKU**, a price greater than zero and a stock quantity that is never negative."                                                     |
| *Categories and Products*                                      | (chưa có)                                                                                                    | Thêm: "Each category has a**commission rate between 0 and 1**. The marketplace earns this share of the value of each item sold in the category."              |
| *Carts and Orders*                                             | "An order keeps the item prices and the delivery address from the time of ordering…"                          | "An order keeps the item prices,**the commission rates** and the delivery address from the time of ordering…"                                                 |
| *Payments, Shipping and Reviews*, đoạn **Shipping**          | "An order has at most one shipping carrier, which cannot be changed after the package has been handed over."   | "An order has at most one shipping carrier and one**tracking code**, which must be **unique**. Neither can be changed after the package has been handed over." |
| *Payments, Shipping and Reviews*, bảng trạng thái           | Confirmed → In Transit: "A shipping carrier has been chosen."                                                 | "A shipping carrier has been chosen**and a tracking code has been entered**."                                                                                  |
| *Payments, Shipping and Reviews*, *Reviews and derived values* | "Revenue is calculated from Completed orders…"                                                                | Thêm: "**Commission** is calculated from the same items as revenue, using the commission rate stored in each order item."                                     |

---

## 4. Cần sửa trong ERD và sơ đồ quan hệ

**ERD (`ERD-Page-1.drawio.png`):** thêm các thuộc tính (hình elip) sau.


| Thực thể / quan hệ                | Thuộc tính cần thêm |
| ------------------------------------ | ----------------------- |
| **Variants**                         | `sku`, `color`, `size`  |
| **Categories**                       | `commission_rate`       |
| **Orders**                           | `tracking_code`         |
| Quan hệ**has** (Orders – Variants) | `commission_rate`       |

`sku` là khóa ứng viên (duy nhất), không phải khóa chính. Vì vậy không gạch chân `sku`, chỉ gạch chân `variant_id` như cũ.

**`main.tex`, chương *Entity–Relationship Model*:**

- Bảng *Entities and Attributes*:
  - Variants thêm `sku, color, size`.
  - Categories thêm `commission_rate`.
  - Orders thêm `tracking_code`.
- Bảng *Relationships*: dòng "Orders *has* Variants" thêm `commission_rate`.

**Sơ đồ quan hệ (`relational_schema_pgadmin.png`):** chạy `01_schema.sql` mới rồi xuất lại sơ đồ từ pgAdmin. Ảnh hiện tại là schema cũ, chưa có 5 bổ sung trên.

---

## 5. Ảnh hưởng đến trigger, view và function


| Đối tượng                                                                            | Có đổi? | Nội dung                                                             |
| ---------------------------------------------------------------------------------------- | ---------- | --------------------------------------------------------------------- |
| Trigger 4`trg_order_item_before_insert`                                                  | Có        | Lấy thêm`commission_rate` của danh mục để chốt vào mặt hàng |
| Trigger 8`trg_order_status_transition`                                                   | Có        | Theo dõi thêm`tracking_code`; cấm đổi khi đã "In Transit"      |
| Trigger 10`trg_order_item_protect_and_rate`                                              | Có        | Cấm sửa`commission_rate` đã chốt                                 |
| 8 trigger còn lại                                                                      | Không     | —                                                                    |
| View`v_order_revenue`, `v_revenue_by_shop`, `v_revenue_by_category`, `v_revenue_by_time` | Có        | Thêm cột hoa hồng                                                  |
| Function`fn_revenue_by_shop`, `fn_revenue_by_category`, `fn_revenue_by_time`             | Có        | Thêm cột trả về`total_commission`                                 |
| View và function còn lại;`05_indexes.sql`                                             | Không     | —                                                                    |
