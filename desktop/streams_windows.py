"""Test a real HTTP/2 client and origin under temporary app-local trust."""
from tls_windows import certificates, HOST, free_port
from pathlib import Path
import tempfile, os, sys, socket, subprocess, time

with tempfile.TemporaryDirectory() as tmp:
    d = Path(tmp)
    certificates(d)
    port, ctl = free_port(), free_port()
    cfg = d/"test.yaml"
    cfg.write_text(f"mixed-port: {port}\nexternal-controller: {HOST}:{ctl}\nrules: ['MATCH,DIRECT']\n")
    p = subprocess.Popen([Path(sys.argv[1]).resolve(),cfg],cwd=d,
                         env=dict(os.environ, AVENROUTE_LOCAL_TLS=str(d)),
                         stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    try:
        for _ in range(80):
            assert p.poll() is None
            try:
                with socket.create_connection((HOST,ctl),.2):
                    break
            except OSError:
                time.sleep(.1)
        subprocess.run(["node",str(Path(__file__).with_name("streams.cjs").resolve()),str(port),str(ctl)],
                       cwd=d, timeout=30, check=True)
    finally:
        p.terminate()
        p.wait(6)
