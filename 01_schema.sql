-- ============================================================================
-- SCHEMA CO SO DU LIEU - SAN THUONG MAI DIEN TU (PHIEN BAN CHINH SUA V1)
-- Tong so bang: 14 bang (giu nguyen carts & cart_id quan he 1-1 voi accounts;
-- loai bo 2 Partial Unique Index nang cao, chi dung rang buoc SQL chuan)
-- Bo sung theo de bai: variants.sku (UNIQUE), variants.color, variants.size,
-- orders.tracking_code (UNIQUE), categories.commission_rate,
-- order_items.commission_rate (snapshot ti le hoa hong luc dat hang)
-- ============================================================================

-- 1. Accounts
CREATE TABLE accounts (
    account_id SERIAL NOT NULL,
    username VARCHAR(50) NOT NULL,
    full_name VARCHAR(100) NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    email VARCHAR(100) NOT NULL,
    phone_number VARCHAR(20) NOT NULL,
    role VARCHAR(20) NOT NULL DEFAULT 'customer',
    status VARCHAR(20) NOT NULL DEFAULT 'active',
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_accounts PRIMARY KEY (account_id),
    CONSTRAINT uq_accounts_username UNIQUE (username),
    CONSTRAINT uq_accounts_email UNIQUE (email),
    CONSTRAINT uq_accounts_phone UNIQUE (phone_number),
    CONSTRAINT chk_accounts_role CHECK (role IN ('customer', 'admin')),
    CONSTRAINT chk_accounts_status CHECK (status IN ('active', 'locked'))
);

-- 2. Addresses (thuoc tinh da tri cua Accounts)
-- Quy tac "moi tai khoan co dung 1 dia chi mac dinh" duoc kiem soat boi trigger trg_address_single_default
CREATE TABLE addresses (
    account_id INT NOT NULL,
    address_name VARCHAR(255) NOT NULL,
    is_default BOOLEAN NOT NULL DEFAULT FALSE,
    CONSTRAINT pk_addresses PRIMARY KEY (account_id, address_name),
    CONSTRAINT fk_addresses_account FOREIGN KEY (account_id)
        REFERENCES accounts(account_id)
);

-- 3. Shops
CREATE TABLE shops (
    shop_id SERIAL NOT NULL,
    shop_name VARCHAR(150) NOT NULL,
    owner_id INT NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'pending',
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_shops PRIMARY KEY (shop_id),
    CONSTRAINT uq_shops_owner UNIQUE (owner_id),
    CONSTRAINT fk_shops_owner FOREIGN KEY (owner_id)
        REFERENCES accounts(account_id),
    CONSTRAINT chk_shops_status CHECK (status IN ('pending', 'active', 'suspended', 'closed'))
);

-- 4. Categories
CREATE TABLE categories (
    category_id SERIAL NOT NULL,
    parent_category_id INT,
    category_name VARCHAR(100) NOT NULL,
    commission_rate NUMERIC(5, 4) NOT NULL DEFAULT 0,
    CONSTRAINT pk_categories PRIMARY KEY (category_id),
    CONSTRAINT fk_categories_parent FOREIGN KEY (parent_category_id)
        REFERENCES categories(category_id),
    CONSTRAINT chk_categories_parent CHECK (
        parent_category_id IS NULL OR parent_category_id <> category_id
    ),
    CONSTRAINT chk_categories_commission CHECK (commission_rate BETWEEN 0 AND 1)
);

-- 5. Products
CREATE TABLE products (
    product_id SERIAL NOT NULL,
    shop_id INT NOT NULL,
    category_id INT NOT NULL,
    product_name VARCHAR(200) NOT NULL,
    description TEXT,
    status VARCHAR(20) NOT NULL DEFAULT 'active',
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_products PRIMARY KEY (product_id),
    CONSTRAINT fk_products_shop FOREIGN KEY (shop_id)
        REFERENCES shops(shop_id),
    CONSTRAINT fk_products_category FOREIGN KEY (category_id)
        REFERENCES categories(category_id),
    CONSTRAINT chk_products_status CHECK (status IN ('active', 'hidden', 'discontinued'))
);

