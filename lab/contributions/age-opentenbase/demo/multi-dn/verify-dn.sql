LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;

SELECT current_setting('pgxc_node_name') AS data_node, current_database(), extversion,
       (SELECT node_id FROM pg_catalog.pgxc_node
        WHERE node_name = current_setting('pgxc_node_name')::name
          AND node_plane_name = current_setting('pgxc_cluster_name')::name
          AND node_type = 'D') AS data_node_id,
       to_regprocedure('age_hops._read_hop(name,text[])') AS hop_reader
FROM pg_catalog.pg_extension WHERE extname = 'age';

SELECT EXISTS (
           SELECT 1 FROM ag_catalog.ag_graph
           WHERE name = :'fragment' AND namespace = to_regnamespace(:'fragment')
       ) AND EXISTS (
           SELECT 1 FROM pg_catalog.pg_extension WHERE extname = 'age' AND extversion = '1.5.0'
       ) AND to_regprocedure('age_hops._read_hop(name,text[])') IS NOT NULL AS setup_ok
\gset
\if :setup_ok
    \echo PASS local AGE graph, extension version and hop reader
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
    \echo PASS native directed adjacency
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
    \echo PASS local two-hop count from start is zero
\else
    DO $$ BEGIN RAISE EXCEPTION 'expected zero local two-hop paths from start'; END $$;
\endif

\if :{?missing_fragment}
    SELECT to_regnamespace(:'missing_fragment') IS NULL AND NOT EXISTS (
        SELECT 1 FROM ag_catalog.ag_graph WHERE name = :'missing_fragment'
    ) AS missing_fragment_ok
    \gset
    \if :missing_fragment_ok
        \echo PASS local graph and namespace absent for :missing_fragment
    \else
        DO $$ BEGIN RAISE EXCEPTION 'unexpected partial graph on third DN'; END $$;
    \endif
\endif
