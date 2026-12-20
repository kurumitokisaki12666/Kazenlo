"""No remote dependencies. Exercises the packaged API and the real HTTP data path."""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import http.client, json, socket, subprocess, sys, tempfile, threading, time
from pathlib import Path

class Origin(BaseHTTPRequestHandler):
    def log_message(self,*args):
        pass

    def do_GET(self):
        if self.path=="/socket":
            if self.headers.get("Connection","").lower()!="upgrade" or self.headers.get("Upgrade","").lower()!="websocket":
                self.send_error(400)
                return
            self.protocol_version="HTTP/1.1"
            self.send_response(101)
            self.send_header("Upgrade","websocket")
            self.send_header("Connection","Upgrade")
            self.send_header("Sec-WebSocket-Accept","s3pPLMBiTxaQ9kYGzzhZRbK+xOo=")
            self.end_headers()
            if self.rfile.read(8)==b"\x81\x82abcd\t\x0b":
                self.wfile.write(b"\x81\x02hi")
            self.close_connection=True
            return
        body=self.headers.get("X-QA","none").encode()
        self.send_response(200)
        self.send_header("Content-Length",str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def free_port():
    with socket.socket() as s:
        s.bind(("127.0.0.1",0))
        return s.getsockname()[1]


def test(exe,d,origin):
    mixed,ctl=free_port(),free_port()
    assert mixed!=ctl
    def query(method,path,data=None,code=200):
        c=http.client.HTTPConnection('127.0.0.1',ctl,timeout=3)
        try:
            c.request(method,path,None if data is None else json.dumps(data),{"Content-Type":"application/json"})
            r=c.getresponse()
            assert r.status==code,(path,r.status)
            return json.loads(r.read() or b"{}")
        finally:
            c.close()

    def get(path):
        c=http.client.HTTPConnection('127.0.0.1',mixed,timeout=3)
        c.request('GET',f'http://127.0.0.1:{origin}/{path}',headers={'X-QA':'old'})
        r=c.getresponse()
        if path=="script":
            assert r.getheader("X-Hook")=="accepted"
        ret=(r.status,r.read(),r.getheader('Location'))
        c.close()
        return ret

    cfg=d/'qa.yaml'
    cfg.write_text(f"mixed-port: {mixed}\nexternal-controller: 127.0.0.1:{ctl}\nrules: ['MATCH,DIRECT']\n")
    p=subprocess.Popen([exe,str(cfg)],cwd=d,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:
        for _ in range(60):
            if p.poll() is not None:
                raise RuntimeError("core exited")
            try:
                query('GET','/version')
                break
            except OSError:
                time.sleep(.1)
        assert get('origin')[:2]==(200,b'old')
        assert query("GET","/rules/diagnose?host=example.invalid&port=443&network=tcp")["target"]=="DIRECT"
        rules=dict(enabled=True,map_locals=[dict(id="map",pattern="/local$",body="local")],
                   url_rewrites=[dict(id="deny",pattern="/deny$",mode="reject",replacement=""),
                                 dict(id="redirect",pattern="/next$",mode="307",replacement="/new")],
                   header_rewrites=[dict(id="header",pattern="/header$",header="X-QA",value="new")])
        rules['url_rewrites'][1].update(pattern="^http://.*/next$",replacement="https://example.invalid/new")
        rules['scripts']=[dict(id='a',name='req',enabled=True,pattern='/script$',hook_type='http-request',script='if method=GET set X-QA: scripted'),
                          dict(id='b',name='res',enabled=True,pattern='/script$',hook_type='http-response',script='if status=200 set X-Hook: accepted')]
        query("PUT","/rewrite",rules,204)
        for scheme in ('http','ws'):
            with socket.create_connection(('127.0.0.1',mixed),timeout=5) as ws:
                ws.sendall((f"GET {scheme}://127.0.0.1:{origin}/socket HTTP/1.1\r\nHost: 127.0.0.1:{origin}\r\nConnection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Key: dGhlIHNhbXBsZSBub25jZQ==\r\nSec-WebSocket-Version: 13\r\n\r\n").encode())
                f=ws.makefile("rb")
                assert b"101 Switching Protocols" in f.readline()
                while f.readline() not in (b"\r\n",b""): pass
                ws.sendall(b"\x81\x82abcd\x09\x0b")
                assert f.read(4)==b"\x81\x02hi"
                f.close()
        print("PASS WebSocket Upgrade 101 and masked bidirectional frames under unrelated rewrite")
        assert get("script")[:2]==(200,b"scripted")
        bad=json.loads(json.dumps(rules))
        bad["scripts"][0]["script"]="set Content-Length: 11"
        query("PUT","/rewrite",bad,400)
        assert get("script")[:2]==(200,b"scripted")
        print("PASS request + response scripts and invalid script rollback")
        active=json.loads(json.dumps(rules))
        active["scripts"][0]["script"]="js: return {'X-QA':method.toLowerCase()}"
        active["scripts"][1]["script"]="js: if(status===200)return {'X-Hook':'accepted'}"
        query("PUT","/rewrite",active,204)
        from concurrent.futures import ThreadPoolExecutor
        with ThreadPoolExecutor(8) as group:
            assert list(group.map(lambda _:get("script")[:2],range(8)))==[(200,b"get")]*8
        print('PASS 8 concurrent QuickJS header requests')
        assert get("script")[:2]==(200,b"get")
        query("PUT","/rewrite",rules,204)
        print("PASS QuickJS over plain HTTP")
        slow=json.loads(json.dumps(active))
        slow["scripts"][0].update(pattern="/slow$",script="js: if (method==='GET'){let t=Date.now();while(Date.now()-t<18){}} return {'X-QA':'slow'}")
        query("PUT","/rewrite",slow,204)
        def run_slow(_):
            try: return get("slow")[:2]
            except (OSError,http.client.HTTPException): return None
        with ThreadPoolExecutor(96) as workers:
            jobs=[workers.submit(run_slow,i) for i in range(80)]
            time.sleep(.04)
            assert any(not f.done() for f in jobs)
            assert list(workers.map(lambda _:get("plain")[:2],range(16)))==[(200,b'old')]*16
            executed=sum(f.result()==(200,b'slow') for f in jobs)
            assert executed>0
            print(f'PASS 16/16 plain during 80 concurrent JS, {executed}/80 slow requests completed')
        query("PUT","/rewrite",rules,204)
        assert get('local')[:2]==(200,b'local')
        assert get('deny')[0]==403
        assert get('next')==(307,b'','https://example.invalid/new')
        assert get('header')[:2]==(200,b'new')
        print("PASS map local, deny, 307, request header and rule diagnosis")
        for k,v in [('header','Content-Length'),('value','a\r\nHost: test'),('pattern','[')]:
            bad=json.loads(json.dumps(rules))
            bad['header_rewrites'][0][k]=v
            query("PUT","/rewrite",bad,400)
            assert get("header")[:2]==(200,b'new')
        print("PASS invalid rewrite rejected without replacing live state")
        time.sleep(.4)
        value=query("GET","/stats/policies")
        assert value['downloadTotal']>0 and len(value['policies'])>0
        assert any(len(item['hourly'])==24 and sum(item['hourly'])>0 for item in value['policies'])
        query("DELETE","/stats/policies",code=204)
        assert not query("GET","/stats/policies")['policies']
        print("PASS real policy traffic, hourly buckets and reset")
    finally:
        p.terminate()
        p.wait(6)


if __name__=="__main__":
    ThreadingHTTPServer.request_queue_size=128
    with tempfile.TemporaryDirectory() as d, ThreadingHTTPServer(('127.0.0.1',0),Origin) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            test(Path(sys.argv[1]).resolve(),Path(d),server.server_port)
        finally:
            server.shutdown()