-- 6. Variants
CREATE TABLE variants (
    variant_id SERIAL NOT NULL,
    product_id INT NOT NULL,
    sku VARCHAR(64) NOT NULL,
    type VARCHAR(100) NOT NULL,
    color VARCHAR(50),
    size VARCHAR(20),
    unit_price NUMERIC(12, 2) NOT NULL,
    stock_quantity INT NOT NULL DEFAULT 0,
    image_url TEXT,
    CONSTRAINT pk_variants PRIMARY KEY (variant_id),
    CONSTRAINT uq_variants_sku UNIQUE (sku),
    CONSTRAINT fk_variants_product FOREIGN KEY (product_id)
        REFERENCES products(product_id),
    CONSTRAINT chk_variants_price CHECK (unit_price > 0),
    CONSTRAINT chk_variants_stock CHECK (stock_quantity >= 0)
);

-- 7. Carts (quan he 1-1 voi Accounts)
CREATE TABLE carts (
    cart_id SERIAL NOT NULL,
    customer_id INT NOT NULL,
    CONSTRAINT pk_carts PRIMARY KEY (cart_id),
    CONSTRAINT uq_carts_customer UNIQUE (customer_id),
    CONSTRAINT fk_carts_customer FOREIGN KEY (customer_id)
        REFERENCES accounts(account_id)
);

-- 8. CartItems
CREATE TABLE cart_items (
    cart_id INT NOT NULL,
    variant_id INT NOT NULL,
    quantity INT NOT NULL,
    CONSTRAINT pk_cart_items PRIMARY KEY (cart_id, variant_id),
    CONSTRAINT fk_cart_items_cart FOREIGN KEY (cart_id)
        REFERENCES carts(cart_id),
    CONSTRAINT fk_cart_items_variant FOREIGN KEY (variant_id)
        REFERENCES variants(variant_id),
    CONSTRAINT chk_cart_items_qty CHECK (quantity > 0)
);

-- 9. Vouchers
CREATE TABLE vouchers (
    voucher_id SERIAL NOT NULL,
    code VARCHAR(50) NOT NULL,
    shop_id INT,
    start_time TIMESTAMP NOT NULL,
    end_time TIMESTAMP NOT NULL,
    minimum_order_value NUMERIC(12, 2) NOT NULL DEFAULT 0,
    usage_limit INT NOT NULL,
    used_count INT NOT NULL DEFAULT 0,
    discount_value NUMERIC(12, 2) NOT NULL,
    CONSTRAINT pk_vouchers PRIMARY KEY (voucher_id),
    CONSTRAINT uq_vouchers_code UNIQUE (code),
    CONSTRAINT fk_vouchers_shop FOREIGN KEY (shop_id)
        REFERENCES shops(shop_id),
    CONSTRAINT chk_vouchers_period CHECK (end_time > start_time),
    CONSTRAINT chk_vouchers_min_order CHECK (minimum_order_value >= 0),
    CONSTRAINT chk_vouchers_limit CHECK (usage_limit > 0),
    CONSTRAINT chk_vouchers_used CHECK (used_count >= 0 AND used_count <= usage_limit),
    CONSTRAINT chk_vouchers_discount CHECK (discount_value > 0)
);

-- 10. Shipments
CREATE TABLE shipments (
    shipment_id SERIAL NOT NULL,
    shipment_name VARCHAR(100) NOT NULL,
    CONSTRAINT pk_shipments PRIMARY KEY (shipment_id),
    CONSTRAINT uq_shipments_name UNIQUE (shipment_name)
);

