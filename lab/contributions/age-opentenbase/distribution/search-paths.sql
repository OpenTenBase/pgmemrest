\set ON_ERROR_STOP on

BEGIN;

-- Install on the CN after two-hop.sql. Each DN needs the same-named graph
-- and the _read_hop interface installed by two-hop.sql.
CREATE OR REPLACE FUNCTION age_hops.search_paths(
    fragment_graph name, start_key text, hop_count integer
)
RETURNS TABLE (vertex_keys text[], edge_keys text[], data_nodes name[])
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog
AS $function$
DECLARE
    max_frontier CONSTANT integer := 256;
    max_paths CONSTANT integer := 4096;
    read_fragment CONSTANT text := $sql$
        SELECT current_setting('pgxc_node_name')::name,
               current_setting('pgxc_cluster_name')::name,
               age_hops._read_hop(%L::name, %L::text[])
        $sql$;
    local_plane name := current_setting('pgxc_cluster_name')::name;
    registered_dns name[];
    expected_dn name;
    actual_dn name;
    actual_plane name;
    hop_reply text;
    hop_rows jsonb;
    frontier text[];
    paths jsonb;
    next_paths jsonb;
    dn_paths jsonb;
    available_paths integer;
BEGIN
    IF fragment_graph IS NULL OR fragment_graph = ''
       OR start_key IS NULL OR start_key COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$'
       OR hop_count IS NULL OR hop_count NOT BETWEEN 1 AND 6 THEN
        RAISE EXCEPTION 'search_paths requires a graph name, an ASCII start key, and a hop count from 1 through 6'
            USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (
        SELECT 1 FROM pg_catalog.pgxc_node AS n
        WHERE n.node_name = current_setting('pgxc_node_name')::name
          AND n.node_plane_name = local_plane AND n.node_type = 'C'
    ) THEN
        RAISE EXCEPTION 'search_paths must run on a registered coordinator'
            USING ERRCODE = '0A000';
    END IF;

    -- EXECUTE DIRECT resolves a node name in the current cluster plane.
    SELECT ARRAY(
        SELECT n.node_name FROM pg_catalog.pgxc_node AS n
        WHERE n.node_type = 'D' AND n.node_plane_name = local_plane
        ORDER BY n.node_name
    ) INTO registered_dns;
    IF cardinality(registered_dns) = 0 THEN
        RAISE EXCEPTION 'search_paths found no registered data nodes in plane %', local_plane
            USING ERRCODE = '42704';
    END IF;

    paths := jsonb_build_array(jsonb_build_object(
        'vertex_keys', ARRAY[start_key], 'edge_keys', ARRAY[]::text[], 'data_nodes', ARRAY[]::name[]
    ));

    FOR depth IN 1..hop_count LOOP
        SELECT ARRAY(
            SELECT DISTINCT p.vertex_keys[depth] COLLATE "C"
            FROM jsonb_to_recordset(paths) AS p(vertex_keys text[])
        ) INTO frontier;
        IF cardinality(frontier) > max_frontier THEN
            RAISE EXCEPTION 'search_paths exceeds the % key frontier limit at hop %', max_frontier, depth
                USING ERRCODE = '54000';
        END IF;

        next_paths := '[]'::jsonb;
        FOREACH expected_dn IN ARRAY registered_dns LOOP
            EXECUTE format('EXECUTE DIRECT ON (%I) %L', expected_dn,
                           format(read_fragment, fragment_graph, frontier))
            INTO STRICT actual_dn, actual_plane, hop_reply;

            IF actual_dn IS DISTINCT FROM expected_dn OR actual_plane IS DISTINCT FROM local_plane THEN
                RAISE EXCEPTION 'search_paths contacted node % in plane %, expected node % in plane %',
                    actual_dn, actual_plane, expected_dn, local_plane USING ERRCODE = '08006';
            END IF;

            hop_rows := hop_reply::jsonb;
            IF jsonb_typeof(hop_rows) IS DISTINCT FROM 'array' THEN
                RAISE EXCEPTION 'search_paths received invalid hop rows from node %', actual_dn
                    USING ERRCODE = '22000';
            END IF;
            IF hop_rows = '[]'::jsonb THEN
                CONTINUE;
            END IF;
            IF EXISTS (
                SELECT 1 FROM jsonb_to_recordset(hop_rows) AS h(edge_key text)
                GROUP BY h.edge_key COLLATE "C" HAVING count(*) > 1
            ) THEN
                RAISE EXCEPTION 'AGE graph % on node % returned a duplicate edge key at hop %',
                    fragment_graph, actual_dn, depth USING ERRCODE = '22000';
            END IF;

            -- Reserve one extra slot to detect overflow before adding the batch.
            available_paths := max_paths - jsonb_array_length(next_paths);
            SELECT coalesce(jsonb_agg(to_jsonb(candidate)), '[]'::jsonb) INTO dn_paths
            FROM (
                SELECT array_append(p.vertex_keys, h.destination_key) AS vertex_keys,
                       array_append(p.edge_keys, h.edge_key) AS edge_keys,
                       array_append(p.data_nodes, actual_dn) AS data_nodes
                FROM jsonb_to_recordset(paths) AS p(vertex_keys text[], edge_keys text[], data_nodes name[])
                JOIN jsonb_to_recordset(hop_rows) AS h(source_key text, edge_key text, destination_key text)
                  ON p.vertex_keys[depth] COLLATE "C" = h.source_key COLLATE "C"
                WHERE NOT EXISTS (
                    SELECT 1 FROM generate_subscripts(p.edge_keys, 1) AS used(step)
                    WHERE p.data_nodes[used.step] = actual_dn
                      AND p.edge_keys[used.step] COLLATE "C" = h.edge_key COLLATE "C"
                )
                LIMIT available_paths + 1
            ) AS candidate;

            IF jsonb_array_length(dn_paths) > available_paths THEN
                RAISE EXCEPTION 'search_paths exceeds the % path limit at hop %', max_paths, depth
                    USING ERRCODE = '54000';
            END IF;
            next_paths := next_paths || dn_paths;
        END LOOP;

        paths := next_paths;
        IF jsonb_array_length(paths) = 0 THEN
            RETURN;
        END IF;
    END LOOP;

    RETURN QUERY
    SELECT p.vertex_keys, p.edge_keys, p.data_nodes
    FROM jsonb_to_recordset(paths) AS p(vertex_keys text[], edge_keys text[], data_nodes name[]);
END;
$function$;

REVOKE ALL ON FUNCTION age_hops.search_paths(name, text, integer) FROM PUBLIC;

COMMIT;
