\set ON_ERROR_STOP on
CREATE OR REPLACE FUNCTION memory_upsert(p_user text,p_text text,p_vec vector)
 RETURNS jsonb LANGUAGE plpgsql AS $$
DECLARE best memories%ROWTYPE; contra memories%ROWTYPE; sim float8:=0; mid text; merged text;
BEGIN
 IF p_user IS DISTINCT FROM current_setting('app.user_id',true) THEN
  RAISE EXCEPTION 'user context mismatch' USING ERRCODE='42501'; END IF;
 IF p_text IS NULL OR btrim(p_text)='' THEN RAISE EXCEPTION 'empty memory'; END IF;
 SELECT m.* INTO contra FROM memories m WHERE m.user_id=p_user AND EXISTS (
  SELECT 1 FROM memory_contradictions c WHERE
  (memory_affirmed(p_text,c.a) AND memory_affirmed(m.memory,c.b)) OR
  (memory_affirmed(p_text,c.b) AND memory_affirmed(m.memory,c.a)))
 ORDER BY m.updated_at DESC,m.id LIMIT 1;
 SELECT m.* INTO best FROM memories m WHERE m.user_id=p_user
 ORDER BY greatest(1-(m.embedding <=> p_vec),memory_lexical_sim(p_text,m.memory),
 memory_concept_sim(p_text,m.memory)) DESC,m.id LIMIT 1;
 IF best.id IS NOT NULL THEN sim:=greatest(1-(best.embedding <=> p_vec),
 memory_lexical_sim(p_text,best.memory),memory_concept_sim(p_text,best.memory)); END IF;
 IF contra.id IS NOT NULL THEN
  -- Remove every contradictory old fact, rather than leaving another stale duplicate.
  INSERT INTO memory_history(memory_id,user_id,operation,old_value)
  SELECT m.id,p_user,'DELETE',m.memory FROM memories m WHERE m.user_id=p_user AND EXISTS (
   SELECT 1 FROM memory_contradictions c WHERE
   (memory_affirmed(p_text,c.a) AND memory_affirmed(m.memory,c.b)) OR
   (memory_affirmed(p_text,c.b) AND memory_affirmed(m.memory,c.a)));
  DELETE FROM memories m WHERE m.user_id=p_user AND EXISTS (
   SELECT 1 FROM memory_contradictions c WHERE
   (memory_affirmed(p_text,c.a) AND memory_affirmed(m.memory,c.b)) OR
   (memory_affirmed(p_text,c.b) AND memory_affirmed(m.memory,c.a)));
 ELSIF best.id IS NOT NULL AND sim>=.95 THEN
  INSERT INTO memory_history(memory_id,user_id,operation,old_value,new_value)
  VALUES(best.id,p_user,'NOOP',best.memory,p_text);
  RETURN jsonb_build_object('event','NOOP','memory_id',best.id,'memory',best.memory,'similarity',sim);
 ELSIF best.id IS NOT NULL AND sim>=.80 THEN
  merged:=best.memory || '；' || p_text;
  UPDATE memories SET memory=merged,embedding=memory_embedding(merged),updated_at=now(),categories=memory_category(merged)
  WHERE user_id=p_user AND id=best.id;
  INSERT INTO memory_history(memory_id,user_id,operation,old_value,new_value)
  VALUES(best.id,p_user,'UPDATE',best.memory,merged);
  RETURN jsonb_build_object('event','UPDATE','memory_id',best.id,'memory',merged,'similarity',sim);
 END IF;
 INSERT INTO memories(user_id,memory,categories,embedding) VALUES(p_user,p_text,memory_category(p_text),p_vec)
 RETURNING id INTO mid;
 INSERT INTO memory_history(memory_id,user_id,operation,new_value) VALUES(mid,p_user,'ADD',p_text);
 RETURN jsonb_build_object('event',CASE WHEN contra.id IS NULL THEN 'ADD' ELSE 'DELETE' END,
 'memory_id',mid,'memory',p_text,'deleted_memory',contra.memory,'similarity',sim);
END $$;
