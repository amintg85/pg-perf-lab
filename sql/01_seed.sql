-- STEP 2: generate 1,000,000 synthetic customers.
-- Run the whole file in DataGrip (right-click file > Run '01_seed.sql').
-- Takes ~10-30 s. Safe to re-run: it empties the table first.

TRUNCATE customers RESTART IDENTITY;

-- Same seed = same "random" data every time, so before/after results are comparable.
SELECT setseed(0.42);

INSERT INTO customers (email, first_name, last_name, city, country, status, signup_date, lifetime_value)
WITH rnd AS MATERIALIZED (            -- MATERIALIZED: each random() is computed exactly once per row
    SELECT g,
           1 + floor(random() * 20)::int  AS fn_i,
           1 + floor(random() * 20)::int  AS ln_i,
           1 + floor(random() * 20)::int  AS city_i,
           random()                        AS status_r,
           floor(random() * 3970)::int     AS days,
           round((random() * 5000)::numeric, 2) AS ltv
    FROM generate_series(1, 1000000) AS g
),
lists AS (
    SELECT ARRAY['James','Mary','John','Patricia','Robert','Jennifer','Michael','Linda','David','Elizabeth',
                 'William','Barbara','Richard','Susan','Joseph','Jessica','Thomas','Sarah','Daniel','Karen'] AS fn,
           ARRAY['Smith','Johnson','Williams','Brown','Jones','Garcia','Miller','Davis','Rodriguez','Martinez',
                 'Hernandez','Lopez','Gonzalez','Wilson','Anderson','Thomas','Taylor','Moore','Jackson','Martin'] AS ln,
           ARRAY['London','Paris','Berlin','Madrid','Rome','Toronto','Chicago','Boston','Seattle','Austin',
                 'Denver','Dublin','Lisbon','Vienna','Prague','Warsaw','Oslo','Stockholm','Helsinki','Amsterdam'] AS city,
           ARRAY['UK','France','Germany','Spain','Italy','Canada','USA','USA','USA','USA',
                 'USA','Ireland','Portugal','Austria','Czechia','Poland','Norway','Sweden','Finland','Netherlands'] AS country
)
SELECT 'user' || r.g || '@example.com',
       l.fn[r.fn_i],
       l.ln[r.ln_i],
       l.city[r.city_i],
       l.country[r.city_i],
       CASE WHEN r.status_r < 0.80 THEN 'ACTIVE'      -- skewed on purpose: 80 / 10 / 8 / 2 %
            WHEN r.status_r < 0.90 THEN 'INACTIVE'
            WHEN r.status_r < 0.98 THEN 'PENDING'
            ELSE 'BANNED' END,
       DATE '2015-01-01' + r.days,
       r.ltv
FROM rnd r CROSS JOIN lists l;

-- Refresh planner statistics. Without this the planner guesses row counts and picks bad plans.
ANALYZE customers;

-- Sanity check
SELECT count(*) AS total_rows, count(DISTINCT city) AS cities, min(signup_date), max(signup_date)
FROM customers;

SELECT status, count(*), round(100.0 * count(*) / sum(count(*)) OVER (), 1) AS pct
FROM customers GROUP BY status ORDER BY 2 DESC;

SELECT pg_size_pretty(pg_total_relation_size('customers')) AS table_size;
