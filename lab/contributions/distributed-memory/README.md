# Distributed memory benchmark

This contribution implements the course slide 37 direction A. It creates 100,000 users with five memories each, then adds 50,000 additional memories to one hot user. It compares a replicated logical-table baseline with a `SHARD(user_id)` table using the same rows, user index, query, CN, and client.

## Deliverables

- `Agent时代数据库作业A_分布式记忆基准报告_陈志康2601210286.docx` is the submission report. This directory is the `lab/contributions/distributed-memory/` contribution location from the course slide.
- `benchmark-b20261129_202639.json` contains the measured samples and summary statistics.
- The report embeds four terminal screenshots.
- `setup.sql`, `run_benchmark.py`, and `capture_evidence.ps1` reproduce the load, measurements, and read-only terminal evidence.

The recorded run measured normal-user P50/P95 at 1.1265/1.5960 ms for the replicated table and 0.8992/1.3902 ms for `SHARD(user_id)`. The hot user has 50,005 memories. Its P50/P95 were 127.6646/216.6195 ms for the replicated table and 322.5714/429.0658 ms for the sharded table.

## Run

1. Choose a unique run ID containing only ASCII letters, digits, and underscores.
2. In an OpenTenBase test database with `default_group` and a `memory_student` login, connect to the CN as administrator and run `psql -v ON_ERROR_STOP=1 -v run_id=<run_id> -f embedding.sql -f setup.sql` from this directory.
3. On a client that can reach the CN, install `psycopg2-binary`, set `PGCONN` to the test database connection string for `memory_student`, and run `python run_benchmark.py --run-id <run_id>`.
4. Save the JSON output, then drop the two tables using the same run ID after retaining the measurements.

The benchmark runs ten warm-up requests per layout and query class, 100 normal-user samples, and 30 hot-user samples. It reports client-observed CN round-trip latency, median, nearest-rank P95, table size, distribution locator, and per-node row counts. The normal-user query ranks five memories per user. The hot-user query ranks 50,005 memories for the selected user.

Run `capture_evidence.ps1 -RunId <run_id>` from PowerShell to print the saved latency summary, live table metadata, direct row counts from both DNs, and `EXPLAIN ANALYZE` output for normal and hot users. The evidence command is read-only.

The baseline uses `DISTRIBUTE BY REPLICATION` within the OpenTenBase cluster. Both tables have an index on `user_id`, and the sharded table additionally has a composite primary key. The captured plans route the compared queries to different data nodes. The recorded latencies therefore describe these two configurations on this cluster and do not isolate the effect of sharding from index layout or node conditions.

All test objects use a unique suffix and are separate from the lab's `memories` table. The benchmark account only needs `SELECT`; setup and cleanup use the database administrator account.

## Hot-user candidate cap

The hot-user distribution was also checked from the CN with `EXECUTE DIRECT` against each primary DN. Filtering the sharded benchmark table by `user_id = 'user-000001'` returned **50,005 rows on dn0001 and zero on dn0002**. This verifies where the hot user's records reside, complementing the query plan and the aggregate row counts in the report.

```sql
EXECUTE DIRECT ON (dn0001) 'SELECT count(*) FROM public.memory_bench_shard_b20261129_202639 WHERE user_id = ''user-000001''';
EXECUTE DIRECT ON (dn0002) 'SELECT count(*) FROM public.memory_bench_shard_b20261129_202639 WHERE user_id = ''user-000001''';
```

On the same sharded table, `hot_user_cap.py` compares exact Top 3 over all 50,005 rows for the hot user with reranking the first 1,000 rows in ID order. Run the following from the repository root against the existing lab container and original benchmark tables.

```powershell
Get-Content -Raw lab/contributions/distributed-memory/hot_user_cap.py | docker exec -i -w /app otb-memory-service python - --run-id b20261129_202639
```

| Candidate set | Samples | P50 (ms) | P95 (ms) |
| --- | ---: | ---: | ---: |
| Full | 30 | 294.97 | 344.35 |
| At most 1,000 | 30 | 3.34 | 4.18 |

The Top 3 IDs matched for all five synthetic query vectors. These vectors correspond to five repeated topics, and the ordering by ID also breaks ties in the full query. The match rate applies to this fixture. Real memories can have relevant candidates beyond the cap. This experiment changes candidate selection at query time and preserves the stored data. The [raw samples](hot-user-cap-results.json) supplement the DOCX report.
