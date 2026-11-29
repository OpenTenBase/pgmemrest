# 跨 DN 图查询接口

`age_hops.two_hop` 接受两个明确的 DN 和图片段名，用于已知边落点的两跳查询。`age_hops.search_paths` 根据当前协调节点的节点目录发现本节点平面的所有 DN，按跳数逐轮搜索同名图片段。

## 安装

在专用数据库的协调节点安装 Apache AGE，并依次执行下列 SQL 文件。各 DN 需要同一版扩展和兼容补丁。实验环境中，协调节点把扩展和函数定义分发到各 DN。

```sql
CREATE EXTENSION IF NOT EXISTS age;
\i distribution/two-hop.sql
\i distribution/search-paths.sql
```

## 查询

管理员先在每个 DN 准备同名图，即使某个片段暂时没有边。每片使用 `:Vertex` 和有向 `[:LINK]`。顶点和边的 `key` 长 1–64 字符，允许 ASCII 字母、数字、下划线、连字符。顶点和边各自的键在同一片内唯一。同一个跨片顶点使用相同的业务键。

```sql
BEGIN READ ONLY;
SELECT vertex_keys, edge_keys, data_nodes
FROM age_hops.search_paths('age_demo_cluster', 'start', 3)
ORDER BY vertex_keys, edge_keys, data_nodes;
COMMIT;
```

请求 1–6 跳，并返回恰好该长度的结果。`vertex_keys` 按访问顺序列出每个顶点。`edge_keys` 与 `data_nodes` 的同一位置给出一条边及其实际所在 DN。一条路径可以回到先前的顶点或 DN。同一条物理边由节点名和边键标识，在一条路径中只使用一次。大小写参与比较。

从多个起点批量查询时，可在 CN 的 `FROM` 子句中用 `CROSS JOIN LATERAL`。OpenTenBase 5.21.8 的规划器会拒绝部分在相关子查询中调用 CN 函数的写法。

## 执行与边界

每轮由 CN 提取当前路径末端的不同顶点键，分别向所有 DN 发送一次本地原生 `MATCH`，然后按业务键拼接边。若没有可继续扩展的路径，返回零行。函数核对实际节点身份和节点平面。发现缺图、节点查询失败、命中行的键无效或本次单 DN 返回批次内的边键重复时，整个请求报错。

每轮至多扩展 256 个不同顶点键，每个 DN 至多返回 256 条命中，每轮最多保留 4,096 条部分路径。达到上限后的第一条额外命中触发 `54000`。这些上限约束传回和保留的数据量，实际运行时长还取决于 DN 数量、图大小和本地扫描计划。

接口面向只读、静态图片段，适合从已知起点追踪少量关系。函数以调用者权限执行，要求数据库角色有权执行 OpenTenBase 的 `EXECUTE DIRECT`。本版本的普通应用角色即使获得函数执行权限，仍会收到 `42501`。

自动迁移或重平衡图片段、跨片写入和有并发写入时的一致快照属于后续的系统能力。 [查询实现](search-paths.sql) · [两跳接口](two-hop.sql) · [OpenTenBase 权限检查](https://github.com/OpenTenBase/OpenTenBase/blob/ac54d240f/src/backend/parser/gram.y#L13319-L13331)
