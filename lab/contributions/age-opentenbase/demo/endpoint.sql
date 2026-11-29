SELECT version(), current_database(), session_user,
       current_setting('pgxc_node_name') AS actual_node,
       inet_server_addr() AS server_address, inet_server_port() AS server_port;

SELECT node_name, node_type, node_host, node_port
FROM pg_catalog.pgxc_node
ORDER BY node_name;

SELECT current_setting('pgxc_node_name') = :'expected_node'
       AND EXISTS (
           SELECT 1 FROM pg_catalog.pgxc_node
           WHERE node_name = :'expected_node' AND node_type = :'expected_type'
       )
       AND EXISTS (
           SELECT 1 FROM pg_catalog.pg_roles WHERE rolname = session_user AND rolsuper
       ) AS endpoint_ok
\gset

\if :endpoint_ok
    \echo PASS endpoint :expected_node
\else
    \echo Expected cluster administrator on :expected_node with node type :expected_type
    DO $$ BEGIN RAISE EXCEPTION 'unexpected demo endpoint or role'; END $$;
\endif
