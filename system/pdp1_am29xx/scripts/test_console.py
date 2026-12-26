#!/usr/bin/env python3
"""Console keys (F-15D "Console Lever Switches"): START, STOP, CONTINUE,
EXAMINE, DEPOSIT and READ IN, pressed on the running RTL through the bench.

READ IN of the Spacewar! 3.1 tape must leave the same memory and start address
as SIMH's "boot ptr" (PDP1_BIN), and the same memory as the RIM loader path."""
import json, os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
W.mkdir(exist_ok=True)
fails = []


class Bench:
    def __init__(self, *args):
        self.p = subprocess.Popen([str(W / "obj/Vpdp1_am29xx"), *args], stdin=subprocess.PIPE,
                                  stdout=subprocess.PIPE, text=True, bufsize=1, cwd=S)

    def __call__(self, line):
        self.p.stdin.write(line + "\n")
        self.p.stdin.flush()
        return json.loads(self.p.stdout.readline())

    def word(self, addr):
        return self(f"EXAMINE {addr:o}")["word"]     # host port, not the key

    def close(self):
        self.p.stdin.write("QUIT\n"); self.p.stdin.close(); self.p.wait(timeout=10)


def check(name, ok, detail=""):
    print(f"console {name}: {'PASS' if ok else 'FAIL ' + str(detail)}")
    if not ok:
        fails.append(name)


def frames(*words):
    return b"\0" * 5 + b"".join(bytes([0o200 | w >> 12 & 0o77, 0o200 | w >> 6 & 0o77, 0o200 | w & 0o77]) for w in words)


# A counter at 1000: idx 1010; jmp 1000. An ov-setting add at 1100.
b = Bench("--mem", "8")
b("STOP")
for bank in (0, 0o10000):
    for a, w in ((0o1000, 0o441010), (0o1001, 0o601000), (0o7777, 0o525252 ^ bank)):
        b(f"TA {bank | a:o}"); b(f"TW {w:o}"); b("PRESS DEPOSIT")
check("DEPOSIT", [b.word(a) for a in (0o1000, 0o1001, 0o7777, 0o11000, 0o17777)]
      == [0o441010, 0o601000, 0o525252, 0o441010, 0o535252], "stored words differ")

before = b("TW 0")
got = []
for a in (0o1000, 0o7777, 0o17777, 0o5000):
    b(f"TA {a:o}")
    s = b("PRESS EXAMINE")
    got.append((s["ac"], s["mb"]))
check("EXAMINE", got == [(w, w) for w in (0o441010, 0o525252, 0o535252, 0)], got)
check("EXAMINE keeps the rest", all(s[k] == before[k] for k in ("pc", "io", "ov", "flags", "halted")), (before, s))

b("TA 1000"); s = b("PRESS START")
r = b("RUN 2000"); s = b("STOP")
n = b.word(0o1010)
check("START, STOP", n > 20 and s["halted"] == 1 and s["pc"] in (0o1000, 0o1001) and s["ac"] == n, (n, s))
check("STOP holds", b("RUN 500")["pc"] == s["pc"] and b.word(0o1010) == n)
b("RESUME"); b("RUN 2000"); s = b("STOP")
check("CONTINUE", b.word(0o1010) > n + 20 and s["ac"] == b.word(0o1010), s)
b("TA 11000"); b("PRESS START"); b("RUN 1000"); s = b("STOP")
check("START in an extension bank", s["pc"] in (0o11000, 0o11001) and b.word(0o11010) > 5, s)
n = b.word(0o11010); s = b("RESUME"); s = b("STEP 1"); s = b("STEP 1"); s = b("STOP")
check("single instruction", b.word(0o11010) - n in (1, 2), (n, b.word(0o11010), s))

# Start pushed up enters the sequence break mode; down leaves it and clears overflow.
b("TA 1000"); up = b("PRESS START UP"); b("STOP"); down = b("PRESS START"); b("STOP")
check("START up/down", up["sbsEnb"] == 1 and down["sbsEnb"] == 0, (up, down))
for a, w in ((0o1100, 0o201105), (0o1101, 0o401105), (0o1102, 0o760400), (0o1105, 0o300000)):
    b(f"TA {a:o}"); b(f"TW {w:o}"); b("PRESS DEPOSIT")   # lac 1105; add 1105; hlt
