# PostgreSQL Performance Lab (Spring Boot + DataGrip)

A hands-on practice project. You will make a slow API fast, prove it with numbers, and prove nothing broke.

```
Load tester ──HTTP──▶ Spring Boot API (port 8081) ──HikariCP pool──▶ PostgreSQL 16 in Docker (port 5433)
 (bench/)              (src/)                                            ▲
                                                                         │
                                                          DataGrip (you, running sql/ files)
```

| Folder | What's in it |
|---|---|
| `db/init/` | Creates the `customers` table on first start. It has no indexes on purpose. |
| `sql/` | The lessons, numbered in order. You run these in DataGrip. |
| `src/` | A small Spring Boot API with 5 endpoints. |
| `bench/` | `LoadTest.java` measures P50/P95/P99 and throughput. `api-snapshot.sh` checks that the API still returns the same thing. |
| `docs/` | A report template, a filled-in example report, and the reference run's numbers. |
| `results/` | Your own measurements go here. |

> **About the numbers in this guide:** they come from one reference run on an 8-core Mac (Docker had 6 GB).
> Your numbers will be different. What matters is the *direction* and the *size* of each change.

---

## Step 0. Install the tools

You need Java 21, Maven, Docker Desktop and `jq`, and this Mac already has all of them. You also need **DataGrip**:

```bash
brew install --cask datagrip        # or install it from JetBrains Toolbox
```

Open DataGrip once and choose a licence or the trial.

---

## Step 1. Start PostgreSQL and connect DataGrip

### 1.1 Start the database

```bash
cd ~/Desktop/pg-perf-lab
docker compose up -d --wait
```

**What it does:** starts PostgreSQL 16 in a container. On the first start it runs `db/init/00_schema.sql`, which creates the table and turns on two extensions:

- `pg_stat_statements` records timing for every query the database runs. This is how you find slow queries in a real system.
- `pg_trgm` adds trigram indexes, which you'll use for text search in Step 6.

`docker-compose.yml` also sets `log_min_duration_statement=200`, so any query slower than 200 ms is written to the log. You can watch it with `docker compose logs -f postgres`.

### 1.2 Connect DataGrip

1. Open the **Database Explorer**. It's on the left side, or use **View → Tool Windows → Database Explorer**.
2. Click **+** → **Data Source** → **PostgreSQL**.
3. Fill in these values:
   - Host `localhost`, Port **`5433`** (not 5432)
   - User `lab`, Password `lab`, Database `pgperf`
4. If there's a **Download missing driver files** link at the bottom, click it.
5. Click **Test Connection**. You should see a green "Succeeded". Then click **OK**.
6. Expand **pgperf → pgperf → schemas → public → tables → customers**. You should see the columns and one index, `customers_pkey`.
   - If you don't see `public`, right-click the data source → **Properties** → **Schemas** tab, tick `pgperf › public`, and click OK.

### 1.3 Open the lesson files in DataGrip

1. Use **File → Open…** and select the `~/Desktop/pg-perf-lab` folder. The files appear in the **Files** tool window (**View → Tool Windows → Files**).
2. Open `sql/01_seed.sql`. In the top-right corner of the editor there's a data source selector (it may say *&lt;no data source&gt;*). Pick **pgperf@localhost**.
3. These two shortcuts are all you need:
   - **Cmd+Enter** runs the statement under the cursor. If DataGrip asks which statement you mean, choose the smallest one.
   - Right-click a file → **Run '01_seed.sql'** runs the whole file.
4. Leave the toolbar's transaction mode on **Tx: Auto** (auto-commit). `CREATE INDEX CONCURRENTLY` refuses to run inside a transaction.

---

## Step 2. Generate 1,000,000 synthetic customers

In the Files window, right-click `sql/01_seed.sql` → **Run '01_seed.sql'**. It takes about 30–40 seconds.

**What it does:**

- `generate_series(1, 1000000)` creates one million numbers. Each number becomes one customer row. The work happens entirely inside PostgreSQL, so it's around 100× faster than inserting rows from Java.
- `setseed(0.42)` makes the "random" data identical every time. You'll need that later to compare before and after.
- The status values are **deliberately skewed**: 80% ACTIVE, 10% INACTIVE, 8% PENDING and 2% BANNED. Real data is lopsided like this, and it affects which indexes help (see Step 6C).
- `ANALYZE customers` collects statistics: how many rows there are and how values are distributed. The query planner uses them to choose a plan. **After any large data change, always run ANALYZE.**

