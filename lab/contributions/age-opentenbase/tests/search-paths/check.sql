\set ON_ERROR_STOP on
SELECT version(), current_database(), current_setting('pgxc_node_name') AS actual_node,
       current_setting('pgxc_cluster_name') AS actual_plane;
SELECT node_name, node_type, node_port, node_plane_name FROM pgxc_node ORDER BY node_name;
BEGIN READ ONLY;

WITH expected AS (
    SELECT ARRAY['review_cap64','review_middle','review_finish'] AS v,
           ARRAY['cap64_' || l,'end_' || node_no || '_' || r] AS e,
           ARRAY['dn0003'::name, ('dn000' || node_no)::name] AS n
    FROM generate_series(1,64) AS x(l), generate_series(1,32) AS y(r), generate_series(1,2) AS z(node_no)
), actual AS (
    SELECT * FROM age_hops.search_paths('age_demo_cluster','review_cap64',2)
), counts AS (
    SELECT count(*) AS returned, count(DISTINCT (vertex_keys,edge_keys,data_nodes)) AS distinct_rows,
           count(expected.v) AS matched
    FROM actual LEFT JOIN expected ON (vertex_keys,edge_keys,data_nodes)=(v,e,n)
)
SELECT *, (returned, distinct_rows, matched) = (4096,4096,4096) AS correct FROM counts
\gset
\echo exact-cap rows=:returned distinct=:distinct_rows full_paths_matched=:matched
\if :correct
    \echo PASS 4096 exact paths including every expected vertex/edge/retrieval-node combination
\else
    DO $$ BEGIN RAISE EXCEPTION 'incorrect exact-cap result'; END $$;
\endif

SELECT count(*) AS returned, count(DISTINCT vertex_keys[2]) AS destinations,
       count(*) FILTER (WHERE data_nodes=ARRAY['dn0001'::name]) AS on_first,
       count(*) FILTER (WHERE data_nodes=ARRAY['dn0002'::name]) AS on_second,
       count(*)=257 AND count(DISTINCT vertex_keys[2])=257
       AND count(*) FILTER (WHERE data_nodes=ARRAY['dn0001'::name])=129
       AND count(*) FILTER (WHERE data_nodes=ARRAY['dn0002'::name])=128 AS correct
FROM age_hops.search_paths('age_demo_cluster','review_fan',1)
\gset
\echo one-hop rows=:returned distinct_destinations=:destinations dn0001=:on_first dn0002=:on_second
\if :correct
    \echo PASS 257 terminal vertices are valid for a one-hop query
\else
    DO $$ BEGIN RAISE EXCEPTION 'incorrect terminal fanout'; END $$;
\endif

SELECT count(*) AS returned, count(*)=1 AND bool_and(
    vertex_keys=ARRAY['review_fan_exact','review_f256','review_finish']
    AND edge_keys=ARRAY['fan_exact_256','fan_final']
    AND data_nodes=ARRAY['dn0002','dn0003']::name[]) AS correct
FROM age_hops.search_paths('age_demo_cluster','review_fan_exact',2)
\gset
\echo 256-key next frontier produced :returned completed path
\if :correct
    \echo PASS continuation from the exact 256-key frontier
\else
    DO $$ BEGIN RAISE EXCEPTION 'incorrect exact frontier'; END $$;
\endif

SELECT vertex_keys,edge_keys,data_nodes FROM age_hops.search_paths('age_demo_cluster','review_loop',2)
ORDER BY data_nodes;
SELECT count(*)=2 AND count(DISTINCT data_nodes)=2 AND bool_and(
    vertex_keys=ARRAY['review_loop','review_loop','review_loop'] AND edge_keys=ARRAY['identical_loop','identical_loop']
    AND data_nodes IN (ARRAY['dn0001','dn0002']::name[],ARRAY['dn0002','dn0001']::name[])) AS correct
FROM age_hops.search_paths('age_demo_cluster','review_loop',2)
\gset
\if :correct
    \echo PASS equal local edge keys on two different nodes give both ordered traversals
\else
    DO $$ BEGIN RAISE EXCEPTION 'incorrect node-scoped edge identity'; END $$;
\endif
SELECT count(*) AS returned, count(*)=0 AS correct
FROM age_hops.search_paths('age_demo_cluster','review_loop',3)
\gset
\echo attempted third loop traversal yielded :returned paths
\if :correct
    \echo PASS neither local edge can be revisited on a path
\else
    DO $$ BEGIN RAISE EXCEPTION 'edge reused on same node'; END $$;
\endif
COMMIT;
