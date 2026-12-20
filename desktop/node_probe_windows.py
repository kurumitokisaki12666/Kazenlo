"""Exercise actual group delays, individual delays and egress without external nodes."""
from smoke_windows import (window, wait, user, wt, read_exact, ThreadingTCPServer,
                           BaseRequestHandler)
from contextlib import ExitStack
import os, sys, socket, threading, subprocess, time, tempfile, json
from pathlib import Path

lock = threading.Lock()
observations = []
active = peak = 0


class Node(BaseRequestHandler):
    def handle(self):
        global active, peak
        s = self.request
        s.settimeout(5)
        version, count = read_exact(s, 2)
        assert version == 5 and 0 in read_exact(s, count)
        s.sendall(b'\x05\x00')
        version, cmd, _, atyp = read_exact(s, 4)
        assert (version, cmd) == (5, 1)
        size = read_exact(s, 1)[0] if atyp == 3 else {1: 4, 4: 16}[atyp]
        read_exact(s, size + 2)
        s.sendall(b'\x05\x00\x00\x01\x7f\x00\x00\x01\x00\x50')
        data = s.recv(4096)
        if data.startswith(b'marker'):
            s.sendall(self.server.tag.encode())
            return
        assert data.startswith(b'GET ') and b'/probe' in data
        with lock:
            active += 1
            peak = max(peak, active)
        time.sleep(.25)
        s.sendall(b'HTTP/1.1 204 No Content\r\nContent-Length: 0\r\nConnection: close\r\n\r\n')
        with lock:
            active -= 1
            observations.append(self.server.tag)


def run(exe, home):
    base = home / 'KazenloRustPreview'
    base.mkdir()
    with socket.socket() as tmp:
        tmp.bind(('127.0.0.1', 0))
        port = tmp.getsockname()[1]
    with ExitStack() as stack:
        entries = []
        for i in range(24):
            server = stack.enter_context(ThreadingTCPServer(('127.0.0.1', 0), Node))
            server.tag = f'N{i:02}'
            entries.append(dict(name=server.tag, type='socks5', server='127.0.0.1',
                                port=server.server_address[1]))
            threading.Thread(target=server.serve_forever, args=(.02,), daemon=True).start()
            stack.callback(server.shutdown)
        cfg = base/'probe.yaml'
        names = [e['name'] for e in entries]
        cfg.write_text(json.dumps({'mixed-port': port, 'mode': 'rule', 'proxies': entries,
            'proxy-groups': [dict(type='select', name='Test', proxies=names)],
            'rules': ['MATCH,Test']}))
        (base/'state.json').write_text(json.dumps(dict(profile=str(cfg), start=True,
                                                        probe='http://127.0.0.1:18080/probe')))
        p = subprocess.Popen([exe], cwd=exe.parent, env=dict(os.environ, LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
        try:
            h = wt.HWND(wait(lambda: window(p.pid)))
            scale = user.GetDpiForWindow(h)/96
            assert user.SetWindowPos(h, 0, 0, 0, round(1120*scale), round(740*scale), 0x54)
            time.sleep(2)

            def click(x, y):
                pos = round(x*scale)+(round(y*scale)<<16)
                for m in (512,513,514):
                    assert user.PostMessageW(h,m,int(m==513),pos)
                    time.sleep(.07)
                time.sleep(.28)

            def verify(tag):
                with socket.create_connection(('127.0.0.1',port),timeout=3) as s:
                    s.sendall(b'CONNECT 127.0.0.1:18080 HTTP/1.1\r\nHost: 127.0.0.1:18080\r\n\r\n')
                    assert s.recv(4096).split()[1] == b'200'
                    s.sendall(b'marker')
                    assert read_exact(s,3)==tag.encode()

            verify('N00')
            click(84,166)
            click(795,275)
            verify('N01')
            click(470,265)
            verify('N00')
            print("PASS startup, egress N00 -> N01 -> N00")
            start = time.monotonic()
            click(1008,109)
            wait(lambda: len(observations)>=24)
            assert sorted(observations)==names and 1 < peak <= 12
            print(f"PASS {len(names)} real SOCKS5 delays, peak={peak}, incl clicks={time.monotonic()-start:.3f}s")
            time.sleep(.5)
            click(1035,275)
            wait(lambda: len(observations)>24)
            assert observations[24:]==['N01']
            print("PASS single N01 probe")
        finally:
            if window(p.pid):
                user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
            try:
                assert p.wait(timeout=12)==0
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
                raise


if __name__=='__main__':
    with tempfile.TemporaryDirectory() as home:
        run(Path(sys.argv[1]).resolve(),Path(home))
