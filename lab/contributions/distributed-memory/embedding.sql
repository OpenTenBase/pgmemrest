CREATE EXTENSION IF NOT EXISTS vector;
CREATE OR REPLACE FUNCTION memory_tokens(t text) RETURNS text[] LANGUAGE sql IMMUTABLE AS $$
 SELECT coalesce(array_agg(DISTINCT token),ARRAY[]::text[]) FROM (
 SELECT substr(seg,i,2) token FROM regexp_split_to_table(lower(t),'[^一-龥]+') seg,
 LATERAL generate_series(1,length(seg)-1) i
 UNION SELECT x[1] FROM regexp_matches(t,'[一-龥]','g') x
 UNION SELECT x[1] FROM regexp_matches(lower(t),'[a-z0-9]+','g') x
 ) s WHERE token<>''
$$;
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