The last result tab shows the table size, about **135 MB**. In the Database Explorer, right-click `customers` → **Refresh**. Double-click the table to browse the rows.

---

## Step 3. Find slow queries with EXPLAIN ANALYZE

### 3.1 Start the API

Open a second terminal:

```bash
cd ~/Desktop/pg-perf-lab
mvn spring-boot:run
```

Then try it:

```bash
curl localhost:8081/api/customers/424242
curl "localhost:8081/api/customers/by-email?email=user424242@example.com"
curl "localhost:8081/api/customers/search?city=Berlin&status=ACTIVE&page=0&size=5" | jq
curl "localhost:8081/api/customers/feed?city=Berlin&size=5" | jq
curl  localhost:8081/api/customers/stats/by-country | jq
```

| Endpoint | SQL it sends |
|---|---|
| `GET /{id}` | `WHERE id = ?` (uses the primary key) |
| `GET /by-email` | `WHERE email = ?` |
| `GET /search` | `WHERE city=? AND status=? ORDER BY signup_date DESC, id DESC LIMIT ? OFFSET ?`, **plus** `SELECT count(*)`, because it returns a `Page<>` |
| `GET /feed` | The same filter, using keyset pagination (no OFFSET, no count) |
| `GET /stats/by-country` | `GROUP BY country` over 800k rows |

> To see the real SQL that Hibernate generates, run `SHOW_SQL=true mvn spring-boot:run`.
> Turn it off again before you measure anything, because logging slows things down.

### 3.2 Save "before" snapshots. Do this before you change anything.

```bash
./bench/api-snapshot.sh before        # saves the API responses to results/api-before/
```

In DataGrip, open `sql/06_integrity.sql`, put the cursor on query **8.1**, and press Cmd+Enter. **Copy the `row_count`, `ltv_sum` and `table_checksum` values into a note.** Only run 8.1 for now.

### 3.3 Run the baseline plans

Open `sql/02_explain_baseline.sql`. Run each statement with Cmd+Enter, one at a time.

There are two ways to view a plan in DataGrip:

- **Text (recommended while learning):** the file already starts each query with `EXPLAIN (ANALYZE, BUFFERS)`, so the plan shows up as rows of text. If the grid is hard to read, open the result tab's view-mode dropdown and switch to **Text**.
- **Visual:** remove the `EXPLAIN (...)` prefix, right-click the query → **Explain Plan → Explain Analyse**. DataGrip shows a tree, and you can switch it to a diagram or flame graph. The widest or reddest nodes are where the time goes.

> `EXPLAIN ANALYZE` **really runs** the query. For INSERT, UPDATE or DELETE, wrap it like this:
> `BEGIN; EXPLAIN ANALYZE ...; ROLLBACK;`

### 3.4 How to read a plan

Read it **from the bottom up**. The most indented line runs first.

```
Gather  (actual time=69.1..75.1 rows=1)
  Workers Launched: 2
  ->  Parallel Seq Scan on customers  (actual time=48.0..59.7 rows=0 loops=3)
        Filter: (email = 'user424242@example.com')
        Rows Removed by Filter: 333333          ◀── read 1,000,000 rows to find 1
        Buffers: shared hit=13690 read=862       ◀── touched ~14,500 pages × 8 KB ≈ 115 MB
Execution Time: 75.157 ms
```

