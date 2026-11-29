SET allow_dml_on_datanode = on;
LOAD 'age';
SET search_path TO pg_catalog, ag_catalog;

BEGIN;
\ir fragment.sql

INSERT INTO :"fragment"."Vertex" (id, properties)
VALUES
    (ag_catalog._graphid(3, 1), jsonb_build_object('key', :'source_key')::text::ag_catalog.agtype),
    (ag_catalog._graphid(3, 2), jsonb_build_object('key', :'destination_key')::text::ag_catalog.agtype);

INSERT INTO :"fragment"."LINK" (id, start_id, end_id, properties)
SELECT ag_catalog._graphid(4, entry_id), ag_catalog._graphid(3, 1),
       ag_catalog._graphid(3, 2), jsonb_build_object('key', 'limit_edge_' || entry_id)::text::ag_catalog.agtype
FROM generate_series(1, 257) AS entry(entry_id);
COMMIT;

SELECT count(*) AS actual_count, count(*) = 257 AS over_limit_fixture_ok
FROM ag_catalog.cypher(:'fragment', $match$
    MATCH (s:Vertex)-[e:LINK]->(d:Vertex)
    RETURN e.key
$match$) AS m(edge_key ag_catalog.agtype)
\gset

\echo Native overflow fixture rows :actual_count
\if :over_limit_fixture_ok
    \echo PASS native overflow fixture
\else
    DO $$ BEGIN RAISE EXCEPTION 'expected 257 native overflow fixture rows'; END $$;
\endif
