BEGIN READ ONLY;
SELECT * FROM age_hops.two_hop(:'left_dn', :'left_graph', :'right_dn', :'right_graph', :'start_key');
COMMIT;
