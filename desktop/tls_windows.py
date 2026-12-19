"""Disposable loopback-only TLS origin, dedicated client trust, no system installation."""
import http.client
import json
import os
from pathlib import Path
import shutil
import ssl
import subprocess
import sys
import tempfile
import threading
import time

from gateway_windows import Origin, ThreadingHTTPServer, free_port

HOST = "127.0.0.1"


class Fixture(Origin):
    # Map Local verifies the TLS origin then closes without sending an HTTP request.
    def handle(self):
        try:
            super().handle()
        except (ConnectionResetError, ConnectionAbortedError):
            if getattr(self, "requestline", ""):
                raise

    def do_POST(self):
        data = self.rfile.read(int(self.headers["Content-Length"]))
        self.server.received.append((self.path, data))
        if self.path == "/job":
            self.server.refresh = self.headers.get("X-Refresh")
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("ETag", '"old"')
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        self.server.received.append(self.path)
        super().do_GET()


def certificates(d):
    tool = shutil.which("openssl")
    if not tool:
        raise SystemExit("OpenSSL is required for disposable loopback certificates")

    def run(*args):
        subprocess.run([tool, *args], cwd=d, check=True, capture_output=True)

    for prefix in ["origin", "other"]:
        run("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-days", "1",
            "-subj", "/CN=LocalQA", "-addext", "basicConstraints=critical,CA:TRUE", "-addext", "keyUsage=critical,keyCertSign,cRLSign",
            "-keyout", prefix+".key", "-out", prefix+"-ca.pem")
    (d/"ext").write_text("subjectAltName=IP:127.0.0.1,DNS:localhost\nextendedKeyUsage=serverAuth\nbasicConstraints=CA:FALSE\n")
    for prefix in ["server", "backend"]:
        run("req", "-new", "-newkey", "rsa:2048", "-nodes", "-subj", "/CN=localhost",
            "-keyout", prefix+"-key.pem", "-out", "request.csr")
        run("x509", "-req", "-in", "request.csr", "-CA", "origin-ca.pem", "-CAkey",
            "origin.key", "-CAcreateserial", "-days", "1", "-extfile", "ext", "-out", prefix+".pem")


