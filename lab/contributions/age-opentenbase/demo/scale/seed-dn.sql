SELECT current_setting('pgxc_node_name') AS actual_node, inet_server_port() AS actual_port,
       current_database(), extversion, to_regprocedure('age_hops._read_hop(name,text[])') AS hop_reader
FROM pg_catalog.pg_extension WHERE extname = 'age';

SELECT current_setting('pgxc_node_name') = :'expected_node' AND inet_server_port() = :expected_port
       AND EXISTS (
           SELECT 1 FROM pg_catalog.pgxc_node WHERE node_name = :'expected_node' AND node_type = 'D'
       ) AND EXISTS (
           SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'age' AND extversion = '1.5.0'
       ) AND to_regprocedure('age_hops._read_hop(name,text[])') IS NOT NULL AS endpoint_ok
\gset
\if :endpoint_ok
    \echo PASS direct DN endpoint and AGE 1.5.0 hop reader
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected DN endpoint, extension version, or hop reader'; END $$;
\endif

SET allow_dml_on_datanode = on;
LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;

SELECT :node_number >= 4 AS has_edge, format('v%s', :node_number - 4) AS source_key,
       format('v%s', :node_number - 3) AS destination_key
\gset

BEGIN;
\ir ../fragment.sql

\if :has_edge
    INSERT INTO :"fragment"."Vertex" (id, properties)
    VALUES (ag_catalog._graphid(3, 1), jsonb_build_object('key', :'source_key')::text::ag_catalog.agtype),
           (ag_catalog._graphid(3, 2), jsonb_build_object('key', :'destination_key')::text::ag_catalog.agtype);

    INSERT INTO :"fragment"."LINK" (id, start_id, end_id, properties)
    VALUES (ag_catalog._graphid(4, 1), ag_catalog._graphid(3, 1), ag_catalog._graphid(3, 2),
            '{"key":"e"}'::ag_catalog.agtype);
\endif
COMMIT;

BEGIN READ ONLY;
WITH vertices AS (
    SELECT ARRAY(SELECT id::text FROM ONLY :"fragment"."Vertex" ORDER BY id) AS graphids
), edges AS (
    SELECT coalesce(jsonb_agg(jsonb_build_array(
        ag_catalog.agtype_out(source_key)::text::jsonb,
        ag_catalog.agtype_out(edge_key)::text::jsonb,
        ag_catalog.agtype_out(destination_key)::text::jsonb
    )), '[]'::jsonb) AS rows
    FROM ag_catalog.cypher(:'fragment', $match$
        MATCH (s:Vertex)-[e:LINK]->(d:Vertex) RETURN s.key, e.key, d.key
    $match$) AS m(source_key ag_catalog.agtype, edge_key ag_catalog.agtype, destination_key ag_catalog.agtype)
), expected AS (
    SELECT CASE WHEN :'has_edge'::boolean THEN ARRAY[ag_catalog._graphid(3, 1)::text, ag_catalog._graphid(3, 2)::text]
                ELSE ARRAY[]::text[] END AS graphids,
           CASE WHEN :'has_edge'::boolean THEN
               jsonb_build_array(jsonb_build_array(:'source_key'::text, 'e'::text, :'destination_key'::text))
                ELSE '[]'::jsonb END AS rows
)
SELECT vertices.graphids AS vertex_graphids, edges.rows AS local_rows, jsonb_array_length(edges.rows) AS edge_count,
       expected.graphids AS expected_graphids, expected.rows AS expected_rows,
       vertices.graphids = expected.graphids AND edges.rows = expected.rows AND EXISTS (
           SELECT 1 FROM ag_catalog.ag_graph WHERE name = :'fragment' AND namespace = to_regnamespace(:'fragment')
       ) AS local_ok
FROM vertices, edges, expected
\gset
\echo Local vertex graphids :vertex_graphids
\echo Native Cypher rows :local_rows count :edge_count
\if :local_ok
    \echo PASS exact local fragment rows and vertex graphids
\else
    \echo Expected vertex graphids :expected_graphids and rows :expected_rows
    DO $$ BEGIN RAISE EXCEPTION 'unexpected local fixture rows'; END $$;
\endif
COMMIT;
