# Apache AGE 的 OpenTenBase 适配

源代码使用 Apache AGE `PG11/v1.5.0-rc0`，扩展版本为 `1.5.0`。实测宿主为 OpenTenBase 5.21.8，`pg_config --version` 报告 PostgreSQL 10.0、提交 `ac54d240f`。归档 SHA-256 为 `7c791c43bfef9c44187239812b3962e7a0e5a95ca98ead4855f103e89e41a512`。 [Apache AGE 官方归档](https://codeload.github.com/apache/age/tar.gz/refs/tags/PG11/v1.5.0-rc0) · [OpenTenBase 官方源码](https://github.com/OpenTenBase/OpenTenBase/tree/ac54d240f)

## 构建与暂存

环境需要 C 编译器、GNU Make、Perl、patch、Flex、Bison、M4，以及目标服务器的 `pg_config` 和 PGXS 头文件。运行下列命令时，将归档与 `pg_config` 路径替换为本机路径。

```bash
stage="$(mktemp -d)"
./official-port/build.sh /path/to/age-pg11.tar.gz /path/to/bin/pg_config "$stage"
```

脚本校验归档并在新目录编译。PGXS 暂存目录包含 `age.so`、`age.control` 和 `age--1.5.0.sql`，路径分别对应目标 `pg_config --pkglibdir` 和 `pg_config --sharedir/extension`。协调节点与数据节点的运行时都需要这三份文件。

## 运行验证

从交付目录执行。测试会在 C 实例的专用数据库中创建扩展、图 `official_smoke`、两顶点和一条边。 [环境准备](../README.md)

```bash
./cluster.sh C psql cn0001 -c 'CREATE DATABASE labult_age_native;'
./cluster.sh C psql cn0001 -d labult_age_native -a -f official-port/smoke.sql
```

协调节点上的 `MATCH` 返回一条从 Ridge 到 Lake、长度为 7 的 Trail。测试打印两台数据节点上的边数据、原生计划中的执行节点及顶点和边的值，并校验反方向结果为空。计划使用 Cypher 查询内的 `EXPLAIN`。已有图的只读复查可运行 `read-smoke.sql`。负例由 `unsupported-smoke.sql` 验证。

## 实现范围

OpenTenBase 的 PGXS 接口用于编译和加载官方 AGE。协调节点的建图与建标通过 SPI 执行合法 DDL，由 OpenTenBase 转发到数据节点并在 GTM 注册序列。标签表在该示例中采用复制分布。标签的 `id` 默认表达式使用创建时分配的标签编号与原生序列。

AGE 在协调节点将命名标签的 Cypher 翻译为 SQL。计划按行核对 graphid 中的标签编号，用相应标签名构造数据节点返回的 `agtype` 顶点和边，避免依赖协调节点本地对象 OID。SQL 列定义为远程投影提供列名。

该入口覆盖显式命名标签的定长 `MATCH`、`RETURN`、属性投影及简单过滤。数据通过标签表的 SQL `INSERT` 写入。Cypher 写子句、CSV 图导入、图生成和变长关系返回 `0A000`。协调节点对无显式标签的实体投影，以及 AGE 图改名、图删除或标签删除，也返回 `0A000`。对照与复跑使用专用数据库。