def exercise(exe, d, port):
    mixed, ctl = free_port(), free_port()
    cfg = d/"local.yaml"
    cfg.write_text(f"mixed-port: {mixed}\nexternal-controller: {HOST}:{ctl}\nrules: ['MATCH,DIRECT']\n")
    ctx = ssl.create_default_context(cafile=str(d/"origin-ca.pem"))
    authority = f"{HOST}:{port}"

    def api(data=None, expected=204, url="/rewrite"):
        c = http.client.HTTPConnection(HOST, ctl, timeout=4)
        try:
            c.request("PUT" if data else "GET", url, json.dumps(data) if data else None,
                      {"Content-Type": "application/json"})
            r = c.getresponse()
            assert r.status == expected, r.status
            return r.read()
        finally:
            c.close()

    def get(path):
        c = http.client.HTTPSConnection(HOST, mixed, context=ctx, timeout=4)
        c.set_tunnel(HOST, port)
        try:
            c.request("GET", path, headers={"Host": authority, "X-QA": "old"})
            r = c.getresponse()
            return r.status, r.read(), r.getheader("X-Reply")
        finally:
            c.close()

    p = subprocess.Popen([exe, str(cfg)], cwd=d, env=dict(os.environ, AVENROUTE_LOCAL_TLS=str(d)),
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    try:
        for _ in range(80):
            try:
                api(expected=200)
                break
            except OSError:
                time.sleep(.1)
        assert get("/js") == (200, b"old", None)
        rules = dict(enabled=True, mitm=dict(enabled=True, hostnames=[authority]),
                     map_locals=[dict(id="local", pattern="/map$", body="test")],
                     scripts=[dict(id="a", name="a", pattern="/js$", hook_type="http-request",
                                   script="js: return {'X-QA':method.toLowerCase()}"),
                              dict(id="b", name="b", pattern="/js$", hook_type="http-response",
                                   script="js: if(status===200)return {'X-Reply':String(status+1)}")])
        api(rules)
        assert get("/js") == (200, b"get", "201")
        assert get("/map") == (200, b"test", None)
        for bad in [dict(enabled=True, hostnames=["*"]), dict(enabled=True, hostnames=["example.invalid:443"]),
                    dict(enabled=True, hostnames=[authority], skip_server_cert_verify=True)]:
            api(dict(rules, mitm=bad), 400)
        api(dict(rules, scripts=[dict(rules["scripts"][0], script="js: return {")]), 400)
        assert get("/js") == (200, b"get", "201")
        def post(secure, endpoint):
            if secure:
                conn = http.client.HTTPSConnection(HOST, mixed, context=ctx, timeout=4)
                conn.set_tunnel("localhost", port)
                url = "/body"
            else:
                conn = http.client.HTTPConnection(HOST, mixed, timeout=4)
                url = f"http://{endpoint}/body"
            try:
                conn.request("POST", url, body=b'{"v":"before"}',
                             headers={"Host": f"localhost:{port}" if secure else endpoint, "Content-Type": "application/json"})
                reply = conn.getresponse()
                data = reply.read()
                assert reply.status == 200 and data == '{"v":"完成"}'.encode(), data
                assert int(reply.getheader("Content-Length")) == len(data)
                assert not reply.getheader("ETag")
            finally:
                conn.close()

        before = dict(id="in", name="in", pattern="/body$", hook_type="request-body",
                      script="js: return body.replace('before','after-in')")
        after = dict(id="out", name="out", pattern="/body$", hook_type="response-body",
                     script="js: return body.replace('after-in','完成')")
        job = dict(id="clock", name="clock", pattern="/clock$", hook_type="cron", interval_seconds=1,
                   script="js: return {'X-QA':String(Date.now())}")
        api(dict(enabled=True, mitm=dict(enabled=True, hostnames=[f"localhost:{port}",authority]),
                 scripts=[before, after, job]))
        post(True,authority)
        with ThreadingHTTPServer((HOST,0),Fixture) as plain:
            plain.received = []
            threading.Thread(target=plain.serve_forever,daemon=True).start()
            try:
                post(False, f"{HOST}:{plain.server_port}")
                assert plain.received == [("/body", b'{"v":"after-in"}')]
            finally:
                plain.shutdown()
        print("PASS plain HTTP loopback bodies and framing")
        def jobs():
            return json.loads(api(expected=200, url="/rewrite/jobs"))
        def until(n):
            for _ in range(50):
                if jobs()[0]["runs"] >= n:
                    return
                time.sleep(.1)
            raise AssertionError("timer did not fire")
        until(1)
        first = int(get("/clock")[1])
        until(2)
        assert int(get("/clock")[1]) > first and jobs()[0]["errors"] == 0
        api(dict(enabled=True, scripts=[dict(job, interval_seconds=0)]), 400)
        assert jobs()[0]["runs"] >= 2
        api(rules)
        assert not jobs()
        print("PASS localhost DNS SAN, JS request and response bodies, timer refresh and cancellation")
        (d/"origin-ca.pem").write_bytes((d/"other-ca.pem").read_bytes())
        api(rules)
        try:
            get("/js")
        except (http.client.RemoteDisconnected, ConnectionResetError, ssl.SSLError):
            pass
        else:
            raise AssertionError("untrusted origin accepted")
        api(dict(enabled=False))
        assert get("/js") == (200, b"old", None)
        print("PASS CONNECT passthrough, TLS JS request/response, map, rollback, untrusted CA rejection, disable")
    finally:
        p.terminate()
        p.wait(6)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer((HOST, 0), Fixture) as server:
        server.received = []
        d = Path(tmp)
        certificates(d)
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(d/"backend.pem", d/"backend-key.pem")
        server.socket = context.wrap_socket(server.socket, server_side=True)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        try:
            exercise(Path(sys.argv[1]).resolve(), d, server.server_port)
            assert server.received == ["/js"] * 3 + [("/body", b'{"v":"after-in"}'), "/clock", "/clock", "/js"], server.received
        finally:
            server.shutdown()