| Term | Meaning | Good or bad? |
|---|---|---|
| **Seq Scan** | Reads every row in the table | Fine for small tables or "most rows" queries. Bad when you need 1 row out of a million. |
| **Parallel / Workers Launched** | Splits a seq scan across CPU cores | Hides the problem when you test alone, and hurts when many users hit it at once |
| **Rows Removed by Filter** | Rows that were read and then thrown away | Wasted work. A large number means an index is probably missing. |
| **Index Scan** | Walks the index to the matching rows, then reads them from the table | Great when few rows match |
| **Index Only Scan** | Gets the answer from the index alone, without touching the table | Best case. Look for `Heap Fetches: 0`. |
| **Bitmap Heap Scan** | Collects matching row locations from an index, then reads those table pages in order | A middle ground for "a few thousand rows" |
| **Sort / top-N heapsort** | Sorts rows to satisfy ORDER BY | An index in the right order can remove this step entirely |
| **Buffers: hit / read** | Pages served from memory (hit) vs. from disk (read) | Fewer pages is better. This number is more stable than time. |
| **cost=…** | The planner's *estimate*, in made-up units | Use it to compare plans, not as milliseconds |
| **actual time / rows** | What really happened | If estimated rows and actual rows differ by 10× or more, run ANALYZE |

**Reference baseline:**

| Query | Plan | Execution Time |
|---|---|---|
| Q0 by id | Index Scan on `customers_pkey` | ~2 ms (cold) |
| Q1 by email | Parallel Seq Scan | **75 ms** |
| Q2 search page 0 | Parallel Seq Scan + top-N sort | **86 ms** |
| Q2b count | Parallel Seq Scan | **71 ms** |
| Q4 stats by country | Parallel Seq Scan + HashAggregate | **93 ms** |

75 ms sounds fast, but it isn't. Each request uses 3 CPU cores and reads 115 MB. See what happens with 20 users in 3.5.

### 3.5 Baseline load test

The load tester runs N workers. Each worker sends a request, waits for the response, then sends the next one. It discards the first 5 s (warm-up), then measures.

```bash
java bench/LoadTest.java --label before-by-id --concurrency 20 --duration 20 \
  --url 'http://localhost:8081/api/customers/{rand:1:1000000}'

java bench/LoadTest.java --label before-by-email --concurrency 20 --duration 20 \
  --url 'http://localhost:8081/api/customers/by-email?email=user{rand:1:1000000}@example.com'

java bench/LoadTest.java --label before-search --concurrency 20 --duration 20 \
  --url 'http://localhost:8081/api/customers/search?city={pick:London,Paris,Berlin,Madrid,Rome,Oslo,Dublin,Austin}&status=ACTIVE&page={rand:0:5}&size=20'
```

`{rand:1:1000000}` and `{pick:…}` give each request different values. Otherwise you'd only be testing the cache. Every run is appended to `results/load-tests.csv`.

**Reference run (20 concurrent clients):**

| Endpoint | Throughput | P50 | **P95** | P99 |
|---|---|---|---|---|
| by id (PK) | 3,367 req/s | 3.9 ms | **16 ms** | 37 ms |
| by email | 39 req/s | 378 ms | **1,308 ms** | 1,858 ms |
| search | 20 req/s | 956 ms | **1,581 ms** | 1,795 ms |

When you ran one query alone it took 75 ms. With 20 users, the P95 is 1.3 seconds, because 20 parallel seq scans are all fighting over 8 CPU cores.

### 3.6 Confirm it from the database side

While a load test is running, open `sql/05_monitoring.sql` and run **5.1**. `pg_stat_statements` ranks queries by `total_ms`, which is the total time the database spent on that query shape. **In a real project, this is the first query to run.** It tells you which query to fix first.

---

## Step 4. Sequential scans, index scans and composite indexes

Open `sql/03_indexes.sql` and run it **one section at a time**. After each section, look at the EXPLAIN output.

### 4.1 Single-column index on email

```sql
CREATE UNIQUE INDEX CONCURRENTLY ux_customers_email ON customers (email);
```

- The plan becomes **Index Scan using ux_customers_email**, and the time drops from 75 ms to **0.6 ms**.
- `UNIQUE` also protects your data: a duplicate email can never be inserted. You get speed and data integrity from one index.
- `CONCURRENTLY` builds the index without blocking writes, which is what you'd do on a live database. It's slower to build, and it doesn't work inside a transaction.
- In DataGrip, right-click `customers` → **Refresh**. The new index appears under **indexes**. Right-click `customers` → **Modify Table…** to see all indexes in a form.

### 4.2 The wrong index: city alone

You might expect an index on `city` to help, since Berlin is only 5% of the rows. In the reference run, though, it got **slower: 381 ms vs 86 ms** for the seq scan. Here's why:

