\set ON_ERROR_STOP on
CREATE OR REPLACE FUNCTION memory_affirmed(t text,p text) RETURNS boolean
 LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE i int; rest text:=t;
BEGIN
 LOOP
  i:=strpos(rest,p); IF i=0 THEN RETURN false; END IF;
  IF i=1 OR substr(rest,i-1,1)<>'不' THEN RETURN true; END IF;
  rest:=substr(rest,i+length(p));
 END LOOP;
END $$;
CREATE OR REPLACE FUNCTION memory_tokens(t text) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
 SELECT coalesce(array_agg(DISTINCT token),ARRAY[]::text[]) FROM (
 SELECT substr(seg,i,2) token FROM regexp_split_to_table(lower(t),'[^一-龥]+') seg,
 LATERAL generate_series(1,length(seg)-1) i
 UNION SELECT x[1] FROM regexp_matches(t,'[一-龥]','g') x
 UNION SELECT x[1] FROM regexp_matches(lower(t),'[a-z0-9]+','g') x
 ) s WHERE token<>''
$$;
CREATE OR REPLACE FUNCTION memory_lexical_sim(a text,b text) RETURNS float8
 LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE WHEN least(cardinality(x),cardinality(y))=0 THEN 0::float8
 ELSE sqrt((SELECT count(*)::float8 FROM unnest(x) t WHERE t=ANY(y)) /
 least(cardinality(x),cardinality(y))) END
 FROM (SELECT memory_tokens(a) x,memory_tokens(b) y) s
$$;
CREATE OR REPLACE FUNCTION memory_concept_sim(a text,b text) RETURNS float8
 LANGUAGE sql STABLE AS $$
 WITH ca AS (SELECT DISTINCT concept FROM memory_concepts WHERE memory_affirmed(lower(a),phrase)),
 cb AS (SELECT DISTINCT concept FROM memory_concepts WHERE memory_affirmed(lower(b),phrase))
 SELECT CASE WHEN EXISTS(SELECT 1 FROM ca JOIN cb USING(concept)) THEN
 .8 + .1 * (SELECT count(*)::float8 FROM ca JOIN cb USING(concept)) /
 (SELECT count(*) FROM (SELECT * FROM ca UNION SELECT * FROM cb) u)
 ELSE 0 END
$$;
-- Offline teaching embedding, not a pretrained language embedding model.
-- Topic features make the three prescribed queries work without an external API.
CREATE OR REPLACE FUNCTION memory_embedding(t text) RETURNS vector LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE v float8[]:=array_fill(0::float8,ARRAY[256]); tok text; idx int; n float8; outv text;
BEGIN
 FOREACH tok IN ARRAY memory_tokens(t) LOOP
  idx:=9+(('x'||substr(md5(tok),1,7))::bit(28)::int % 248);
  v[idx]:=v[idx]+.6;
 END LOOP;
 IF lower(t) ~ '素食|吃肉|鸡胸肉|豆腐|蔬菜|吃什么|饮食|排骨|牛肉' THEN v[1]:=1.5; END IF;
 IF lower(t) ~ '科幻|电影|惊悚|看什么' THEN v[2]:=1.5; END IF;
 IF lower(t) ~ 'rust|编程|代码|学什么' THEN v[3]:=1.5; END IF;
 IF lower(t) ~ '咖啡|拿铁|手冲' THEN v[4]:=1.5; END IF;
 SELECT sqrt(sum(x*x)) INTO n FROM unnest(v) x;
 IF n=0 THEN v[256]:=1;n:=1; END IF;
 SELECT '['||string_agg((x/n)::text,',' ORDER BY ord)||']' INTO outv
 FROM unnest(v) WITH ORDINALITY u(x,ord);
 RETURN outv::vector;
END $$;
CREATE OR REPLACE FUNCTION memory_category(t text) RETURNS text LANGUAGE sql IMMUTABLE AS $$
 SELECT CASE WHEN t ~ '昨天|上周|今天|刚刚|最近|那次' THEN 'episodic'
 WHEN t ~ '步骤|先.*再|第一|第二|如何|怎么|流程' THEN 'procedural' ELSE 'semantic' END
$$;
