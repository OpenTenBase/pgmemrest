# OpenTenBase 上的 Apache AGE 图查询

将 Apache AGE 1.5.0 适配为 OpenTenBase 5.21.8 的原生扩展，提供从实体键出发查找关系的数据库接口。`age_hops.two_hop` 查询指定的两个图片段，`age_hops.search_paths` 自动发现当前节点平面的 DN，返回指定长度的跨片有向路径。

## 构建与安装

需要 x86-64 Linux、OpenTenBase 5.21.8 发行包、配套 CentOS 7 兼容库归档，以及 GCC、Make、Perl、Bison、Flex、M4、Patch、Curl 和 SHA-256 工具。集群脚本默认启动两个 DN，`LABULT_C_DN_COUNT` 可在初始化时指定 2–9 个。GTM 和 CN 使用 26604、26606，DN 从 26607 起，连接池和转发分别在各 SQL 端口上加 10 和 20。

从本目录执行。下列两个归档路径由使用者指定。CentOS 7 归档须包含集群脚本指定的 OCI 镜像层。实测使用的归档摘要如下。

| 归档 | SHA-256 |
| --- | --- |
| `opentenbase-5.21.8-i.x86_64.tar.gz` | `6b4fff1b092fa36ac22290b9be75dfa52367cef546f3c8a136d8cd95d76eb8df` |
| `centos-7.tar` | `6df87645b7a7df08a6c7ca79d34077af3a6e5daa2efdfe4e45f0a06aab30db69` |

```bash
export LABULT_OTB_PACKAGE=/absolute/path/opentenbase-5.21.8-i.x86_64.tar.gz
export LABULT_COMPAT_OCI=/absolute/path/centos-7.tar
export LABULT_RUNTIME="$(mktemp -d /tmp/otb-age-runtime.XXXXXXXX)"
LABULT_C_DN_COUNT=3 ./cluster.sh C init

work="$(mktemp -d /tmp/otb-age-build.XXXXXXXX)"
archive="$work/apache-age-pg11-v1.5.0-rc0.tar.gz"
curl --fail --location --silent --show-error \
  'https://codeload.github.com/apache/age/tar.gz/refs/tags/PG11/v1.5.0-rc0' \
  --output "$archive"
runtime="$LABULT_RUNTIME/C"
export LD_LIBRARY_PATH="$runtime/binpkg/lib:$runtime/compat/usr/lib64${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
./official-port/build.sh "$archive" "$runtime/binpkg/bin/pg_config" "$work/stage"
./install-runtime.sh "$work/stage"
```

`build.sh` 核对官方源码归档的 SHA-256，并在临时目录应用适配补丁。安装脚本将 PGXS 暂存产物安装到当次 C 实验环境。官方源码保留 Apache License 2.0 与原有版权声明。 [Apache AGE 源码](https://github.com/apache/age/tree/PG11/v1.5.0-rc0) · [OpenTenBase 源码](https://github.com/OpenTenBase/OpenTenBase/tree/ac54d240f) · [Apache 许可证](LICENSE) · [版权声明](NOTICE)

## 用法

在 CN 安装查询函数后，从同名的图片段按业务键搜索。下例查找从 `start` 出发的恰好三跳路径。 [安装 SQL、数据约定与权限](distribution/README.md)

```sql
SELECT vertex_keys, edge_keys, data_nodes
FROM age_hops.search_paths('age_demo_cluster', 'start', 3);
```

## 与 pgmemrest 的关系

pgmemrest 的 Python 服务通过 PostgREST 的 `search_memories` RPC 做向量召回。本贡献提供 OpenTenBase 数据库层的图关系查询，可按已知实体键补充关联上下文。`search_paths` 返回普通 SQL 数组。当前 OpenTenBase 的跨节点转发需要有 `EXECUTE DIRECT` 权限的角色，因此此入口面向受控的数据库会话。 [pgmemrest 服务实现](https://github.com/OpenTenBase/pgmemrest/blob/ad873e30c254b3d8d8212da924f2e06dd9f823b7/openclaw_plugin/docker/mem_server.py) · [设计说明](REPORT.md)

## 测试

每条演示命令创建独立测试库。启动相应数量的 DN 后，选择一个尚不存在的输出目录。

| 拓扑 | 复跑入口 | 覆盖能力 |
| --- | --- | --- |
| 双 DN | `./demo/run.sh "$work/two-dn"` | 兼容的两跳接口、错误和边数上限 |
| 三 DN | `./demo/multi-dn/run.sh "$work/three-dn"` | 自动发现、跨三片、回到先前节点及错误边界 |
| 九 DN | `./demo/scale/run.sh "$work/nine-dn"` | 自动发现与跨六个不同片段的六跳 |

三 DN 环境还可运行 `bash tests/search-paths/run.sh . "$work/path-bounds"`，覆盖路径上限、待扩展键上限和边键冲突。运行结束后用 `./cluster.sh C stop` 停机。 [原生测试](official-port/README.md) · [三 DN 演示](demo/multi-dn/README.md) · [九 DN 演示](demo/scale/README.md)

已在 OpenTenBase 5.21.8 的三 DN 和九 DN 实例验证跨片查询。九 DN 用例返回一条跨六个不同 DN 的路径。双 DN 两跳接口也通过回归测试。