- An index on city finds ~50,000 Berlin rows, but they're scattered across the whole table. PostgreSQL then has to jump to tens of thousands of different table pages, filter out the non-ACTIVE rows, and **still sort** them all to find the newest 20.
- **Lesson:** an index helps only when it narrows the search a lot *and* matches what the query needs. Always measure after adding one.

### 4.3 The right index: a composite index that matches the query

```sql
CREATE INDEX ix_customers_city_status_signup ON customers (city, status, signup_date, id);
```

The rule for column order is: **columns compared with `=` go first, then the columns from ORDER BY.**

- `city, status` jump straight to "Berlin + ACTIVE".
- Inside that section, entries are already sorted by `signup_date, id`. PostgreSQL reads the section **backwards** (`Index Scan Backward`) and stops after 20 rows. There's **no Sort node**.
- Search goes from 86 ms to **0.24 ms**.
- The count query becomes an **Index Only Scan, Heap Fetches: 0**, at 13 ms. It counts entries in the index without touching the table. That only works after `VACUUM`, which updates the *visibility map* (the record of which pages are fully visible).
- We drop `ix_customers_city`, because the composite index already starts with `city` and can do the same job.

### 4.4 Column order matters

`(signup_date, city, status)` has the same columns in a different order. Because `signup_date` comes first, the index is sorted by date, so "city = Berlin" can't jump to one spot. It has to search through a whole date range. Think of a phone book sorted by first name: it's useless when you only know the surname.

### 4.5 Index usage and size

Query 4.5 lists each index with its size and `times_used`. In the reference run, the email index was 39 MB and the composite index was 47 MB. **Indexes aren't free.** They take disk space and memory, and every INSERT or UPDATE has to update all of them (you'll measure this in Step 6E). If an index still has `times_used = 0` after a realistic load test, it's a candidate for removal.

### 4.6 Measure the API again

```bash
java bench/LoadTest.java --label after-by-email --concurrency 20 --duration 20 \
  --url 'http://localhost:8081/api/customers/by-email?email=user{rand:1:1000000}@example.com'

java bench/LoadTest.java --label after-search --concurrency 20 --duration 20 \
  --url 'http://localhost:8081/api/customers/search?city={pick:London,Paris,Berlin,Madrid,Rome,Oslo,Dublin,Austin}&status=ACTIVE&page={rand:0:5}&size=20'
```

| Endpoint | Before | After | Change |
|---|---|---|---|
| by email: throughput | 39 req/s | **5,640 req/s** | 143× |
| by email: P95 | 1,308 ms | **7.8 ms** | −99.4% |
| search: throughput | 20 req/s | **756 req/s** | 38× |
| search: P95 | 1,581 ms | **45 ms** | −97.2% |

Search is still far slower than email. Run `05_monitoring.sql` **5.1** again. In the reference run, the top query was now:

```
select count(c1_0.id) from customers c1_0 where c1_0.city=$1 and c1_0.status=$2     mean 12.9 ms
```

That's the `COUNT(*)` Spring Data runs **for every `Page<>` response**, just to fill in `totalElements`. Step 6A fixes it.

---

## Step 5. Connection pooling and concurrency

### 5.1 What the pool is for

Opening a PostgreSQL connection takes a few milliseconds and starts a new server process. **HikariCP** opens a fixed number of connections at startup and lends them out:

```
60 HTTP requests ──▶ Tomcat threads (up to 200) ──▶ HikariCP: 10 connections ──▶ Postgres: 10 backends
                                                     ▲ the other 50 wait here ("pending")
```

The settings are in `application.yml`:

- `maximum-pool-size: ${POOL_SIZE:10}`: the number of connections. You can change it without editing code.
- `connection-timeout: 3000`: how long a request waits for a free connection before it fails with an error.
- `open-in-view: false`: give the connection back as soon as the service method finishes, not after the JSON has been written. Spring Boot's default holds it longer.
- `@Transactional(readOnly = true)` on the service: both of the search queries share one connection and one transaction.

### 5.2 The experiment: same load, different pool sizes

Stop the app (Ctrl+C) and restart it with each pool size. Each time, run the same load test with **60** concurrent clients:

