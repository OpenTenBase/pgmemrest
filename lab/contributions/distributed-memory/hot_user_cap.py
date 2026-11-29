"""Compare full and capped retrieval on the existing sharded benchmark table."""
import argparse
import json
import math
import os
import statistics
import time

import psycopg2
from psycopg2 import sql

DSN = os.getenv('PGCONN', 'host=otb-node1 port=11003 dbname=lab user=memory_student')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--run-id', required=True, help='Suffix used by setup.sql')
    args = parser.parse_args()
    table = sql.Identifier('memory_bench_shard_' + args.run_id)
    full = sql.SQL("""SELECT id, embedding <=> %s::vector AS dist
              FROM public.{}
              WHERE user_id = 'user-000001' ORDER BY dist, id LIMIT 3""").format(table)
    capped = sql.SQL("""SELECT id, embedding <=> %s::vector AS dist FROM (
                  SELECT id, embedding FROM public.{}
                  WHERE user_id = 'user-000001' ORDER BY id LIMIT 1000
                ) AS candidates ORDER BY dist, id LIMIT 3""").format(table)
    samples = {"full": [], "capped": []}
    comparisons = []
    with psycopg2.connect(DSN, connect_timeout=5) as connection:
        connection.autocommit = True
        with connection.cursor() as cursor:
            cursor.execute("SET statement_timeout = '15s'")
            for topic in range(1, 6):
                cursor.execute("SELECT memory_embedding(%s)::text", (f"memory fact topic {topic}",))
                vector = cursor.fetchone()[0]
                for repeat in range(7):
                    queries = [("full", full), ("capped", capped)]
                    if repeat % 2:
                        queries.reverse()
                    results = {}
                    for label, query in queries:
                        start = time.perf_counter()
                        cursor.execute(query, (vector,))
                        results[label] = cursor.fetchall()
                        if repeat:
                            samples[label].append((time.perf_counter() - start) * 1000)
                    if repeat == 1:
                        comparisons.append({"topic": topic, "same_ids": results["full"] == results["capped"],
                                            "full_distance": [row[1] for row in results["full"]],
                                            "capped_distance": [row[1] for row in results["capped"]]})
    print(json.dumps({"latency_ms": {
        label: {"n": len(values), "p50": statistics.median(values),
                "p95": sorted(values)[math.ceil(.95 * len(values)) - 1], "samples": values}
        for label, values in samples.items()}, "top3": comparisons}, indent=2))


if __name__ == "__main__":
    main()