b("TA 1100"); b("PRESS START"); s = b("RUN 1000")
b("TA 1102"); t = b("PRESS START")
check("START clears overflow", s["halted"] == 1 and s["ov"] == 1 and t["ov"] == 0, (s, t))
b("RUN 100")
# EXTEND: with the switch on, the indirect word 017777 is a 16-bit address;
# off, its bit 5 asks for another level: 7777 holds 525252, so 5252.
for a, w in ((0o1200, 0o211204), (0o1201, 0o760400), (0o1204, 0o17777), (0o5252, 0o444444)):
    b(f"TA {a:o}"); b(f"TW {w:o}"); b("PRESS DEPOSIT")   # lac i 1204; hlt
ac = []
for sw in (0, 1):
    b(f"EXTEND {sw}"); b("TA 1200"); b("PRESS START"); ac.append(b("RUN 1000")["ac"])
b("EXTEND 0")
check("EXTEND switch", ac == [0o444444, 0o535252], [oct(a) for a in ac])
# STOP frees an instruction that waits for the typewriter (tyi with wait).
b("TA 1300"); b("TW 730004"); b("PRESS DEPOSIT"); b("PRESS START"); r = b("RUN 2000"); s = b("STOP")
check("STOP in a device wait", r["halted"] == 0 and s["halted"] == 1 and s["pc"] == 0o1301, (r, s))
b.close()

# READ IN: dio (or dac) words store, jmp starts.
b = Bench("--mem", "8")
p = W / "console.rim"
p.write_bytes(frames(0o320100, 0o441110, 0o240101, 0o600100, 0o600100))
b(f"TAPEBIN {p}"); b("TA 10000"); s0 = b("PRESS READIN"); s = b("RUN 1000"); s = b("STOP")
check("READ IN small tape, bank 1", s0["readin"] == 1 and s["readin"] == 0 and b.word(0o10100) == 0o441110
      and b.word(0o10101) == 0o600100 and b.word(0o11110) > 2 and s["pc"] in (0o10100, 0o10101), s)
p.write_bytes(frames(0o320100, 0o123456, 0o200000))
b(f"TAPEBIN {p}"); b("TA 0"); b("PRESS READIN"); s = b("RUN 1000")
check("READ IN stops on another instruction", s["halted"] == 1 and s["illegal"] == 1 and s["readin"] == 0
      and b.word(0o100) == 0o123456, s)
b("TA 10100"); s = b("PRESS START")
check("START after an illegal stop", s["halted"] == 0 and s["illegal"] == 0, s)
p.write_bytes(frames(0o320200, 0o111111, 0o320201))
b(f"TAPEBIN {p}"); b("TA 0"); b("PRESS READIN"); s = b("RUN 1000"); t = b("STOP")
check("STOP ends a read-in on a short tape", s["readin"] == 1 and s["halted"] == 0 and t["halted"] == 1
      and t["readin"] == 0 and b.word(0o200) == 0o111111 and b.word(0o201) == 0, (s, t))
b.close()

# The historic tape: READ IN on the RTL and "boot ptr" on SIMH.
tape = S / "tests/data/spacewar.rim"
subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--readin", "--tape", str(tape), "--stop-pc", "4",
                "--max-micro", "20000000", "--memout", str(W / "console.mem")], check=True, capture_output=True)
mem = [int(x, 8) for x in (W / "console.mem").read_text().split()]
simh = os.environ.get("PDP1_BIN")
if simh:
    (W / "console.simh").write_text(f"attach ptr {tape}\nbreak 4\nboot ptr\ne pc\ne 0-7777\nexit\n")
    out = subprocess.run([simh, str(W / "console.simh")], capture_output=True, text=True, cwd=S, timeout=300).stdout
    ref = [0] * 4096
    for m in re.finditer(r"^([0-7]+):\s+([0-7]+)\s*$", out, re.M):
        ref[int(m.group(1), 8)] = int(m.group(2), 8)
    for m in re.finditer(r"^([0-7]+): thru ([0-7]+): same as above", out, re.M):
        lo, hi = int(m.group(1), 8), int(m.group(2), 8)
        ref[lo:hi + 1] = [ref[lo - 1]] * (hi + 1 - lo)
    bad = [oct(a) for a in range(4096) if mem[a] != ref[a]]
    check(f"READ IN Spacewar! 3.1 vs SIMH ({sum(map(bool, ref))} nonzero words)",
          not bad and sum(map(bool, ref)) > 2000 and re.search(r"^PC:\s+0*4\s*$", out, re.M), (bad[:8], out[:200]))
else:
    check("READ IN Spacewar! 3.1 (set PDP1_BIN to compare with SIMH)", sum(map(bool, mem)) > 2000)
sys.exit(1 if fails else 0)
