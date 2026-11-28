# mem-llm-audit —— 用大模型给记忆库做体检

`mem_server` 的写入决策靠字面相似度 + 一张硬编码的规则表。这套办法对"措辞几乎一样"和"规则表里列过的矛盾对"有效，
但换个说法的同一件事（`对花生过敏` / `不能吃花生`）会被当成两条新事实存下来；规则表之外的矛盾也发现不了。
[mem-decision-eval](../mem-decision-eval/) 的评测里就把这类漏判量化出来了。

这个工具换一个思路：不改进写入路径，而是**离线体检**已经落库的记忆——
先按字面重合度挑出可能相关的记忆对，再让 LLM 判定它们是「重复 / 矛盾 / 无关」，
输出一份可核对、可执行的清理建议。

## 运行

```bash
cd lab/contributions/mem-llm-audit

# 只看候选对，不调模型
python3 audit/audit.py --json audit/sample.json --offline

# 接任意 OpenAI 兼容接口做判定
export AUDIT_BASE_URL=https://api.deepseek.com
export AUDIT_API_KEY=sk-xxx
export AUDIT_MODEL=deepseek-chat
python3 audit/audit.py --json audit/sample.json

# 也可以直接读 mem_server 的 SQLite 库
python3 audit/audit.py --db ../../mem_server/memories.db --user alice
```

只依赖 Python 标准库（`urllib`），和 `mem_server` 一致。

## 它解决什么问题

| 情况 | 写入路径能不能发现 | 本工具 |
| --- | --- | --- |
| 一字不差重复 | 能（NOOP） | 判 DUPLICATE |
| 同一个意思换说法 | **不能**（存成两条） | 判 DUPLICATE |
| 规则表里的矛盾（素食/吃肉…） | 能（DELETE） | 判 CONTRADICTION |
| 规则表外的矛盾（`不能吃` / `可以吃`） | **不能** | 判 CONTRADICTION |
| 相关但互补（喜欢拿铁 / 每天喝手冲） | 能（UPDATE 合并） | 判 UNRELATED，不动 |

## 样例结果

11 条记忆 → 17 个候选对 → 3 个矛盾、2 个重复。完整输出见 [evidence/run.txt](evidence/run.txt)，
分析见 [REPORT.md](REPORT.md)。

## 几点设计

- **候选对筛选去掉高频词**。每条记忆都带用户名，不处理的话光共享一个 `tom` 就能把不相干的记忆对抬进候选
  （实测：处理前 40 对，处理后 17 对，结论不变）。
- **温度 0 + JSON 输出**，结果可复现；解析失败就跳过这一批，不影响整体。
- **按批送模型**（默认 8 对一批），并对响应做本地缓存，重跑同一份数据不重复计费。
- **只给建议、不自动改库**。删除/合并是有风险的动作，交给人确认。
- **没有配模型时自动退回 offline**，只列候选对，不会因为缺 key 就报错退出。
