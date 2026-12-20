"""Local, non-elevated UI smoke. Never switch TUN or modify system proxy settings."""
import ctypes as ct
from ctypes import wintypes as wt
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import tempfile
import threading
import time
from contextlib import closing
from socketserver import ThreadingTCPServer, BaseRequestHandler

os.environ["KAZENLO_EXIT_ON_CLOSE"]="1"
user = ct.WinDLL("user32", use_last_error=True)
user.SetThreadDpiAwarenessContext(ct.c_void_p(-4))
user.FindWindowExW.restype = wt.HWND
user.FindWindowExW.argtypes = (wt.HWND, wt.HWND, wt.LPCWSTR, wt.LPCWSTR)
kernel = ct.WinDLL("kernel32")
kernel.OpenProcess.restype = wt.HANDLE

class Memory(ct.Structure):
    _fields_ = [('cb', wt.DWORD), ('faults', wt.DWORD)] + [
        (n, ct.c_size_t) for n in 'peak ws a b c d e f private'.split()
    ]

def sample(p):
    info = Memory()
    info.cb = ct.sizeof(info)
    assert ct.windll.psapi.GetProcessMemoryInfo(wt.HANDLE(p._handle), ct.byref(info), info.cb)
    return f"WS={info.ws/2**20:.2f} private={info.private/2**20:.2f} MiB"

def window(pid):
    h = None
    while True:
        h = user.FindWindowExW(None, h, None, "Kazenlo")
        if not h:
            return
        owner = wt.DWORD()
        user.GetWindowThreadProcessId(wt.HWND(h), ct.byref(owner))
        if owner.value == pid:
            return h

def wait(fn, seconds=10):
    until = time.monotonic() + seconds
    while time.monotonic() < until:
        value = fn()
        if value:
            return value
        time.sleep(.08)
    raise RuntimeError("timeout waiting for " + fn.__name__)

def read_exact(sock, n):
    out = bytearray()
    while len(out) < n:
        piece = sock.recv(n - len(out))
        assert piece, "early EOF"
        out.extend(piece)
    return out

class Echo(BaseRequestHandler):
    def handle(self):
        while data := self.request.recv(65536):
            self.request.sendall(data)

