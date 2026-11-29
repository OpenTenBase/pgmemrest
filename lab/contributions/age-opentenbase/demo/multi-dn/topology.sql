SELECT node_name, node_type, node_id, node_plane_name, node_host, node_port
FROM pg_catalog.pgxc_node
WHERE node_plane_name = current_setting('pgxc_cluster_name')::name
ORDER BY node_name;

WITH actual AS (
    SELECT coalesce(array_agg(node_name ORDER BY node_name), ARRAY[]::name[]) AS nodes
    FROM pg_catalog.pgxc_node
    WHERE node_type = 'D' AND node_plane_name = current_setting('pgxc_cluster_name')::name
), expected AS (
    SELECT ARRAY(
        SELECT name FROM unnest(ARRAY[:'dn1'::name, :'dn2'::name, :'dn3'::name]) AS n(name)
        ORDER BY name
    ) AS nodes
)
SELECT current_setting('pgxc_cluster_name') AS plane, actual.nodes AS actual_data_nodes,
       expected.nodes AS expected_data_nodes, actual.nodes = expected.nodes AS topology_ok
FROM actual, expected
\gset

\echo Registered DNs in plane :plane :actual_data_nodes
\if :topology_ok
    \echo PASS exactly three expected data nodes are registered
\else
    \echo Expected :expected_data_nodes
    DO $$ BEGIN RAISE EXCEPTION 'unexpected registered data nodes'; END $$;
\endif
