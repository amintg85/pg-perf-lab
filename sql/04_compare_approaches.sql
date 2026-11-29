-- STEP 6: compare different ways to make the same thing fast.
-- Run 03_indexes.sql first. Record the "Execution Time" of each variant in docs/results table.

------------------------------------------------------------------
-- A. Deep pagination: OFFSET vs keyset ("seek") pagination
------------------------------------------------------------------
-- A1 OFFSET: Postgres must walk past 20,000 rows, then throw them away.
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
ORDER BY signup_date DESC, id DESC
LIMIT 20 OFFSET 20000;

-- A2 Keyset: "give me 20 rows older than the last one I saw". Cost is the same on page 1 or page 10,000.
--    Grab a real cursor value first:
SELECT signup_date, id FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
ORDER BY signup_date DESC, id DESC
OFFSET 19999 LIMIT 1;
--    then paste it into the row comparison below (example values shown):
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
  AND (signup_date, id) < (DATE '2021-07-01', 500000)
ORDER BY signup_date DESC, id DESC
LIMIT 20;
-- Trade-off: keyset can't jump to "page 37", and the API contract is different (cursor, not page number).

------------------------------------------------------------------
-- B. Aggregate report: plain scan vs covering index vs materialized view
------------------------------------------------------------------
-- B1 Baseline (80 % of rows are ACTIVE, so an ordinary index won't help -- try it and see)
EXPLAIN (ANALYZE, BUFFERS)
SELECT country, count(*), round(avg(lifetime_value), 2)
FROM customers WHERE status = 'ACTIVE' GROUP BY country ORDER BY country;

-- B2 Covering index: contains every column the query needs, so Postgres can skip the table (Index Only Scan)
CREATE INDEX IF NOT EXISTS ix_customers_status_country_cov
    ON customers (status, country) INCLUDE (lifetime_value);
VACUUM ANALYZE customers;

EXPLAIN (ANALYZE, BUFFERS)
SELECT country, count(*), round(avg(lifetime_value), 2)
FROM customers WHERE status = 'ACTIVE' GROUP BY country ORDER BY country;
-- Look closely: the planner probably still chose a Parallel Seq Scan and IGNORED the new index.
-- Force it to see why:
SET enable_seqscan = off;
EXPLAIN (ANALYZE, BUFFERS)
SELECT country, count(*), round(avg(lifetime_value), 2)
FROM customers WHERE status = 'ACTIVE' GROUP BY country ORDER BY country;
RESET enable_seqscan;
-- In the reference run, the forced Index Only Scan was SLOWER (367 ms vs ~150 ms):
-- reading 800,000 index entries costs more than reading the table sequentially. The planner was right.

-- B3 Materialized view: compute once, read many times.
CREATE MATERIALIZED VIEW IF NOT EXISTS mv_country_stats AS
SELECT status, country, count(*) AS customers, round(avg(lifetime_value), 2) AS avg_ltv
FROM customers GROUP BY status, country;
CREATE UNIQUE INDEX IF NOT EXISTS ux_mv_country_stats ON mv_country_stats (status, country);

EXPLAIN (ANALYZE, BUFFERS)
SELECT country, customers, avg_ltv FROM mv_country_stats WHERE status = 'ACTIVE' ORDER BY country;
-- Trade-off: the numbers are only as fresh as the last refresh:
REFRESH MATERIALIZED VIEW CONCURRENTLY mv_country_stats;

-- Decision: B2 adds write cost on every insert and the planner won't even use it -> drop it:
DROP INDEX IF EXISTS ix_customers_status_country_cov;

------------------------------------------------------------------
-- C. Partial index: index only the rows you actually query
------------------------------------------------------------------
-- "Show me banned customers" -- only 2 % of rows.
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, email FROM customers WHERE status = 'BANNED' ORDER BY id LIMIT 50;

CREATE INDEX IF NOT EXISTS ix_customers_banned ON customers (id) WHERE status = 'BANNED';
ANALYZE customers;

EXPLAIN (ANALYZE, BUFFERS)
SELECT id, email FROM customers WHERE status = 'BANNED' ORDER BY id LIMIT 50;

SELECT pg_size_pretty(pg_relation_size('ix_customers_banned')) AS partial_index_size,
       pg_size_pretty(pg_relation_size('customers_pkey'))    AS full_pk_index_size;
-- Tiny index, only touched when a BANNED row changes.

------------------------------------------------------------------
-- D. Text search: leading wildcard LIKE vs trigram index
------------------------------------------------------------------
-- A normal B-tree index CANNOT help '%...%' (it only works left-to-right).
EXPLAIN (ANALYZE, BUFFERS)
SELECT id, email FROM customers WHERE email LIKE '%42424%';

CREATE INDEX IF NOT EXISTS ix_customers_email_trgm ON customers USING gin (email gin_trgm_ops);
ANALYZE customers;

EXPLAIN (ANALYZE, BUFFERS)
SELECT id, email FROM customers WHERE email LIKE '%42424%';
-- Bitmap Index Scan on ix_customers_email_trgm. Check the size -- GIN indexes are big:
SELECT pg_size_pretty(pg_relation_size('ix_customers_email_trgm'));
-- No API endpoint uses this, so in a real project you would drop it:
DROP INDEX IF EXISTS ix_customers_email_trgm;

------------------------------------------------------------------
-- E. Write cost of indexes (the hidden price)
------------------------------------------------------------------
-- Time how long 50,000 inserts take with your current indexes. Rolled back, so nothing is kept.
BEGIN;
EXPLAIN (ANALYZE)
INSERT INTO customers (email, first_name, last_name, city, country, status, signup_date)
SELECT 'tmp' || g || '@example.com', 'T', 'T', 'Berlin', 'Germany', 'ACTIVE', DATE '2024-01-01'
FROM generate_series(1, 50000) g;
ROLLBACK;

-- Same insert with only the primary key. DROP INDEX inside a transaction is undone by ROLLBACK,
-- so your indexes come back automatically. (Run all 4 lines together: select them, then Cmd+Enter.)
BEGIN;
DROP INDEX ux_customers_email, ix_customers_city_status_signup, ix_customers_banned;
EXPLAIN (ANALYZE)
INSERT INTO customers (email, first_name, last_name, city, country, status, signup_date)
SELECT 'tmp' || g || '@example.com', 'T', 'T', 'Berlin', 'Germany', 'ACTIVE', DATE '2024-01-01'
FROM generate_series(1, 50000) g;
ROLLBACK;
-- Reference run: ~640 ms with 4 indexes vs ~175-440 ms with only the PK. Every index is paid for on every write.
