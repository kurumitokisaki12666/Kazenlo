"""Test sample creation and save/apply in a disposable offline library."""
from smoke_windows import ct, wt, user, window, wait, tempfile, Path, time, json, subprocess, os, sys
from history_windows import crypt

def run(exe,home,kind):
    base=home/'KazenloRustPreview'
    p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home)))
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
        click(460,317 if kind=='yaml' else 367)
        click(314 if kind=='yaml' else 990,rect.bottom/s-56)
        wait(lambda:len(list(base.glob('*.kz')))==1)
        wait(lambda:(base/'state.json').exists())
        file=next(base.glob('*.kz'))
        assert Path(json.loads((base/'state.json').read_text())['profile']).resolve()==file.resolve()
        data=json.loads(crypt(file.read_bytes(),False))
        assert 'MATCH,DIRECT' in data['yaml']
        if kind=='toml':
            assert 'DOMAIN-SUFFIX,example.invalid,REJECT' in data['yaml']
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
