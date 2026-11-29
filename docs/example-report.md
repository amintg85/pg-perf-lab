# Performance Improvement: indexes for customer lookup and search

**Status:** example, written from the lab's reference run (`docs/reference-run.csv`)

## 1. Summary
Two indexes, a UNIQUE index on `email` and a composite index on `(city, status, signup_date, id)`, made `/by-email` 143× faster and `/search` 38× faster (in throughput) at 20 concurrent users. P95 dropped by 97–99%. The table checksum and all API responses are unchanged.

## 2. Problem and evidence
- With 20 concurrent users, `/by-email` had a P95 of **1,308 ms** at 39 req/s, and `/search` had a P95 of **1,581 ms** at 20 req/s. For comparison, the primary-key lookup handled 3,367 req/s with a P95 of 16 ms.
- Baseline plans:
  - `WHERE email = ?`: `Parallel Seq Scan ... Rows Removed by Filter: 333333` (×3 workers), Execution Time **75 ms**
  - `WHERE city = ? AND status = ? ORDER BY signup_date DESC, id DESC LIMIT 20`: Parallel Seq Scan + top-N heapsort, **86 ms**
  - `SELECT count(*) ... WHERE city = ? AND status = ?` (run for every `Page<>` response): Parallel Seq Scan, **71 ms**

## 3. Root cause
None of the filter columns had an index, so every request read the whole 135 MB table using 3 CPU cores. With 20 users at once, those scans competed for 8 cores, so each request took 15–20× longer than it did when run alone.

## 4. Change
```sql
CREATE UNIQUE INDEX CONCURRENTLY ux_customers_email ON customers (email);
CREATE INDEX CONCURRENTLY ix_customers_city_status_signup ON customers (city, status, signup_date, id);
VACUUM ANALYZE customers;
```
- The composite index puts the equality columns (`city`, `status`) first and the ORDER BY columns (`signup_date`, `id`) after them. The query reads it backwards and stops after 20 rows, with no sort step.
- **Rejected:** an index on `city` alone. It was slower than the seq scan (381 ms vs 86 ms), because it still had to read and sort about 40,000 rows spread across the table.
- **Rejected:** a covering index for `/stats/by-country`. The planner chose not to use it, and when forced to, it was slower (367 ms vs ~150 ms).

## 5. Test environment and method
| Item | Value |
|---|---|
| Machine | 8-core Mac; Docker Desktop with 6 GB of memory |
| Software | PostgreSQL 16 (Docker), Spring Boot 3.3.5, Java 21, HikariCP pool of 10 |
| Data | 1,000,000 rows, `setseed(0.42)`, 135 MB |
| Load | closed loop, 20 concurrent clients, 5 s warm-up + 20 s measured, random ids and cities |

## 6. Results
| Endpoint | Metric | Before | After | Change |
|---|---|---|---|---|
| by-email | EXPLAIN Execution Time | 75 ms | 0.6 ms | −99.2% |
| by-email | Throughput | 39.4 req/s | 5,639.8 req/s | ×143 |
| by-email | P95 | 1,308 ms | 7.8 ms | −99.4% |
| search | EXPLAIN Execution Time | 86 ms | 0.24 ms | −99.7% |
| search | Throughput | 19.8 req/s | 756.2 req/s | ×38 |
| search | P95 | 1,581 ms | 44.6 ms | −97.2% |
| both | Errors | 0 | 0 | |

**Remaining bottleneck:** the `Page<>` count query, now the top entry in `pg_stat_statements` (mean 12.9 ms under load). The keyset endpoint `/feed`, which runs no count, reached 2,361 req/s with a P95 of 20 ms. Deep offset pages (900–1000) still have a P95 of 409 ms.

## 7. Costs and trade-offs
- The two indexes add 39 MB + 47 MB of disk.
- A 50,000-row insert took ~640 ms with these indexes, compared with ~175–440 ms with only the primary key.
- No API contract changes.

## 8. Verification
- [x] Fingerprint identical before and after: 1,000,000 rows, sum 2498111226.99, md5 `07db9d7867ed166e430abc3e72a10c3e`
- [x] 0 duplicate emails, 0 rule violations. CHECK constraints added and confirmed to reject bad rows.
- [x] All indexes valid
- [x] `api-snapshot.sh` diff identical across 10 requests (including 404s and page 50)

## 9. Rollout and rollback
- Rollout: `CREATE INDEX CONCURRENTLY` (it doesn't block writes). Check `indisvalid` afterwards.
- Rollback: `DROP INDEX CONCURRENTLY ux_customers_email; DROP INDEX CONCURRENTLY ix_customers_city_status_signup;`

## 10. How to reproduce
README Steps 2 → 3.5 → 4 → 4.6 → 8.
