-- STEP 5 / 7: watch Postgres while the load test runs. Re-run with Cmd+Enter to refresh.

-- 5.1 Top queries by total time (what's costing the database the most overall)
SELECT round(total_exec_time::numeric, 1)                 AS total_ms,
       calls,
       round(mean_exec_time::numeric, 3)                  AS mean_ms,
       round(max_exec_time::numeric, 3)                   AS max_ms,
       round(stddev_exec_time::numeric, 3)                AS stddev_ms,
       rows,
       shared_blks_hit + shared_blks_read                 AS pages_touched,
       left(regexp_replace(query, '\s+', ' ', 'g'), 120)  AS query
FROM pg_stat_statements
WHERE dbid = (SELECT oid FROM pg_database WHERE datname = current_database())
  AND query ILIKE '%customers%'
ORDER BY total_exec_time DESC
LIMIT 15;

-- 5.2 Connections from the Spring Boot app right now (HikariCP pool)
SELECT application_name, state, count(*)
FROM pg_stat_activity
WHERE datname = 'pgperf'
GROUP BY application_name, state
ORDER BY application_name, state;
-- "active" = running a query, "idle" = sitting in the pool waiting,
-- "idle in transaction" = holding a transaction open doing nothing (bad if it lingers)

-- 5.3 What each active connection is doing and for how long
SELECT pid, application_name, state,
       now() - query_start AS running_for,
       wait_event_type, wait_event,
       left(query, 80) AS query
FROM pg_stat_activity
WHERE datname = 'pgperf' AND state <> 'idle' AND pid <> pg_backend_pid()
ORDER BY query_start;

-- 5.4 Sequential vs index scans per table (since last stats reset)
SELECT relname, seq_scan, seq_tup_read, idx_scan, n_live_tup
FROM pg_stat_user_tables WHERE relname = 'customers';

-- 5.5 Cache hit ratio: % of page reads served from memory. Aim for > 99 % on a warm system.
SELECT round(100.0 * sum(blks_hit) / nullif(sum(blks_hit) + sum(blks_read), 0), 2) AS cache_hit_pct
FROM pg_stat_database WHERE datname = 'pgperf';

-- 5.6 Reset counters before each measured run, so numbers belong to one experiment only
SELECT pg_stat_statements_reset();
SELECT pg_stat_reset();
