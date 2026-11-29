\set ON_ERROR_STOP on
\pset pager off

LOAD 'age';
SET search_path TO ag_catalog, public;

SELECT * FROM cypher('official_smoke', $cypher$
    EXPLAIN (VERBOSE, COSTS OFF)
    MATCH (a:Station)-[r:Trail]->(b:Station)
    RETURN a.name AS source, b.name AS destination, r.length AS distance
$cypher$) AS result(source agtype, destination agtype, distance agtype);

SELECT * FROM cypher('official_smoke', $cypher$
    MATCH (a:Station)-[r:Trail]->(b:Station)
    RETURN a.name AS source, b.name AS destination, r.length AS distance
$cypher$) AS result(source agtype, destination agtype, distance agtype);

SELECT * FROM cypher('official_smoke', $cypher$
    MATCH (a:Station)-[r:Trail]->(b:Station)
    RETURN a, r, b
$cypher$) AS result(source agtype, trail agtype, destination agtype);

DO $test$
DECLARE
    matches integer;
    total integer;
    reversed integer;
BEGIN
    SELECT count(*), count(*) FILTER (
        WHERE source = '"Ridge"'::agtype
          AND destination = '"Lake"'::agtype
          AND distance = '7'::agtype
    ) INTO total, matches
    FROM cypher('official_smoke', $cypher$
        MATCH (a:Station)-[r:Trail]->(b:Station)
        RETURN a.name AS source, b.name AS destination, r.length AS distance
    $cypher$) AS result(source agtype, destination agtype, distance agtype);

    SELECT count(*) INTO reversed
    FROM cypher('official_smoke', $cypher$
        MATCH (a:Station)-[r:Trail]->(b:Station)
        WHERE a.name = 'Lake' AND b.name = 'Ridge'
        RETURN r
    $cypher$) AS result(trail agtype);

    IF total <> 1 OR matches <> 1 OR reversed <> 0 THEN
        RAISE EXCEPTION 'Unexpected total %, expected trail %, reverse trail %',
                        total, matches, reversed;
    END IF;
END
$test$;
