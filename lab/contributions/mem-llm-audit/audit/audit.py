#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""mem_audit —— 用大模型给记忆库做体检（重复 / 矛盾 / 无关）。

背景：mem_server 的写入决策靠字面相似度 + 规则表。换个说法但说的是同一件事
（"对花生过敏" vs "不能吃花生"），或者措辞相近但语义相反的说法，它分不出来，
会存成两条互相打架的记忆。这个工具换一个角度：先把可能相关的记忆对筛出来，
再让 LLM 判定关系，输出一份可核对、可执行的体检报告。

用法：
    export AUDIT_BASE_URL=https://api.deepseek.com
    export AUDIT_API_KEY=sk-xxx
    export AUDIT_MODEL=deepseek-chat
    python3 audit.py --json audit/sample.json
    python3 audit.py --db /path/to/memories.db --user alice
    python3 audit.py --json audit/sample.json --offline   # 不调模型，只看候选对

只依赖标准库（urllib），与 mem_server 保持一致。
"""
import argparse
import json
import os
import re
import sqlite3
import sys
import urllib.request

HERE = os.path.dirname(os.path.abspath(__file__))
PROMPT = """你在给一个 AI 助手的长期记忆库做一致性检查。

下面每对是同一个用户的两条记忆。请判断它们的关系，只输出 JSON 数组，不要任何解释文字：
[{"pair": 1, "label": "DUPLICATE", "reason": "一句话理由"}]

label 只能取这三个值：
- DUPLICATE：表达的是同一件事（措辞不同也算）
- CONTRADICTION：两条不能同时成立
- UNRELATED：其它情况（相关但互补、或根本无关，都算这一类）

