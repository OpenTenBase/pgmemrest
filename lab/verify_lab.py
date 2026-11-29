"""Independent checks mapped to the published lab; NOT the missing official checker."""
import argparse
import concurrent.futures
import json
import math
import sys
import urllib.request
import urllib.error
from pathlib import Path
from mem_server import db,embed

BASE='http://127.0.0.1:8090'
checks=[]; evidence={}
def api(path,data=None):
    request=urllib.request.Request(BASE+path,data=json.dumps(data,ensure_ascii=False).encode() if data is not None else None,
        headers={'Content-Type':'application/json'})
    with urllib.request.urlopen(request,timeout=60) as res:return json.load(res)
def check(name,condition,detail=None):
    checks.append({'name':name,'passed':bool(condition),'detail':detail})
    print(('PASS ' if condition else 'FAIL ')+name,flush=True)
def sql(user,query,params=()):
    with db(user) as cur:
        cur.execute(query,params)
        return [dict(x) for x in cur.fetchall()] if cur.description else []
def write(text,user='alice'):
    return api('/v1/memories',{'user_id':user,'messages':[text]})['results'][0]
def memories(user='alice'):return api('/v2/memories',{'user_id':user})['results']

def run(fresh_install=False):
    ping=api('/v1/ping');evidence['ping']=ping
    check('HTTP ping uses real OpenTenBase',ping.get('db_ok') and ping.get('backend')=='lab-opentenbase')
    check('Service uses non-superuser role',ping.get('u')=='memory_student')
    if fresh_install:
        check('Alice seed rows visible before reset', len(memories()) == 2)
    api('/v1/reset',{})
    check('Two Alice seeds',len(memories())==2)
    check('256-dimensional vector installed',len(json.loads(embed('测试')))==256)
    loc=sql('alice',"SELECT pclocatortype FROM pgxc_class WHERE pcrelid='memories'::regclass")
    check('memories is SHARD distributed',loc[0]['pclocatortype']=='S')
    check('User column in shard key',sql('alice',"SELECT a.attname FROM pgxc_class c JOIN pg_attribute a ON a.attrelid=c.pcrelid AND a.attnum=c.discolnums[0] WHERE c.pcrelid='memories'::regclass")[0]['attname']=='user_id')
    script=['alice 最近在学 Rust 编程语言','alice 是素食者，平时不吃肉','alice 最近开始吃鸡胸肉了','alice 说过她不吃肉']
    events=[write(t) for t in script];evidence['four_acts']=events
    for i,(event,want) in enumerate(zip(events,['ADD','NOOP','DELETE','ADD'])):
        check(f'Act {i+1}: {want}',event['event']==want,event)
    rows=memories();evidence['after_four']=rows
    check('Contradictory vegetarian seed removed',not any('素食' in r['memory'] for r in rows))
    check('New chicken fact retained',any('鸡胸肉' in r['memory'] for r in rows))
    check('Negated report retained separately',any(r['memory']==script[3] for r in rows))
    coffee=[write('alice 平时喜欢喝拿铁咖啡'),write('alice 每天早上都要喝一杯手冲咖啡')]
    evidence['coffee']=coffee
    check('First coffee fact ADD',coffee[0]['event']=='ADD',coffee[0])
    check('Related coffee fact UPDATE',coffee[1]['event']=='UPDATE',coffee[1])
    rows=memories(); coffees=[r for r in rows if '咖啡' in r['memory']]
    check('Merged coffee includes both facts',len(coffees)==1 and '拿铁' in coffees[0]['memory'] and '手冲' in coffees[0]['memory'])
    delta=sql('alice',"SELECT max(abs(a-b)) delta FROM memories m, LATERAL unnest(m.embedding::float4[],memory_embedding(m.memory)::float4[]) AS u(a,b) WHERE m.user_id='alice'")
    check('Stored embeddings match stored text',float(delta[0]['delta'] or 0)<1e-6)
    queries=[('alice 平时吃什么','鸡胸肉|吃肉'),('alice 喜欢看什么电影','电影'),('alice 在学什么','Rust')]
    import re
    for q,pattern in queries:
        result=api('/v2/memories/search',{'user_id':'alice','query':q})['results']
        evidence[q]=result
        check('Top retrieval: '+q,bool(result) and re.search(pattern,result[0]['memory']) is not None,result[:1])
    result=evidence[queries[0][0]]
    check('Ranking descending',all(a['final_score']>=b['final_score'] for a,b in zip(result,result[1:])))
    check('Score equals cosine × weight × recency',all(abs(r['final_score']-r['similarity']*r['category_weight']*r['recency'])<1e-10 for r in result))
    history=api('/v1/history?user_id=alice')['results'];evidence['history']=history
    check('Audit contains all four operations',set(r['operation'] for r in history)=={'ADD','UPDATE','DELETE','NOOP'})
    check('DELETE audit preserves old value',any(r['operation']=='DELETE' and '素食' in (r['old_value'] or '') for r in history))
    api('/v1/reset',{'user_id':'bob'})
    check('Bob HTTP cannot see Alice',memories('bob')==[])
    check('Bob SQL RLS without WHERE sees zero',sql('bob','SELECT count(*) n FROM memories')[0]['n']==0)
    try:
        sql('bob',"INSERT INTO memories(user_id,memory,embedding) VALUES('alice','intrusion',memory_embedding('intrusion'))")
        blocked=False
    except Exception:blocked=True
    check('RLS blocks cross-user INSERT',blocked)
    check('Empty search returns []',api('/v2/memories/search',{'user_id':'bob','query':'food'})['results']==[])
    # Additional checks beyond the 28 core independent checks.
    check('SQL/Python embedding parity',sql('alice',"SELECT (memory_embedding(%s) <-> %s::vector) d",('alice 喜欢电影',embed('alice 喜欢电影')))[0]['d']<1e-6)
    before=len(memories())
    with concurrent.futures.ThreadPoolExecutor(max_workers=4) as pool:
        results=list(pool.map(lambda _:write('alice 喜欢在周末骑独轮车'),range(4)))
    check('Concurrent duplicate writes create one memory',len(memories())==before+1 and sum(r['event']=='ADD' for r in results)==1,results)
    try: api('/v1/memories',{'user_id':'alice','messages':['']}); bad=False
    except urllib.error.HTTPError as exc:bad=exc.code==400
    check('Empty input HTTP 400',bad)
    evidence['checks']=checks
    evidence['note']='Independent lab verification, not the absent official checker.py.'
    Path('evidence/verification.json').write_text(json.dumps(evidence,ensure_ascii=False,indent=2,default=str),encoding='utf8')
    failed=[c for c in checks if not c['passed']]
    print(f'RESULT {len(checks)-len(failed)}/{len(checks)} passed',flush=True)
    return bool(failed)
if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--base-url', default=BASE)
    parser.add_argument('--fresh-install', action='store_true',
                        help='Check initial Alice seeds before resetting fixtures')
    args = parser.parse_args()
    BASE = args.base_url.rstrip('/')
    sys.exit(run(fresh_install=args.fresh_install))
