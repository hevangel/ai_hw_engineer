#!/usr/bin/env python3
"""FOCAL, 1969 and the Lunar Module game on the Am29xx PDP-8 RTL, checked
against SIMH.

The FOCAL tape is DEC's DEC-08-AJAE-PD paper tape (FOCAL, 1969 + 4K INIT,
7/9/69), as read from an original tape in Cam Farnell's collection on
ibiblio. The program is the Lunar Module listing printed in DEC's "FOCAL
Demonstration Programs" (DEC-08-XJFA-D, 1970), the DEC release of Jim
Storer's 1969 lunar landing game, in tests/focal/lunar.fc.

Both machines are driven by the same typist: for each step it waits for a
prompt in the teleprinter output, then types a line, one character at a time
(with the ASR-33's mark parity bit, as SIMH's KSR mode supplies it). The
session answers FOCAL's initial dialogue, types the program, lists it with
WRITE ALL, runs it with GO, answers every fuel-rate question and declines
another game. The RTL's teleprinter output must equal SIMH's byte for byte
and must end at FOCAL's prompt after CONTROL OUT.

Usage: SIMH_PDP8=/path/to/pdp8 run_focal.py [TAPE]
Without TAPE the collection (camspt.zip) is fetched from ibiblio and checked
by SHA-256, and 0062.PT is taken from it; the label the collector put before
the tape data (up to CTRL/Z) is skipped.
"""
import hashlib
import urllib.request
import zipfile
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

SYSTEM = Path(__file__).resolve().parents[1]
WORK = SYSTEM / "work" / "focal"
TB = SYSTEM / "work" / "obj_tb_top" / "Vtb_top"
TESTS = SYSTEM / "tests" / "focal"

# Fuel rate K for each ten-second radar check. This schedule reproduces the
# sample run DEC printed with the listing ("ON THE MOON AT 191.27 SECS",
# 9.44 M.P.H., 550 LBS left, GOOD LANDING); DEC removed its middle rows "so
# it cannot be duplicated without some effort", and 110-140 s at 200 LBS/SEC
# is what fits the rows it kept.
RATES = [0, 0, 0, 0, 0, 200, 200, 200, 0, 0, 0, 200, 200, 200, 200, 150, 15, 15, 15, 0]


def steps():
    s = [("?:", "NO"), ("?:", "NO")]
    for line in (TESTS / "lunar.fc").read_text().splitlines():
        s.append(("\n*", line))
    s.append(("\n*", "WRITE ALL"))
    s.append(("\n*", "GO"))
    return s


def end_prompts():
    """After GO: each K= gets the next rate; the replay question gets NO."""
    return [("K=:", str(r)) for r in RATES]


CAMSPT_URL = ("https://www.ibiblio.org/pub/academic/computer-science/history/pdp-8/"
              "Cam%20Farnell%20Paper%20Tape%20Collection/camspt.zip")
CAMSPT_SHA256 = "daba656066582a35ad0959e384f47837e48d0dd23f54800b4a72e5ceafa3fd3b"
TAPE_SHA256 = "b6cb2ca460e0db6fb1420e17b33d648e0113a5e4200f1fee760ed716ae54e039"


def fetch_tape() -> Path:
    z = WORK / "camspt.zip"
    if not z.exists() or hashlib.sha256(z.read_bytes()).hexdigest() != CAMSPT_SHA256:
        with urllib.request.urlopen(CAMSPT_URL, timeout=300) as r:
            z.write_bytes(r.read())
    if hashlib.sha256(z.read_bytes()).hexdigest() != CAMSPT_SHA256:
        raise SystemExit("camspt.zip: SHA-256 mismatch")
    data = zipfile.ZipFile(z).read("0062.PT")
    if hashlib.sha256(data).hexdigest() != TAPE_SHA256:
        raise SystemExit("0062.PT: SHA-256 mismatch")
    out = WORK / "0062.PT"
    out.write_bytes(data)
    return out


def tape_image(path: Path) -> Path:
    d = path.read_bytes()
    if b"\x1a" in d[:200]:
        d = d[d.index(b"\x1a") + 1:]
    out = WORK / "focal69.bin"
    out.write_bytes(d)
    return out


def bin_hex(tape: Path) -> Path:
    hexf = WORK / "focal69.hex"
    subprocess.run([sys.executable, str(SYSTEM / "scripts/bin2hex.py"), str(tape), str(hexf), "--all"],
                   check=True, capture_output=True)
    return hexf


