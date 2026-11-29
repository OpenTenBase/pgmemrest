WITH actual AS (
    SELECT ARRAY(
        SELECT format('%s:%s', node_name, node_port) FROM pg_catalog.pgxc_node
        WHERE node_type = 'D' AND node_plane_name = current_setting('pgxc_cluster_name')::name
        ORDER BY node_name
    ) AS nodes
), expected AS (
    SELECT ARRAY(
        SELECT format('dn%s:%s', lpad(n::text, 4, '0'), 26606 + n)
        FROM generate_series(1, 9) AS number(n)
        ORDER BY n
    ) AS nodes
)
SELECT current_setting('pgxc_cluster_name') AS plane, actual.nodes AS actual_nodes,
       expected.nodes AS expected_nodes, actual.nodes = expected.nodes AS topology_ok
FROM actual, expected
\gset

\echo Registered DNs in plane :plane :actual_nodes
\if :topology_ok
    \echo PASS nine registered DNs and their SQL ports
\else
    \echo Expected :expected_nodes
    DO $$ BEGIN RAISE EXCEPTION 'unexpected datanode topology'; END $$;
\endif
