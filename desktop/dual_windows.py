"""Real app, synthetic encrypted native profile, loopback only."""
from history_windows import crypt, Echo, ThreadingTCPServer, read_exact, user, wait, window, wt
from gateway_windows import free_port
import socket, struct, os, sys, threading, tempfile, subprocess, json, time
from pathlib import Path
HOST = "127.0.0.1"


def run(exe, home, echo):
    base = home/"KazenloRustPreview"
    base.mkdir()
    socks, http, unused = free_port(), free_port(), free_port()
    assert len({socks, http, unused}) == 3
    raw = f'''socks5 = "{HOST}:{socks}"
http_connect = "{HOST}:{http}"
default_action = "reject"
[[rules]]
match = "ip_cidr"
value = "127.0.0.1/32"
action = "direct"
'''
    path = base/("a"*32+".kz")
    # Deliberately different fallback port and rules to detect conversion.
    profile = dict(title="native", yaml=f"mixed-port: {unused}\nrules: ['MATCH,REJECT']\n",
                   updated=0, count=0, url=None, toml_source=raw)
    path.write_bytes(crypt(json.dumps(profile).encode(), True))
    (base/"state.json").write_text(json.dumps(dict(start=True, profile=str(path))))
    def listening(port):
        with socket.socket() as s:
            s.settimeout(.2)
            return s.connect_ex((HOST, port)) == 0
    def echo_test(s):
        payload = os.urandom(32768)
        s.sendall(payload)
        assert read_exact(s,len(payload)) == payload
    for cycle in range(2):
        p = subprocess.Popen([exe], cwd=exe.parent, env=dict(os.environ, LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
        try:
            wait(lambda:window(p.pid))
            wait(lambda:listening(socks) and listening(http))
            wait(lambda:not (base/"session.toml").exists())
            assert not listening(unused)
            with socket.create_connection((HOST,socks),timeout=3) as s:
                s.sendall(b"\x05\x01\x00")
                assert read_exact(s,2) == b"\x05\x00"
                s.sendall(b"\x05\x01\x00\x01"+socket.inet_aton(HOST)+struct.pack("!H",echo))
                assert read_exact(s,10)[:2] == b"\x05\x00"
                echo_test(s)
            with socket.create_connection((HOST,http),timeout=3) as s:
                s.sendall(f"CONNECT {HOST}:{echo} HTTP/1.1\r\nHost: {HOST}:{echo}\r\n\r\n".encode())
                assert b" 200 " in s.recv(1024)
                echo_test(s)
            with socket.create_connection((HOST,http),timeout=3) as s:
                s.sendall(b"CONNECT 127.0.0.2:80 HTTP/1.1\r\nHost: 127.0.0.2:80\r\n\r\n")
                assert b" 403 " in s.recv(1024)
            time.sleep(.4)
            assert p.poll() is None
        finally:
            if window(p.pid):
                user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
            try:
                assert p.wait(timeout=12)==0
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
                raise
        assert not listening(socks) and not listening(http)
        assert not (base/"session.toml").exists()
        print("PASS native TOML cycle",cycle+1,"SOCKS5 + CONNECT echo, reject rule, no Mixed, cleanup")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as home, ThreadingTCPServer((HOST,0),Echo) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:
            run(Path(sys.argv[1]).resolve(),Path(home),server.server_address[1])
        finally:
            server.shutdown()
