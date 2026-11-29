\set fragment age_demo_right
SET allow_dml_on_datanode = on;
LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;

BEGIN;
\ir fragment.sql

INSERT INTO :"fragment"."Vertex" (id, properties)
SELECT ag_catalog._graphid(3, entry_id), jsonb_build_object('key', key)::text::ag_catalog.agtype
-- bridge-extra shares its graphid with the left fragment's bridge.
FROM (VALUES (101, 'bridge'), (102, 'finish_a'), (103, 'finish_b'),
             (2, 'bridge-extra'), (1, 'dead_end')) AS vertex(entry_id, key);

INSERT INTO :"fragment"."LINK" (id, start_id, end_id, properties)
SELECT ag_catalog._graphid(4, entry_id), ag_catalog._graphid(3, source_id),
       ag_catalog._graphid(3, destination_id), jsonb_build_object('key', key)::text::ag_catalog.agtype
FROM (VALUES (101, 101, 102, 'right_a'), (102, 101, 103, 'right_b'),
             (103, 2, 1, 'right_unrelated')) AS edge(entry_id, source_id, destination_id, key);
COMMIT;
