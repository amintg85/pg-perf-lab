# Performance Improvement: <short title>

**Date:**  **Author:**  **Status:** proposed / merged / reverted

## 1. Summary
One or two sentences: what you changed and the headline result.
> Example: "Adding a composite index on customers(city, status, signup_date, id) cut /api/customers/search P95 from 1,581 ms to 45 ms (−97%) at 20 concurrent users, with no change to API responses."

## 2. Problem and evidence
- **Symptom:** which endpoint or job, and how slow (P95, throughput).
- **Top query in `pg_stat_statements`:** query text, calls, mean_ms, total_ms.
- **Key plan line (baseline):** e.g. `Parallel Seq Scan on customers ... Rows Removed by Filter: 320002`.

## 3. Root cause
Explain in plain language why the plan is slow (full table read, sort of 40k rows, count on every request, ...).

## 4. Change
```sql
-- exact DDL / code change
```
Why this design (column order, partial vs full, CONCURRENTLY, ...). Which alternatives you tried and rejected.

## 5. Test environment and method
| Item | Value |
|---|---|
| Machine / Docker resources | |
| PostgreSQL / Spring Boot / Java | |
| Data | rows, seed, table size |
| Pool size | |
| Load | concurrency, warm-up, duration, runs per test (median of 3) |
| URL pattern | |

## 6. Results
| Metric | Before | After | Change |
|---|---|---|---|
| Query Execution Time (EXPLAIN ANALYZE) | | | |
| pg_stat_statements mean_ms | | | |
| Throughput (req/s) | | | |
| P50 | | | |
| P95 | | | |
| P99 | | | |
| Errors | | | |

Attach: `EXPLAIN (ANALYZE, BUFFERS)` text before and after, and `results/load-tests.csv`.

## 7. Costs and trade-offs
- Index size(s):
- Write overhead (insert benchmark):
- Staleness / contract change / operational cost:

## 8. Verification
- [ ] Table fingerprint (row count, sum, checksum) identical before and after
- [ ] Integrity checks return 0 violations
- [ ] All indexes `indisvalid = true`
- [ ] API snapshot diff identical (list the requests covered)
- [ ] Existing tests pass

## 9. Rollout and rollback
- Rollout: e.g. `CREATE INDEX CONCURRENTLY` during low traffic; watch the metrics afterwards.
- Rollback: e.g. `DROP INDEX CONCURRENTLY <name>;`

## 10. How to reproduce
Exact commands, in order.
