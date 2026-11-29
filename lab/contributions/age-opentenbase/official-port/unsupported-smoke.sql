\set ON_ERROR_STOP on

LOAD 'age';
SET search_path TO ag_catalog, public;

DO $test$
BEGIN
    BEGIN
        PERFORM * FROM cypher('official_smoke', $cypher$
            CREATE (:Station {name: 'Unexpected'})
        $cypher$) AS result(value agtype);
        RAISE EXCEPTION 'Expected Cypher write to return 0A000';
    EXCEPTION WHEN feature_not_supported THEN
        RAISE NOTICE 'Cypher write returned % (%)', SQLSTATE, SQLERRM;
    END;

    BEGIN
        PERFORM * FROM cypher('official_smoke', $cypher$
            MATCH (n) RETURN n
        $cypher$) AS result(value agtype);
        RAISE EXCEPTION 'Expected unlabeled projection to return 0A000';
    EXCEPTION WHEN feature_not_supported THEN
        RAISE NOTICE 'Unlabeled projection returned % (%)', SQLSTATE, SQLERRM;
    END;

    BEGIN
        PERFORM * FROM cypher('official_smoke', $cypher$
            MATCH (a:Station)-[r:Trail*1..2]->(b:Station) RETURN r
        $cypher$) AS result(value agtype);
        RAISE EXCEPTION 'Expected variable-length MATCH to return 0A000';
    EXCEPTION WHEN feature_not_supported THEN
        RAISE NOTICE 'Variable-length MATCH returned % (%)', SQLSTATE, SQLERRM;
    END;
END
$test$;
