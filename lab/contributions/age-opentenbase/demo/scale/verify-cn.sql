BEGIN READ ONLY;
SHOW transaction_read_only;

SELECT to_regnamespace(:'fragment') IS NULL AND NOT EXISTS (
    SELECT 1 FROM ag_catalog.ag_graph WHERE name = :'fragment'
) AS no_cn_fragment
\gset
\if :no_cn_fragment
    \echo PASS fixture graph and namespace are absent on the coordinator
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected coordinator fragment'; END $$;
\endif

WITH cases(test_order, start_key, hops, expected_rows) AS (
    VALUES
        (1, 'v0', 6, jsonb_build_array(jsonb_build_array(
            ARRAY['v0','v1','v2','v3','v4','v5','v6'], ARRAY['e','e','e','e','e','e'],
            ARRAY['dn0004','dn0005','dn0006','dn0007','dn0008','dn0009']
        ))),
        (2, 'v5', 1, jsonb_build_array(jsonb_build_array(
            ARRAY['v5','v6'], ARRAY['e'], ARRAY['dn0009']
        )))
), actual AS (
    SELECT cases.test_order, path.vertex_keys, path.edge_keys, path.data_nodes
    FROM cases
    CROSS JOIN LATERAL age_hops.search_paths(:'fragment', cases.start_key, cases.hops) AS path
), results AS (
    SELECT cases.*, coalesce(
        jsonb_agg(jsonb_build_array(actual.vertex_keys, actual.edge_keys, actual.data_nodes))
            FILTER (WHERE actual.test_order IS NOT NULL), '[]'::jsonb
    ) AS rows
    FROM cases LEFT JOIN actual USING (test_order)
    GROUP BY cases.test_order, cases.start_key, cases.hops, cases.expected_rows
)
SELECT bool_and(rows = expected_rows) AS all_ok,
       string_agg(format(E'%s start=%L hops=%s rows=%s\n  actual: %s\n  expected: %s',
                         CASE WHEN rows = expected_rows THEN 'PASS' ELSE 'FAIL' END,
                         start_key, hops, jsonb_array_length(rows), rows, expected_rows),
                  E'\n' ORDER BY test_order) AS report
FROM results
\gset
\echo :report
\if :all_ok
    \echo PASS exact six-hop chain and the independent DN9 one-hop query
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected cluster path rowset'; END $$;
\endif
COMMIT;
