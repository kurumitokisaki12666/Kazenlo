"""Explicit --live only. No system setting changes. Never print IPs or page text."""
from smoke_windows import (ct,wt,user,kernel,Memory,sample,window,wait,time,subprocess,Path,os,sys,tempfile)
class Entry(ct.Structure):
    _fields_=[('size',wt.DWORD),('usage',wt.DWORD),('pid',wt.DWORD),('heap',ct.c_size_t),
              ('mod',wt.DWORD),('threads',wt.DWORD),('parent',wt.DWORD),('priority',wt.LONG),
              ('flags',wt.DWORD),('exe',wt.WCHAR*260)]
kernel.CreateToolhelp32Snapshot.restype=wt.HANDLE
def memory(p,known,label):
    snap=wt.HANDLE(kernel.CreateToolhelp32Snapshot(2,0))
    e=Entry()
    e.size=ct.sizeof(e)
    ok=kernel.Process32FirstW(snap,ct.byref(e))
    procs={}
    while ok:
        if e.exe.lower()=='msedgewebview2.exe':
            procs[e.pid]=e.parent
        ok=kernel.Process32NextW(snap,ct.byref(e))
    kernel.CloseHandle(snap)
    while True:
        new={i for i,j in procs.items() if j==p.pid or j in known}-known
        if not new:break
        known.update(new)
    ws=priv=count=0
    for i in known.intersection(procs):
        h=kernel.OpenProcess(0x410,False,i)
        if not h:continue
        info=Memory()
        info.cb=ct.sizeof(info)
        if ct.windll.psapi.GetProcessMemoryInfo(wt.HANDLE(h),ct.byref(info),info.cb):
            ws+=info.ws
            priv+=info.private
            count+=1
        kernel.CloseHandle(wt.HANDLE(h))
    print(label,sample(p) if p.poll() is None else 'exited',f"WebView2 children={count} sumWS={ws/2**20:.2f} sumPrivate={priv/2**20:.2f} MiB",flush=True)
    return len(known.intersection(procs))

def inspector(pid):
    h=None
    while True:
        h=user.FindWindowExW(None,h,"Kazenlo.Purity",None)
        if not h:return
        owner=wt.DWORD()
        user.GetWindowThreadProcessId(wt.HWND(h),ct.byref(owner))
        if owner.value==pid and user.IsWindowVisible(wt.HWND(h)):return wt.HWND(h)

def inspect(v):
    script=r"""
Add-Type -AssemblyName UIAutomationClient,UIAutomationTypes
$a=[System.Windows.Automation.AutomationElement]::FromHandle([IntPtr]HANDLEID)
$names=$a.FindAll([System.Windows.Automation.TreeScope]::Descendants,[System.Windows.Automation.Condition]::TrueCondition) | ForEach-Object {$_.Current.Name}
$text=$names -join ' '
@{title=($text -match 'ippure|ping0|ipcheck|scamalytics|sukka|browserleaks'); ip=($text -match '\b(\d{1,3}\.){3}\d{1,3}\b|[a-f0-9]{2,4}:[a-f0-9:]{4,}'); risk=($text -match 'risk|fraud|风险|风控|纯净|纯度|欺诈'); error=($text -match 'ERR_|无法访问|无法连接|checking your browser|Just a moment|Verify you are human'); elements=$names.Count} | ConvertTo-Json -Compress
"""
    result=subprocess.run(['powershell','-NoProfile','-Command',script.replace('HANDLEID',str(v.value))],capture_output=True,timeout=25,creationflags=0x08000000)
    import json
    flags=json.loads(result.stdout)
    print('UIA',flags,flush=True)
    return bool(flags['ip'] and flags['title'] and not flags['error'])

