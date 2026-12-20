"""Pixel and interaction regression, isolated app window only. Never change system network."""
from smoke_windows import (ct, wt, user, window, wait, sample, tempfile, Path, time, json,
                           subprocess, os, sys, socket)
def run(exe,home):
    base=home/'KazenloRustPreview'
    base.mkdir()
    cfg=base/'fixture.yaml'
    with socket.socket() as tmp:
        tmp.bind(('127.0.0.1',0))
        port=tmp.getsockname()[1]
    cfg.write_text(f"mixed-port: {port}\nrules: ['MATCH,REJECT']\n")
    state=base/'state.json'
    state.write_text(json.dumps(dict(profile=str(cfg),start=True,glass=True)))
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    try:
        h=wt.HWND(wait(lambda:window(p.pid)))
        scale=user.GetDpiForWindow(h)/96
        user.SetWindowPos(h,0,0,0,int(1120*scale),int(740*scale),0x54)
        time.sleep(2)
        r=wt.RECT()
        assert user.GetClientRect(h,ct.byref(r))
        w,height=r.right/scale,r.bottom/scale
        def move(x,y,click=False):
            pos=round(x*scale)+(round(y*scale)<<16)
            for msg in ([512,513,514] if click else [512]):
                assert user.PostMessageW(h,msg,int(msg==513),pos)
            time.sleep(.42)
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
                return [g.GetPixel(dc,round(x*scale),round(y*scale)) for x,y in points]
            finally:
                g.SelectObject(dc,old)
                g.DeleteObject(bmp)
                g.DeleteDC(dc)
                user.ReleaseDC(h,screen)
        strip=[(x,156) for x in range(int(w-400),int(w))]
        bar=capture(strip)
        assert 0x98c427 in bar and 0xff9d46 in bar,(hex(bar[30]),hex(bar[-30]))
        fraction=bar.count(0x98c427)/(bar.count(0x98c427)+bar.count(0xff9d46))
        from purity_windows import Entry,kernel,Memory
        snap=wt.HANDLE(kernel.CreateToolhelp32Snapshot(2,0))
        child=[]
        try:
            item=Entry()
            item.size=ct.sizeof(item)
            ok=kernel.Process32FirstW(snap,ct.byref(item))
            while ok:
                if item.parent==p.pid and item.exe.lower()=='avenroute.exe':child.append(item.pid)
                ok=kernel.Process32NextW(snap,ct.byref(item))
        finally: kernel.CloseHandle(snap)
        assert len(child)==1
        def private(pid):
            handle=wt.HANDLE(kernel.OpenProcess(0x410,False,pid))
            assert handle
            try:
                info=Memory()
                info.cb=ct.sizeof(info)
                assert ct.windll.psapi.GetProcessMemoryInfo(handle,ct.byref(info),info.cb)
                return info.private
            finally:kernel.CloseHandle(handle)
        core=private(child[0])
        actual=core/(core+private(p.pid))
        assert abs(fraction-actual)<0.025,(fraction,actual)
        print('PASS Private Commit fraction',round(actual,3),'bar',round(fraction,3))
        print('PASS live memory split, core fraction',round(fraction,2))
        region=[(x,y) for x in range(393,465,4) for y in range(205,257,4)]
        def lens(enabled):
            # Move only the disposable test window, not the desktop pointer.
            user.WindowFromPoint.restype=wt.HWND
            user.GetAncestor.restype=wt.HWND
            outer=wt.RECT()
            user.GetWindowRect(h,ct.byref(outer))
            origin=wt.POINT(0,0)
            user.ClientToScreen(h,ct.byref(origin))
            def hover(x,y):
                def hit_target():
                    pt=wt.POINT()
                    assert user.GetCursorPos(ct.byref(pt))
                    hit=user.GetAncestor(wt.HWND(user.WindowFromPoint(pt)),2)
                    assert user.ScreenToClient(h,ct.byref(pt))
                    return hit==h.value and abs(pt.x-x*scale)<4 and abs(pt.y-y*scale)<4
                def stable_sample():
                    pt=wt.POINT()
                    assert user.GetCursorPos(ct.byref(pt))
                    time.sleep(.20)
                    now=wt.POINT()
                    assert user.GetCursorPos(ct.byref(now))
                    if (pt.x,pt.y)!=(now.x,now.y):
                        return None
                    dx=pt.x-round(x*scale)-origin.x
                    dy=pt.y-round(y*scale)-origin.y
                    assert user.SetWindowPos(h,wt.HWND(-1),outer.left+dx,outer.top+dy,0,0,0x11),ct.get_last_error()
                    time.sleep(.18)
                    if not hit_target():
                        return None
                    assert user.PostMessageW(h,512,0,round(x*scale)+(round(y*scale)<<16))
                    time.sleep(.14)
                    pixels=capture(region)
                    return pixels if hit_target() else None
                return wait(stable_sample,15)
            try:
                a=hover(300,230)
                b=hover(430,230)
            finally:
                user.SetWindowPos(h,wt.HWND(-2),outer.left,outer.top,0,0,0x11)
            changed=sum(i!=j for i,j in zip(a,b))
            assert changed>100 if enabled else changed==0,(enabled,changed)
            print('PASS chart lens',enabled,'pixels changed',changed)
        lens(True)
        move(82,height-38,True)
        move(390,265,True)
        wait(lambda:json.loads(state.read_text()).get('glass') is False)
        move(75,114,True)
        lens(False)
        move(82,height-38,True)
        move(390,265,True)
        wait(lambda:json.loads(state.read_text()).get('glass') is True)
        move(75,114,True)
        lens(True)
        before=sample(p)
        move(w-70,100,True)
        time.sleep(.7)
        assert p.poll() is None
        with socket.create_connection(('127.0.0.1',port),timeout=2):
            pass
        print('PASS process listening after trim',before,'->',sample(p))
    finally:
        if window(p.pid):
            user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
        try:
            assert p.wait(12)==0
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
            raise
if __name__=='__main__':
    with tempfile.TemporaryDirectory() as folder:
        run(Path(sys.argv[1]).resolve(),Path(folder))
