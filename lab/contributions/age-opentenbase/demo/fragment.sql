-- Called inside a transaction in a direct DN session. The disposable fixtures
-- supply explicit graphids and use the AGE 1.5.0 layout for named-label reads.
CREATE SCHEMA :"fragment";
CREATE TABLE :"fragment"."Vertex" (
    id ag_catalog.graphid NOT NULL,
    properties ag_catalog.agtype NOT NULL
);
CREATE TABLE :"fragment"."LINK" (
    id ag_catalog.graphid NOT NULL,
    start_id ag_catalog.graphid NOT NULL,
    end_id ag_catalog.graphid NOT NULL,
    properties ag_catalog.agtype NOT NULL
);

INSERT INTO ag_catalog.ag_graph (name, namespace)
VALUES (:'fragment', format('%I', :'fragment')::regnamespace);

INSERT INTO ag_catalog.ag_label (name, graph, id, kind, relation, seq_name)
SELECT 'Vertex', g.oid, '3', 'v', format('%I.%I', :'fragment', 'Vertex')::regclass, 'Vertex_id_seq'
FROM ag_catalog.ag_graph AS g WHERE g.name = :'fragment';

INSERT INTO ag_catalog.ag_label (name, graph, id, kind, relation, seq_name)
SELECT 'LINK', g.oid, '4', 'e', format('%I.%I', :'fragment', 'LINK')::regclass, 'LINK_id_seq'
FROM ag_catalog.ag_graph AS g WHERE g.name = :'fragment';
