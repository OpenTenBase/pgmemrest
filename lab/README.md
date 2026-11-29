# AI Agent 记忆实验交付

验收入口：http://localhost:8090 。健康检查：http://localhost:8090/v1/ping 。

环境：原 OpenTenBase 5.21.8 双节点主备集群，8 组件；独立 lab 库，vector 0.8.0。课程5的 postgres/hw5 数据保留。HTTP 服务容器 otb-memory-service，端口只发布到本机 127.0.0.1:8090。

## 快速验收

1. 在页面点“重置并运行四幕”，应依次 ADD、NOOP、DELETE、ADD。
2. 点“测试咖啡合并”，应 ADD、UPDATE；查看记忆，拿铁与手冲合并成一条。
3. 分别搜“alice 平时吃什么”“alice 喜欢看什么电影”“alice 在学什么”，第一条分别为饮食、电影、Rust。
4. 看操作审计，含 ADD/NOOP/DELETE/UPDATE；DELETE 保留被删的素食旧事实。
5. 用户切 bob，查看记忆为空。RLS 在普通数据库角色下还验证了不带 WHERE 的 SELECT 与跨用户 INSERT。

完整自动复验（会重置本实验 Alice/Bob 数据）：

```powershell
docker exec otb-memory-service python -u verify_lab.py
```

## 实现与证据

- sql/01_schema.sql：SHARD(user_id) 记忆与审计表、规则表、普通角色、RLS。
- sql/02_utils.sql：否定判断、词汇/概念相似度、分类、教学向量。
- sql/memory_upsert.sql：优先排除矛盾，再按 .95/.80 阈值 NOOP/UPDATE/ADD；删除旧事实与写入新事实同事务；保留审计。
- sql/search_memories.sql：余弦 × 类型权重 × exp(-.01 × 天数)，按得分降序返回 JSONB。
- mem_server.py：HTTP → 本地 embedding → SQL 函数 → 分片表；每次事务设置用户上下文，同用户写入串行化。
- evidence/verification.txt 与 verification.json：31 项独立检查及实际输出。


讲义 checkpoints：幕2是重复信息，幕3虽相关但与“素食”矛盾，矛盾优先 DELETE；四幕后素食旧记忆不应存在；若全量 ADD，旧状态与新状态会共存。检索第一名受余弦、semantic .6 / episodic .3 / procedural .1、新近度共同决定，旧种子会衰减。同一 user_id 由分片键路由，用户之间分散到不同 DN。

## 配套限制

讲义链接的 pgmemrest main 压缩包中仅有 SQLite 参考服务与插件，没有 lab/ 模板及官方 checker.py；因此本项目自行按公开讲义实现，verify_lab.py 是独立检查，不能称为官方28项通过。参考实现为 OpenTenBase/pgmemrest。

Embedding 是可复现的本地词法哈希 + 主题特征，覆盖讲义三类查询，不是预训练通用语义模型。UPDATE 时由同算法 SQL 函数重新生成合并文本向量，已验证 SQL/Python 一致。

服务仅用于本机实验。user_id 是调用方声明的用户上下文，不是已认证身份；HTTP 无鉴权，因此不能据此声称抵御恶意客户端冒充 Alice。RLS 能约束普通角色当前上下文，不能限制数据库超级用户或角色自己改上下文。未对外发布。A 方向十万用户检索基准见 contributions/distributed-memory。

## 重启

运行 start_lab.ps1。首次部署 SQL 已完成，重启无需重新初始化表或规则。服务容器数据由本目录挂载，数据库数据沿用原集群持久卷。
