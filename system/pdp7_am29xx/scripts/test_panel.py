#!/usr/bin/env python3
"""Web panel server: mount a paper tape by upload, toggle in the RIM loader,
start it at 17770 and check that it stored the tape's words and stopped at the
tape's last instruction. The tape is built here in RIM format (DEC
DIGITAL-7-13-I): dac Y and the word for Y, in frames with channel 8 punched;
then a hlt to execute, whose last frame has channel 7 punched too."""
import json, os, pathlib, subprocess, sys, time, urllib.parse, urllib.request
S = pathlib.Path(__file__).resolve().parents[1]
PORT = 18097
U = f"http://127.0.0.1:{PORT}"
srv = subprocess.Popen([sys.executable, str(S / "host/server.py")], env=dict(os.environ, PDP7_PORT=str(PORT)),
                       stdout=subprocess.DEVNULL)


def get(path, data=None):
    return json.loads(urllib.request.urlopen(U + path, data=data, timeout=60).read())


def cmd(c):
    return get("/api/command?c=" + urllib.parse.quote(c))


def frame3(w, last=0o200):
    return bytes([0o200 | w >> 12 & 0o77, 0o200 | w >> 6 & 0o77, last | w & 0o77])


try:
    for _ in range(100):
        try:
            get("/api/state"); break
        except OSError:
            time.sleep(0.1)
    words = {0o200 + i: (0o123456 * (i + 1)) & 0o777777 for i in range(64)}
    tape = b"\0" * 20 + b"".join(frame3(0o040000 | a) + frame3(w) for a, w in words.items())
    tape += frame3(0o740040, 0o300) + b"\0" * 20
    ok = get("/api/tape", tape).get("frames") == len(tape)
    cmd("LOAD RIM"); cmd("RESET 17770")
    s = cmd("RUN 2000000")
    got = {a: cmd(f"EXAMINE {a:o}")["word"] for a in words}
    ok &= s["halted"] == 1 and got == words
    detail = f"halted={s['halted']} pc={s['pc']:o} words={sum(got[a] == words[a] for a in words)}/{len(words)}"
    ok &= not cmd("TAPE /etc/passwd").get("ok", True)      # only uploads are mounted
    try:
        urllib.request.urlopen(U + "/api/other", data=b"x", timeout=10); ok = False
    except urllib.error.HTTPError:
        pass
finally:
    srv.terminate(); srv.wait(timeout=10)
print("panel tape loading:", "PASS" if ok else "FAIL", detail)
sys.exit(0 if ok else 1)
