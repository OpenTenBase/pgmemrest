\set ON_ERROR_STOP on
CREATE OR REPLACE FUNCTION search_memories(p_user text,p_query vector,p_limit int DEFAULT 5)
 RETURNS jsonb LANGUAGE sql STABLE AS $$
 SELECT coalesce(jsonb_agg(to_jsonb(r) ORDER BY r.final_score DESC,r.id),'[]'::jsonb) FROM (
 SELECT id,memory,categories,1-(embedding <=> p_query) similarity,
 (CASE categories WHEN 'semantic' THEN .6 WHEN 'episodic' THEN .3 ELSE .1 END) category_weight,
 exp(-.01*extract(day FROM now()-updated_at)) recency,
 (1-(embedding <=> p_query)) *
 (CASE categories WHEN 'semantic' THEN .6 WHEN 'episodic' THEN .3 ELSE .1 END) *
 exp(-.01*extract(day FROM now()-updated_at)) final_score,updated_at
 FROM memories WHERE user_id=p_user AND p_user=current_setting('app.user_id',true)
 ORDER BY final_score DESC,id LIMIT greatest(0,least(p_limit,100))
 ) r
$$;
