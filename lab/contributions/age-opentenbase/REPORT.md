# 设计说明

## AGE 适配

四个补丁使用 OpenTenBase 的 PGXS 和服务端接口构建 Apache AGE 1.5.0。协调节点将建图和建标签的 DDL 分发到 DN。命名标签查询在计划中携带标签名和编号，避免数据节点用协调节点本地的图目录 OID 解码。 [兼容补丁及能力范围](official-port/README.md)

## 跨片路径

同一实体在各图片段使用一致的业务键。协调节点每跳将当前路径末端的键发到各 DN，各 DN 使用原生 Cypher 搜索出边，协调节点再拼接路径。`search_paths` 从当前节点平面的目录发现 DN，并返回有序顶点键、边键和实际数据节点。每条边的身份是所在节点和边键。 [SQL 接口](distribution/README.md)

搜索工作量随实际跳数和数据节点数增长。每跳顺序查询各 DN，每个 DN 只收到本轮需要查找的键。部分路径保存在协调节点。接口设置了跳数、待扩展顶点数、单 DN 命中数和部分路径数上限。超限时返回错误，调用方可以缩小查询范围。

## pgmemrest 接入边界

pgmemrest 的线上记忆服务把数据库操作放在 PostgREST RPC 层。图查询同样放在数据库侧，结果使用可序列化的 SQL 数组。当前经 OpenTenBase 的 `EXECUTE DIRECT` 读取远端片段，需要相应的数据库权限。该接口供受控数据库会话使用。将图搜索纳入 Web 服务前，需要独立设计服务角色权限和 `user_id` 隔离。 [上游 PostgREST 使用说明](https://github.com/OpenTenBase/pgmemrest/blob/ad873e30c254b3d8d8212da924f2e06dd9f823b7/openclaw_plugin/README.md)

部署、查询示例和验证入口见 [README](README.md)。
