\set ON_ERROR_STOP on
SELECT version(), current_database(), current_setting('pgxc_node_name') AS actual_node,
       current_setting('pgxc_cluster_name') AS actual_plane;
SET allow_dml_on_datanode = on;
LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;
BEGIN;

WITH vertices(entry, key) AS (
    VALUES (10001, 'review_cap64'), (10002, 'review_cap65'), (10003, 'review_middle'),
           (10004, 'review_finish'), (10005, 'review_fan'), (10006, 'review_dup'),
           (10007, 'review_other'), (10008, 'review_loop'), (10009, 'review_fan_exact')
    UNION ALL
    SELECT 11000 + i, 'review_f' || i FROM generate_series(1, 257) AS x(i)
)
INSERT INTO age_demo_cluster."Vertex" (id, properties)
SELECT _graphid(3, entry), jsonb_build_object('key', key)::text::agtype FROM vertices;

-- Two independent start keys share the second-hop fanout. 32 outgoing
-- records on each of DN1 and DN2 make 64 edge choices at review_middle.
WITH edges(id, source_id, target_id, key) AS (
    SELECT 20100+i, 10001, 10003, 'cap64_' || i FROM generate_series(1,64) AS x(i) WHERE :dn_index=3
    UNION ALL
    SELECT 20300+i, 10002, 10003, 'cap65_' || i FROM generate_series(1,65) AS x(i) WHERE :dn_index=3
    UNION ALL
    SELECT 20500+i, 10003, 10004, 'end_' || (:dn_index)::text || '_' || i
    FROM generate_series(1,32) AS x(i) WHERE :dn_index IN (1,2)
    UNION ALL
    SELECT 20700+i, 10005, 11000+i, 'fan_' || i FROM generate_series(1,257) AS x(i)
    WHERE (:dn_index=1 AND i<=129) OR (:dn_index=2 AND i>129)
    UNION ALL
    SELECT 21100+i, 10009, 11000+i, 'fan_exact_' || i FROM generate_series(1,256) AS x(i)
    WHERE (:dn_index=1 AND i<=129) OR (:dn_index=2 AND i>129)
    UNION ALL
    SELECT 21500, 11256, 10004, 'fan_final' WHERE :dn_index=3
    UNION ALL
    SELECT 21501, 10008, 10008, 'identical_loop' WHERE :dn_index IN (1,2)
    UNION ALL
    SELECT 21502, 10006, 10004, 'repeated' WHERE :dn_index=2
    UNION ALL
    SELECT 21503, 10006, 10007, 'repeated' WHERE :dn_index=2
)
INSERT INTO age_demo_cluster."LINK" (id, start_id, end_id, properties)
SELECT _graphid(4, id), _graphid(3, source_id), _graphid(3, target_id),
       jsonb_build_object('key', key)::text::agtype
FROM edges;
COMMIT;

SELECT source_key::text AS local_source, count(*) AS local_edges,
       count(DISTINCT destination_key::text) AS local_destinations
FROM ag_catalog.cypher('age_demo_cluster', $$
    MATCH (s:Vertex)-[r:LINK]->(d:Vertex)
    WHERE s.key IN ['review_cap64','review_cap65','review_middle','review_fan','review_fan_exact','review_f256','review_dup','review_loop']
    RETURN s.key, d.key
$$) AS m(source_key agtype, destination_key agtype)
GROUP BY source_key::text ORDER BY source_key::text;