def smoke(exe, home, echo):
    base = home / 'KazenloRustPreview'
    base.mkdir()
    with closing(socket.socket()) as tmp:
        tmp.bind(('127.0.0.1', 0))
        port = tmp.getsockname()[1]
    path = base / 'smoke.yaml'
    path.write_text(f"""mixed-port: {port}
mode: rule
proxy-groups:
  - name: 测试
    type: select
    proxies: [DIRECT, REJECT]
rules:
  - MATCH,测试
""", encoding='utf8')
    (base/'state.json').write_text(json.dumps({'profile': str(path)}), encoding='utf8')
    p = subprocess.Popen([exe], cwd=exe.parent, env=dict(os.environ, LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    addr = ('127.0.0.1', port)
    def listening():
        with closing(socket.socket()) as s:
            s.settimeout(.15)
            return s.connect_ex(addr) == 0

    def click(x,y):
        pos = round(x*scale) + (round(y*scale) << 16)
        for msg in [512,513,514]:
            assert user.PostMessageW(wt.HWND(h), msg, int(msg==513), pos)
        time.sleep(.55)

    def connect(allowed):
        with socket.create_connection(addr, timeout=3) as s:
            s.sendall(f"CONNECT 127.0.0.1:{echo} HTTP/1.1\r\nHost: 127.0.0.1:{echo}\r\n\r\n".encode())
            response = s.recv(2048)
            assert response.startswith(b'HTTP/1.'), response[:20]
            assert (response.split()[1] == b'200') == allowed
            if allowed:
                data = os.urandom(65536)
                for _ in range(32):
                    s.sendall(data)
                    assert read_exact(s,len(data)) == data

    try:
        h = wait(lambda: window(p.pid))
        scale = user.GetDpiForWindow(wt.HWND(h)) / 96
        def resize(w,hgt):
            assert user.SetWindowPos(wt.HWND(h), 0, 10,10,w,hgt, 0x54)
            time.sleep(.9)
            r=wt.RECT()
            assert user.GetClientRect(wt.HWND(h),ct.byref(r))
            return r.right/scale, r.bottom/scale
        width,height = resize(round(1120*scale),round(740*scale))
        print("DPI",scale*96,"idle",sample(p))
        def status_color(row=None):
            # Sample the test client's status dot, even when another window
            # covers it. Never capture the desktop or save a bitmap.
            gdi=ct.WinDLL("gdi32")
            for f in (user.GetDC,gdi.CreateCompatibleDC,gdi.CreateCompatibleBitmap,gdi.SelectObject):
                f.restype=wt.HANDLE
            hwnd=wt.HWND(h)
            screen=wt.HANDLE(user.GetDC(hwnd))
            dc=wt.HANDLE(gdi.CreateCompatibleDC(screen))
            bmp=wt.HANDLE(gdi.CreateCompatibleBitmap(screen,round(width*scale),round(height*scale)))
            old=wt.HANDLE(gdi.SelectObject(dc,bmp))
            try:
                assert user.PrintWindow(hwnd,dc,3)
                if row is not None:
                    # Compare the selection tint at the same relative point on both cards.
                    def blue(x):
                        pixel=gdi.GetPixel(dc,round(x*scale),round(278*scale))
                        return (pixel >> 16)-(pixel & 255)
                    delta=blue(480)-blue(902)
                    return delta>18 if row=="direct" else delta< -18
                return gdi.GetPixel(dc,round((width-220.5)*scale),round(39.5*scale))
            finally:
                gdi.SelectObject(dc,old)
                gdi.DeleteObject(bmp)
                gdi.DeleteDC(dc)
                user.ReleaseDC(hwnd,screen)
        def power():
            click(width-70,39)
        wait(lambda:status_color()==0xa39184)

        with closing(socket.socket()) as blocker:
            blocker.bind(addr)
            blocker.listen()
            power()
            wait(lambda:status_color()==0xa39184)
        assert not listening()
        power()
        wait(listening)
        wait(lambda:status_color()==0x98e152)
        connect(True)
        with socket.create_connection(addr,timeout=3) as s:
            s.sendall(b'\x05\x01\x00')
            assert read_exact(s,2) == b'\x05\x00'
            s.sendall(b'\x05\x01\x00\x01\x7f\x00\x00\x01'+echo.to_bytes(2,'big'))
            assert read_exact(s,10)[:2]==b'\x05\x00'
            data=os.urandom(8192)
            s.sendall(data)
            assert read_exact(s,len(data))==data
        print("PASS occupied port recovery, HTTP CONNECT 2 MiB + SOCKS5 echo", sample(p))
        click(87,167) # proxies
        wait(lambda:status_color("direct"))
        click(795,275)
        wait(lambda:status_color("reject"))
        connect(False)
        click(415,78+112+50+25)
        wait(lambda:status_color("direct"))
        connect(True)
        print("PASS selector DIRECT -> REJECT -> DIRECT")
        click(80,113)
        power()
        wait(lambda: not listening())
        wait(lambda:status_color()==0xa39184)
        power()
        wait(listening)
        wait(lambda:status_color()==0x98e152)
        connect(True)
        print("PASS stop + restart")
        click(82,height-39)
        click(390,78+112+125)
        def settings():
            return json.loads((base/'state.json').read_text(encoding="utf8"))
        wait(lambda:settings().get("light") is True)
        click(390,78+112+125)
        wait(lambda:settings().get("light") is False)
        print("PASS switch light + dark and persist setting")
        click(390,78+112+275)
        wait(lambda: not user.IsWindowVisible(wt.HWND(h)))
        time.sleep(2)
        assert p.poll() is None
        connect(True)
        print("PASS tray forwarding",sample(p))
        time.sleep(8)
        connect(True)
        print("PASS tray forwarding after 10s",sample(p))
        subprocess.run([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')),timeout=6,check=True)
        h=wait(lambda: window(p.pid))
        wait(lambda: user.IsWindowVisible(wt.HWND(h)))
        click(80,113)
        print("PASS restore preview")

        for w,hgt in [(2880,1800),(1170,992)]:
            resize(w,hgt)
            time.sleep(1.5)
            print(w,hgt,sample(p))
    finally:
        h=window(p.pid)
        if h:
            user.PostMessageW(wt.HWND(h),16,0,0)
        try:
            code=p.wait(timeout=12)
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
            raise
        assert code==0, code
    assert not listening() and not (base/'session.yaml').exists()
    print('PASS window close and listener cleanup')

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as folder, ThreadingTCPServer(('127.0.0.1',0),Echo) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        smoke(Path(sys.argv[1]).resolve(), Path(folder),server.server_address[1])
        server.shutdown()
