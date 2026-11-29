\set ON_ERROR_STOP on
SELECT version(), current_database(), current_setting('pgxc_node_name') AS node;
BEGIN READ ONLY;
WITH paths AS (
    SELECT * FROM age_hops.two_hop('dn0001', 'age_demo_left', 'dn0002', 'age_demo_right', repeat('z', 64))
), expected_pairs AS (
    SELECT 'L_' || l AS edge1_key, 'R_' || r AS edge2_key
    FROM generate_series(1, 256) AS left_ids(l)
    CROSS JOIN generate_series(1, 256) AS right_ids(r)
), summary AS (
    SELECT count(*) AS returned, count(DISTINCT (p.edge1_key, p.edge2_key)) AS distinct_pairs,
           count(*) FILTER (WHERE x.edge1_key IS NOT NULL AND p.source_key = repeat('z', 64)
                            AND p.via_key = repeat('A', 64) AND p.destination_key = 'review-finish'
                            AND p.left_node = 'dn0001' AND p.right_node = 'dn0002') AS matched
    FROM paths AS p LEFT JOIN expected_pairs AS x USING (edge1_key, edge2_key)
)
SELECT *, returned = 65536 AND distinct_pairs = 65536 AND matched = 65536 AS correct
FROM summary
\gset
\echo review returned :returned distinct pairs :distinct_pairs expected pair, keys and nodes :matched
\if :correct
    \echo PASS exact per-fragment cap, 64-byte source and middle keys, full pair set, excluded decoy
\else
    DO $$ BEGIN RAISE EXCEPTION 'incorrect exact-boundary path set'; END $$;
\endif
SELECT count(*) AS returned, count(*) = 0 AS correct
FROM age_hops.two_hop('dn0001', 'age_demo_left', 'dn0002', 'age_demo_right', repeat('Z', 64))
\gset
\echo review differently cased source count :returned
\if :correct
    \echo PASS case-distinct source
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected path from different source'; END $$;
\endif
COMMIT;