-- 11. Orders
CREATE TABLE orders (
    order_id SERIAL NOT NULL,
    shop_id INT NOT NULL,
    customer_id INT NOT NULL,
    voucher_id INT,
    shipment_id INT,
    tracking_code VARCHAR(50),
    shipping_address VARCHAR(255) NOT NULL,
    shipping_fee NUMERIC(12, 2) NOT NULL DEFAULT 0,
    order_status VARCHAR(30) NOT NULL DEFAULT 'Pending confirmation',
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    discount_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
    total_amount NUMERIC(12, 2) NOT NULL DEFAULT 0,
    CONSTRAINT pk_orders PRIMARY KEY (order_id),
    CONSTRAINT uq_orders_tracking_code UNIQUE (tracking_code),
    CONSTRAINT fk_orders_shop FOREIGN KEY (shop_id)
        REFERENCES shops(shop_id),
    CONSTRAINT fk_orders_customer FOREIGN KEY (customer_id)
        REFERENCES accounts(account_id),
    CONSTRAINT fk_orders_voucher FOREIGN KEY (voucher_id)
        REFERENCES vouchers(voucher_id),
    CONSTRAINT fk_orders_shipment FOREIGN KEY (shipment_id)
        REFERENCES shipments(shipment_id),
    CONSTRAINT chk_orders_shipping_fee CHECK (shipping_fee >= 0),
    CONSTRAINT chk_orders_discount CHECK (discount_amount >= 0),
    CONSTRAINT chk_orders_total CHECK (total_amount >= 0),
    CONSTRAINT chk_orders_status CHECK (
        order_status IN (
            'Pending confirmation',
            'Confirmed',
            'In Transit',
            'Delivered',
            'Completed',
            'Canceled',
            'Failed'
        )
    ),
    CONSTRAINT chk_orders_shipment_required CHECK (
        order_status NOT IN ('In Transit', 'Delivered', 'Completed', 'Failed')
        OR (shipment_id IS NOT NULL AND tracking_code IS NOT NULL)
    )
);

-- 12. OrderItems
CREATE TABLE order_items (
    order_id INT NOT NULL,
    variant_id INT NOT NULL,
    quantity INT NOT NULL,
    unit_price NUMERIC(12, 2) NOT NULL,
    commission_rate NUMERIC(5, 4) NOT NULL DEFAULT 0,
    rating INT,
    CONSTRAINT pk_order_items PRIMARY KEY (order_id, variant_id),
    CONSTRAINT fk_order_items_order FOREIGN KEY (order_id)
        REFERENCES orders(order_id),
    CONSTRAINT fk_order_items_variant FOREIGN KEY (variant_id)
        REFERENCES variants(variant_id),
    CONSTRAINT chk_order_items_qty CHECK (quantity > 0),
    CONSTRAINT chk_order_items_price CHECK (unit_price > 0),
    CONSTRAINT chk_order_items_commission CHECK (commission_rate BETWEEN 0 AND 1),
    CONSTRAINT chk_order_items_rating CHECK (rating IS NULL OR (rating BETWEEN 1 AND 5))
);

-- 13. Payments
-- Quy tac "toi da 1 giao dich thanh toan thanh cong/don" duoc kiem soat boi trigger trg_payment_validate
CREATE TABLE payments (
    payment_id SERIAL NOT NULL,
    order_id INT NOT NULL,
    method VARCHAR(30) NOT NULL,
    status VARCHAR(20) NOT NULL DEFAULT 'pending',
    amount NUMERIC(12, 2) NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CONSTRAINT pk_payments PRIMARY KEY (payment_id),
    CONSTRAINT fk_payments_order FOREIGN KEY (order_id)
        REFERENCES orders(order_id),
    CONSTRAINT chk_payments_method CHECK (method IN ('COD', 'bank_transfer', 'e-wallet', 'card')),
    CONSTRAINT chk_payments_status CHECK (status IN ('pending', 'success', 'failed')),
    CONSTRAINT chk_payments_amount CHECK (amount >= 0)
);

-- 14. Reviews
CREATE TABLE reviews (
    order_id INT NOT NULL,
    variant_id INT NOT NULL,
    created_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP,
    comment TEXT NOT NULL,
    CONSTRAINT pk_reviews PRIMARY KEY (order_id, variant_id, created_at),
    CONSTRAINT fk_reviews_order_item FOREIGN KEY (order_id, variant_id)
        REFERENCES order_items(order_id, variant_id)
);