def simh_run(tape: Path) -> bytes:
    port = 23000 + os.getpid() % 2000
    ini = WORK / "focal.simh"
    ini.write_text(f"set cpu 4k\nset cpu noidle\nset console telnet={port}\n"
                   f"load -a {tape}\ndep pc 200\ngo\nexit\n")
    sim = subprocess.Popen([os.environ["SIMH_PDP8"], str(ini)], stdin=subprocess.DEVNULL,
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    for _ in range(100):
        try:
            sock = socket.create_connection(("127.0.0.1", port), timeout=5)
            break
        except OSError:
            time.sleep(0.1)
    else:
        sim.kill()
        raise RuntimeError("SIMH console did not open")
    sock.settimeout(0.05)
    # Binary mode both ways, so a CR goes to the machine on its own.
    sock.sendall(b"\xff\xfb\x00\xff\xfd\x00")
    out = bytearray()   # every byte the teleprinter printed
    hist = ""           # output since the last keystroke (parity dropped)
    raw = bytearray()

    def pump():
        nonlocal hist
        try:
            data = sock.recv(4096)
        except socket.timeout:
            return
        if not data:
            raise EOFError
        raw.extend(data)
        # Strip telnet commands (IAC sequences).
        i = 0
        while i < len(raw):
            b = raw[i]
            if b == 255:
                if i + 1 >= len(raw):
                    break
                c = raw[i + 1]
                if c in (251, 252, 253, 254):
                    if i + 2 >= len(raw):
                        break
                    i += 3
                    continue
                if c == 255:
                    out.append(255)
                    hist += chr(127)
                i += 2
                continue
            out.append(b)
            hist += chr(b & 0x7F)
            i += 1
        del raw[:i]

    def wait(prompt, limit=int(os.environ.get("FOCAL_WAIT", "600"))):
        t0 = time.time()
        while not hist.endswith(prompt):
            pump()
            if time.time() - t0 > limit:
                raise TimeoutError(f"SIMH: no prompt {prompt!r}; tail {hist[-80:]!r}")

    def type_line(text):
        nonlocal hist
        for ch in text + "\r":
            sock.sendall(ch.encode("ascii"))
            hist = ""
            time.sleep(0.004)
            pump()

    try:
        return simh_session(sock, sim, pump, wait, type_line, lambda: hist, out)
    finally:
        sock.close()
        sim.kill()
        sim.wait()


def simh_session(sock, sim, pump, wait, type_line, hist_now, out) -> bytes:
    plan = steps() + end_prompts()
    for prompt, text in plan:
        if prompt == "K=:":
            # The game may end before the rates run out.
            t0 = time.time()
            while not (hist_now().endswith("K=:") or hist_now().endswith("(ANS. YES OR NO):")):
                pump()
                if time.time() - t0 > 600:
                    raise TimeoutError("SIMH: game stalled")
            if hist_now().endswith("(ANS. YES OR NO):"):
                break
        else:
            wait(prompt)
        if os.environ.get("FOCAL_DEBUG"):
            print("type:", text, file=sys.stderr)
        type_line(text)
    wait("(ANS. YES OR NO):")
    type_line("NO")
    wait("CONTROL OUT*")
    t0 = time.time()
    while time.time() - t0 < 0.5:
        pump()
    data = bytes(out)
    banner = b"CON-TELNET device\r\n\n"   # sim_tmxr.c connection message
    if banner in data[:200]:
        data = data[data.index(banner) + len(banner):]
    return data


def kb_file(rates_used: int) -> Path:
    """The same session as the RTL bench's keyboard file: 0x01 prompt 0x02
    before each line, characters with the mark-parity bit."""
    plan = steps() + end_prompts()[:rates_used] + [("(ANS. YES OR NO):", "NO")]
    b = bytearray()
    for prompt, text in plan:
        b += b"\x01" + prompt.encode("ascii") + b"\x02"
        b += bytes(c | 0x80 for c in (text + "\r").encode("ascii"))
    f = WORK / "focal_kb.bin"
    f.write_bytes(bytes(b))
    return f


def main() -> int:
    WORK.mkdir(parents=True, exist_ok=True)
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    tape = tape_image(Path(args[0]) if args else fetch_tape())
    ref = simh_run(tape)
    (WORK / "focal_simh.tty").write_bytes(ref)
    if "--simh-only" in sys.argv:
        print(bytes(c & 0x7F for c in ref).decode("ascii", "replace").replace("\r", ""))
        return 0
    used = ref.count(b"K=:") - ref.count(b"\"K=:")  # questions asked (listing text excluded)
    kb = kb_file(used)
    hexf = bin_hex(tape)
    tty = WORK / "focal_rtl.tty"
    r = subprocess.run([str(TB), f"+prog={hexf}", "+start=128", "+sw=0", "+maxcyc=8000000000",
                        f"+kb={kb}", "+kbgap=500000", f"+tty={tty}", f"+trace={WORK / 'focal.trace'}",
                        "+tracemax=0", "+kbdone=2000000"], capture_output=True, text=True, timeout=36000)
    # SIMH's teleprinter (UC mode) prints nothing for NUL, DEL and control
    # characters other than BEL, BS, HT, LF and CR, as a Teletype prints
    # nothing for them; drop those from the RTL's raw output before comparing.
    got = bytes(c & 0x7F for c in tty.read_bytes()
                if (c & 0x7F) not in (0, 0x7F) and ((c & 0x7F) >= 0x20 or (c & 0x7F) in (7, 8, 9, 10, 13)))
    text = bytes(c & 0x7F for c in got).decode("ascii", "replace")
    print(text.replace("\r", ""))
    ok = True
    if got != ref[:len(got)] or len(got) < len(ref):
        n = next((i for i in range(min(len(got), len(ref))) if got[i] != ref[i]), min(len(got), len(ref)))
        print(f"FAIL: RTL teleprinter output differs from SIMH at byte {n} "
              f"(rtl {len(got)} bytes, simh {len(ref)} bytes)")
        print("  rtl :", bytes(c & 0x7F for c in got[max(0, n - 60):n + 20]))
        print("  simh:", bytes(c & 0x7F for c in ref[max(0, n - 60):n + 20]))
        ok = False
    if not text.endswith("CONTROL OUT*"):
        print("FAIL: the session did not reach CONTROL OUT")
        ok = False
    if ok:
        print(f"PASS: FOCAL,1969 and Lunar Module; {len(got)} teleprinter bytes identical to SIMH")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
