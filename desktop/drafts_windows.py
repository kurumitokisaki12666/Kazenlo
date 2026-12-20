"""Test sample creation and save/apply in a disposable offline library."""
from smoke_windows import ct, wt, user, window, wait, tempfile, Path, time, json, subprocess, os, sys
from history_windows import crypt

def run(exe,home,kind):
    base=home/'KazenloRustPreview'
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
    try:
        h=wt.HWND(wait(lambda:window(p.pid)))
        s=user.GetDpiForWindow(h)/96
        assert user.SetWindowPos(h,0,0,0,round(1120*s),round(740*s),0x54)
        time.sleep(1.5)
        rect=wt.RECT()
        assert user.GetClientRect(h,ct.byref(rect))
        def click(x,y):
            pos=round(x*s)+(round(y*s)<<16)
            for msg in [512,513,514]:
                assert user.PostMessageW(h,msg,int(msg==513),pos)
            time.sleep(.55)
        click(80,218)
        click(490 if kind=='yaml' else 650,207)
        click(314 if kind=='yaml' else 990,rect.bottom/s-56)
        wait(lambda:len(list(base.glob('*.kz')))==1)
        wait(lambda:(base/'state.json').exists())
        file=next(base.glob('*.kz'))
        assert Path(json.loads((base/'state.json').read_text())['profile']).resolve()==file.resolve()
        data=json.loads(crypt(file.read_bytes(),False))
        assert 'MATCH,DIRECT' in data['yaml']
        if kind=='yaml':
            click(431,86)
            click(442,323) # second button on local card, no remote actions
            before=file.read_bytes()
            click(991,rect.bottom/s-56)
            wait(lambda:file.read_bytes()!=before)
            # DPAPI encryption uses a fresh nonce; verify single-file identity separately.
            time.sleep(1)
            assert len(list(base.glob("*.kz")))==1 and file.exists()
            assert json.loads(crypt(file.read_bytes(),False))["yaml"]==data["yaml"]
            print("PASS YAML in-place save retained the selected file")
        if kind=='toml':
            assert data['toml_source'].startswith('socks5 = "127.0.0.1:1080"')
            assert data['toml_source'].endswith('action = "reject"\n')
            assert 'DOMAIN-SUFFIX,example.invalid,REJECT' in data['yaml']
            # Simulate a restored backup with annotations and Windows line endings.
            data["toml_source"] = "\ufeff# 注释\r\n" + data["toml_source"].replace("\n", "\r\n")
            file.write_bytes(crypt(json.dumps(data).encode(), True))
            click(431,86)
            click(480,323) # local card: Edit
            click(880,103) # explicit save as copy
            wait(lambda:len(list(base.glob("*.kz")))==2)
            copy = next(x for x in base.glob("*.kz") if x != file)
            restored = json.loads(crypt(copy.read_bytes(),False))
            assert restored["toml_source"] == data["toml_source"]
            print("PASS TOML reopen + resave, exact BOM, comments and CRLF")
        print('PASS',kind,'template, checked, saved and selected')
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
    for kind in ['yaml','toml']:
        with tempfile.TemporaryDirectory() as home:
            run(Path(sys.argv[1]).resolve(),Path(home),kind)
