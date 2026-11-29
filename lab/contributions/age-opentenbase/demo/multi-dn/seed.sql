SET allow_dml_on_datanode = on;
LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;

BEGIN;
\ir ../fragment.sql

WITH fixture(fragment_id, entry_id, key) AS (
    VALUES (1, 1, 'start'), (1, 2, 'bridge'), (1, 3, 'dead_end'),
           (1, 4, 'finish'), (1, 5, 'stranded'),
           (1, 11, 'long_start'), (1, 12, 'long1'), (1, 13, 'long3'), (1, 14, 'long4'),
           -- DN2's bridge-extra reuses DN1's bridge graphid, while bridge has a different graphid.
           (2, 101, 'bridge'), (2, 102, 'relay'), (2, 2, 'bridge-extra'), (2, 3, 'dead_end'),
           (2, 21, 'long1'), (2, 22, 'long2'), (2, 23, 'long4'), (2, 24, 'long5'),
           (3, 201, 'relay'), (3, 202, 'finish'), (3, 203, 'Bridge'), (3, 204, 'wrong_case'),
           (3, 31, 'long2'), (3, 32, 'long3'), (3, 33, 'long5'), (3, 34, 'long_finish')
)
INSERT INTO :"fragment"."Vertex" (id, properties)
SELECT ag_catalog._graphid(3, entry_id), jsonb_build_object('key', key)::text::ag_catalog.agtype
FROM fixture WHERE fragment_id = :fragment_id;

WITH fixture(fragment_id, entry_id, source_id, destination_id, key) AS (
    VALUES (1, 1, 1, 2, 'shared'), (1, 2, 1, 2, 'first_b'),
           (1, 3, 5, 3, 'stranded_link'), (1, 4, 4, 1, 'return_to_start'),
           (1, 11, 11, 12, 'long_a'), (1, 12, 13, 14, 'long_d'),
           -- The same edge key is allowed on different DNs.
           (2, 101, 101, 102, 'shared'), (2, 102, 2, 3, 'wrong_graphid'),
           (2, 21, 21, 22, 'long_b'), (2, 22, 23, 24, 'long_e'),
           (3, 201, 201, 202, 'third'), (3, 202, 203, 204, 'wrong_case'),
           (3, 31, 31, 32, 'long_c'), (3, 32, 33, 34, 'long_f')
)
INSERT INTO :"fragment"."LINK" (id, start_id, end_id, properties)
SELECT ag_catalog._graphid(4, entry_id), ag_catalog._graphid(3, source_id),
       ag_catalog._graphid(3, destination_id), jsonb_build_object('key', key)::text::ag_catalog.agtype
FROM fixture WHERE fragment_id = :fragment_id;
COMMIT;
