\set ON_ERROR_STOP on
SELECT version(), current_database(), current_setting('pgxc_node_name') AS node;
SET allow_dml_on_datanode = on;
SET search_path TO pg_catalog, ag_catalog;
BEGIN;
INSERT INTO age_demo_right."Vertex" (id, properties)
SELECT _graphid(3, id), jsonb_build_object('key', business_key)::text::agtype
FROM (VALUES (30001, repeat('A', 64)), (30002, 'review-finish'), (30003, repeat('a', 64)))
     AS v(id, business_key);
INSERT INTO age_demo_right."LINK" (id, start_id, end_id, properties)
SELECT _graphid(4, 30000 + i), _graphid(3, 30001), _graphid(3, 30002),
       jsonb_build_object('key', 'R_' || i)::text::agtype
FROM generate_series(1, 256) AS edges(i);
INSERT INTO age_demo_right."LINK" (id, start_id, end_id, properties)
VALUES (_graphid(4, 30257), _graphid(3, 30003), _graphid(3, 30002), '{"key":"decoy"}'::agtype);
COMMIT;
