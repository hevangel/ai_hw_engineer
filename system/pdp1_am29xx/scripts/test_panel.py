#!/usr/bin/env python3
"""Web panel server: mount a paper tape by upload, press the console keys
through /api/command and check that refused requests stay refused."""
import json, os, pathlib, subprocess, sys, time, urllib.parse, urllib.request
S = pathlib.Path(__file__).resolve().parents[1]
PORT = 18090
U = f"http://127.0.0.1:{PORT}"
srv = subprocess.Popen([sys.executable, str(S / "host/server.py")], env=dict(os.environ, PDP1_PORT=str(PORT)),
                       stdout=subprocess.DEVNULL)


def get(path, data=None):
    return json.loads(urllib.request.urlopen(U + path, data=data, timeout=60).read())


def cmd(c):
    return get("/api/command?c=" + urllib.parse.quote(c))


try:
    for _ in range(100):
        try:
            get("/api/state"); break
        except OSError:
            time.sleep(0.1)
    tape = (S / "tests/data/spacewar.rim").read_bytes()
    r = get("/api/ptape", tape)
    ok = r.get("frames") == len(tape)
    cmd("TA 0"); s = cmd("PRESS READIN")
    ok &= s["readin"] == 1
    for _ in range(100):
        s = cmd("RUN 40000")
        if not s["readin"]:
            break
    ok &= s["readin"] == 0 and s["illegal"] == 0
    cmd("RUN 400000"); cmd("STOP")
    st = get("/api/state")
    ok &= st["halted"] == 1 and len(st["plots"]) > 0
    cmd("TA 4"); e = cmd("PRESS EXAMINE")
    ok &= e["ac"] == cmd("EXAMINE 4")["word"] != 0
    ok &= not cmd("TAPEBIN /etc/passwd").get("ok", True)
    ok &= not cmd("TAPEBIN tests/data/../../README.md").get("ok", True)
finally:
    srv.terminate(); srv.wait(timeout=10)
print("panel tape and console keys:", "PASS" if ok else "FAIL")
sys.exit(0 if ok else 1)
