-- STEP 3: find the slow queries BEFORE adding any index.
-- Put the caret on one statement and press Cmd+Enter to run just that statement.
-- These are the exact SQL shapes the Spring Boot API sends.

-- Reset the stats so pg_stat_statements only shows what happens from now on
SELECT pg_stat_statements_reset();

-- Q0  Primary-key lookup (GET /api/customers/{id}) -- the "good" reference point
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers WHERE id = 424242;

-- Q1  Lookup by email (GET /api/customers/by-email)
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers WHERE email = 'user424242@example.com';

-- Q2  Filter + sort + page (GET /api/customers/search?city=Berlin&status=ACTIVE&page=0&size=20)
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
ORDER BY signup_date DESC, id DESC
LIMIT 20 OFFSET 0;

-- Q2b The COUNT query Spring Data runs for every Page<> response
EXPLAIN (ANALYZE, BUFFERS)
SELECT count(*) FROM customers WHERE city = 'Berlin' AND status = 'ACTIVE';

-- Q3  Deep page: page 1000 (OFFSET 20000)
EXPLAIN (ANALYZE, BUFFERS)
SELECT * FROM customers
WHERE city = 'Berlin' AND status = 'ACTIVE'
ORDER BY signup_date DESC, id DESC
LIMIT 20 OFFSET 20000;

-- Q4  Aggregate report (GET /api/customers/stats/by-country?status=ACTIVE)
EXPLAIN (ANALYZE, BUFFERS)
SELECT country, count(*) AS customers, round(avg(lifetime_value), 2) AS avg_ltv
FROM customers
WHERE status = 'ACTIVE'
GROUP BY country
ORDER BY country;

-- HOW TO READ THE OUTPUT (bottom-up, innermost node runs first):
--   Seq Scan on customers        -> read every row of the table
--   Rows Removed by Filter: N    -> rows read and thrown away (wasted work)
--   Parallel / Workers Launched  -> Postgres split the seq scan across CPU cores
--   Sort Method: top-N heapsort  -> had to sort matching rows to find the first 20
--   Buffers: shared hit=X read=Y -> 8 KB pages from cache (hit) vs from disk (read)
--   Execution Time               -> real time spent inside Postgres
