#!/usr/bin/env python3
"""PDP-8 peripheral tests: line printer (lockstep vs SIMH) and line clock."""
import os, pathlib, re, subprocess, sys
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import run_isa_tests as r

SYSTEM = pathlib.Path(__file__).resolve().parents[1]
WORK = SYSTEM / "work"
TB = os.environ.get("TB", str(WORK / "obj_tb_top" / "Vtb_top"))
SIMH = os.environ.get("SIMH_PDP8")

def jmp(addr):  # JMP within the current page
    return 0o5000 | 0o200 | (addr & 0o177)

def lpt_program():
    w = {}
    a = 0o200
    text = b"HELLO, LPT 123"
    for i, c in enumerate(text):
        w[a] = 0o7200; a += 1                       # CLA
        w[a] = 0o1000 | 0o200 | ((0o350 + i) & 0o177); a += 1   # TAD K
        w[a] = 0o6664; a += 1                       # PSTB
        w[a] = 0o6661; a += 1                       # PSKF
        w[a] = jmp(a); a += 1                       # JMP .-1 (target = this addr)
        w[0o350 + i] = c
    w[a] = 0o6663; a += 1                           # PSKE (no error)
    w[a] = 0o7000; a += 1
    w[a] = 0o7402
    return w, text

def lpt_test():
    w, text = lpt_program()
    # JMP .-1 must target the PSKF just before it
    for a in sorted(w):
        if w[a] & 0o7600 == 0o5200 and (w[a] & 0o177) == (a & 0o177):
            w[a] = jmp(a - 1)
    img = WORK / "lpt.hex"; r.write_image(img, w)
    trace = WORK / "lpt.trace"; out = WORK / "lpt.out"
    res = subprocess.run([TB, f"+prog={img}", f"+trace={trace}", f"+lpt={out}",
                          "+start=128", "+maxcyc=100000"], capture_output=True, text=True)
    ok = "PASS: stopped" in res.stdout and out.read_bytes() == text
    rows = [tuple(map(int, l.split())) for l in trace.read_text().split("\n") if l.strip()]
    print(f"lpt print: {'PASS' if ok else 'FAIL'} out={out.read_bytes()!r} rows={len(rows)}")
    if SIMH:
        bin_ = WORK / "lpt.bin"
        # SIMH: deposit program and run with lpt attached
        script = WORK / "lpt.simh"
        lines = ["set cpu 4k", f"attach lpt {WORK/'lpt_simh.out'}"]
        for a, v in sorted(w.items()):
            lines.append(f"dep {a:o} {v:o}")
        lines += ["dep pc 200", "set cpu history=4096", "go", "show history=4096", "exit"]
        (WORK / 'lpt_simh.out').unlink(missing_ok=True)
        script.write_text("\n".join(lines) + "\n")
        o = subprocess.run([SIMH, str(script)], capture_output=True, text=True).stdout
        same = (WORK / "lpt_simh.out").read_bytes() == text
        n = len(re.findall(r"^[0-7]{5}\s", o, re.M))
        print(f"lpt vs SIMH: {'PASS' if same else 'FAIL'} simh_out_matches={same} simh_instr={n} rtl_rows={len(rows)}")
        ok = ok and same
    return ok

def clock_test():
    # ION; CLEI; spin until the interrupt handler has counted 3 ticks; halt.
    w = {
        0o001: 0o5400,                       # JMP I 0? vector: location 0 holds return, 1 is JMP I 2
        0o002: 0o0000,
    }
    w[0o001] = 0o5402                        # JMP I 2
    w[0o002] = 0o0300                        # handler at 0300
    # handler: CLSC (skip if flag... interrupt already known), count in 0o100
    h = 0o300
    w[h]   = 0o6133      # CLSC: skip if flag and clear flag
    w[h+1] = 0o7000      # NOP
    w[h+2] = 0o2100      # ISZ 100 (page 0, loc 0o100)
    w[h+3] = 0o7000
    w[h+4] = 0o7200      # CLA
    w[h+5] = 0o1100      # TAD 100
    w[h+6] = 0o1101      # TAD 101 (= -3)
    w[h+7] = 0o7640      # SZA CLA
    w[h+8] = 0o6001      # ION (re-enable; falls into JMP I 0 below)
    w[h+9] = 0o5400      # JMP I 0
    w[0o101] = 0o7775    # -3
    w[0o100] = 0
    w[0o200] = 0o7200
    w[0o201] = 0o6131    # CLEI
    w[0o202] = 0o6001    # ION
    # spin: load count, add -3, halt when zero
    w[0o203] = 0o7200
    w[0o204] = 0o1100
    w[0o205] = 0o1101
    w[0o206] = 0o7440    # SZA
    w[0o207] = 0o5203    # JMP 203
    w[0o210] = 0o7402    # HLT
    img = WORK / "clk.hex"; r.write_image(img, w)
    trace = WORK / "clk.trace"
    res = subprocess.run([TB, f"+prog={img}", f"+trace={trace}", "+tick=300",
                          "+start=128", "+maxcyc=200000"], capture_output=True, text=True)
    rows = [tuple(map(int, l.split())) for l in trace.read_text().split("\n") if l.strip()]
    ok = "PASS: stopped" in res.stdout and any(row[0] == 0o300 for row in rows)
    print(f"clock interrupt: {'PASS' if ok else 'FAIL'} handler_entries={sum(1 for x in rows if x[0]==0o300)} rows={len(rows)}")
    return ok

if __name__ == "__main__":
    ok = lpt_test()
    ok = clock_test() and ok
    sys.exit(0 if ok else 1)
