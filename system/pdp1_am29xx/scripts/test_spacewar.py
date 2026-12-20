#!/usr/bin/env python3
"""Boot Spacewar! 3.1 from its RIM tape: the RIM loader (first 21 word pairs)
is deposited, the rest of the tape goes through the paper-tape reader (RPB I),
and the loaded core image at the program start (PC 4) must equal SIMH's."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
tape = (S / "tests/data/spacewar.rim").read_bytes()
words, cur, n, off = [], 0, 0, 0
for i, b in enumerate(tape):
    if b & 0o200:
        cur = (cur << 6) | (b & 0o77); n += 1
        if n == 3:
            words.append(cur); cur = 0; n = 0
            if len(words) == 43:
                off = i + 1; break
(W / "sw_loader.rim").write_bytes(tape[:off]); (W / "sw_tail.rim").write_bytes(tape[off:])
hexl = ["0 %o" % 0o607751]
for k in range(0, 42, 2):
    hexl.append("%o %o" % (words[k] & 0o7777, words[k + 1]))
(W / "sw.hex").write_text("\n".join(hexl) + "\n")
subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--image", str(W / "sw.hex"), "--tape", str(W / "sw_tail.rim"),
                "--stop-pc", "4", "--max-micro", "20000000", "--memout", str(W / "sw.mem")], check=True, capture_output=True)
mem = [int(x, 8) for x in (W / "sw.mem").read_text().split()]
simh = os.environ.get("PDP1_BIN")
if not simh:
    print("spacewar: loaded", sum(1 for v in mem if v), "nonzero words (set PDP1_BIN to compare with SIMH)")
    sys.exit(0 if sum(1 for v in mem if v) > 1000 else 1)
scr = ["load %s" % (W / "sw_loader.rim"), "attach ptr %s" % (W / "sw_tail.rim"), "break 4", "go", "e 0-7777", "exit"]
(W / "sw.simh").write_text("\n".join(scr) + "\n")
out = subprocess.run([simh, str(W / "sw.simh")], capture_output=True, text=True, cwd=S, timeout=300).stdout
smem = [0] * 4096
for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
    smem[int(m.group(1), 8)] = int(m.group(2), 8)
# "e 0-7777" collapses runs of identical words: expand by remembering the last value
cur_a, last = None, 0
filled = [None] * 4096
for m in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
    filled[int(m.group(1), 8)] = int(m.group(2), 8)
for m in re.finditer(r"^(\d+): thru (\d+): same as above", out, re.M):
    lo, hi = int(m.group(1), 8), int(m.group(2), 8)
    base = filled[lo - 1]
    for a in range(lo, hi + 1): filled[a] = base
smem = [v if v is not None else 0 for v in filled]
bad = [a for a in range(1, 4096) if mem[a] != smem[a]]
print(f"spacewar: {'PASS' if not bad else 'FAIL'} core image at start vs SIMH ({sum(1 for v in smem if v)} nonzero words)",
      "" if not bad else f"first diffs {[oct(a) for a in bad[:8]]}")
sys.exit(1 if bad else 0)
