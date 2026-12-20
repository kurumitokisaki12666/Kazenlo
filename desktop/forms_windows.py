"""Exercise Windows visual editors with an isolated, stopped profile. No network actions."""
from smoke_windows import ct, wt, user, window, wait, tempfile, Path, time, json, subprocess, os, sys
from history_windows import crypt
import tomllib


def run(exe, home):
    base=home/'KazenloRustPreview'
    base.mkdir()
    (base/'prefs.kzp').write_bytes(b'damaged')
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    try:
        h=wt.HWND(wait(lambda:window(p.pid)))
        s=user.GetDpiForWindow(h)/96
        assert user.SetWindowPos(h,0,0,0,round(1120*s),round(740*s),0x54)
        time.sleep(1.4)
        rect=wt.RECT()
        assert user.GetClientRect(h,ct.byref(rect))
        bottom=rect.bottom/s-56
        def click(x,y):
            pos=round(x*s)+(round(y*s)<<16)
            for msg in [512,513,514]:
                assert user.PostMessageW(h,msg,int(msg==513),pos)
            time.sleep(.45)
        assert (base/'prefs.kzp.bak').read_bytes()==b'damaged'
        click(80,218)
        click(650,207)
        click(330,bottom) # insert a rule
        click(290,310) # domain -> domain suffix
        click(875,310) # reject -> direct
        click(990,bottom)
        wait(lambda:len(list(base.glob('*.kz')))==1)
        file=next(base.glob('*.kz'))
        def read():
            d=json.loads(crypt(file.read_bytes(),False))
            return tomllib.loads(d["toml_source"]),d["yaml"]
        doc,yaml=read()
        assert len(doc['rules'])==2,doc
        assert doc['rules'][0]==dict(match='domain_suffix',value='example.invalid',action='direct'),doc
        assert 'DOMAIN-SUFFIX,example.invalid,DIRECT' in yaml
        print("PASS native TOML visual insert, match, target, save and YAML mirror")
        click(420,85)
        click(80,269)
        click(1020,110)
        click(1036,310) # delete the added rule
        click(990,bottom)
        wait(lambda: len(read()[0]['rules'])==1)
        doc,yaml=read()
        assert len(doc['rules'])==1 and doc['rules'][0]['action']=='reject',doc
        assert 'DOMAIN-SUFFIX,example.invalid,DIRECT' not in yaml
        assert len(list(base.glob('*.kz')))==1
        print("PASS native TOML rules page deletion in place and YAML mirror")
        click(420,85)
        click(80,bottom)
        click(1020,110)
        click(650,205) # guard preference, inactive until system proxy on
        click(990,bottom)
        prefs=base/'prefs.kzp'
        wait(prefs.exists)
        assert 'guard: true' in crypt(prefs.read_bytes(),False).decode()
        click(420,85)
        click(1020,110)
        click(650,205)
        click(901,bottom)
        # First keep the editor, then discard via sidebar navigation.
        click(rect.right/s/2+77,rect.bottom/s/2+35)
        click(85,214)
        click(rect.right/s/2-77,rect.bottom/s/2+35)
        assert 'guard: true' in crypt(prefs.read_bytes(),False).decode()
        assert not (base/'session.toml').exists() and not (base/'session.yaml').exists()
        print("PASS corrupt prefs backed up, advanced settings encrypted save and cancel, no running core")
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
    with tempfile.TemporaryDirectory() as home:
        run(Path(sys.argv[1]).resolve(),Path(home))
