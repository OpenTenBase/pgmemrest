# 双 DN 两跳演示

运行前，在正在运行的 OpenTenBase C 集群中安装兼容的 Apache AGE 1.5.0 扩展文件。脚本使用管理员连接，在 CN 创建新的实验库，然后分别连接两个 DN 写入本地读测试夹具。每次运行保留生成的数据库和日志，便于查询和排错。 [双跳接口](../distribution/two-hop.sql) · [AGE 上游 PG11/v1.5.0-rc0](https://github.com/apache/age/tree/PG11/v1.5.0-rc0)

从项目目录运行。

```bash
./demo/run.sh
```

省略参数时，日志写入 `TMPDIR`（默认为 `/tmp`）下的独立目录。传入参数时，其父目录须已存在，指定的日志目录由脚本新建。 `summary.log` 记录数据库名、执行阶段和退出码，各阶段日志记录具体命令、SQL 和原始输出。

| 设置 | 默认值 |
| --- | --- |
| `LABULT_RUNTIME` | `/tmp/labult-otb-$(id -u)` |
| `AGE_DEMO_PSQL` | `$LABULT_RUNTIME/C/binpkg/bin/psql` |
| `AGE_DEMO_USER` / `AGE_DEMO_MAINTENANCE_DB` | `opentenbase` / `postgres` |
| `AGE_DEMO_CN_NAME` / `AGE_DEMO_CN_HOST` / `AGE_DEMO_CN_PORT` | `cn0001` / `127.0.0.1` / `26606` |
| `AGE_DEMO_DN1_NAME` / `AGE_DEMO_DN1_HOST` / `AGE_DEMO_DN1_PORT` | `dn0001` / `127.0.0.1` / `26607` |
| `AGE_DEMO_DN2_NAME` / `AGE_DEMO_DN2_HOST` / `AGE_DEMO_DN2_PORT` | `dn0002` / `127.0.0.1` / `26608` |

自定义客户端须支持 psql 10 的 `\if` 和 `\gset`，并可通过 libpq 的密码文件完成非交互认证。

## 验收

1. 每个 DN 的 AGE 目录中只有自己负责的演示图，CN 上两个图的 schema 都不存在。两片均用 Apache AGE 的 `MATCH` 验证完整的本地有向边行集。从 `start` 出发的本地两跳查询在两个 DN 上均为零行。
2. DN1 有两条由 `start` 指向 `bridge` 的边，DN2 有两条由 `bridge` 出发的边。CN 返回四种组合并核对两个实际 DN 名。两个 `bridge` 的局部 `graphid` 不同，DN2 中同号的 `bridge-extra` 及其出边充当对照。
3. CN 用不存在的起点和有第一跳的 `stranded` 各查一次，两个结果均为零行。故意请求同一 DN、非法起点、CN 节点和缺少的图，逐次核对预期 SQLSTATE。缺右图的用例以不存在的起点发起，检验空的第一跳结果仍触发右图校验。
4. 两个 DN 分别登记含 257 条匹配边的独立夹具。先用原生 `MATCH` 核对边数，再从 CN 分别使第一跳和第二跳超限，确认两个查询均报 `54000`。

夹具在 DN 管理员会话中通过 `allow_dml_on_datanode` 登记本地图及其标签关系，写入原生 `graphid` 和 `agtype` 值。标签目录和关系的结构沿用上游 AGE 1.5.0，夹具以显式 ID 构造按指定标签读取的演示数据。 [AGE 上游源码](https://github.com/apache/age/tree/PG11/v1.5.0-rc0)
