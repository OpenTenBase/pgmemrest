# 九 DN 有向路径演示

用新的运行目录初始化九 DN 集群并安装 Apache AGE 1.5.0 扩展文件。C 集群各规模配置共用首批端口，同时只能启动一套。 [构建与安装](../../README.md)

```bash
export LABULT_RUNTIME="$(mktemp -d /tmp/otb-age-nine-dn.XXXXXXXX)"
LABULT_C_DN_COUNT=9 ./cluster.sh C init
```

安装扩展文件后，从交付包根目录或工作区的 `C/` 目录执行。工作区根目录的入口为 `./C/demo/scale/run.sh`。

```bash
./demo/scale/run.sh
```

脚本按 CN 目录中的当前平面核对 `dn0001` 至 `dn0009` 和 SQL 端口 26607 至 26615。每次创建独立实验库，九个 DN 均登记同名 `age_demo_scale` 图片段。DN1 至 DN3 为空，DN4 至 DN9 各保存 `v0 → v1 → v2 → v3 → v4 → v5 → v6` 中的一段。六段复用相同的局部顶点 `graphid` 和边键 `e`。各 DN 用直接连接和原生 Cypher 核对本地边行数及端点，通过标签表核对局部顶点 ID。 [本地图片段 SQL](../fragment.sql)

CN 在只读事务内从 `v0` 查询恰好六跳，从 `v5` 查询恰好一跳。两个查询均须返回唯一一行，逐个核对顶点键、边键及实际 DN 名。六跳节点顺序为 DN4 至 DN9，一跳只经过 DN9。 [路径接口](../../distribution/search-paths.sql)

可选参数指定一个尚不存在的日志目录，父目录须已创建。省略参数时，脚本在 `TMPDIR`（默认为 `/tmp`）下创建新目录。`summary.log` 记录实验库名、执行阶段和最终退出码，各阶段日志保留命令、SQL、原始输出及退出码。演示保留实验库和日志供复查。
