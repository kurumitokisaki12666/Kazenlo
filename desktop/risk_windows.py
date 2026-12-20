"""Live opt-in. Isolated profiles, synthetic credentials, masked results only."""
from purity_windows import memory,inspector
from smoke_windows import *
import secrets, http.client, re

def stats(doc):
    def field(k):
        return re.search(r"(?m)^"+k+r": *([^\r\n]+)",doc).group(1).strip().strip("'\"")
    host,port=field("external-controller").rsplit(':',1)
    assert host=='127.0.0.1'
    conn=http.client.HTTPConnection(host,int(port),timeout=3)
    try:
        conn.request('GET','/connections',headers={'Authorization':'Bearer '+field('secret')})
        res=conn.getresponse()
        assert res.status==200
        return json.loads(res.read())['downloadTotal']
    finally:conn.close()
def run(exe,home,auth):
    if auth:
        base=home/'KazenloRustPreview'
        base.mkdir()
        with socket.socket() as sock:
            sock.bind(('127.0.0.1',0))
            port=sock.getsockname()[1]
        cfg=base/'local.yaml'
        cfg.write_text(f"mixed-port: {port}\nauthentication: ['本地:{secrets.token_hex(12)}:测']\nrules: ['DOMAIN,my.ippure.com,DIRECT', 'MATCH,REJECT']\n",encoding='utf8')
        (base/'state.json').write_text(json.dumps(dict(start=True,profile=str(cfg),mask_hosts=True)))
    else:
        base=home/'KazenloRustPreview'
        base.mkdir()
        (base/'state.json').write_text(json.dumps(dict(mask_hosts=True)))
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    known=set()
    try:
        if auth:
            def capture():
                try: return (base/'session.yaml').read_text(encoding='utf8')
                except OSError:return None
            doc=wait(capture)
        h=wt.HWND(wait(lambda:window(p.pid)))
        s=user.GetDpiForWindow(h)/96
        assert user.SetWindowPos(h,0,0,0,round(1120*s),round(740*s),0x54)
        time.sleep(1.6)
        r=wt.RECT()
        assert user.GetClientRect(h,ct.byref(r))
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
        def click(x,y,delay=.55):
            for msg in [512,513,514]:
                assert user.PostMessageW(h,msg,int(msg==513),round(x*s)+(round(y*s)<<16))
            time.sleep(delay)
        click(80,427)
        click(450,215)
        assert memory(p,known,'before')==0
        if auth:
            import http.client
            c=http.client.HTTPConnection("127.0.0.1",port,timeout=2)
            c.request("GET","http://example.invalid/")
            assert c.getresponse().status==407
            c.close()
            print("PASS real AvenRoute 407 for missing credentials")
        # Fixed 1120x740 window, default Windows UI font at 150% DPI. No frame is saved.
        def names():
            pts=[(x,z) for y in (215,265,315,365,415) for x in range(245,465) for z in range(y-8,y+9,2)]
            rgb=capture(pts)
            return [max([0]+[i//9%220 for i,c in enumerate(rgb) if i//1980==r and (c&255)>167 and c>=0]) for r in range(5)]
        before=names()
        assert before[0]>80 and not any(before[2:]),before
        for cycle in range(2):
            if auth:initial=stats(doc)
            click(450,165,.02)
            started=time.monotonic()
            peak=[0,0]
            while True:
                info=Memory()
                info.cb=ct.sizeof(info)
                assert ct.windll.psapi.GetProcessMemoryInfo(wt.HANDLE(p._handle),ct.byref(info),info.cb)
                peak=[max(peak[0],info.ws),max(peak[1],info.private)]
                assert not inspector(p.pid)
                after=names()
                # Only a validated score yields four masked rows followed by Clear.
                if 149<=after[0]<=166 and all(42<=x<=54 for x in after[1:4]) and 82<=after[4]<=93:
                    break
                if time.monotonic()-started>45:
                    print('labels',after)
                    raise AssertionError(('missing validated rows',[before.index(v) if v in before else -1 for v in after]))
                time.sleep(.05)
            assert memory(p,known,'result')==0
            if auth:
                wait(lambda:stats(doc)>initial)
                print('PASS authenticated core download counter increased')
            print('PASS IPPure validated score, residential, broadcast and masked IP rows', 'authenticated' if auth else 'system',cycle+1, 'sampled WS/private MiB', [round(x/2**20,2) for x in peak])
            click(450,415)
            assert names()==before
            assert memory(p,known,'clear')==0
        click(80,113)
        time.sleep(10)
        assert memory(p,known,'after 10s')==0
        assert not list(base.glob('inspector-*'))
        print('PASS cleared twice, no WebView2 profile created')
    finally:
        if window(p.pid):user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
        assert p.wait(10)==0
if __name__=='__main__':
    assert sys.argv[2]=='--live'
    for auth in (False,True):
        with tempfile.TemporaryDirectory() as d:
            run(Path(sys.argv[1]).resolve(),Path(d),auth)
