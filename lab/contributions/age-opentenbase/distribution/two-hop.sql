\set ON_ERROR_STOP on

BEGIN;

CREATE SCHEMA IF NOT EXISTS age_hops;
REVOKE ALL ON SCHEMA age_hops FROM PUBLIC;

-- Install this function on the CN and both DNs. EXECUTE DIRECT analyzes the
-- remote SQL on the CN first, so its interface uses only built-in SQL types.
CREATE OR REPLACE FUNCTION age_hops._read_hop(fragment_graph name, source_keys text[])
RETURNS text
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog, ag_catalog
AS $function$
DECLARE
    max_rows CONSTANT integer := 256;
    key_pattern CONSTANT text := '^[A-Za-z0-9_-]{1,64}$';
    quoted_key_pattern CONSTANT text := '^"([A-Za-z0-9_-]{1,64})"$';
    cypher_keys text;
    hops jsonb;
BEGIN
    IF fragment_graph IS NULL OR fragment_graph = '' OR source_keys IS NULL
       OR cardinality(source_keys) > max_rows
       OR EXISTS (
           SELECT 1 FROM unnest(source_keys) AS k(key)
           WHERE k.key IS NULL OR k.key COLLATE "C" !~ key_pattern
       ) THEN
        RAISE EXCEPTION USING ERRCODE = '22023',
            MESSAGE = 'invalid fragment graph or source keys';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM ag_catalog.ag_graph AS g WHERE g.name = fragment_graph) THEN
        RAISE EXCEPTION 'AGE graph % is missing on node %',
            fragment_graph, current_setting('pgxc_node_name') USING ERRCODE = '3F000';
    END IF;

    IF cardinality(source_keys) = 0 THEN
        RETURN '[]';
    END IF;

    SELECT string_agg(quote_literal(k.key), ',') INTO cypher_keys
    FROM unnest(source_keys) AS k(key);

    -- The first AGE function call initializes the Cypher parser hook on this
    -- DN connection. Parse the MATCH in a separate SQL statement afterward.
    PERFORM ag_catalog.agtype_to_text('"age_hops"'::ag_catalog.agtype);

    EXECUTE format($sql$
        SELECT coalesce(jsonb_agg(to_jsonb(hop)), '[]'::jsonb)
        FROM (
            SELECT substring(ag_catalog.agtype_out(m.source_key)::text COLLATE "C", %2$L) AS source_key,
                   substring(ag_catalog.agtype_out(m.edge_key)::text COLLATE "C", %2$L) AS edge_key,
                   substring(ag_catalog.agtype_out(m.destination_key)::text COLLATE "C", %2$L) AS destination_key
            FROM ag_catalog.cypher(%1$L::name, $match$
                MATCH (s:Vertex)-[e:LINK]->(d:Vertex)
                WHERE s.key IN [%3$s]
                RETURN s.key, e.key, d.key
                LIMIT %4$s
            $match$) AS m(source_key ag_catalog.agtype, edge_key ag_catalog.agtype,
                          destination_key ag_catalog.agtype)
        ) AS hop
        $sql$, fragment_graph, quoted_key_pattern, cypher_keys, max_rows + 1)
    INTO hops;

    IF jsonb_array_length(hops) > max_rows THEN
        RAISE EXCEPTION 'AGE graph % on node % exceeds the % row hop limit',
            fragment_graph, current_setting('pgxc_node_name'), max_rows USING ERRCODE = '54000';
    END IF;

    IF EXISTS (
        SELECT 1 FROM jsonb_to_recordset(hops) AS h(source_key text, edge_key text, destination_key text)
        WHERE h.source_key IS NULL OR h.edge_key IS NULL OR h.destination_key IS NULL
    ) THEN
        RAISE EXCEPTION 'AGE graph % on node % contains a missing or invalid hop key',
            fragment_graph, current_setting('pgxc_node_name') USING ERRCODE = '22000';
    END IF;

    RETURN hops::text;
END;
$function$;

CREATE OR REPLACE FUNCTION age_hops.two_hop(
    left_dn name, left_graph name, right_dn name, right_graph name, start_key text
)
RETURNS TABLE (
    source_key text, edge1_key text, via_key text, edge2_key text,
    destination_key text, left_node name, right_node name
)
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = pg_catalog
AS $function$
DECLARE
    read_fragment CONSTANT text := $sql$
        SELECT current_setting('pgxc_node_name')::name, age_hops._read_hop(%L::name, %L::text[])
        $sql$;
    left_reply text;
    right_reply text;
    actual_left_node name;
    actual_right_node name;
    via_keys text[];
BEGIN
    IF left_dn IS NULL OR left_dn = '' OR left_graph IS NULL OR left_graph = ''
       OR right_dn IS NULL OR right_dn = '' OR right_graph IS NULL OR right_graph = ''
       OR start_key IS NULL OR start_key COLLATE "C" !~ '^[A-Za-z0-9_-]{1,64}$' THEN
        RAISE EXCEPTION 'two_hop requires two DN names, two graph names, and an ASCII start key'
            USING ERRCODE = '22023';
    END IF;

    IF left_dn = right_dn THEN
        RAISE EXCEPTION 'two_hop requires two distinct data nodes' USING ERRCODE = '22023';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pgxc_node AS n WHERE n.node_name = left_dn AND n.node_type = 'D') THEN
        RAISE EXCEPTION '% is not a data node in pgxc_node', left_dn USING ERRCODE = '42704';
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_catalog.pgxc_node AS n WHERE n.node_name = right_dn AND n.node_type = 'D') THEN
        RAISE EXCEPTION '% is not a data node in pgxc_node', right_dn USING ERRCODE = '42704';
    END IF;

    EXECUTE format('EXECUTE DIRECT ON (%I) %L', left_dn,
                   format(read_fragment, left_graph, ARRAY[start_key]))
    INTO STRICT actual_left_node, left_reply;

    SELECT ARRAY(
        SELECT DISTINCT h.destination_key COLLATE "C"
        FROM jsonb_to_recordset(left_reply::jsonb) AS h(destination_key text)
    ) INTO via_keys;

    EXECUTE format('EXECUTE DIRECT ON (%I) %L', right_dn,
                   format(read_fragment, right_graph, via_keys))
    INTO STRICT actual_right_node, right_reply;

    IF actual_left_node IS DISTINCT FROM left_dn OR actual_right_node IS DISTINCT FROM right_dn THEN
        RAISE EXCEPTION 'two_hop contacted nodes (%, %), expected (%, %)',
            actual_left_node, actual_right_node, left_dn, right_dn USING ERRCODE = '08006';
    END IF;

    RETURN QUERY
    SELECT l.source_key, l.edge_key, l.destination_key, r.edge_key,
           r.destination_key, actual_left_node, actual_right_node
    FROM jsonb_to_recordset(left_reply::jsonb) AS l(source_key text, edge_key text, destination_key text)
    JOIN jsonb_to_recordset(right_reply::jsonb) AS r(source_key text, edge_key text, destination_key text)
      ON l.destination_key COLLATE "C" = r.source_key COLLATE "C";
END;
$function$;

REVOKE ALL ON FUNCTION age_hops._read_hop(name, text[]) FROM PUBLIC;
REVOKE ALL ON FUNCTION age_hops.two_hop(name, name, name, name, text) FROM PUBLIC;

COMMIT;