```bash
POOL_SIZE=2  mvn spring-boot:run      # then run the load test below, then Ctrl+C
POOL_SIZE=10 mvn spring-boot:run
POOL_SIZE=50 mvn spring-boot:run
```
```bash
java bench/LoadTest.java --label pool-10-c60 --concurrency 60 --duration 15 \
  --url 'http://localhost:8081/api/customers/search?city={pick:London,Paris,Berlin,Madrid,Rome,Oslo,Dublin,Austin}&status=ACTIVE&page={rand:0:5}&size=20'
```

**While each test is running,** look at both sides of the pool:

- **App side** (in another terminal):
  ```bash
  curl -s localhost:8081/actuator/metrics/hikaricp.connections.pending | jq '.measurements[0].value'
  curl -s localhost:8081/actuator/metrics/hikaricp.connections.active  | jq '.measurements[0].value'
  ```
- **Database side** (in DataGrip): run `05_monitoring.sql` **5.2** and **5.3** repeatedly with Cmd+Enter.

**Reference run:**

| Pool size | Throughput | P95 | Hikari pending (mid-run) | pg_stat_activity |
|---|---|---|---|---|
| 2 | 450 req/s | 188 ms | 56 waiting | 2 busy |
| **10** | **727 req/s** | **171 ms** | 50 waiting | 8 active |
| 50 | 670 req/s | 190 ms | 8 waiting | 11 active, 29 "idle in transaction" |

**What this means:**

- **Too small (2):** the database is mostly idle while 56 requests queue for one of the two connections.
- **Bigger isn't better (50):** throughput went *down*. With 8 CPU cores, 50 connections just take turns on the same cores, and they compete for locks and cache. HikariCP's own pool-sizing guide suggests starting near `cores × 2` and measuring from there.
- **"idle in transaction"** means a connection is checked out and inside a transaction, but the database is waiting on the *application* (Java mapping objects, writing JSON, garbage collection). With a pool of 50, 29 connections were in this state, so **the bottleneck had moved from the database to the app's CPU**. In production you'd also alert on connections that stay "idle in transaction" for a long time, because they hold locks.
- **Little's Law check:** throughput ≈ concurrency ÷ average latency. For pool 10: 60 ÷ 0.0825 s ≈ 727 req/s, which matches. Use this to sanity-check your numbers.
- **Caveat:** in this lab, the load tester, the app and PostgreSQL all share one laptop's CPU. In production, each would run on its own machine.

To see what a too-small pool looks like as errors rather than slow responses, try `POOL_SIZE=1 POOL_TIMEOUT_MS=250 mvn spring-boot:run`. You'll get HTTP 500s and `Connection is not available, request timed out` in the logs.

---

## Step 6. Compare optimization approaches

Open `sql/04_compare_approaches.sql`. Run each section and write down the Execution Time of each variant.

### A. Pagination: OFFSET vs keyset

| Approach | How it works | Reference time (page ~1000) |
|---|---|---|
| `LIMIT 20 OFFSET 20000` | Reads 20,020 rows and throws 20,000 of them away | 92–870 ms (worst when the cache is cold) |
| Keyset `WHERE (signup_date, id) < (?, ?)` | Jumps straight to the cursor position in the index | **0.24 ms** on any page |

The same comparison through the API (20 concurrent clients):

```bash
# Deep offset pages
java bench/LoadTest.java --label after-search-deep --concurrency 20 --duration 20 \
  --url 'http://localhost:8081/api/customers/search?city={pick:London,Paris,Berlin,Madrid,Rome,Oslo,Dublin,Austin}&status=ACTIVE&page={rand:900:1000}&size=20'
# Keyset feed, also deep into the data
java bench/LoadTest.java --label after-feed --concurrency 20 --duration 20 \
  --url 'http://localhost:8081/api/customers/feed?city={pick:London,Paris,Berlin,Madrid,Rome,Oslo,Dublin,Austin}&status=ACTIVE&afterDate=2016-0{rand:1:9}-15&afterId=999999&size=20'
```

| Endpoint | Throughput | P95 |
|---|---|---|
| `/search`, pages 0–5 (offset + count) | 756 req/s | 45 ms |
| `/search`, pages 900–1000 | 125 req/s | 409 ms |
| `/feed` (keyset, no count) | **2,361 req/s** | **20 ms** |

