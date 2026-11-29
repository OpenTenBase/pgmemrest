# 三 DN 有向路径演示

使用专用 OpenTenBase C 实验集群。依照构建说明安装 Apache AGE 1.5.0 扩展，在新运行目录初始化集群时启用第三个 DN。三 DN 与双 DN 配置共用 CN、GTM 及前两个 DN 的端口。 [构建与安装](../../README.md)

```bash
export LABULT_RUNTIME="$(mktemp -d /tmp/otb-age-three-dn.XXXXXXXX)"
LABULT_C_DN_COUNT=3 ./cluster.sh C init
```

安装 AGE 扩展文件后，从交付包根目录运行演示。工作区的等价入口为 `./C/demo/multi-dn/run.sh`。

```bash
./demo/multi-dn/run.sh
```

脚本以集群管理员身份新建实验库，在各 DN 直接装载测试图片段，并在 CN 的只读事务调用 `age_hops.search_paths`。每次运行保留实验库和日志。可传入一个尚不存在、父目录已创建的日志目录。省略时，脚本在 `TMPDIR`（默认为 `/tmp`）下创建目录。`summary.log` 记录数据库名、执行阶段和最终退出码，各阶段日志保留命令、SQL、实际输出和退出码。 [路径接口](../../distribution/search-paths.sql)

| 节点 | 默认连接 | 环境变量 |
| --- | --- | --- |
| CN | `cn0001`，`127.0.0.1:26606` | `AGE_DEMO_CN_NAME`、`AGE_DEMO_CN_HOST`、`AGE_DEMO_CN_PORT` |
| DN1 | `dn0001`，`127.0.0.1:26607` | `AGE_DEMO_DN1_NAME`、`AGE_DEMO_DN1_HOST`、`AGE_DEMO_DN1_PORT` |
| DN2 | `dn0002`，`127.0.0.1:26608` | `AGE_DEMO_DN2_NAME`、`AGE_DEMO_DN2_HOST`、`AGE_DEMO_DN2_PORT` |
| DN3 | `dn0003`，`127.0.0.1:26609` | `AGE_DEMO_DN3_NAME`、`AGE_DEMO_DN3_HOST`、`AGE_DEMO_DN3_PORT` |

`AGE_DEMO_USER` 和 `AGE_DEMO_MAINTENANCE_DB` 默认为 `opentenbase` 和 `postgres`。可以用 `AGE_DEMO_PSQL` 指定支持 `\if` 和 `\gset` 的 psql，使用 libpq 密码文件完成非交互认证。默认客户端为 `$LABULT_RUNTIME/C/binpkg/bin/psql`，默认运行目录为 `/tmp/labult-otb-$(id -u)`。

## 验收内容

1. 记录各节点报告的实际名称、`node_id`、OpenTenBase 版本、端口和 CN 当前平面的三个 DN。分别运行 AGE 原生 Cypher 核对同名 `age_demo_cluster` 图片段的完整有向边集合，并记录各片的局部 `graphid`。CN 目录中没有这些图及其命名空间，从 `start` 出发的原生本地两跳在每个 DN 返回零行。
2. 从 `start` 查恰好三跳，得到两条经过 `start → bridge → relay → finish` 的不同边路径，节点序列为 DN1、DN2、DN3。同名边 `shared` 位于不同 DN，可同时出现在一条路径。查四跳返回 DN1 和 `start`。五跳允许沿另一条边再次到达 `bridge`。从 `start` 查六跳返回零行，从 `long_start` 查六跳得到独立的完整路径。
3. `bridge`、`Bridge` 和 `bridge-extra` 提供有向边、大小写和局部 ID 对照。`stranded` 只有第一跳，`absent` 无匹配；验收逐项核对完整行集。
4. `age_demo_partial` 仅在 DN1 和 DN2 准备。DN1 的原生查询证明存在符合条件的一跳，CN 查询遇到 DN3 缺图时返回 `3F000`，输出零条路径。用不存在的起点再次检查缺图。请求零跳和七跳均返回 `22023`。

测试片段沿用双 DN 演示的本地 AGE 标签表结构，在独立实验库中写入显式的 `graphid` 和 `agtype`。 [本地图片段 SQL](../fragment.sql) · [AGE 1.5.0 官方源码](https://github.com/apache/age/tree/PG11/v1.5.0-rc0)
