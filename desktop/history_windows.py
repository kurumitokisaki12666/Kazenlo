"""Only process-local sandbox and loopback. No registry writes or external requests."""
from smoke_windows import (ct, wt, user, kernel, Echo, read_exact, wait, window,
                           ThreadingTCPServer, Path, os, subprocess, tempfile,
                           socket, sys, threading, time, json)
class Blob(ct.Structure):
    _fields_=[("size",wt.DWORD),("data",ct.c_void_p)]
def crypt(data,protect):
    mem=ct.create_string_buffer(data)
    inp=Blob(len(data),ct.addressof(mem))
    out=Blob()
    api=ct.WinDLL("crypt32")
    func=api.CryptProtectData if protect else api.CryptUnprotectData
    assert func(ct.byref(inp),None,None,None,None,1,ct.byref(out))
    try:
        return ct.string_at(out.data,out.size)
    finally:
        kernel.LocalFree(ct.c_void_p(out.data))
def run(exe,home,echo):
    base=home/'KazenloRustPreview'
    base.mkdir()
    with socket.socket() as tmp:
        tmp.bind(('127.0.0.1',0))
        port=tmp.getsockname()[1]
    path=base/'qa.yaml'
    path.write_text("mixed-port: 0\nrules: ['MATCH,DIRECT']\n",encoding='utf8')
    (base/'state.json').write_text(json.dumps(dict(profile=str(path),start=True)))
    (base/'prefs.kzp').write_bytes(crypt(f'override_yaml:\n  mixed-port: {port}\n'.encode(),True))
    addr=('127.0.0.1',port)
    book=base/'traffic.kzh'
    def snapshot():
        return json.loads(crypt(book.read_bytes(),False))
    def ready():
        with socket.socket() as s:
            s.settimeout(.2)
            return s.connect_ex(addr)==0
    for i in (1,2):
        p=subprocess.Popen([exe],cwd=exe.parent,env=dict(os.environ,LOCALAPPDATA=str(home),KAZENLO_DATA_DIR=str(Path(home)/'KazenloRustPreview')))
        try:
            h=wait(lambda:window(p.pid))
            wait(ready)
            with socket.create_connection(addr,timeout=4) as s:
                s.sendall(f"CONNECT 127.0.0.1:{echo} HTTP/1.1\r\nHost: 127.0.0.1:{echo}\r\n\r\n".encode())
                assert s.recv(2048).split()[1]==b'200'
                chunk=os.urandom(65536)
                for _ in range(16):
                    s.sendall(chunk)
                    assert read_exact(s,len(chunk))==chunk
            time.sleep(.6)
            if i==1:
                wait(book.exists,20)
                assert snapshot()['downloadTotal']==1048576
        finally:
            if window(p.pid):
                user.PostMessageW(wt.HWND(window(p.pid)),16,0,0)
            try:
                assert p.wait(12)==0
            except subprocess.TimeoutExpired:
                p.kill()
                p.wait()
                raise
        data=snapshot()
        assert data["downloadTotal"]==data["uploadTotal"]==i*1048576
        assert sum(sum(v["hourly"]) for v in data["policies"])==i*2097152
        print("PASS override port, encrypted checkpoint, process",i,"up/down",data["uploadTotal"])
if __name__=='__main__':
    with tempfile.TemporaryDirectory() as folder, ThreadingTCPServer(('127.0.0.1',0),Echo) as server:
        threading.Thread(target=server.serve_forever,daemon=True).start()
        run(Path(sys.argv[1]).resolve(),Path(folder),server.server_address[1])
        server.shutdown()
