-- STEP 4: add indexes one at a time and re-run the EXPLAIN from 02 after each.

-- 4.1  Email: single-column UNIQUE index.
--      UNIQUE also enforces data integrity: no duplicate emails can ever be inserted.
--      CONCURRENTLY = build without locking writes (what you'd do in production).
--      Note: CONCURRENTLY cannot run inside a transaction; keep DataGrip in "Tx: Auto".
CREATE UNIQUE INDEX CONCURRENTLY IF NOT EXISTS ux_customers_email ON customers (email);

EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers WHERE email = 'user424242@example.com';
-- Expect: Index Scan using ux_customers_email ... Execution Time well under 1 ms


-- 4.2  Experiment: single-column index on city only. Does it fix Q2?
CREATE INDEX IF NOT EXISTS ix_customers_city ON customers (city);
ANALYZE customers;

EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
ORDER BY signup_date DESC, id DESC
LIMIT 20;
-- Expect: Bitmap Heap Scan on ~50,000 Berlin rows, then filter on status, then sort.
-- Better than a seq scan, but it still reads + sorts tens of thousands of rows to return 20.


-- 4.3  Composite index that matches the query shape: equality columns first, then sort columns.
--      (city, status) narrows to exactly the matching rows,
--      (signup_date, id) means they are already stored in order -> no sort, stop after 20.
CREATE INDEX IF NOT EXISTS ix_customers_city_status_signup
    ON customers (city, status, signup_date, id);
DROP INDEX IF EXISTS ix_customers_city;   -- now redundant: the composite index's first column is city
VACUUM ANALYZE customers;                 -- updates the visibility map so index-only scans work

EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
ORDER BY signup_date DESC, id DESC
LIMIT 20;
-- Expect: Index Scan Backward using ix_customers_city_status_signup, no Sort node, ~0.1 ms

EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM customers WHERE city = 'Berlin' AND status = 'ACTIVE';
-- Expect: Index Only Scan, Heap Fetches: 0 (counted straight from the index)


-- 4.4  Column ORDER matters. This index has the same columns in a bad order.
CREATE INDEX IF NOT EXISTS ix_bad_order ON customers (signup_date, city, status);
ANALYZE customers;

EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
ORDER BY signup_date DESC, id DESC
LIMIT 20;
-- Planner still picks the good composite index. Now force it to show the bad one:
DROP INDEX IF EXISTS ix_customers_city_status_signup;

EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE' AND signup_date >= DATE '2025-01-01';
-- With signup_date first, city/status can't narrow the index search; it walks a wide range.

-- Clean up the experiment and restore the good index
DROP INDEX IF EXISTS ix_bad_order;
CREATE INDEX IF NOT EXISTS ix_customers_city_status_signup
    ON customers (city, status, signup_date, id);
VACUUM ANALYZE customers;


-- 4.5  Inspect what you have: size and how often each index has been used.
SELECT indexrelname AS index_name,
       pg_size_pretty(pg_relation_size(indexrelid)) AS size,
       idx_scan AS times_used
FROM pg_stat_user_indexes
WHERE relname = 'customers'
ORDER BY pg_relation_size(indexrelid) DESC;
-- Indexes cost disk space and slow down every INSERT/UPDATE. An index with times_used = 0
-- after a realistic load test is a candidate for removal.
