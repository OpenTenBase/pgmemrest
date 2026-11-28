#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""mem_server 检索/写入延迟基线。

不启 HTTP，直接把 MEM_DB_PATH 指到临时库，按不同的记忆总量 N 预置数据，
然后测量 search() 与 upsert() 的延迟（取 p50 / p95）。用于回答一个具体问题：
当前实现随着记忆变多，查询会慢多少、慢在哪里。

用法：
    python3 bench.py                 # 默认 100/500/2000
    python3 bench.py --sizes 100,1000,5000
    python3 bench.py --json out.json
"""
import argparse
import json
import os
import statistics
import sys
import tempfile
import time

HERE = os.path.dirname(os.path.abspath(__file__))
TOPICS = [
    "在学 {} 的语法", "喜欢 {} 相关的电影", "每天用 {} 写代码",
    "习惯用 {} 做笔记", "对 {} 的性能优化感兴趣", "上周在看 {} 的文档",
]


def find_repo_root(start):
    cur = start
    while cur != os.path.dirname(cur):
        if os.path.isfile(os.path.join(cur, "mem_server", "server.py")):
            return cur
        cur = os.path.dirname(cur)
    raise SystemExit("找不到 mem_server/server.py，请在仓库内运行")


os.environ["MEM_DB_PATH"] = tempfile.mktemp(prefix="mem_bench_", suffix=".db")
sys.path.insert(0, os.path.join(find_repo_root(HERE), "mem_server"))
import server  # noqa: E402


def seed(n):
    """直接写库，避开 upsert 的 O(N) 比对，否则预置本身是 O(N^2)。"""
    server.reset_db()
    conn = server.get_db()
    ts = server.now_iso()
    rows = []
    for i in range(n):
        text = TOPICS[i % len(TOPICS)].format("topic%d" % i)
        rows.append(("bench", "agent_ou", text, "semantic",
                     json.dumps(server.embed(text)), ts, ts))
    with conn:
        conn.executemany(
            "INSERT INTO memories(user_id, agent_id, memory, categories, embedding, created_at, updated_at)"
            " VALUES (?,?,?,?,?,?,?)", rows)
    conn.close()
    return n


def pct(vals, p):
    vals = sorted(vals)
    k = max(min(int(round((p / 100.0) * len(vals) + 0.5)) - 1, len(vals) - 1), 0)
    return vals[k]


def timeit(fn, reps):
    out = []
    for _ in range(reps):
        t0 = time.perf_counter()
        fn()
        out.append((time.perf_counter() - t0) * 1000.0)
    return out


def run(sizes, search_reps, upsert_reps):
    results = []
    for n in sizes:
        seed(n)
        # 检索：查一个一定存在于库里的主题
        s = timeit(lambda: server.search("bench", "在学 topic7 的语法", limit=5), search_reps)
        # 写入：重复写一条已存在的记忆 -> NOOP，但同样要全量比对
        u = timeit(lambda: server.upsert("bench", "在学 topic7 的语法"), upsert_reps)
        results.append({
            "memories": n,
            "search_p50_ms": round(statistics.median(s), 2),
            "search_p95_ms": round(pct(s, 95), 2),
            "upsert_p50_ms": round(statistics.median(u), 2),
            "upsert_p95_ms": round(pct(u, 95), 2),
        })
        print("  N=%-5d search p50=%7.2fms p95=%7.2fms | upsert p50=%7.2fms p95=%7.2fms"
              % (n, results[-1]["search_p50_ms"], results[-1]["search_p95_ms"],
                 results[-1]["upsert_p50_ms"], results[-1]["upsert_p95_ms"]))
    return results


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sizes", default="100,500,2000")
    ap.add_argument("--search-reps", type=int, default=20)
    ap.add_argument("--upsert-reps", type=int, default=10)
    ap.add_argument("--json", default="")
    args = ap.parse_args()

    sizes = [int(x) for x in args.sizes.split(",") if x.strip()]
    print("mem_server 延迟基线（直接调用，非 HTTP）")
    print("embedding: 本地 hashing, dim=%d" % server.EMBED_DIM)
    print("-" * 66)
    t0 = time.time()
    res = run(sizes, args.search_reps, args.upsert_reps)
    print("-" * 66)
    if len(res) >= 2:
        r = res[-1]["search_p50_ms"] / max(res[0]["search_p50_ms"], 0.01)
        n = res[-1]["memories"] / max(res[0]["memories"], 1)
        print("记忆量 x%.0f 时，search p50 变为 x%.1f —— 接近线性" % (n, r))
    print("总耗时 %.1fs" % (time.time() - t0))
    if args.json:
        json.dump({"embedding_dim": server.EMBED_DIM, "results": res},
                  open(args.json, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
        print("JSON 已写入 %s" % args.json)


if __name__ == "__main__":
    main()
