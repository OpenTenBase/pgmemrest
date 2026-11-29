SELECT current_setting('pgxc_node_name') AS coordinator, current_database(), extversion,
       to_regprocedure('age_hops.search_paths(name,text,integer)') AS path_search
FROM pg_catalog.pg_extension WHERE extname = 'age';

SELECT to_regnamespace(:'fragment') IS NULL AND to_regnamespace(:'partial_fragment') IS NULL
       AND NOT EXISTS (
           SELECT 1 FROM ag_catalog.ag_graph WHERE name IN (:'fragment', :'partial_fragment')
       ) AS local_graphs_absent
\gset
\if :local_graphs_absent
    \echo PASS both fixture graphs and namespaces are absent on the coordinator
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected fixture graph or namespace on coordinator'; END $$;
\endif

BEGIN READ ONLY;

WITH cases(case_no, test_name, start_key, hop_count) AS (
    VALUES (1, 'parallel edges', 'start', 1),
           (2, 'join by case-sensitive vertex key', 'start', 2),
           (3, 'three data nodes', 'start', 3),
           (4, 'return to first DN and first vertex', 'start', 4),
           (5, 'alternate edge on repeated vertex', 'start', 5),
           (6, 'cannot reuse an edge on the same DN', 'start', 6),
           (7, 'six-hop path with distinct edges', 'long_start', 6),
           (8, 'outgoing direction only', 'bridge', 1),
           (9, 'uppercase key follows its own edge', 'Bridge', 1),
           (10, 'has a first hop', 'stranded', 1),
           (11, 'has no outgoing second hop', 'stranded', 2),
           (12, 'absent start key', 'absent', 3)
), expected(case_no, vertex_keys, edge_keys, data_nodes) AS (
    VALUES
        (1, ARRAY['start','bridge'], ARRAY['first_b'], ARRAY[:'dn1'::name]),
        (1, ARRAY['start','bridge'], ARRAY['shared'], ARRAY[:'dn1'::name]),
        (2, ARRAY['start','bridge','relay'], ARRAY['first_b','shared'], ARRAY[:'dn1'::name,:'dn2'::name]),
        (2, ARRAY['start','bridge','relay'], ARRAY['shared','shared'], ARRAY[:'dn1'::name,:'dn2'::name]),
        (3, ARRAY['start','bridge','relay','finish'], ARRAY['first_b','shared','third'],
            ARRAY[:'dn1'::name,:'dn2'::name,:'dn3'::name]),
        (3, ARRAY['start','bridge','relay','finish'], ARRAY['shared','shared','third'],
            ARRAY[:'dn1'::name,:'dn2'::name,:'dn3'::name]),
        (4, ARRAY['start','bridge','relay','finish','start'], ARRAY['first_b','shared','third','return_to_start'],
            ARRAY[:'dn1'::name,:'dn2'::name,:'dn3'::name,:'dn1'::name]),
        (4, ARRAY['start','bridge','relay','finish','start'], ARRAY['shared','shared','third','return_to_start'],
            ARRAY[:'dn1'::name,:'dn2'::name,:'dn3'::name,:'dn1'::name]),
        (5, ARRAY['start','bridge','relay','finish','start','bridge'],
            ARRAY['first_b','shared','third','return_to_start','shared'],
            ARRAY[:'dn1'::name,:'dn2'::name,:'dn3'::name,:'dn1'::name,:'dn1'::name]),
        (5, ARRAY['start','bridge','relay','finish','start','bridge'],
            ARRAY['shared','shared','third','return_to_start','first_b'],
            ARRAY[:'dn1'::name,:'dn2'::name,:'dn3'::name,:'dn1'::name,:'dn1'::name]),
        (7, ARRAY['long_start','long1','long2','long3','long4','long5','long_finish'],
            ARRAY['long_a','long_b','long_c','long_d','long_e','long_f'],
            ARRAY[:'dn1'::name,:'dn2'::name,:'dn3'::name,:'dn1'::name,:'dn2'::name,:'dn3'::name]),
        (8, ARRAY['bridge','relay'], ARRAY['shared'], ARRAY[:'dn2'::name]),
        (9, ARRAY['Bridge','wrong_case'], ARRAY['wrong_case'], ARRAY[:'dn3'::name]),
        (10, ARRAY['stranded','dead_end'], ARRAY['stranded_link'], ARRAY[:'dn1'::name])
), actual AS (
    SELECT cases.case_no, path.vertex_keys, path.edge_keys, path.data_nodes
    FROM cases
    CROSS JOIN LATERAL age_hops.search_paths(:'fragment', cases.start_key, cases.hop_count) AS path
), rows_by_case AS (
    SELECT cases.*,
           coalesce((
               SELECT jsonb_agg(jsonb_build_array(a.vertex_keys, a.edge_keys, a.data_nodes)
                                ORDER BY a.edge_keys::text COLLATE "C", a.data_nodes::text COLLATE "C",
                                         a.vertex_keys::text COLLATE "C")
               FROM actual AS a WHERE a.case_no = cases.case_no
           ), '[]'::jsonb) AS actual_rows,
           coalesce((
               SELECT jsonb_agg(jsonb_build_array(e.vertex_keys, e.edge_keys, e.data_nodes)
                                ORDER BY e.edge_keys::text COLLATE "C", e.data_nodes::text COLLATE "C",
                                         e.vertex_keys::text COLLATE "C")
               FROM expected AS e WHERE e.case_no = cases.case_no
           ), '[]'::jsonb) AS expected_rows
    FROM cases
)
SELECT bool_and(actual_rows = expected_rows) AS all_ok,
       string_agg(format(E'%s %s (start=%L, hops=%s, rows=%s)\n  %s%s',
                         CASE WHEN actual_rows = expected_rows THEN 'PASS' ELSE 'FAIL' END,
                         test_name, start_key, hop_count, jsonb_array_length(actual_rows), actual_rows,
                         CASE WHEN actual_rows = expected_rows THEN ''
                              ELSE E'\n  expected: ' || expected_rows::text END),
                  E'\n' ORDER BY case_no) AS report
FROM rows_by_case
\gset

\echo :report
\if :all_ok
    \echo PASS exact directed paths with actual DN identities
\else
    DO $$ BEGIN RAISE EXCEPTION 'unexpected cluster path rowset'; END $$;
\endif

COMMIT;
