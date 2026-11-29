# Apache AGE 在 OpenTenBase 双 DN 集群上的适配

《Agent 时代的数据库》第 37 页要求将 Apache AGE 适配到 OpenTenBase 分布式架构。本项目基于 Apache AGE `PG11/v1.5.0-rc0` 和 OpenTenBase 5.21.8 公开源码完成兼容补丁，并为分置在两个 DN 上的图数据实现定长有向两跳查询。

## 方法

1. **构建接口。** 使用 OpenTenBase 自带的 PGXS 和服务端头文件，适配系统目录头、元组槽、解析器钩子和查询树等接口。构建脚本固定 AGE 上游归档，用临时源码目录打补丁并将扩展文件安装到 PGXS 暂存目录。 [构建入口](official-port/build.sh) · [OpenTenBase 源码](https://github.com/OpenTenBase/OpenTenBase/tree/ac54d240f) · [Apache AGE 源码](https://github.com/apache/age/tree/PG11/v1.5.0-rc0)
2. **CN 原生建图与读。** 从协调节点调用 AGE 的建图和建标签函数。兼容层生成 OpenTenBase 可转发的 DDL，由 CN 注册序列并创建复制布局的标签表。查询显式命名的标签时，解析器把已知标签名编入计划，再以行内的标签编号校验，避免 DN 使用 CN 本地的图目录 OID 解码。 [图和标签 DDL](official-port/native-ddl.patch) · [标签投影](official-port/named-labels.patch)
3. **两个 DN 分担图读取。** 每个 DN 持有本地 AGE 图，使用自己的 `graphid` 和标签表。在 CN 调用 `age_hops.two_hop`，通过 `EXECUTE DIRECT` 先让左 DN 执行固定 Cypher 单跳，再将命中的中点键发给右 DN 执行第二跳。两个请求返回实际节点名和三列业务键。CN 核对节点身份，按中点键等值连接每个边组合。 [接口 SQL](distribution/two-hop.sql)

## 接口范围

两片均使用 `:Vertex` 顶点和有向 `[:LINK]` 边。各自的 `key` 是 1–64 个 ASCII 字母、数字、连字符或下划线。顶点键在各片内唯一，同一业务实体在两个 DN 采用相同键。每片至多返回 256 条命中，超出即报错，避免用截断的边集计算结果。同一路径上的不同边组合各返回一行。

分片演示由管理员在专用实验数据库直连 DN，准备本地标记表和 AGE 目录项，再用真实 `MATCH` 验证图数据。查询以调用者权限执行，面向静态图或读期间停止写入的图。当前接口接受两个显式 DN 和固定两跳。分片目录自动维护、跨片写入、任意 Cypher 查询分发及并发写入下的跨片一致快照属于当前范围之外。 [数据准备](demo/fragment.sql) · [运行说明](README.md)

## 双 DN 实测

在新建的 GTM、CN、DN1、DN2 环境构建并安装扩展。GTM 监听 26604，CN、DN1、DN2 分别监听 26606、26607、26608。三个数据库节点使用相同的 OpenTenBase 提交 `ac54d240f`。编译、安装、原生测试和跨节点演示均退出 0。 [复跑命令](README.md)

| 测试 | 实际结果 |
| --- | --- |
| CN 原生建图与查询 | `CREATE EXTENSION age` 装载 1.5.0，`RETURN 1 + 2` 返回 3。创建两个标签并装载两点一边，原生 Cypher 返回 `Ridge → Lake`、长度 7。两台 DN 均读到同一条 `Trail` 记录，本轮原生计划选择 `dn0002`。 |
| 独立分片 | DN1 的原生 `MATCH` 返回 5 条边，DN2 返回 3 条边。单独在任一 DN 上查从 `start` 出发的两跳，均为零行。CN 没有两个演示图的 schema。 |
| CN 跨 DN 两跳 | 在只读事务返回 4 条路径，均经过 `bridge`，每条路径报告 `dn0001`、`dn0002`。不存在的起点及只有第一跳的起点均返回零行。 |
| 参数和上限 | 重复节点和非法起点返回 `22023`，把 CN 当作 DN 返回 `42704`，缺图返回 `3F000`。左片和右片各测一次 257 条匹配边，均返回 `54000`。 |
| 原生功能边界 | 写入 Cypher、CN 无标签实体投影和变长关系各返回 `0A000`。 |

[原生测试 SQL](official-port/smoke.sql) · [18 阶段演示](demo/run.sh)

### 路径计算

DN1 有两条 `start → bridge` 的边，DN2 有两条从 `bridge` 出发的边。按 `bridge` 连接，路径数为 2 × 2 = 4，终点 `finish_a`、`finish_b` 各出现两次。两个 DN 上 `bridge` 的局部 `graphid` 不同。DN2 上的 `bridge-extra` 与 DN1 的 `bridge` 共享局部 ID，业务键不同，出边未进入结果。 [种子数据](demo/left.sql) · [对照数据](demo/right.sql) · [精确结果断言](demo/verify-cn.sql)

独立验收从干净目录重编译并复跑。额外对照两片各取 256 条有效边，CN 返回 256 × 256 = 65,536 个不同的边组合。检查逐条对上边键、端点键和实际 DN。两组业务键长 64 字节，改变起点大小写后返回零行。 [左片输入](tests/limit-left.sql) · [右片输入](tests/limit-right.sql) · [上限断言](tests/limit-cn.sql)

## 结论

OpenTenBase 5.21.8 可运行本次适配的 Apache AGE 原生扩展。实测覆盖从 CN 建图及读取复制标签，以及从真实双 DN 读取分置图边后完成两跳连接。本次交付将分布式查询限定在静态图片段、显式 DN 和固定有向两跳，使用独立的 SQL 入口。
