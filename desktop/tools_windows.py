"""Local Windows UI checks using only temp profiles and loopback."""
from smoke_windows import window, wait, user, wt, ct
from pathlib import Path
import os, sys, time, subprocess, json, tempfile, http.client


def run(exe, home):
    base = home / 'KazenloRustPreview'
    base.mkdir()
    path = base / 'initial.yaml'
    import socket
    with socket.socket() as reserve:
        reserve.bind(("127.0.0.1",0))
        port=reserve.getsockname()[1]
    path.write_text(f"mixed-port: {port}\nrules:\n  - MATCH,REJECT\n", encoding='utf8')
    (base/'state.json').write_text(json.dumps(dict(start=True, profile=str(path))))
    p = subprocess.Popen([exe], cwd=exe.parent, env=dict(os.environ, LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    try:
        h = wt.HWND(wait(lambda: window(p.pid)))
        scale = user.GetDpiForWindow(h)/96
        assert user.SetWindowPos(h, 0, 0, 0, round(1120*scale), round(740*scale), 0x54)
        time.sleep(2)
        rect = wt.RECT()
        assert user.GetClientRect(h,ct.byref(rect))
        bottom=rect.bottom/scale-56

        def click(x,y):
            pos=round(x*scale)+(round(y*scale)<<16)
            for msg in [512,513,514]:
                assert user.PostMessageW(h,msg,int(msg==513),pos)
            time.sleep(.65)

        def status():
            c=http.client.HTTPConnection('127.0.0.1',port,timeout=3)
            c.request('GET','http://example.invalid/demo')
            r=c.getresponse()
            value=(r.status,r.read())
            c.close()
            return value

        assert status()[0]==403
        click(80,269)
        click(1020,110)
        click(338,bottom)  # prepend a sample (two rows)
        click(rect.right/scale-125,156)  # move it below the terminal MATCH
        click(994,bottom)
        assert not list(base.glob('*.kz')), 'invalid order must not be applied'
        assert status()[0]==403
        click(420,85)
        click(rect.right/scale-170,204)  # move sample above MATCH again
        click(994,bottom)
        wait(lambda:len(list(base.glob('*.kz')))==1)
        assert status()[0]==403
        assert path.read_text().endswith("MATCH,REJECT\n")
        print("PASS policy override saved, original unchanged, reject verified")
        click(80,427)
        click(450,265)
        click(450,265)
        click(994,bottom)
        wait(lambda:(base/'http.rules').exists())
        assert b'example' not in (base/'http.rules').read_bytes()
        click(420,85)
        click(446,165)
        assert status()==(200,b'OK'),status()
        print("PASS real HTTP map-local 200 and protected persistence")
        click(420,85)
        click(450,315)
        assert status()[0]==403
        print("PASS deactivate individual rewrite -> 403")
        click(420,85)
        click(450,315)
        assert status()==(200,b'OK')
        print("PASS reactivate individual rewrite -> 200")
        click(420,85)
        click(rect.right/scale-76,310)
        assert status()==(200,b'OK')
        click(rect.right/scale-264,bottom)
        assert status()==(200,b'OK')
        click(420,85)
        click(rect.right/scale-76,310)
        assert status()==(200,b'OK')
        click(994,bottom)
        assert status()[0]==403
        from history_windows import crypt
        assert not json.loads(crypt((base/'http.rules').read_bytes(),False))['map_locals']
        print("PASS single rewrite deletion preview, cancel and confirmed persistence")
    finally:
        if window(p.pid):
            user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
        try:
            assert p.wait(timeout=12)==0
        except subprocess.TimeoutExpired:
            p.kill()
            p.wait()
            raise


if __name__=="__main__":
    with tempfile.TemporaryDirectory() as root:
        run(Path(sys.argv[1]).resolve(),Path(root))
