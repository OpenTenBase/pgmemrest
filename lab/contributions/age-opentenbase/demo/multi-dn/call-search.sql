BEGIN READ ONLY;
SELECT 'AGE_PATH_RESULT|' || row_to_json(path)::text
FROM age_hops.search_paths(:'fragment', :'start_key', :hop_count) AS path;
COMMIT;
