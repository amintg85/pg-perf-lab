-- STEP 8: prove the optimization didn't change or damage the data.
-- Run this BEFORE optimizing, save the output, run again AFTER, and compare.

-- 8.1 Fingerprint of the whole table. Identical output before/after = no row changed.
SELECT count(*)                                         AS row_count,
       sum(lifetime_value)                              AS ltv_sum,
       md5(string_agg(id || '|' || email || '|' || city || '|' || status || '|' || signup_date
                      || '|' || lifetime_value, ',' ORDER BY id)) AS table_checksum
FROM customers;

-- 8.2 Duplicate emails (must be 0 rows; the UNIQUE index now guarantees it)
SELECT email, count(*) FROM customers GROUP BY email HAVING count(*) > 1;

-- 8.3 Rule checks (all should return 0)
SELECT
  count(*) FILTER (WHERE status NOT IN ('ACTIVE','INACTIVE','PENDING','BANNED')) AS bad_status,
  count(*) FILTER (WHERE lifetime_value < 0)                                    AS negative_ltv,
  count(*) FILTER (WHERE signup_date > current_date)                            AS future_signup,
  count(*) FILTER (WHERE email NOT LIKE '%@%')                                  AS bad_email
FROM customers;

-- 8.4 Turn those rules into constraints so bad data can't get in at all.
--     NOT VALID + VALIDATE = add without a long lock, then check existing rows separately.
--     (The DROPs just make this file safe to run more than once.)
ALTER TABLE customers DROP CONSTRAINT IF EXISTS ck_customers_status;
ALTER TABLE customers DROP CONSTRAINT IF EXISTS ck_customers_ltv_nonneg;
ALTER TABLE customers ADD CONSTRAINT ck_customers_status
    CHECK (status IN ('ACTIVE','INACTIVE','PENDING','BANNED')) NOT VALID;
ALTER TABLE customers VALIDATE CONSTRAINT ck_customers_status;

ALTER TABLE customers ADD CONSTRAINT ck_customers_ltv_nonneg CHECK (lifetime_value >= 0) NOT VALID;
ALTER TABLE customers VALIDATE CONSTRAINT ck_customers_ltv_nonneg;

-- 8.5 Index health: an index left INVALID by a failed CREATE INDEX CONCURRENTLY is silently ignored.
SELECT c.relname AS index_name, i.indisvalid, i.indisready
FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
WHERE i.indrelid = 'customers'::regclass;

-- 8.6 Prove the constraints work (each should FAIL with an error -- that's the point)
INSERT INTO customers (email, first_name, last_name, city, country, status, signup_date)
VALUES ('user1@example.com', 'Dup', 'Dup', 'Oslo', 'Norway', 'ACTIVE', current_date);   -- duplicate email

INSERT INTO customers (email, first_name, last_name, city, country, status, signup_date)
VALUES ('new@example.com', 'X', 'X', 'Oslo', 'Norway', 'DELETED', current_date);        -- invalid status
