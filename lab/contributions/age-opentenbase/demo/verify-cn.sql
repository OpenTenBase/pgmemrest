SELECT current_setting('pgxc_node_name') AS coordinator, current_database(), extversion
FROM pg_catalog.pg_extension WHERE extname = 'age';

SELECT to_regnamespace('age_demo_left') IS NULL AND to_regnamespace('age_demo_right') IS NULL
       AS graph_namespaces_absent
\gset
\if :graph_namespaces_absent
    \echo PASS coordinator has no local fixture namespaces
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected fixture namespace on coordinator'; END $$;
\endif

BEGIN READ ONLY;

WITH actual AS (
    SELECT coalesce(jsonb_agg(
        jsonb_build_array(source_key, edge1_key, via_key, edge2_key, destination_key,
                          left_node, right_node)
        ORDER BY edge1_key COLLATE "C", edge2_key COLLATE "C"
    ), '[]'::jsonb) AS rows
    FROM age_hops.two_hop(:'left_dn', 'age_demo_left', :'right_dn', 'age_demo_right', 'start')
),
expected AS (
    SELECT jsonb_build_array(
        jsonb_build_array('start', 'left_a', 'bridge', 'right_a', 'finish_a', :'left_dn'::text, :'right_dn'::text),
        jsonb_build_array('start', 'left_a', 'bridge', 'right_b', 'finish_b', :'left_dn'::text, :'right_dn'::text),
        jsonb_build_array('start', 'left_b', 'bridge', 'right_a', 'finish_a', :'left_dn'::text, :'right_dn'::text),
        jsonb_build_array('start', 'left_b', 'bridge', 'right_b', 'finish_b', :'left_dn'::text, :'right_dn'::text)
    ) AS rows
)
SELECT actual.rows AS actual_rows, expected.rows AS expected_rows,
       actual.rows = expected.rows AS paths_ok
FROM actual, expected
\gset

\echo CN two_hop rows :actual_rows
\if :paths_ok
    \echo PASS complete two-hop rowset with actual DN identities
\else
    \echo Expected :expected_rows
    DO $$ BEGIN RAISE EXCEPTION 'unexpected two-hop rowset'; END $$;
\endif

SELECT count(*) AS actual_count, count(*) = 0 AS empty_ok
FROM age_hops.two_hop(:'left_dn', 'age_demo_left', :'right_dn', 'age_demo_right', 'absent')
\gset
\echo CN absent start count :actual_count
\if :empty_ok
    \echo PASS absent start
\else
    DO $$ BEGIN RAISE EXCEPTION 'expected no two-hop path from absent start'; END $$;
\endif

SELECT count(*) AS actual_count, count(*) = 0 AS empty_ok
FROM age_hops.two_hop(:'left_dn', 'age_demo_left', :'right_dn', 'age_demo_right', 'stranded')
\gset
\echo CN stranded start count :actual_count
\if :empty_ok
    \echo PASS first hop with no outgoing second hop
\else
    DO $$ BEGIN RAISE EXCEPTION 'expected no two-hop path from stranded start'; END $$;
\endif

COMMIT;
