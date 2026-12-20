"""Exercise silent login and second-instance wake without writing a Run key."""
from smoke_windows import window, wait, user, wt
from pathlib import Path
import os, sys, time, subprocess, tempfile

def run(exe, home):
    env = dict(os.environ, LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview'))
    p = subprocess.Popen([exe, '--silent'], cwd=exe.parent, env=env)
    try:
        wait(lambda: (home/'KazenloRustPreview/session.lock').exists())
        time.sleep(1)
        assert p.poll() is None
        assert not user.IsWindowVisible(wt.HWND(window(p.pid)))
        subprocess.run([exe], cwd=exe.parent, env=env, timeout=5, check=True)
        wait(lambda: user.IsWindowVisible(wt.HWND(window(p.pid))))
        assert user.PostMessageW(wt.HWND(window(p.pid)), 16, 0, 0)
        assert p.wait(10)==0
        print("PASS silent startup, second-instance wake, graceful close")
    finally:
        if p.poll() is None:
            p.kill()
            p.wait()

if __name__=='__main__':
    with tempfile.TemporaryDirectory() as directory:
        run(Path(sys.argv[1]).resolve(), Path(directory))
