\set ON_ERROR_STOP on
\set VERBOSITY verbose
SELECT vertex_keys, edge_keys, data_nodes
FROM age_hops.search_paths('age_demo_cluster', :'start_key', :depth);
