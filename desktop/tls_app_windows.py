"""Exercise encrypted policy restore using the app and a disposable local TLS service."""
import http.client
import json
import os
from pathlib import Path
import ssl
import subprocess
import sys
import tempfile
import threading
import time
from gateway_windows import ThreadingHTTPServer, free_port
from history_windows import crypt
from smoke_windows import wait, window, wt, user
from tls_windows import HOST, Fixture, certificates


def run(exe, home, server):
    base = home/"KazenloRustPreview"
    tls = base/"local-tls"
    tls.mkdir(parents=True)
    certificates(tls)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(tls/"backend.pem", tls/"backend-key.pem")
    server.socket = context.wrap_socket(server.socket, server_side=True)
    server.received = []
    threading.Thread(target=server.serve_forever, daemon=True).start()
    port = free_port()
    authority = f"{HOST}:{server.server_port}"
    profile = base/"test.yaml"
    profile.write_text(f"mixed-port: {port}\nrules: ['MATCH,DIRECT']\n")
    state = base/"state.json"
    rules = dict(enabled=True, mitm=dict(enabled=True, hostnames=[authority, f"localhost:{server.server_port}"]),
                 scripts=[dict(id="a", name="test", pattern="/verify$", hook_type="http-request",
                               script="js: return {'X-QA':'app-'+method}")])
    rules["scripts"].extend([
        dict(id="t", name="t", pattern="/job$", hook_type="cron", interval_seconds=1,
             script="js: return {'X-Refresh':'tick'}"),
        dict(id="i", name="i", pattern="/job$", hook_type="request-body",
             script="js: return body.toUpperCase()"),
        dict(id="o", name="o", pattern="/job$", hook_type="response-body",
             script="js: return body+'!'")
    ])
    policy = base/"http.rules"
    policy.write_bytes(crypt(json.dumps(rules).encode(), True))
    client = ssl.create_default_context(cafile=str(tls/"origin-ca.pem"))
    for mode in ["enabled", "offline", "disabled"]:
        state.write_text(json.dumps(dict(start=mode != "offline", profile=str(profile))))
        p = subprocess.Popen([exe], cwd=exe.parent, env=dict(os.environ, LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
        try:
            h = wt.HWND(wait(lambda: window(p.pid)))
            s = user.GetDpiForWindow(h)/96
            assert user.SetWindowPos(h, 0, 0, 0, round(1120*s), round(740*s), 0x54)
            time.sleep(2)
            if mode == "offline":
                (tls/"server.pem").rename(tls/"unavailable.pem")
                for x, y in [(80, 427), (450, 265), (446, 165)]:
                    pos = round(x*s)+(round(y*s)<<16)
                    for msg in [512, 513, 514]:
                        assert user.PostMessageW(h, msg, int(msg == 513), pos)
                    time.sleep(.7)
                updated = json.loads(crypt(policy.read_bytes(), False))
                assert updated == dict(rules, enabled=False)
            else:
                c = http.client.HTTPSConnection(HOST, port, context=client, timeout=5)
                try:
                    c.set_tunnel(HOST, server.server_port)
                    c.request("GET", "/verify", headers={"Host": authority})
                    response = c.getresponse()
                    assert response.status == 200
                    assert response.read() == (b"app-GET" if mode == "enabled" else b"none")
                finally:
                    c.close()
            if mode == "enabled":
                conn = http.client.HTTPSConnection(HOST, port, context=client, timeout=5)
                try:
                    conn.set_tunnel("localhost", server.server_port)
                    conn.request("POST", "/job", body=b"test", headers={
                        "Host": f"localhost:{server.server_port}", "Content-Type": "text/plain"})
                    r = conn.getresponse()
                    assert r.status == 200 and r.read() == b"TEST!"
                    assert server.refresh == "tick"
                    print("PASS desktop restored timer and both body hooks on localhost TLS")
                finally:
                    conn.close()
            print("PASS app TLS", mode)
        finally:
            if window(p.pid):
                user.PostMessageW(wt.HWND(window(p.pid)), 16, 0, 0)
            try:
                assert p.wait(timeout=12) == 0
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
                raise
    assert server.received == ["/verify", ("/job", b"TEST"), "/verify"]


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as tmp, ThreadingHTTPServer((HOST, 0), Fixture) as server:
        try:
            run(Path(sys.argv[1]).resolve(), Path(tmp), server)
        finally:
            if hasattr(server, "received"):
                server.shutdown()
