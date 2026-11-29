\set ON_ERROR_STOP on
SELECT version(), current_database(), current_setting('pgxc_node_name') AS node;
SET allow_dml_on_datanode = on;
SET search_path TO pg_catalog, ag_catalog;
BEGIN;
INSERT INTO age_demo_left."Vertex" (id, properties)
SELECT _graphid(3, id), jsonb_build_object('key', business_key)::text::agtype
FROM (VALUES (20001, repeat('z', 64)), (20002, repeat('A', 64))) AS v(id, business_key);
INSERT INTO age_demo_left."LINK" (id, start_id, end_id, properties)
SELECT _graphid(4, 20000 + i), _graphid(3, 20001), _graphid(3, 20002),
       jsonb_build_object('key', 'L_' || i)::text::agtype
FROM generate_series(1, 256) AS edges(i);
COMMIT;
