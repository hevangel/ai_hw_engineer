#!/usr/bin/env python3
"""Type 15 memory extension (tests/ext.pdp1, tests/extsbs.pdp1) on an 8K
machine: RTL --mem 8 against SIMH "set cpu 8K" (PDP1_BIN). ext is compared
instruction by instruction (PC/AC/IO/OV/flags, PC in 16 bits) and in all 8K
words of memory; extsbs, whose break point depends on device timing, in
memory only. Both must halt at their HLT labelled end. Without SIMH the
expected result words are checked instead."""
import os, re, subprocess, sys, pathlib
S = pathlib.Path(__file__).resolve().parents[1]
W = S / "work"
W.mkdir(exist_ok=True)
sys.path.insert(0, str(S / "scripts"))
import oracle_compare

# Expected words (address: value) when SIMH is unavailable; also checked
# with SIMH, so the scenario must have run either way.
EXPECT = {
    "ext": {0o400: 0o000102, 0o401: 0o123456, 0o402: 0o200110, 0o403: 0o246135,
            0o404: 0, 0o405: 0o000007, 0o406: 0o760200,
            0o10400: 0o200122, 0o10401: 0o654321, 0o10100: 0o654321,
            0o10402: 0o010205, 0o10410: 0o000007, 0o10403: 0o010207,
            0o10404: 0o333333, 0o10423: 0o776123, 0o10405: 0o010000,
            0o10501: 0o000005},
    "extsbs": {0o400: 0o210000, 0o401: 0o246135, 0o402: 0o000001, 0o403: 0o000000},
}


def run(name):
    subprocess.run([sys.executable, str(S / "scripts/pdp1asm.py"), str(S / f"tests/{name}.pdp1"),
                    "--hex", str(W / f"{name}.hex"), "--listing", str(W / f"{name}.lst")],
                   check=True, capture_output=True)
    lst = (W / f"{name}.lst").read_text()
    end = int(re.search(r"^([0-7]+)\s+[0-7]+\s+end:", lst, re.M).group(1), 8)
    r = subprocess.run([str(W / "obj/Vpdp1_am29xx"), "--batch", "--mem", "8", "--image", str(W / f"{name}.hex"),
                        "--max-micro", "2000000", "--trace", str(W / f"{name}.trace"),
                        "--memout", str(W / f"{name}.mem")], check=True, capture_output=True, text=True)
    mem = [int(x, 8) for x in (W / f"{name}.mem").read_text().split()]
    ok, detail = True, ""
    m = re.search(r'"pc":(\d+),.*"halted":1', r.stdout)
    if not m or int(m.group(1)) != end + 1:
        ok = False
        detail += f" RTL did not halt at end ({end:o})"
    bad = [a for a, v in EXPECT[name].items() if mem[a] != v]
    if bad:
        ok = False
        detail += " expected " + ", ".join(f"{a:05o}: {mem[a]:06o} want {EXPECT[name][a]:06o}" for a in bad[:6])
    simh = os.environ.get("PDP1_BIN")
    if simh:
        lines = ["set cpu 8K", "set cpu nosbs", "set cpu history=65536", "set dpy disabled",
                 f"attach ptp {W / (name + '.simh.ptp')}"]
        lines += ["dep " + l.strip() for l in (W / f"{name}.hex").read_text().split("\n") if l.strip()]
        lines += ["set pc 0", "run", "show cpu history", "e pc", "e 0-17777", "exit"]
        (W / f"{name}.simh").write_text("\n".join(lines) + "\n")
        out = subprocess.run([simh, str(W / f"{name}.simh")], capture_output=True, text=True, cwd=S).stdout
        (W / f"{name}.simh.out").write_text(out)
        smem = [0] * 8192
        for mm in re.finditer(r"^(\d+):\s+(\d+)\s*$", out, re.M):
            a = int(mm.group(1), 8)
            if a < 8192:
                smem[a] = int(mm.group(2), 8)
        pc = re.search(r"^PC:\s+([0-7]+)", out, re.M)
        if not pc or int(pc.group(1), 8) != end + 1:
            ok = False
            detail += " SIMH did not halt at end"
        # extsbs: the break block 0-2 holds AC and the PC at the break, which
        # depend on when the typewriter completes (immediately on the RTL,
        # after SIMH's output delay); word 400 keeps its OV'EXT'bank bits.
        skip = range(3) if name == "extsbs" else range(0)
        mbad = [a for a in range(8192) if a not in skip and mem[a] != smem[a]]
        if mbad:
            ok = False
            detail += " memory " + ", ".join(f"{a:05o}: rtl {mem[a]:06o} simh {smem[a]:06o}" for a in mbad[:6])
        if name == "ext":
            rt = oracle_compare.read_rtl(W / f"{name}.trace")
            st = oracle_compare.read_simh(W / f"{name}.simh.out")
            diff = next((k for k in range(max(len(rt), len(st)))
                         if k >= len(rt) or k >= len(st) or
                         (rt[k]["pc"], rt[k]["ac"], rt[k]["io"], rt[k]["ov"], rt[k]["pf"]) !=
                         (st[k]["pc"], st[k]["ac"], st[k]["io"], st[k]["ov"], st[k]["pf"])), None)
            if diff is not None:
                ok = False
                a = rt[diff] if diff < len(rt) else None
                b = st[diff] if diff < len(st) else None
                detail += f" trace differs at instruction {diff}: rtl {a} simh {b}"
            else:
                detail += f" ({len(rt)} instructions identical)"
    print(f"{name}: {'PASS' if ok else 'FAIL'}{' vs SIMH' if simh else ''}{detail}")
    return ok


ok = all([run(n) for n in sys.argv[1:] or ["ext", "extsbs"]])
sys.exit(0 if ok else 1)
