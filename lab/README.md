# OpenTenBase AI Memory 课堂实验

本实验通过 HTTP 服务把记忆写入和检索交给 OpenTenBase。写入支持 ADD、UPDATE、DELETE、NOOP，并记录操作历史。检索在当前用户范围内按向量相似度、类别权重和时间衰减排序。记忆表和审计表均按 `user_id` 分片。

## 环境与启动

实测环境为 OpenTenBase 5.21.8、pgvector 0.8.0、一个主 CN 和两个主 DN。需要可用的分片组 `default_group`、独立实验数据库以及安装了 `psycopg2-binary` 的 Python 环境。现有 Windows Docker 环境可运行 `start_lab.ps1`，脚本依赖两个已部署的数据库容器及一个将本目录挂载至 `/app` 的服务容器。

首次部署时，在本目录执行以下命令。将 `PGADMIN_DSN` 设置为通过主 CN 连接空白实验库的管理员连接串。初始化脚本执行一次即可。

```sh
psql "$PGADMIN_DSN" -X -v ON_ERROR_STOP=1 \
  -f sql/01_schema.sql -f sql/02_utils.sql \
  -f sql/03_concept_refinement.sql -f sql/memory_upsert.sql \
  -f sql/search_memories.sql -f sql/04_seed_memories.sql
python -m pip install psycopg2-binary
PGCONN='host=otb-node1 port=11003 dbname=lab user=memory_student' python -u mem_server.py
```

按实际环境调整 `PGCONN` 的地址和认证配置。浏览器访问 [实验页面](http://localhost:8090/)，也可以在 PowerShell 执行以下请求检查连通性并复现检索。

```powershell
Invoke-RestMethod http://localhost:8090/v1/ping
Invoke-RestMethod http://localhost:8090/v1/reset -Method Post -ContentType 'application/json' -Body '{"user_id":"alice"}'
Invoke-RestMethod http://localhost:8090/v2/memories/search -Method Post -ContentType 'application/json' -Body '{"user_id":"alice","query":"alice 平时吃什么","limit":3}'
```

`reset` 会清空指定实验用户的记忆和审计，并在用户为 Alice 时恢复两条教学种子。

## 运行验收

```powershell
docker exec -w /app otb-memory-service python -u verify_lab.py
```

在服务运行的环境中也可从本目录执行 `python -u verify_lab.py`。常规验收包含 31 项，会重置实验库中的 Alice 和 Bob。

2026 年 11 月 29 日，按上述 SQL 顺序在同一 OpenTenBase 集群新建独立数据库复验。启动指向新库的 HTTP 服务后，用同一数据库连接运行 `python -u verify_lab.py --fresh-install`。该模式会在重置前检查两条 Alice 种子，共 **32/32 项通过**。若服务监听其他端口，可用 `--base-url` 指定地址。 [终端结果](evidence/verification.txt) · [原始记录](evidence/verification.json)

| 讲义验收项 | 本项目实测覆盖 |
| --- | --- |
| Part 1 表结构与种子 | 两条 Alice 种子、256 维向量、SHARD 分布及分片键 |
| Part 2 检索 | 饮食、电影、Rust 查询的首条结果、排序与复合分数 |
| Part 3 四幕决策 | ADD → NOOP → DELETE → ADD，另测咖啡记忆的 UPDATE 及审计 |
| Part 4 HTTP 服务 | 数据库连通、普通账号、空输入及重复并发写入 |

上表对应自写脚本的覆盖范围。讲义中的官方 `checker.py --part 1-4` 尚未运行，官方兼容性仍待确认。

首次初始化会插入 Alice 的两条种子，`POST /v1/reset` 可以在演示后恢复它们。健康检查返回 `db_ok: true` 和 `backend: lab-opentenbase`，讲义示例的后端标识为 `lab-pg`。该字段的官方兼容性待核对。

## 实现与适用范围

- [写入 SQL](sql/memory_upsert.sql)优先处理已知矛盾，再按相似度阈值判断 NOOP、UPDATE 或 ADD。矛盾旧事实的删除和新事实写入在同一事务中完成。
- [检索 SQL](sql/search_memories.sql)将余弦相似度乘以类别权重和指数时间衰减。教学向量使用确定性的词法哈希及主题特征，实测结论限于实验用例。
- [HTTP 服务](mem_server.py)为本机教学环境设计。请求方提供 `user_id`，数据库 RLS 根据会话变量过滤结果。部署到开放环境需要应用层身份认证；同用户写入串行化在当前主 CN 上验证。
- 十万用户负载、原始延迟样本与署名报告见[A 方向基准](contributions/distributed-memory/README.md)。
