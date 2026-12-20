"""Offline GUI checks. Disposable profile. Never touch system proxy, TUN or login settings."""
from smoke_windows import (ct,wt,user,window,wait,tempfile,Path,time,json,subprocess,os,sys,
                           ThreadingTCPServer,threading,Echo,socket,closing)
from history_windows import crypt

def exit_dialog(pid):
    handle=None
    while True:
        handle=user.FindWindowExW(None,handle,"#32770","Kazenlo")
        if not handle:return None
        owner=wt.DWORD()
        user.GetWindowThreadProcessId(wt.HWND(handle),ct.byref(owner))
        if owner.value==pid and user.IsWindowVisible(wt.HWND(handle)):
            return wt.HWND(handle)

def run(exe,home,echo):
    base=home/'KazenloRustPreview'
    base.mkdir()
    with closing(socket.socket()) as tmp:
        tmp.bind(('127.0.0.1',0))
        port=tmp.getsockname()[1]
    path=base/'loopback.yaml'
    path.write_text(f"mixed-port: {port}\nrules: ['MATCH,DIRECT']\n")
    (base/'state.json').write_text(json.dumps({'profile':str(path)}))
    for phase in range(2):
        p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
        try:
            h=wt.HWND(wait(lambda:window(p.pid)))
            s=user.GetDpiForWindow(h)/96
            assert user.SetWindowPos(h,0,0,0,round(1120*s),round(740*s),0x54)
            time.sleep(1.5)
            rect=wt.RECT()
            assert user.GetClientRect(h,ct.byref(rect))
            def click(x,y):
                for msg in [512,513,514]:
                    assert user.PostMessageW(h,msg,int(msg==513),round(x*s)+(round(y*s)<<16))
                time.sleep(.6)
            click(80,218)
            if not phase:
                click(470,416) # file + direct sample + YAML + TOML
                click(1010,103)
                f=base/'editor.draft'
                wait(f.exists)
                assert b'example.invalid' not in f.read_bytes()
                assert crypt(f.read_bytes(),False).startswith(b'toml\nsocks5')
                assert not list(base.glob('*.kz'))
                print("PASS encrypted TOML draft stored independently")
            else:
                click(920,106)
                click(990,rect.bottom/s-56)
                wait(lambda:len(list(base.glob('*.kz')))==1)
                assert json.loads(crypt(next(base.glob('*.kz')).read_bytes(),False))['toml_source'].startswith('socks5')
                print("PASS draft restored after process restart and validated")
                continue
        finally:
            if window(p.pid):
                assert user.PostMessageW(h,16,0,0)
                if not phase:
                    dialog=wait(lambda:exit_dialog(p.pid))
                    assert user.PostMessageW(dialog,273,7,0) # IDNO
                    wait(lambda:not exit_dialog(p.pid))
                    assert p.poll() is None
                    assert user.PostMessageW(h,16,0,0)
                    assert user.PostMessageW(wait(lambda:exit_dialog(p.pid)),273,6,0)
                    print("PASS editor exit cancelled then confirmed via named dialog")
                else:
                    wait(lambda:p.poll() is not None or exit_dialog(p.pid))
                    if dialog:=exit_dialog(p.pid):
                        assert user.PostMessageW(dialog,273,6,0)
            assert p.wait(10)==0
    (base/'state.json').write_text(json.dumps({'profile':str(path),'start':True}))
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    try:
        h=wt.HWND(wait(lambda:window(p.pid)))
        assert user.SetWindowPos(h,0,0,0,round(1120*s),round(740*s),0x54)
        time.sleep(2)
        def tunnel():
            c=socket.create_connection(('127.0.0.1',port),timeout=3)
            c.sendall(f'CONNECT 127.0.0.1:{echo} HTTP/1.1\r\nHost: 127.0.0.1:{echo}\r\n\r\n'.encode())
            assert b' 200 ' in c.recv(4096)
            c.sendall(b'echo')
            assert c.recv(4)==b'echo'
            return c
        with tunnel() as a,tunnel() as b:
            click(80,322)
            time.sleep(1.4)
            click(1035,215)
            import select
            readable,_,_=select.select([a,b],[],[],3)
            assert len(readable)==1,'one selected connection must terminate'
            try:assert readable[0].recv(1)==b''
            except ConnectionResetError:pass
            live=b if readable[0]==a else a
            live.sendall(b'live')
            assert live.recv(4)==b'live'
            print('PASS one selected connection closed, other still transferring')
        with tunnel() as a,tunnel() as b:
            click(1020,109)
            for c in (a,b):
                try:assert c.recv(1)==b''
                except ConnectionResetError:pass
        with tunnel():pass
        print('PASS close-all ended two real TCP connections and kept listener available')
    finally:
        if window(p.pid):user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
        assert p.wait(10)==0

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as home,ThreadingTCPServer(('127.0.0.1',0),Echo) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        try:run(Path(sys.argv[1]).resolve(),Path(home),server.server_address[1])
        finally:server.shutdown()
