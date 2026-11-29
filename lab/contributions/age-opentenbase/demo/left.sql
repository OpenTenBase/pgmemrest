\set fragment age_demo_left
SET allow_dml_on_datanode = on;
LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;

BEGIN;
\ir fragment.sql

INSERT INTO :"fragment"."Vertex" (id, properties)
SELECT ag_catalog._graphid(3, entry_id), jsonb_build_object('key', key)::text::ag_catalog.agtype
FROM (VALUES (1, 'start'), (2, 'bridge'), (3, 'dead_end'),
             (4, 'left_target'), (5, 'stranded')) AS vertex(entry_id, key);

INSERT INTO :"fragment"."LINK" (id, start_id, end_id, properties)
SELECT ag_catalog._graphid(4, entry_id), ag_catalog._graphid(3, source_id),
       ag_catalog._graphid(3, destination_id), jsonb_build_object('key', key)::text::ag_catalog.agtype
FROM (VALUES (1, 1, 2, 'left_a'), (2, 1, 2, 'left_b'),
             (3, 1, 3, 'left_dead_end'), (4, 4, 2, 'left_local'),
             (5, 5, 3, 'left_stranded')) AS edge(entry_id, source_id, destination_id, key);
COMMIT;
