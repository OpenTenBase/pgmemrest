\set ON_ERROR_STOP on
CREATE EXTENSION IF NOT EXISTS vector;
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname='memory_student') THEN
    CREATE ROLE memory_student LOGIN;
  END IF;
END $$;
CREATE TABLE IF NOT EXISTS memories (
 id text NOT NULL DEFAULT md5(random()::text || clock_timestamp()::text),
 user_id text NOT NULL, memory text NOT NULL,
 categories text NOT NULL DEFAULT 'semantic' CHECK (categories IN ('semantic','episodic','procedural')),
 embedding vector(256) NOT NULL, created_at timestamptz NOT NULL DEFAULT now(),
 updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY(user_id,id)
) DISTRIBUTE BY SHARD(user_id) TO GROUP default_group;
CREATE TABLE IF NOT EXISTS memory_history (
 id text NOT NULL DEFAULT md5(random()::text || clock_timestamp()::text),
 memory_id text, user_id text NOT NULL,
 operation text NOT NULL CHECK(operation IN ('ADD','UPDATE','DELETE','NOOP')),
 old_value text, new_value text, occurred_at timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(user_id,id)
) DISTRIBUTE BY SHARD(user_id) TO GROUP default_group;
CREATE TABLE IF NOT EXISTS memory_contradictions (a text,b text) DISTRIBUTE BY REPLICATION TO GROUP default_group;
INSERT INTO memory_contradictions VALUES
 ('素食','鸡胸肉'),('素食','吃肉'),('素食','牛肉'),('素食','排骨'),
 ('暗色模式','浅色模式'),('住在上海','住在北京'),('喝咖啡','戒咖啡');
CREATE TABLE IF NOT EXISTS memory_concepts (phrase text,concept text) DISTRIBUTE BY REPLICATION TO GROUP default_group;
INSERT INTO memory_concepts VALUES
 ('素食','diet'),('吃肉','diet'),('鸡胸肉','diet'),('豆腐','diet'),('蔬菜','diet'),
 ('科幻','movie'),('电影','movie'),('惊悚','movie'),('rust','coding'),('编程','coding'),
 ('代码','coding'),('咖啡','coffee');
ALTER TABLE memories ENABLE ROW LEVEL SECURITY;
ALTER TABLE memory_history ENABLE ROW LEVEL SECURITY;
CREATE POLICY user_isolation ON memories FOR ALL TO memory_student
 USING (user_id=current_setting('app.user_id',true))
 WITH CHECK (user_id=current_setting('app.user_id',true));
CREATE POLICY history_isolation ON memory_history FOR ALL TO memory_student
 USING (user_id=current_setting('app.user_id',true))
 WITH CHECK (user_id=current_setting('app.user_id',true));
GRANT USAGE ON SCHEMA public TO memory_student;
GRANT SELECT,INSERT,UPDATE,DELETE ON memories,memory_history TO memory_student;
GRANT SELECT ON memory_contradictions,memory_concepts TO memory_student;
