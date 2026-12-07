-- Lab 01 | PostgreSQL 16. Chạy trên database ecommerce mới.

BEGIN;

CREATE SCHEMA IF NOT EXISTS core;

CREATE TABLE core.categories (
    category_id VARCHAR(6) PRIMARY KEY,
    category_name TEXT NOT NULL,
    source_system TEXT NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP
);

CREATE TABLE core.products (
    product_id VARCHAR(9) PRIMARY KEY,
    category_id VARCHAR(6) NOT NULL REFERENCES core.categories(category_id),
    product_name TEXT NOT NULL,
    sale_price NUMERIC(14,2) NOT NULL,
    cost_price NUMERIC(14,2) NOT NULL,
    status TEXT NOT NULL,
    source_system TEXT NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (sale_price >= 0 AND cost_price >= 0),
    CHECK (status IN ('active','inactive','discontinued'))
);

CREATE TABLE core.customers (
    customer_id VARCHAR(9) PRIMARY KEY,
    full_name TEXT NOT NULL,
    email TEXT NOT NULL UNIQUE,
    segment TEXT NOT NULL,
    status TEXT NOT NULL,
    source_system TEXT NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (status IN ('active','inactive')),
    CHECK (email ~ '^[^[:space:]@]+@[^[:space:]@]+[.][^[:space:]@]+$')
);

CREATE TABLE core.orders (
    order_id VARCHAR(9) PRIMARY KEY,
    customer_id VARCHAR(9) NOT NULL REFERENCES core.customers(customer_id),
    order_date TIMESTAMPTZ NOT NULL,
    status TEXT NOT NULL,
    channel TEXT NOT NULL,
    source_system TEXT NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (channel IN ('web','mobile_app','social')),
    CHECK (status IN ('pending','confirmed','shipped','completed','cancelled'))
);

CREATE TABLE core.order_items (
    order_item_id VARCHAR(11) PRIMARY KEY,
    order_id VARCHAR(9) NOT NULL REFERENCES core.orders(order_id),
    product_id VARCHAR(9) NOT NULL REFERENCES core.products(product_id),
    quantity INTEGER NOT NULL,
    unit_price NUMERIC(14,2) NOT NULL,
    discount NUMERIC(14,2) NOT NULL,
    source_system TEXT NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (quantity > 0 AND unit_price >= 0),
    CHECK (discount BETWEEN 0 AND quantity * unit_price)
);

CREATE TABLE core.payments (
    payment_id VARCHAR(9) PRIMARY KEY,
    order_id VARCHAR(9) NOT NULL REFERENCES core.orders(order_id),
    payment_date TIMESTAMPTZ NOT NULL,
    amount NUMERIC(14,2) NOT NULL,
    method TEXT NOT NULL,
    status TEXT NOT NULL,
    source_system TEXT NOT NULL,
    ingested_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP,
    CHECK (amount >= 0),
    CHECK (status IN ('pending','success','failed','refunded')),
    CHECK (method IN ('cash','bank_transfer','card','e_wallet'))
);

CREATE INDEX idx_products_category_id ON core.products (category_id);

CREATE INDEX idx_orders_customer_id ON core.orders (customer_id);

CREATE INDEX idx_order_items_order_id ON core.order_items (order_id);

CREATE INDEX idx_order_items_product_id ON core.order_items (product_id);

CREATE INDEX idx_payments_order_id ON core.payments (order_id);

-- Kiểm tra trạng thái cuối giao dịch để có thể thêm đơn trước, thêm dòng hàng sau.
CREATE FUNCTION core.check_order(p_order_id text) RETURNS void
LANGUAGE plpgsql AS $$
DECLARE
    placed_at timestamptz;
BEGIN
    SELECT order_date INTO placed_at FROM core.orders
    WHERE order_id = p_order_id FOR UPDATE;
    IF NOT FOUND THEN RETURN; END IF;

    IF NOT EXISTS (SELECT 1 FROM core.order_items WHERE order_id = p_order_id) THEN
        RAISE EXCEPTION 'Đơn % cần ít nhất một dòng sản phẩm', p_order_id
            USING ERRCODE = '23514';
    END IF;
    IF EXISTS (SELECT 1 FROM core.payments
               WHERE order_id = p_order_id AND payment_date < placed_at) THEN
        RAISE EXCEPTION 'Ngày thanh toán sớm hơn ngày đặt đơn %', p_order_id
            USING ERRCODE = '23514';
    END IF;
END;
$$;

CREATE FUNCTION core.check_changed_order() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF TG_OP IN ('DELETE', 'UPDATE') THEN
        PERFORM core.check_order(OLD.order_id);
    END IF;
    IF TG_OP = 'INSERT' THEN
        PERFORM core.check_order(NEW.order_id);
    ELSIF TG_OP = 'UPDATE' THEN
        IF NEW.order_id IS DISTINCT FROM OLD.order_id THEN
            PERFORM core.check_order(NEW.order_id);
        END IF;
    END IF;
    RETURN NULL;
END;
$$;

CREATE CONSTRAINT TRIGGER verify_order AFTER INSERT OR UPDATE ON core.orders
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION core.check_changed_order();
CREATE CONSTRAINT TRIGGER verify_items AFTER DELETE OR UPDATE ON core.order_items
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION core.check_changed_order();
CREATE CONSTRAINT TRIGGER verify_payment AFTER INSERT OR UPDATE ON core.payments
DEFERRABLE INITIALLY DEFERRED FOR EACH ROW EXECUTE FUNCTION core.check_changed_order();

COMMIT;

-- A. Chạy riêng để chụp tên và tổng số bảng (6).
SELECT table_name, count(*) OVER () AS total_tables
FROM information_schema.tables
WHERE table_schema = 'core' AND table_type = 'BASE TABLE'
ORDER BY table_name;

-- B. Chạy riêng để chụp 5 khóa ngoại.
SELECT conrelid::regclass AS child_table, pg_get_constraintdef(oid) AS relationship
FROM pg_constraint
WHERE connamespace = 'core'::regnamespace AND contype = 'f'
ORDER BY 1, 2;

-- C. Bôi đen riêng câu INSERT bên trong phần chú thích và chạy.
-- Kết quả mong đợi: SQLSTATE 23502, category_name không được NULL.
/*
INSERT INTO core.categories (category_id, category_name, source_system)
VALUES ('CAT999', NULL, 'lab_test');
*/
