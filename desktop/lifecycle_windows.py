"""Disposable portable profile. No kernel, system proxy, TUN or login changes."""
import os, sys, subprocess, tempfile, shutil, time
from pathlib import Path
from smoke_windows import user, window, wait, wt, sample

def verify(exe, root):
    local=root/'local'
    local.mkdir()
    app=root/'中文 空格'
    app.mkdir()
    for file in exe.parent.iterdir():
        if file.is_file() and (file.suffix.lower()=='.dll' or file==exe):
            shutil.copyfile(file,app/file.name)
    (app/'portable.enabled').touch()
    env=dict(os.environ,LOCALAPPDATA=str(local))
    env.pop('KAZENLO_DATA_DIR',None)
    env.pop('KAZENLO_EXIT_ON_CLOSE',None)
    cmd=[app/exe.name]
    p=subprocess.Popen(cmd,env=env,cwd=app)
    try:
        h=wt.HWND(wait(lambda:window(p.pid)))
        assert (app/'Data/session.lock').exists()
        assert not (local/'KazenloDesktop').exists()
        time.sleep(1)
        print('open',sample(p))
        assert user.PostMessageW(h,16,0,0)
        wait(lambda:not window(p.pid) or not user.IsWindowVisible(h))
        time.sleep(2)
        assert p.poll() is None
        print('hidden',sample(p))
        subprocess.run(cmd,env=env,cwd=app,check=True,timeout=10)
        wait(lambda:window(p.pid) and user.IsWindowVisible(wt.HWND(window(p.pid))))
        print('PASS portable local data, X to tray, second instance restores original PID')
    finally:
        if p.poll() is None:p.terminate()
        p.wait(8)

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as root:
        verify(Path(sys.argv[1]).resolve(),Path(root))