**Trade-off:** keyset can't jump straight to "page 37", and it can't show a total count. That's fine for infinite scroll or exports, but not for a numbered pager. **It also changes the API contract:** the client sends `afterDate`/`afterId` instead of `page`. That's why it's a *new* endpoint and `/search` still works as before (see Step 8).

### B. Reporting query: plain scan vs covering index vs materialized view

| Approach | Reference result | Cost |
|---|---|---|
| Plain seq scan | ~140–200 ms | None |
| Covering index `(status, country) INCLUDE (lifetime_value)` | The planner **ignored it**. Forced, it took 367 ms, which is slower. | +1 index on every write |
| Materialized view | **0.04 ms** | The data is only as fresh as the last `REFRESH` |

**Lesson:** when a query needs 80% of the table, reading the table straight through is the fastest option, and no index will beat it. To make it faster you have to **pre-compute** the result (a materialized view, a summary table or a cache) and accept that it can be slightly stale.

### C. Partial index for rare values

`WHERE status = 'BANNED'` matches only 2% of the rows. `CREATE INDEX ... WHERE status = 'BANNED'` indexes only those rows. It's **456 kB, compared with 21 MB** for the full primary-key index, and the query took **0.1 ms** in the reference run. A partial index works well for things like "unprocessed jobs" or "active sessions".

### D. Text search: `LIKE '%…%'`

A normal B-tree index can't help when the pattern starts with a wildcard (`LIKE '%42424%'`). A trigram GIN index took it from 74 ms to **4.6 ms**. The catch is the size: **33 MB**. Add one only if a real endpoint needs it.

### E. The write cost of indexes

The same 50,000-row insert (rolled back, so nothing is kept) took **~640 ms with 4 indexes**, compared with **~175–440 ms with only the primary key**. Every index you add speeds up some reads and slows down every write.

### Summary: which approach to use

| Situation | Use |
|---|---|
| `WHERE col = ?` on a selective column | A single-column B-tree index (UNIQUE if it should be unique) |
| `WHERE a = ? AND b = ? ORDER BY c` | A composite index `(a, b, c)`: equality columns first, then sort columns |
| A query that matches a large share of the table | No index. Use a pre-computed result (materialized view or cache). |
| A query that targets a rare value | A partial index |
| Deep pagination | Keyset pagination |
| `Page<>` count is the bottleneck | Return a `Slice<>`, use keyset, or cache the count |
| `LIKE '%text%'` | A `pg_trgm` GIN index (check its size first) |

---

## Step 7. Measure the right things: P95, throughput and query time

| Metric | Where it comes from | What it tells you |
|---|---|---|
| **Query execution time** | `EXPLAIN ANALYZE` → *Execution Time* | Time inside PostgreSQL for **one** run. Good for comparing plans. |
| **Mean and total time per query shape** | `pg_stat_statements` (5.1) | Time inside PostgreSQL, summed over **all** calls under real load. Use it to choose what to fix. |
| **API latency P50/P95/P99** | `LoadTest.java` | What the user feels: pool wait + query + Java + JSON + network |
| **Throughput (req/s)** | `LoadTest.java` | How much work the system finishes per second |
| **Server-side P95** | `/actuator/metrics/http.server.requests.percentile?tag=uri:/api/customers/search&tag=phi:0.95` | The same thing measured inside the app, excluding network time |
| **Pool wait** | `/actuator/metrics/hikaricp.connections.pending` and `.acquire` | Whether requests are queueing for a database connection |

**Why P95 instead of the average:** P95 = 300 ms means 95% of requests finished within 300 ms and the slowest 5% took longer. An average hides that slow tail. For example, in the before-email test the mean was 492 ms, but 1 in 20 users waited more than 1.3 s.

**Rules for fair measurements:**

1. Use the same data (the seed makes it identical), the same machine, the same concurrency and the same duration.
2. Warm up first. The tester skips the first 5 s by default (`--warmup`), so the JVM and the caches are warm.
3. Run each test **3 times and report the median**. Laptop numbers can vary by ±20%.
4. Change **one thing at a time**. Otherwise you won't know which change helped.
5. Turn off `SHOW_SQL`, and close heavy apps while you measure.
6. Reset counters before each experiment: run `05_monitoring.sql` **5.6**.

