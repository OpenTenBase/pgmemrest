\set ON_ERROR_STOP on
\pset pager off

SELECT version(), current_database(), inet_server_port();
SELECT node_name, node_type, node_port FROM pgxc_node ORDER BY node_name;
CREATE EXTENSION IF NOT EXISTS age;
LOAD 'age';
SET search_path TO ag_catalog, public;

SELECT extname, extversion FROM pg_extension WHERE extname = 'age';
SELECT create_graph('official_smoke');

SELECT * FROM cypher('official_smoke', $cypher$
    RETURN 1 + 2 AS value
$cypher$) AS result(value agtype);

SELECT create_vlabel('official_smoke', 'Station');
SELECT create_elabel('official_smoke', 'Trail');

INSERT INTO official_smoke."Station" (properties)
VALUES ('{"name":"Ridge"}'), ('{"name":"Lake"}');

INSERT INTO official_smoke."Trail" (start_id, end_id, properties)
SELECT source.id, destination.id, '{"length":7}'
FROM official_smoke."Station" AS source, official_smoke."Station" AS destination
WHERE source.properties = '{"name":"Ridge"}'::agtype
  AND destination.properties = '{"name":"Lake"}'::agtype;

EXECUTE DIRECT ON (dn0001) $remote$
    SELECT pgxc_node_str() AS node, id, start_id, end_id, properties
    FROM official_smoke."Trail"
$remote$;

EXECUTE DIRECT ON (dn0002) $remote$
    SELECT pgxc_node_str() AS node, id, start_id, end_id, properties
    FROM official_smoke."Trail"
$remote$;

\ir read-smoke.sql
\ir unsupported-smoke.sql