def run(exe,home,sites):
    isolated="--stop-core" in sys.argv
    if isolated:
        import json,socket
        data=home/'KazenloRustPreview'
        data.mkdir()
        with socket.socket() as listener:
            listener.bind(("127.0.0.1",0))
            port=listener.getsockname()[1]
        cfg=data/'reject.yaml'
        cfg.write_text(f"mixed-port: {port}\nrules:\n  - MATCH,REJECT\n")
        (data/'state.json').write_text(json.dumps(dict(profile=str(cfg),start=True)))
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    known=set()
    try:
        h=wt.HWND(wait(lambda:window(p.pid)))
        s=user.GetDpiForWindow(h)/96
        assert user.SetWindowPos(h,0,0,0,round(1120*s),round(740*s),0x54)
        time.sleep(1.6)
        r=wt.RECT()
        assert user.GetClientRect(h,ct.byref(r))
        w,height=r.right/s,r.bottom/s
        g=ct.WinDLL('gdi32')
        for f in (user.GetDC,g.CreateCompatibleDC,g.CreateCompatibleBitmap,g.SelectObject):
            f.restype=wt.HANDLE
        def capture(points):
            screen=wt.HANDLE(user.GetDC(h))
            dc=wt.HANDLE(g.CreateCompatibleDC(screen))
            bmp=wt.HANDLE(g.CreateCompatibleBitmap(screen,r.right,r.bottom))
            old=wt.HANDLE(g.SelectObject(dc,bmp))
            try:
                assert user.PrintWindow(h,dc,3)
                return [g.GetPixel(dc,round(x*s),round(y*s)) for x,y in points]
            finally:
                g.SelectObject(dc,old)
                g.DeleteObject(bmp)
                g.DeleteDC(dc)
                user.ReleaseDC(h,screen)
        strip=[(x,156) for x in range(int(w-320),int(w-50))]
        def click(x,y):
            for msg in [512,513,514]:
                assert user.PostMessageW(h,msg,int(msg==513),round(x*s)+(round(y*s)<<16))
            time.sleep(.55)
        if isolated:
            with socket.create_connection(("127.0.0.1",port),timeout=2) as conn:
                conn.sendall(b"CONNECT example.invalid:443 HTTP/1.1\r\nHost: example.invalid\r\n\r\n")
                assert conn.recv(256).split()[1]==b"403"
        click(80,427)
        click(450,215)
        assert memory(p,known,'before')==0
        offset=50 if isolated else 0
        click(450,215+offset)
        for cycle,i in enumerate(sites):
            click(450,265+offset+i*50)
            v=wait(lambda:inspector(p.pid))
            print('site',i)
            time.sleep(6)
            memory(p,known,'open')
            if isolated:
                assert known and memory(p,known,'before stop')>0
                t=time.monotonic()
                click(w-70,39)
                while time.monotonic()-t<2:
                    if not inspector(p.pid) and not list(data.glob('inspector-*')) and memory(p,known,'after stop')==0:
                        with socket.socket() as test:
                            test.settimeout(.1)
                            if test.connect_ex(('127.0.0.1',port))!=0:
                                assert p.poll() is None
                                print(f'PASS unauthenticated stop cleaned WebView2 + profile in {time.monotonic()-t:.3f}s')
                                return
                    time.sleep(.05)
                raise AssertionError("incomplete WebView2 cleanup")
            if '--exit-open' in sys.argv:
                assert known and memory(p,known,'before exit')>0
                assert user.PostMessageW(h,16,0,0)
                assert p.wait(timeout=20)==0
                time.sleep(2)
                assert memory(p,known,'after exit')==0
                assert not list((home/'KazenloRustPreview').glob('inspector-*'))
                print('PASS main exit while WebView2 open, no orphan processes or profile')
                return
            ok=inspect(v)
            if not ok:
                time.sleep(6)
                ok=inspect(v)
            print('IP visible' if ok else 'UNVERIFIED page result',i,flush=True)
            if cycle==0:
                click(80,113)
                time.sleep(2)
                bar=capture(strip)
                shown=bar.count(0xec8eaf)
                assert shown>30,("missing WebView private commit",shown)
                print("PASS memory card showed live WebView2 segment",shown)
            assert user.PostMessageW(v,16,0,0)
            wait(lambda:not inspector(p.pid))
            start=time.monotonic()
            for t in [0,2,10]:
                time.sleep(max(0,t+start-time.monotonic()))
                left=memory(p,known,'closed+'+str(t))
            assert left==0 and window(p.pid)
            if cycle==0:
                assert 0xec8eaf not in capture(strip)
                print("PASS WebView2 segment cleared")
                click(80,427)
                click(450,215)
                click(450,215)
            print('PASS WebView2 reclaimed',i)
    finally:
        if inspector(p.pid):user.PostMessageW(inspector(p.pid),16,0,0)
        if window(p.pid):user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
        try:assert p.wait(12)==0
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
            raise
if __name__=='__main__':
    if sys.argv[2] not in ('--live','--stop-core'):raise SystemExit('Explicit --live or --stop-core required')
    with tempfile.TemporaryDirectory() as home:
        run(Path(sys.argv[1]).resolve(),Path(home),[int(n) for n in sys.argv[3:] if n!='--exit-open'] or [0])
