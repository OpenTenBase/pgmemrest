"""OpenTenBase-backed mini-Mem0 lab. All decisions and ranking execute in SQL."""
import hashlib
import json
import math
import os
import re
from contextlib import contextmanager
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from urllib.parse import urlparse, parse_qs
import psycopg2
from psycopg2.extras import RealDictCursor

DSN = os.getenv('PGCONN', 'host=otb-node1 port=11003 dbname=lab user=memory_student')
SEED = [
 ('alice', 'alice 是素食者，平时不吃肉，喜欢吃蔬菜和豆腐', 90),
 ('alice', 'alice 喜欢看科幻电影，不喜欢惊悚片', 60),
]

def tokens(text):
    text = text.lower()
    result = set(re.findall(r'[a-z0-9]+', text))
    result.update(re.findall(r'[\u4e00-\u9fff]', text))
    for seg in re.findall(r'[\u4e00-\u9fff]+', text):
        result.update(seg[i:i+2] for i in range(len(seg)-1))
    return result

def embed(text):
    """Deterministic offline teaching embedding: lexical hash + topic features."""
    v = [0.] * 256
    for token in tokens(text):
        v[8 + int(hashlib.md5(token.encode()).hexdigest()[:7],16) % 248] += .6
    for i, pattern in enumerate([
        '素食|吃肉|鸡胸肉|豆腐|蔬菜|吃什么|饮食|排骨|牛肉',
        '科幻|电影|惊悚|看什么', 'rust|编程|代码|学什么', '咖啡|拿铁|手冲']):
        if re.search(pattern,text.lower()): v[i] = 1.5
    norm = math.sqrt(sum(x*x for x in v))
    if not norm: v[-1] = 1.; norm=1.
    return '[' + ','.join(str(x/norm) for x in v) + ']'

@contextmanager
def db(user):
    if not isinstance(user,str) or not user.strip() or len(user)>100:
        raise ValueError('user_id must be a nonempty string of at most 100 characters')
    conn = psycopg2.connect(DSN,connect_timeout=5)
    try:
        with conn:
            with conn.cursor(cursor_factory=RealDictCursor) as cur:
                cur.execute("SELECT set_config('app.user_id',%s,true)",(user,))
                # All writes for a user use the same CN-local transaction lock.
                cur.execute('SELECT pg_advisory_xact_lock(hashtext(%s))',(user,))
                yield cur
    finally: conn.close()

def reset(user='alice'):
    with db(user) as cur:
        cur.execute('DELETE FROM memory_history WHERE user_id=%s',(user,))
        cur.execute('DELETE FROM memories WHERE user_id=%s',(user,))
        for uid,text,days in SEED:
            if uid==user:
                cur.execute('''INSERT INTO memories(user_id,memory,categories,embedding,created_at,updated_at)
                  VALUES(%s,%s,'semantic',%s::vector,now()-%s*interval '1 day',now()-%s*interval '1 day')''',
                  (user,text,embed(text),days,days))
    return {'status':'ok','user_id':user,'seed_count':sum(uid==user for uid,_,_ in SEED)}

def list_rows(user,history=False):
    with db(user) as cur:
        if history:
            cur.execute('SELECT * FROM memory_history WHERE user_id=%s ORDER BY occurred_at,id',(user,))
        else:
            cur.execute('''SELECT id,user_id,memory,categories,created_at,updated_at
              FROM memories WHERE user_id=%s ORDER BY updated_at DESC,id''',(user,))
        return [dict(r) for r in cur.fetchall()]

def add(user,messages):
    if not isinstance(messages,list) or not messages or len(messages)>50:
        raise ValueError('messages must contain 1..50 strings or content objects')
    results=[]
    with db(user) as cur:
        for message in messages:
            text=message.get('content') if isinstance(message,dict) else message
            if not isinstance(text,str) or not text.strip() or len(text)>10000:
                raise ValueError('memory must contain 1..10000 characters')
            cur.execute('SELECT memory_upsert(%s,%s,%s::vector) result',(user,text,embed(text)))
            results.append(cur.fetchone()['result'])
    return {'results':results}

def search(user,query,limit=5):
    if not isinstance(query,str) or not query.strip() or len(query)>10000:
        raise ValueError('query must contain 1..10000 characters')
    with db(user) as cur:
        cur.execute('SELECT search_memories(%s,%s::vector,%s) result',(user,embed(query),max(0,min(int(limit),100))))
        return {'results':cur.fetchone()['result']}

class Handler(BaseHTTPRequestHandler):
    def reply(self,status,data):
        body=json.dumps(data,ensure_ascii=False,default=str).encode()
        self.send_response(status)
        self.send_header('Content-Type','application/json; charset=utf-8')
        self.send_header('Content-Length',str(len(body)))
        self.end_headers();self.wfile.write(body)

    def do_GET(self):
        path=urlparse(self.path)
        try:
            if path.path=='/v1/ping':
                with db('healthcheck') as cur:
                    cur.execute('SELECT current_user u,current_database() d')
                    info=dict(cur.fetchone())
                return self.reply(200,dict(status='ok',backend='lab-opentenbase',db_ok=True,**info))
            if path.path=='/v1/history':
                user=parse_qs(path.query).get('user_id',['alice'])[0]
                return self.reply(200,{'results':list_rows(user,True)})
            if path.path=='/':
                body=Path(__file__).with_name('index.html').read_bytes()
                self.send_response(200);self.send_header('Content-Type','text/html; charset=utf-8')
                self.send_header('Content-Length',str(len(body)));self.end_headers();self.wfile.write(body);return
            self.reply(404,{'error':'not found'})
        except Exception as exc: self.reply(500,{'error':str(exc)})

    def do_POST(self):
        try:
            size=int(self.headers.get('Content-Length','0'))
            if size>1024*1024: return self.reply(413,{'error':'request too large'})
            data=json.loads(self.rfile.read(size) or b'{}')
            user=data.get('user_id','alice')
            if self.path=='/v1/reset': result=reset(user)
            elif self.path=='/v1/memories': result=add(user,data.get('messages'))
            elif self.path=='/v2/memories': result={'results':list_rows(user)}
            elif self.path=='/v2/memories/search': result=search(user,data.get('query'),data.get('limit',5))
            else: return self.reply(404,{'error':'not found'})
            self.reply(200,result)
        except (ValueError,TypeError) as exc:self.reply(400,{'error':str(exc)})
        except Exception as exc:self.reply(500,{'error':str(exc)})

if __name__=='__main__':
    print('OpenTenBase memory lab listening on :8090',flush=True)
    ThreadingHTTPServer(('0.0.0.0',8090),Handler).serve_forever()
