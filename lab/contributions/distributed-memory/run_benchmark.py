"""Measure CN-routed retrieval for replicated and user-sharded memory tables."""
import argparse
import json
import math
import os
import random
import statistics
import time
from datetime import datetime, timezone
from pathlib import Path

import psycopg2
from psycopg2 import sql

ROOT = Path(__file__).resolve().parent
DSN = os.getenv('PGCONN', 'host=otb-node1 port=11003 dbname=lab user=memory_student')


SAMPLE_COUNT = 100
WARMUP_COUNT = 10
HOT_SAMPLE_COUNT = 30
RANDOM_SEED = 20261129


def percentile(values, fraction):
    ordered = sorted(values)
    index = max(0, math.ceil(fraction * len(ordered)) - 1)
    return ordered[index]


def summarize(values):
    return {
        "samples": len(values),
        "median_ms": round(statistics.median(values), 4),
        "p95_ms": round(percentile(values, 0.95), 4),
        "min_ms": round(min(values), 4),
        "max_ms": round(max(values), 4),
    }


def fetch_latency(cursor, table_name, user_id, query_vector):
    statement = sql.SQL(
        "SELECT id,memory,1-(embedding <=> %s::vector) AS similarity "
        "FROM public.{} WHERE user_id=%s "
        "ORDER BY embedding <=> %s::vector LIMIT 3"
    ).format(sql.Identifier(table_name))
    started = time.perf_counter_ns()
    cursor.execute(statement, (query_vector, user_id, query_vector))
    rows = cursor.fetchall()
    elapsed_ms = (time.perf_counter_ns() - started) / 1_000_000
    return elapsed_ms, rows


def read_layout(cursor, table_name):
    cursor.execute(
        "SELECT pclocatortype FROM pgxc_class WHERE pcrelid=%s::regclass",
        (f"public.{table_name}",),
    )
    locator = cursor.fetchone()[0]
    cursor.execute(
        sql.SQL("SELECT xc_node_id::text,count(*) FROM public.{} GROUP BY xc_node_id ORDER BY 1")
        .format(sql.Identifier(table_name))
    )
    row_distribution = [{"node_id": node_id, "rows": count} for node_id, count in cursor.fetchall()]
    cursor.execute(sql.SQL("SELECT count(*),count(DISTINCT user_id) FROM public.{}")
                   .format(sql.Identifier(table_name)))
    row_count, user_count = cursor.fetchone()
    cursor.execute("SELECT pg_size_pretty(pg_total_relation_size(%s::regclass))", (f"public.{table_name}",))
    size = cursor.fetchone()[0]
    return {
        "locator": locator,
        "rows": row_count,
        "users": user_count,
        "size": size,
        "rows_by_node": row_distribution,
    }


def run(run_id):
    single_table = f"memory_bench_single_{run_id}"
    shard_table = f"memory_bench_shard_{run_id}"
    rng = random.Random(RANDOM_SEED)
    sample_users = [f"user-{number:06d}" for number in rng.sample(range(2, 100001), SAMPLE_COUNT)]

    connection = psycopg2.connect(DSN, connect_timeout=10)
    connection.autocommit = True
    try:
        with connection.cursor() as cursor:
            cursor.execute("SELECT version(),current_database(),current_user,current_setting('transaction_read_only')")
            version, database, user, read_only = cursor.fetchone()
            cursor.execute("SELECT memory_embedding('memory fact topic 3')::text")
            query_vector = cursor.fetchone()[0]

            tables = {
                "single": single_table,
                "shard": shard_table,
            }
            layouts = {name: read_layout(cursor, table) for name, table in tables.items()}
            normal_latencies = {name: [] for name in tables}
            hot_latencies = {name: [] for name in tables}
            top_results = {}

            for name, table in tables.items():
                for _ in range(WARMUP_COUNT):
                    fetch_latency(cursor, table, "user-000002", query_vector)
                    fetch_latency(cursor, table, "user-000001", query_vector)

            for user_id in sample_users:
                table_order = list(tables.items())
                rng.shuffle(table_order)
                for name, table in table_order:
                    elapsed_ms, _ = fetch_latency(cursor, table, user_id, query_vector)
                    normal_latencies[name].append(elapsed_ms)

            for _ in range(HOT_SAMPLE_COUNT):
                table_order = list(tables.items())
                rng.shuffle(table_order)
                for name, table in table_order:
                    elapsed_ms, rows = fetch_latency(cursor, table, "user-000001", query_vector)
                    hot_latencies[name].append(elapsed_ms)
                    top_results.setdefault(name, [
                        {"memory": row[1], "similarity": float(row[2])} for row in rows
                    ])

            result = {
                "run_id": run_id,
                "measured_at_utc": datetime.now(timezone.utc).isoformat(),
                "random_seed": RANDOM_SEED,
                "environment": {
                    "version": version,
                    "database": database,
                    "query_user": user,
                    "transaction_read_only": read_only,
                    "client_dsn_host": "otb-node1",
                    "client_dsn_port": 11003,
                },
                "workload": {
                    "normal_users": 100000,
                    "memories_per_normal_user": 5,
                    "hot_user_id": "user-000001",
                    "hot_user_memories": 50000,
                    "hot_user_total_memories": 50005,
                    "normal_samples_per_layout": SAMPLE_COUNT,
                    "warmups_per_layout_and_class": WARMUP_COUNT,
                    "hot_samples_per_layout": HOT_SAMPLE_COUNT,
                    "query_top_k": 3,
                },
                "layouts": layouts,
                "normal_user_latency": {
                    name: summarize(values) for name, values in normal_latencies.items()
                },
                "hot_user_latency": {
                    name: summarize(values) for name, values in hot_latencies.items()
                },
                "hot_user_top_results": top_results,
                "raw_latency_ms": {
                    "normal_user": normal_latencies,
                    "hot_user": hot_latencies,
                },
            }
            output = ROOT / f"benchmark-{run_id}.json"
            output.write_text(json.dumps(result, ensure_ascii=False, indent=2), encoding="utf-8")
            print(json.dumps(result, ensure_ascii=False, indent=2))
            print(f"RESULT_FILE={output}")
    finally:
        connection.close()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--run-id", required=True, help="Unique suffix used by setup.sql")
    arguments = parser.parse_args()
    if not arguments.run_id.isascii() or not arguments.run_id.replace("_", "").isalnum():
        parser.error("run-id must contain only ASCII letters, digits, and underscores")
    run(arguments.run_id)