---

## Step 8. Verify data integrity and API compatibility

A performance change is only finished once you've shown that **nothing else changed**.

### 8.1 Data integrity

Run all of `sql/06_integrity.sql` (right-click → Run).

- **8.1:** `row_count`, `ltv_sum` and `table_checksum` must match exactly what you saved in Step 3.2. Indexes don't change data, and this proves it.
- **8.2 and 8.3:** every rule check returns 0 rows (no duplicate emails, no invalid statuses).
- **8.4:** turns those rules into `CHECK` constraints, so the database rejects bad data from now on. `NOT VALID` followed by `VALIDATE` is the safe way to add a constraint to a large table without locking it for long.
- **8.5:** every index shows `indisvalid = t`. If a `CREATE INDEX CONCURRENTLY` fails, it can leave behind an INVALID index that PostgreSQL silently ignores.
- **8.6:** these two inserts are **supposed to fail**. Look for `duplicate key value violates unique constraint "ux_customers_email"` and `violates check constraint "ck_customers_status"`.

### 8.2 API compatibility

```bash
./bench/api-snapshot.sh after
diff -r results/api-before results/api-after && echo "API responses identical"
```

This captures 10 fixed requests, including 404 cases and pages deep into the results, and compares status codes and JSON. In the reference run the output was **"API responses identical"**.

**Why ORDER BY includes `id`:** many customers share the same `signup_date`. With `ORDER BY signup_date` alone, PostgreSQL may return those tied rows in *any* order, and that order can change when you add an index. Pages would then silently skip or repeat rows. Adding `id` as a tie-breaker makes the order fully deterministic, so a new query plan can't change the results.

**Compatibility rules this lab follows:**

- The JSON comes from DTO records (`CustomerDtos.java`), not from the entity. You can change queries, indexes and mappings without changing the API.
- Keyset pagination is an **additional** endpoint (`/feed`). `/search` behaves exactly as before.
- Error behavior doesn't change: a missing customer still returns 404.

---

## Step 9. Document the improvement

Copy `docs/performance-report-template.md` and fill it in. `docs/example-report.md` is a complete example built from this lab's reference run.

A good performance write-up answers six questions:

1. **What was slow, and how do you know?** Give the endpoint, its P95, and the top `pg_stat_statements` entry.
2. **Why was it slow?** Show the key plan line, for example `Parallel Seq Scan ... Rows Removed by Filter: 333333`.
3. **What did you change?** Give the exact DDL or code, and the reason for column order and similar choices.
4. **What improved?** Show a before/after table with the same workload, plus the % change.
5. **What did it cost?** Index sizes, write slowdown, staleness, and any contract changes.
6. **How do you know nothing broke?** The checksum matches, the API diff is identical, and the constraints were tested.

Tips:

- Put the raw evidence in the report: the `EXPLAIN` text and `results/load-tests.csv`. Claims without numbers aren't convincing.
- DataGrip can export any result grid: open the **Export Data** icon in the result toolbar and choose **Markdown** or **CSV**, then copy to the clipboard or save to a file. That's the quickest way to get tables into the report.
- Include a **rollback plan** (`DROP INDEX CONCURRENTLY ...`) and the exact commands needed to reproduce the results.

---

## Resetting the lab

```bash
docker compose down -v      # deletes the database volume
docker compose up -d --wait # fresh, empty table with no indexes
```

Then start again at Step 2.

## Ideas for further practice

- Add an `orders` table with a foreign key to `customers`, then compare a join with and without an index on `orders.customer_id`. PostgreSQL doesn't index foreign keys automatically.
- Change `/search` to return `Slice<>` instead of `Page<>`, so it no longer runs a count query, and measure the difference.
- Create an N+1 problem with a `@OneToMany` relationship, then fix it with `JOIN FETCH` or `@EntityGraph`.
- Run `UPDATE customers SET lifetime_value = lifetime_value + 1` on 30% of the rows, then look at `n_dead_tup` in `pg_stat_user_tables` and see what `VACUUM` does to it.
