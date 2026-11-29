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
2. Copy `setup.sql` to `otb-node1` and run it as `opentenbase` in the `lab` database with `psql -v run_id=<run_id> -f /tmp/setup.sql`.
3. Run `python /app/contributions/distributed-memory/run_benchmark.py --run-id <run_id>` in `otb-memory-service`.
4. Save the JSON output, then drop the two tables using the same run ID after retaining the measurements.

The benchmark runs ten warm-up requests per layout and query class, 100 normal-user samples, and 30 hot-user samples. It reports client-observed CN round-trip latency, median, nearest-rank P95, table size, distribution locator, and per-node row counts. The normal-user query ranks five memories per user. The hot-user query ranks 50,005 memories for the selected user.

Run `capture_evidence.ps1 -RunId <run_id>` from PowerShell to print the saved latency summary, live table metadata, direct row counts from both DNs, and `EXPLAIN ANALYZE` output for normal and hot users. The evidence command is read-only.

The replicated table is the unsharded logical-table baseline available in this distributed cluster. It is created with `DISTRIBUTE BY REPLICATION`; the comparison therefore includes the storage and execution behavior of replicated placement. It does not represent a standalone PostgreSQL server.

All test objects use a unique suffix and are separate from the lab's `memories` table. The benchmark account only needs `SELECT`; setup and cleanup use the database administrator account.
