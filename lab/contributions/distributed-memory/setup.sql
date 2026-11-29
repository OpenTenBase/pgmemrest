\set ON_ERROR_STOP on

DROP TABLE IF EXISTS public.memory_bench_shard_:run_id;
DROP TABLE IF EXISTS public.memory_bench_single_:run_id;

CREATE TABLE public.memory_bench_single_:run_id (
 id text NOT NULL,
 user_id text NOT NULL,
 memory text NOT NULL,
 embedding vector(256) NOT NULL,
 slot integer NOT NULL
) DISTRIBUTE BY REPLICATION TO GROUP default_group;

CREATE TABLE public.memory_bench_shard_:run_id (
 id text NOT NULL,
 user_id text NOT NULL,
 memory text NOT NULL,
 embedding vector(256) NOT NULL,
 slot integer NOT NULL,
 PRIMARY KEY(user_id,id)
) DISTRIBUTE BY SHARD(user_id) TO GROUP default_group;

WITH slot_vectors AS (
 SELECT slot, memory_embedding('memory fact topic '||slot::text) AS embedding
 FROM generate_series(1,5) AS slot
), users AS (
 SELECT 'user-'||lpad(user_number::text,6,'0') AS user_id
 FROM generate_series(1,100000) AS user_number
)
INSERT INTO public.memory_bench_single_:run_id(id,user_id,memory,embedding,slot)
SELECT md5(users.user_id||':'||slot_vectors.slot::text),
       users.user_id,
       users.user_id||' memory fact topic '||slot_vectors.slot::text,
       slot_vectors.embedding,
       slot_vectors.slot
FROM users CROSS JOIN slot_vectors;

WITH slot_vectors AS (
 SELECT slot, memory_embedding('memory fact topic '||slot::text) AS embedding
 FROM generate_series(1,5) AS slot
), hot_memory AS (
 SELECT memory_number,((memory_number-1)%5)+1 AS slot
 FROM generate_series(1,50000) AS memory_number
)
INSERT INTO public.memory_bench_single_:run_id(id,user_id,memory,embedding,slot)
SELECT md5('user-000001:hot:'||hot_memory.memory_number::text),
       'user-000001',
       'user-000001 high-volume memory '||hot_memory.memory_number::text,
       slot_vectors.embedding,
       hot_memory.slot
FROM hot_memory JOIN slot_vectors USING(slot);

INSERT INTO public.memory_bench_shard_:run_id(id,user_id,memory,embedding,slot)
SELECT id,user_id,memory,embedding,slot
FROM public.memory_bench_single_:run_id;

CREATE INDEX memory_bench_single_user_:run_id
 ON public.memory_bench_single_:run_id(user_id);
CREATE INDEX memory_bench_shard_user_:run_id
 ON public.memory_bench_shard_:run_id(user_id);

GRANT SELECT ON public.memory_bench_single_:run_id TO memory_student;
GRANT SELECT ON public.memory_bench_shard_:run_id TO memory_student;

ANALYZE public.memory_bench_single_:run_id;
ANALYZE public.memory_bench_shard_:run_id;

SELECT 'single' AS layout,count(*) AS rows,count(DISTINCT user_id) AS users
FROM public.memory_bench_single_:run_id
UNION ALL
SELECT 'shard',count(*),count(DISTINCT user_id)
FROM public.memory_bench_shard_:run_id;
