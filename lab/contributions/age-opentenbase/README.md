# OpenTenBase 上的 Apache AGE 双 DN 图查询

面向《Agent 时代的数据库》第 37 页 C 方向。将 Apache AGE 1.5.0 编译为 OpenTenBase 5.21.8 的原生扩展，在协调节点建图、建标签和查询。在独立的双 DN 图片段上执行原生 Cypher 单跳，再由 CN 按顶点业务键返回跨节点的有向两跳。

## 构建与安装

需要 x86-64 Linux、OpenTenBase 5.21.8 发行包、配套 CentOS 7 兼容库归档，以及 GCC、Make、Perl、Bison、Flex、M4、Patch、Curl 和 SHA-256 工具。集群脚本使用 127.0.0.1 的 26604、26606–26608、26616–26618、26626–26628 端口。选用这些端口空闲的专用实验环境。

从本目录执行。下列两个归档路径由使用者指定。CentOS 7 归档须包含集群脚本指定的 OCI 镜像层。实测使用的归档摘要如下。

| 归档 | SHA-256 |
| --- | --- |
| `opentenbase-5.21.8-i.x86_64.tar.gz` | `6b4fff1b092fa36ac22290b9be75dfa52367cef546f3c8a136d8cd95d76eb8df` |
| `centos-7.tar` | `6df87645b7a7df08a6c7ca79d34077af3a6e5daa2efdfe4e45f0a06aab30db69` |

```bash
export LABULT_OTB_PACKAGE=/absolute/path/opentenbase-5.21.8-i.x86_64.tar.gz
export LABULT_COMPAT_OCI=/absolute/path/centos-7.tar
export LABULT_RUNTIME="$(mktemp -d /tmp/otb-age-runtime.XXXXXXXX)"
./cluster.sh C init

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

## 验证

验证脚本用管理员账号准备新的实验数据库和图片段。

```bash
./demo/run.sh "$work/demo-results"
```

演示需要一个尚不存在的输出目录。各个 `*.log` 记录连接目标、SQL、返回行和退出码。 [演示参数](demo/README.md)

以下测试使用另一个新库，验证从 CN 调用 AGE 建图、建标签、通过 SQL 装载，以及原生 Cypher 执行计划和结果。

```bash
./cluster.sh C psql cn0001 -c 'CREATE DATABASE labult_age_native;'
./cluster.sh C psql cn0001 -d labult_age_native -a -f official-port/smoke.sql
```

可在刚建好的演示库中复跑独立验收的上限对照。此步骤向演示图加入测试边，使用本次演示的新库。

```bash
review_db=$(sed -n 's/^database=//p' "$work/demo-results/summary.log")
bash tests/replay-controls.sh "$review_db" "$work/controls"
./cluster.sh C stop
```

停机后保留日志和实验数据。 [设计与实测报告](REPORT.md)
