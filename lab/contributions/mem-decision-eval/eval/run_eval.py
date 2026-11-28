#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""mem_server 四操作决策管线评测。

把 MEM_DB_PATH 指向临时库，直接调用 mem_server/server.py 里的 upsert()，
按 eval/dataset.json 的标注逐条核对 ADD / UPDATE / DELETE / NOOP，并检查
跨用户隔离。整个过程离线、确定性，不启动 HTTP 服务。

用法：
    python3 run_eval.py                # 人类可读输出
    python3 run_eval.py --json out.json
    python3 run_eval.py --strict       # 有非"已知局限"的失败时退出码 1
"""
import argparse
import json
import os
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
DATASET = os.path.join(HERE, "dataset.json")


def find_repo_root(start):
    cur = start
    while cur != os.path.dirname(cur):
        if os.path.isfile(os.path.join(cur, "mem_server", "server.py")):
            return cur
        cur = os.path.dirname(cur)
    raise SystemExit("找不到 mem_server/server.py，请在仓库内运行")


def load_server():
    root = find_repo_root(HERE)
    sys.path.insert(0, os.path.join(root, "mem_server"))
    # 评测必须用临时库，避免覆盖使用者的 memories.db
    os.environ["MEM_DB_PATH"] = tempfile.mktemp(prefix="mem_eval_", suffix=".db")
    import server  # noqa: F401
    return server


def check(step, event):
    if "expect" in step:
        return event == step["expect"], step["expect"]
    if "expect_not" in step:
        return event not in step["expect_not"], "not in %s" % step["expect_not"]
    raise ValueError("step 缺少 expect / expect_not: %r" % step)


def run_scenarios(server, data):
    results = []
    for sc in data["scenarios"]:
        server.reset_db()
        scen = {"name": sc["name"], "user": sc["user"], "steps": []}
        for step in sc["steps"]:
            r = server.upsert(sc["user"], step["text"])
            event = r.get("event")
            ok, expect_desc = check(step, event)
            scen["steps"].append({
                "text": step["text"], "event": event, "expect": expect_desc,
                "ok": ok, "known_limitation": bool(step.get("known_limitation")),
                "similarity": r.get("similarity"),
            })
        results.append(scen)
    return results


def run_isolation(server, data):
    server.reset_db()
    owner_id = server.upsert("dave", "dave 住在上海").get("memory_id")
    server.upsert("alice", "alice 喜欢编程")
    out = []
    for chk in data.get("isolation", []):
        kind = chk["type"]
        if kind == "list_scope":
            rows = server.list_memories(chk["user"], 200)
            ok = all(chk["forbidden_substr"] not in m["memory"] for m in rows)
            detail = "%d 条记忆" % len(rows)
        elif kind == "get_foreign":
            res = server.get_one(owner_id, user_id=chk["as_user"])
            ok = res == chk["expect"]
            detail = "get_one -> %r" % (res if res != "FORBIDDEN" else "FORBIDDEN")
        elif kind == "delete_foreign":
            res = server.delete_one(owner_id, user_id=chk["as_user"])
            ok = res == chk["expect"]
            detail = "delete_one -> %r" % res
        else:
            ok, detail = False, "未知检查类型"
        out.append({"name": chk["name"], "ok": ok, "detail": detail})
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", default="")
    ap.add_argument("--strict", action="store_true")
    args = ap.parse_args()

    server = load_server()
    data = json.load(open(DATASET, encoding="utf-8"))

    print("mem_server 四操作决策评测  数据集 v%d" % data.get("version", 1))
    print("=" * 66)

    results = run_scenarios(server, data)

    total = passed = failed = failed_known = failed_unexpected = 0
    dist = {}
    for sc in results:
        n_fail = sum(1 for s in sc["steps"] if not s["ok"])
        print("\n[%s] %s" % ("PASS" if n_fail == 0 else "FAIL", sc["name"]))
        for i, s in enumerate(sc["steps"], 1):
            total += 1
            dist[s["event"]] = dist.get(s["event"], 0) + 1
            if s["ok"]:
                passed += 1
                flag = "ok  "
            else:
                failed += 1
                if s["known_limitation"]:
                    failed_known += 1
                    flag = "局限"
                else:
                    failed_unexpected += 1
                    flag = "!!  "
            sim = "" if s["similarity"] is None else " sim=%.3f" % s["similarity"]
            print("  %-4s %d. %-6s 期望 %-14s %s%s" %
                  (flag, i, s["event"], str(s["expect"]), s["text"][:28], sim))

    iso = run_isolation(server, data)
    print("\n跨用户隔离")
    for chk in iso:
        print("  %-4s %s（%s）" % ("ok  " if chk["ok"] else "!!  ", chk["name"], chk["detail"]))
    iso_fail = sum(1 for c in iso if not c["ok"])

    print("\n" + "=" * 66)
    print("决策用例 %d：通过 %d，失败 %d（已知局限 %d，非预期 %d）" %
          (total, passed, failed, failed_known, failed_unexpected))
    print("隔离检查 %d：通过 %d，失败 %d" % (len(iso), len(iso) - iso_fail, iso_fail))
    print("决策分布：" + "  ".join("%s=%d" % (k, dist[k]) for k in sorted(dist)))
    acc = (passed + len(iso) - iso_fail) / float(total + len(iso)) if total else 0.0
    print("总体通过率：%.1f%%" % (acc * 100))

    if args.json:
        json.dump({"scenarios": results, "isolation": iso,
                   "summary": {"total": total, "passed": passed, "failed": failed,
                               "failed_known_limitation": failed_known,
                               "failed_unexpected": failed_unexpected},
                   "distribution": dist, "accuracy": acc},
                  open(args.json, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
        print("JSON 结果已写入 %s" % args.json)

    if args.strict and (failed_unexpected or iso_fail):
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
