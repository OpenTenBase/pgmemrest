# mem-decision-eval —— 四操作决策管线评测

`mem_server/server.py` 里真正决定"记什么、改什么、删什么"的是 `upsert()`：
新事实与既有记忆比对后四选一（矛盾 → DELETE，≥0.95 → NOOP，≥0.80 → UPDATE，否则 ADD）。
仓库里目前没有针对这条管线的可复现评测——`demo.py` 只重放一个剧本、看输出对不对，没有分数，也不覆盖失败情况。

这个小工具补上这块：把 `MEM_DB_PATH` 指向临时库，**直接调用 `upsert()`**，按标注逐条核对决策，
再检查跨用户隔离，最后给出通过率和失败明细。全程离线、确定性，不需要启动 HTTP 服务。

## 运行

```bash
cd lab/contributions/mem-decision-eval
python3 eval/run_eval.py                 # 人类可读
python3 eval/run_eval.py --json out.json # 机器可读，便于进 CI
python3 eval/run_eval.py --strict        # 有非"已知局限"的失败时退出码 1
```

只依赖 Python 3 标准库，与 `mem_server` 本身一致。

## 覆盖内容

- **10 个场景、26 条决策**：覆盖 ADD / UPDATE / DELETE / NOOP 四种输出，
  按 `mem_server/README.md` 和 `lab.md` 的规则标注期望值。
- **否定表述**：`喜欢惊悚片` 之后再听到 `不喜欢惊悚片`，不应该被当成矛盾而删除。
- **空输入**：空白字符串应判 NOOP。
- **跨用户隔离**：列表不串用户、跨用户取单条/删除都返回 `FORBIDDEN`。
- **已知局限**：两条"换个说法的同一事实"用例故意标成期望 NOOP，用来暴露本地词法 embedding 的短板。

## 结果（当前实现，本地 hashing embedding）

```
决策用例 26：通过 24，失败 2（已知局限 2，非预期 0）
隔离检查 3：通过 3，失败 0
总体通过率：93.1%
```

完整输出见 [evidence/run.txt](evidence/run.txt)，分析见 [REPORT.md](REPORT.md)。

## 加用例

编辑 `eval/dataset.json`：一个场景就是一个用户的一串输入，每步写 `expect`（期望事件）
或 `expect_not`（不允许的事件）。如果某条失败是已知缺陷而不是回归，加 `"known_limitation": true`
并在 `note` 里写清楚，它就不会计入"非预期失败"。

## 说明

- 评测用的是**临时 SQLite 库**，不会碰你的 `memories.db`。
- 结果依赖 embedding 实现：默认是本地 hashing embedding；如果设置了 `EMBED_BASE_URL/EMBED_API_KEY/EMBED_MODEL`
  切到远端 embedding，相似度和判定会随之变化，`eval/run_eval.py` 会读到同一份环境变量。
