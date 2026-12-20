"""Synthetic subscriptions + live controller test on a disposable Windows profile."""
from smoke_windows import window, wait, user, wt, ct, Echo, ThreadingTCPServer
import os, sys, socket, threading, subprocess, time, tempfile, json, base64
from pathlib import Path
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

class Fixture(BaseHTTPRequestHandler):
    requests=[]
    broken=False
    def log_message(self,*args): pass
    def do_GET(self):
        self.requests.append(self.path)
        if self.path.startswith('/probe'):
            self.send_response(204)
            self.end_headers()
            return
        content=b"proxies: []" if self.broken else (
            "mixed-port: 17890\nmode: rule\nproxy-groups:\n  - name: Test\n"
            "    type: select\n    proxies: [DIRECT, REJECT]\nrules:\n"
            "  - MATCH,Test\nproxies:\n"
            "  - {name: A, type: socks5, server: '::1', port: 18081}\n"
        ).encode()
        if self.path.startswith("/two"):
            content=base64.b64encode(content)
        self.send_response(200)
        self.send_header("Content-Length",str(len(content)))
        self.end_headers()
        self.wfile.write(content)

def run(exe,home,server,probe,echo):
    base=home/'KazenloRustPreview'
    base.mkdir()
    proxy=('127.0.0.1',17890)
    with socket.socket() as check: check.bind(proxy)
    url='http://127.0.0.1:'+str(server.server_port)
    (base/'state.json').write_text(json.dumps({'probe':'http://127.0.0.1:'+str(probe.server_port)+'/probe'}))
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    try:
        h=wait(lambda:window(p.pid))
        scale=user.GetDpiForWindow(wt.HWND(h))/96
        user.SetWindowPos(wt.HWND(h),0,0,0,int(1120*scale),int(740*scale),0x54)
        time.sleep(1)
        def click(x,y,pause=.33):
            pos=round(x*scale)+(round(y*scale)<<16)
            for m in (512,513,514):
                assert user.PostMessageW(wt.HWND(h),m,int(m==513),pos)
                time.sleep(.065)
            time.sleep(pause)
        def enter(path):
            click(402,157)
            # Post one contiguous text batch to the test window only. The winit
            # keyboard handler peeks ahead for WM_CHAR when processing VK_PACKET.
            for _ in range(450):
                user.PostMessageW(wt.HWND(h),512,0,0)
            for c in url+path:
                user.PostMessageW(wt.HWND(h),256,0xE7,1)
                user.PostMessageW(wt.HWND(h),258,ord(c),1)
                user.PostMessageW(wt.HWND(h),257,0xE7,0xc0000001)
            time.sleep(.45)
            click(1000,157,.8)
        def config(): click(85,209)
        def dismiss(): click(431,86)
        def selected(): return Path(json.loads((base/'state.json').read_text())['profile'])
        def listening():
            with socket.socket() as c:
                c.settimeout(.3)
                return c.connect_ex(proxy)==0
        def verify(allowed):
            with socket.create_connection(proxy,timeout=3) as s:
                s.sendall(f"CONNECT 127.0.0.1:{echo} HTTP/1.1\r\nHost: 127.0.0.1:{echo}\r\n\r\n".encode())
                data=s.recv(4096)
                assert data.startswith(b'HTTP/') and (data.split()[1]==b'200')==allowed, data[:18]
        config()
        enter('/one')
        print('fixture received',len(Fixture.requests),'requests')
        wait(lambda: len(list(base.glob('*.kz')))==1,6)
        first=selected()
        assert not any(url.encode() in f.read_bytes() for f in base.iterdir() if f.suffix in ['.kz','.json'])
        dismiss()
        enter('/two')
        wait(lambda: len(list(base.glob('*.kz')))==2,6)
        second=selected()
        assert first!=second
        dismiss()
        print('PASS YAML + Base64 imports, same endpoint distinct profiles, protected storage')
        click(1040,38)
        wait(listening)
        verify(True)
        click(84,166)
        click(795,275)
        verify(False)
        click(1008,109)
        wait(lambda:'/probe' in Fixture.requests)
        print('PASS selection + real group delay probe')
        config()
        # In this live session upsert appends. The random DPAPI file id
        # is not an ordering key for freshly imported subscriptions.
        print("fixture name order differs from import order:",first>second)
        t=time.monotonic()
        click(293,324,.08)
        wait(lambda:selected()==first)
        elapsed=time.monotonic()-t
        verify(True)
        click(293,440)
        wait(lambda:selected()==second)
        verify(False)
        print(f'PASS hot swap + isolated selections, first switch including input {elapsed:.3f}s')
        # An inactive card is editable without changing the live route.
        from history_windows import crypt
        def read_first():return json.loads(crypt(first.read_bytes(),False))
        def core_pid():
            output=subprocess.check_output(['pwsh','-NoProfile','-Command',
                f"""(Get-CimInstance Win32_Process -Filter "ParentProcessId={p.pid} AND Name='AvenRoute.exe'").ProcessId"""],text=True)
            return int(output.strip())
        core=core_pid()
        dismiss()
        click(610,323)
        wait(lambda:read_first()["interval"]==21600)
        assert selected()==second
        dismiss()
        click(530,323)
        click(405,157)
        # Keep VK_PACKET and WM_CHAR adjacent when winit peeks ahead.
        for _ in range(450):
            user.PostMessageW(wt.HWND(h),512,0,0)
        for c in 'Renamed':
            for msg,key,l in [(256,231,1),(258,ord(c),1),(257,231,0xc0000001)]:
                user.PostMessageW(wt.HWND(h),msg,key,l)
        time.sleep(.35)
        click(1000,157)
        wait(lambda:'Renamed' in read_first()["title"])
        dismiss()
        saved=first.read_bytes()
        click(375,323,.8)
        wait(lambda:first.read_bytes()!=saved)
        assert 'Renamed' in read_first()["title"] and read_first()["interval"]==21600
        assert selected()==second and core==core_pid()
        verify(False)
        print("PASS inactive rename, scheduled refresh and update preserved PID and route")
        dismiss()
        old=second.read_bytes()
        Fixture.broken=True
        click(374,440,.9)
        assert Fixture.requests[-1]=='/two' and second.read_bytes()==old
        verify(False)
        dismiss()
        Fixture.broken=False
        click(374,440,.85)
        wait(lambda:second.read_bytes()!=old)
        verify(False)
        print('PASS failed update kept original contents and route, valid update preserved selection')
        dismiss()
        click(456,440)
        client=wt.RECT()
        assert user.GetClientRect(wt.HWND(h),ct.byref(client))
        click(991,client.bottom/scale-56,.85)
        wait(lambda:len(list(base.glob('*.kz')))==3)
        assert selected()==second
        verify(False)
        print('PASS local YAML copy validated, active subscription unchanged')
        dismiss()
        click(685,323)
        assert first.exists()
        click(685,323)
        wait(lambda:not first.exists())
        assert selected()==second and core==core_pid() and len(list(base.glob("*.kz")))==2
        verify(False)
        print("PASS two-step deletion of inactive subscription preserved PID and live route")
    finally:
        h=window(p.pid)
        if h:user.PostMessageW(wt.HWND(h),16,0,0)
        try:p.wait(timeout=12)
        except subprocess.TimeoutExpired:p.kill();p.wait();raise
        assert p.returncode==0

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as d, ThreadingHTTPServer(('127.0.0.1',0),Fixture) as server, ThreadingHTTPServer(('127.0.0.1',0),Fixture) as probe, ThreadingTCPServer(('127.0.0.1',0),Echo) as echo:
        for service in [server,echo,probe]:
            threading.Thread(target=service.serve_forever,daemon=True).start()
        try:
            run(Path(sys.argv[1]).resolve(),Path(d),server,probe,echo.server_address[1])
        finally:
            probe.shutdown()
            server.shutdown()
            echo.shutdown()