判断时以事实为准，不要被措辞相近误导。"""


def find_repo_root(start):
    cur = start
    while cur != os.path.dirname(cur):
        if os.path.isfile(os.path.join(cur, "mem_server", "server.py")):
            return cur
        cur = os.path.dirname(cur)
    raise SystemExit("找不到 mem_server/server.py，请在仓库内运行")


sys.path.insert(0, os.path.join(find_repo_root(HERE), "mem_server"))
from server import lexical_sim, token_set  # noqa: E402


def load_memories(args):
    if args.json:
        data = json.load(open(args.json, encoding="utf-8"))
        mems = data["memories"] if isinstance(data, dict) else data
    elif args.db:
        conn = sqlite3.connect(args.db)
        conn.row_factory = sqlite3.Row
        sql = "SELECT id, user_id, memory FROM memories"
        params = ()
        if args.user:
            sql += " WHERE user_id = ?"
            params = (args.user,)
        mems = [dict(r) for r in conn.execute(sql, params).fetchall()]
        conn.close()
    else:
        raise SystemExit("需要 --json 或 --db")
    for i, m in enumerate(mems, 1):
        m.setdefault("id", i)
        m.setdefault("user_id", args.user or "default")
    return mems


def content_token_sets(mems):
    """算字面相似度前先去掉"几乎每条记忆都有"的词（比如用户名），
    否则光是共享一个 tom 就能把不相干的记忆对抬进候选。"""
    sets = [token_set(m["memory"]) for m in mems]
    n = max(len(sets), 1)
    df = {}
    for ts in sets:
        for t in ts:
            df[t] = df.get(t, 0) + 1
    common = {t for t, c in df.items() if c / float(n) > 0.8}
    return [ts - common for ts in sets]


def candidate_pairs(mems, threshold, max_pairs):
    """先按字面重合度筛，减少给模型的输入量。"""
    sets = content_token_sets(mems)
    out = []
    for i in range(len(mems)):
        for j in range(i + 1, len(mems)):
            if mems[i]["user_id"] != mems[j]["user_id"]:
                continue
            sim = lexical_sim(sets[i], sets[j])
            if sim >= threshold:
                out.append({"a": mems[i], "b": mems[j], "sim": round(sim, 3)})
    out.sort(key=lambda x: x["sim"], reverse=True)
    return out[:max_pairs]


def call_llm(batch, cfg, cache):
    key = json.dumps([[p["a"]["memory"], p["b"]["memory"]] for p in batch], ensure_ascii=False)
    if key in cache:
        return cache[key]
    lines = []
    for i, p in enumerate(batch, 1):
        lines.append("%d. A：%s ／ B：%s" % (i, p["a"]["memory"], p["b"]["memory"]))
    payload = {
        "model": cfg["model"],
        "messages": [{"role": "system", "content": PROMPT},
                     {"role": "user", "content": "\n".join(lines)}],
        "temperature": 0,
    }
    req = urllib.request.Request(
        cfg["base_url"].rstrip("/") + "/chat/completions",
        data=json.dumps(payload).encode("utf-8"),
        headers={"Authorization": "Bearer " + cfg["api_key"],
                 "Content-Type": "application/json"},
        method="POST")
    with urllib.request.urlopen(req, timeout=60) as resp:
        text = json.loads(resp.read().decode("utf-8"))["choices"][0]["message"]["content"]
    m = re.search(r"\[.*\]", text, re.S)
    parsed = json.loads(m.group(0)) if m else []
    cache[key] = parsed
    return parsed


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--json", default="")
    ap.add_argument("--db", default="")
    ap.add_argument("--user", default="")
    ap.add_argument("--threshold", type=float, default=0.15)
    ap.add_argument("--max-pairs", type=int, default=40)
    ap.add_argument("--batch", type=int, default=8)
    ap.add_argument("--offline", action="store_true", help="不调用模型，只列候选对")
    ap.add_argument("--cache", default=os.path.join(HERE, ".audit_cache.json"))
    ap.add_argument("--json-out", default="")
    args = ap.parse_args()

    mems = load_memories(args)
    print("记忆条数：%d" % len(mems))
    pairs = candidate_pairs(mems, args.threshold, args.max_pairs)
    print("候选对（字面重合度 >= %.2f）：%d" % (args.threshold, len(pairs)))
    if not pairs:
        print("没有需要检查的记忆对。")
        return 0

    if args.offline:
        print("\n[offline] 仅列出候选对，不做语义判定：")
        for p in pairs:
            print("  sim=%.2f  %s  ／  %s" % (p["sim"], p["a"]["memory"], p["b"]["memory"]))
        return 0

    cfg = {"base_url": os.environ.get("AUDIT_BASE_URL", ""),
           "api_key": os.environ.get("AUDIT_API_KEY", ""),
           "model": os.environ.get("AUDIT_MODEL", "")}
    if not (cfg["base_url"] and cfg["api_key"] and cfg["model"]):
        print("\n未配置 AUDIT_BASE_URL / AUDIT_API_KEY / AUDIT_MODEL，退回 offline 模式。")
        for p in pairs:
            print("  sim=%.2f  %s  ／  %s" % (p["sim"], p["a"]["memory"], p["b"]["memory"]))
        return 0

    cache = {}
    if os.path.exists(args.cache):
        try:
            cache = json.load(open(args.cache, encoding="utf-8"))
        except Exception:
            cache = {}

    findings = []
    for start in range(0, len(pairs), args.batch):
        batch = pairs[start:start + args.batch]
        try:
            res = call_llm(batch, cfg, cache)
        except Exception as e:  # noqa: BLE001
            print("  模型调用失败：%s" % str(e).splitlines()[0])
            continue
        for item in res:
            idx = int(item.get("pair", 0)) - 1
            if 0 <= idx < len(batch):
                p = batch[idx]
                findings.append({"a": p["a"], "b": p["b"], "sim": p["sim"],
                                 "label": item.get("label", "UNRELATED"),
                                 "reason": item.get("reason", "")})
    try:
        json.dump(cache, open(args.cache, "w", encoding="utf-8"), ensure_ascii=False)
    except Exception:
        pass

    order = {"CONTRADICTION": 0, "DUPLICATE": 1, "UNRELATED": 2}
    findings.sort(key=lambda x: order.get(x["label"], 9))
    print("\n体检结果")
    print("-" * 70)
    for f in findings:
        lv = f["label"]
        mark = {"CONTRADICTION": "矛盾", "DUPLICATE": "重复", "UNRELATED": "无关"}.get(lv, lv)
        print("[%s] (%d) %s  ／  (%d) %s" % (mark, f["a"]["id"], f["a"]["memory"],
                                             f["b"]["id"], f["b"]["memory"]))
        if f["reason"]:
            print("       理由：%s" % f["reason"])
    print("-" * 70)

    bad = [f for f in findings if f["label"] in ("CONTRADICTION", "DUPLICATE")]
    print("共 %d 对：矛盾 %d、重复 %d、无关 %d" % (
        len(findings),
        sum(1 for f in findings if f["label"] == "CONTRADICTION"),
        sum(1 for f in findings if f["label"] == "DUPLICATE"),
        sum(1 for f in findings if f["label"] == "UNRELATED")))
    if bad:
        print("\n建议处理：")
        for f in bad:
            if f["label"] == "CONTRADICTION":
                print("  删除或改写：(%d) %s    —— 与 (%d) %s 矛盾"
                      % (f["b"]["id"], f["b"]["memory"], f["a"]["id"], f["a"]["memory"]))
            else:
                print("  合并：(%d) %s  +  (%d) %s"
                      % (f["a"]["id"], f["a"]["memory"], f["b"]["id"], f["b"]["memory"]))

    if args.json_out:
        json.dump({"total": len(findings), "findings": findings},
                  open(args.json_out, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
        print("\nJSON 已写入 %s" % args.json_out)
    return 0


if __name__ == "__main__":
    sys.exit(main())
