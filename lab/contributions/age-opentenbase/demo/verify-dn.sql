LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;

SELECT current_setting('pgxc_node_name') AS data_node, current_database(), extversion,
       to_regprocedure('age_hops._read_hop(name,text[])') AS hop_reader
FROM pg_catalog.pg_extension WHERE extname = 'age';

WITH local_graphs AS (
    SELECT coalesce(array_agg(name ORDER BY name), ARRAY[]::name[]) AS graphs
    FROM ag_catalog.ag_graph
    WHERE name IN ('age_demo_left', 'age_demo_right')
)
SELECT graphs, graphs = ARRAY[:'fragment'::name] AND EXISTS (
           SELECT 1 FROM pg_catalog.pg_extension
           WHERE extname = 'age' AND extversion = '1.5.0'
       ) AND to_regprocedure('age_hops._read_hop(name,text[])') IS NOT NULL AS setup_ok
FROM local_graphs
\gset

\echo Local AGE graphs :graphs
\if :setup_ok
    \echo PASS local graph ownership, AGE version and hop reader
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected local AGE graph, version, or hop reader'; END $$;
\endif

SELECT id::text AS vertex_graphid, properties
FROM ONLY :"fragment"."Vertex"
ORDER BY id;

WITH actual AS (
    SELECT coalesce(jsonb_agg(
        jsonb_build_array(ag_catalog.agtype_out(source_key)::text::jsonb,
                          ag_catalog.agtype_out(edge_key)::text::jsonb,
                          ag_catalog.agtype_out(destination_key)::text::jsonb)
        ORDER BY ag_catalog.agtype_out(edge_key)::text COLLATE "C"
    ), '[]'::jsonb) AS rows
    FROM ag_catalog.cypher(:'fragment', $match$
        MATCH (s:Vertex)-[e:LINK]->(d:Vertex)
        RETURN s.key, e.key, d.key
    $match$) AS m(source_key ag_catalog.agtype, edge_key ag_catalog.agtype,
                  destination_key ag_catalog.agtype)
)
SELECT rows, rows = :'expected_rows'::jsonb AS match_ok
FROM actual
\gset

\echo Native MATCH rows :rows
\if :match_ok
    \echo PASS native MATCH rowset
\else
    \echo Expected :expected_rows
    DO $$ BEGIN RAISE EXCEPTION 'unexpected native MATCH rowset'; END $$;
\endif

SELECT count(*) AS actual_count, count(*) = 0 AS local_only_ok
FROM ag_catalog.cypher(:'fragment', $match$
    MATCH (s:Vertex)-[:LINK]->(:Vertex)-[:LINK]->(d:Vertex)
    WHERE s.key = 'start'
    RETURN d.key
$match$) AS m(destination_key ag_catalog.agtype)
\gset

\echo DN native two-hop count from start :actual_count
\if :local_only_ok
    \echo PASS no local two-hop path from start
\else
    DO $$ BEGIN RAISE EXCEPTION 'expected no local two-hop path from start'; END $$;
\endif
