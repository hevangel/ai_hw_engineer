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

def rx_program():
    w = {}
    pc = [0o200]
    def emit(x):
        w[pc[0]] = x; pc[0] += 1
    def str_wait():
        emit(0o6753); emit(jmp(pc[0] - 1))
    def sdn_wait():
        emit(0o6755); emit(jmp(pc[0] - 1))
    def lcd(addr):
        emit(0o7200); emit(0o1000 | addr); emit(0o6751)
    def xdr_from(addr):
        str_wait(); emit(0o7200); emit(0o1000 | addr); emit(0o6752)
    def setcount():
        emit(0o7200); emit(0o1021); emit(0o3027)
    def fill(ptr):
        emit(0o7200); emit(0o1030 + (ptr - 0o10)); emit(0o3000 | ptr)   # TAD init; DCA ptr
        setcount()
        loop = pc[0]
        str_wait(); emit(0o1410); emit(0o6752); emit(0o7200)             # TAD I 10; XDR; CLA
        emit(0o2027); emit(jmp(loop))
    zp = {0o20: 0o0000, 0o21: 0o7700, 0o22: 0o0004, 0o23: 5, 0o24: 3,
          0o25: 0o0002, 0o26: 0o0006, 0o30: 0o0777, 0o31: 0o1077}
    w.update(zp)
    w[0o32] = 0o1177
    # fill with pattern A (0o1000..), write sector 5 track 3
    emit(0o7300)
    emit(0o7200); emit(0o1030); emit(0o3010)
    lcd(0o20); fill(0o10); sdn_wait()
    lcd(0o22); xdr_from(0o23); xdr_from(0o24); sdn_wait()
    # fill with pattern B, read sector back, empty into 0o1100..
    emit(0o7200); emit(0o1032); emit(0o3010)
    lcd(0o20); fill(0o10); sdn_wait()
    lcd(0o26); xdr_from(0o23); xdr_from(0o24); sdn_wait()
    emit(0o7200); emit(0o1031); emit(0o3011)
    lcd(0o25); setcount()
    loop = pc[0]
    str_wait(); emit(0o6752); emit(0o3411); emit(0o7200); emit(0o2027); emit(jmp(loop))
    sdn_wait(); emit(0o7402)
    for i in range(64):
        w[0o1000 + i] = (0o1111 * (i % 7) + i) & 0o7777        # pattern A
        w[0o1200 + i] = (0o0707 ^ (i * 0o101)) & 0o7777         # pattern B
    return w

def rx_test():
    w = rx_program()
    img = WORK / "rx.hex"; r.write_image(img, w)
    disk = WORK / "rx0.hex"
    disk.write_text("\n".join(["00"] * 256256) + "\n")
    out = WORK / "rx0_out.hex"
    res = subprocess.run([TB, f"+prog={img}", f"+trace={WORK/'rx.trace'}", f"+rx0={disk}",
                          f"+rx0out={out}", f"+memout={WORK/'rx_mem.hex'}", "+start=128", "+maxcyc=2000000"], capture_output=True, text=True)
    rtl_disk = bytes(int(x, 16) for x in out.read_text().split()[:256256])
    ok = "PASS: stopped" in res.stdout
    sec = (3 * 26 + 4) * 128
    nz = sum(1 for b in rtl_disk[sec:sec + 96] if b)
    print(f"rx write/read: {'PASS' if ok else 'FAIL'} sector bytes nonzero={nz} {res.stdout.strip()[-60:]}")
    ok = ok and nz > 0
    if SIMH:
        dimg = WORK / "rx0_simh.dsk"; dimg.write_bytes(bytes(256256))
        lines = ["set cpu 4k", "set rx enabled", f"attach rx0 {dimg}"]
        for a, v in sorted(w.items()):
            lines.append(f"dep {a:o} {v:o}")
        lines += ["dep pc 200", "go", "ex 1100-1177", "exit"]
        sc = WORK / "rx.simh"; sc.write_text("\n".join(lines) + "\n")
        o = subprocess.run([SIMH, str(sc)], capture_output=True, text=True).stdout
        sim_disk = dimg.read_bytes()
        same = sim_disk == rtl_disk
        mem = [int(x, 16) if x != "xxx" else None for x in (WORK / "rx_mem.hex").read_text().split()]
        exp = [w[0o1000 + i] for i in range(64)]
        got = mem[0o1100:0o1100 + 64]
        mem_ok = got == exp
        print(f"rx read-back to memory: {'PASS' if mem_ok else 'FAIL'}")
        ok = ok and mem_ok
        print(f"rx disk image vs SIMH: {'PASS' if same else 'FAIL'}")
        if not same:
            for i, (a, b) in enumerate(zip(sim_disk, rtl_disk)):
                if a != b:
                    print(f"  first diff byte {i}: simh={a:02x} rtl={b:02x}"); break
        ok = ok and same
    return ok

def rk_program():
    w = {}
    pc = [0o200]
    zp = [0o20]
    consts = {}
    def const(v):
        if v not in consts:
            consts[v] = zp[0]; w[zp[0]] = v; zp[0] += 1
        return consts[v]
    def emit(x):
        w[pc[0]] = x; pc[0] += 1
    def op(code, v):
        emit(0o7200); emit(0o1000 | const(v)); emit(code)
    def rk(ma, cmd, da):
        op(0o6744, ma); op(0o6746, cmd); op(0o6743, da)
        emit(0o6741); emit(jmp(pc[0] - 1))          # DSKP wait
    rk(0o1000, 0o4000, 0o0143)       # write full sector A
    rk(0o1400, 0o4100, 0o0144)       # write half sector B (HALF)
    rk(0o2000, 0o0000, 0o0143)       # read full
    rk(0o2400, 0o0100, 0o0144)       # read half
    rk(0o3000, 0o0000, 0o0145)       # read an unwritten sector (zeros)
    emit(0o7200); emit(0o6745)       # DRST -> AC
    emit(0o3000 | const(0) if False else 0o7402)
    for i in range(256):
        w[0o1000 + i] = (0o1357 * i + 0o11) & 0o7777
        w[0o1400 + i] = (0o2461 + i * 0o31) & 0o7777
    return w

def rk_test():
    w = rk_program()
    img = WORK / "rk.hex"; r.write_image(img, w)
    disk = WORK / "rk0.hex"
    disk.write_text("\n".join(["0000"] * 2097152) + "\n")
    out = WORK / "rk0_out.hex"
    res = subprocess.run([TB, f"+prog={img}", f"+trace={WORK/'rk.trace'}", f"+rk0={disk}",
                          f"+rk0out={out}", f"+memout={WORK/'rk_mem.hex'}", "+start=128",
                          "+maxcyc=3000000"], capture_output=True, text=True)
    ok = "PASS: stopped" in res.stdout
    rtl_disk = [int(x, 16) for x in out.read_text().split()[:0o10000]]
    mem = [int(x, 16) if x != "xxx" else None for x in (WORK / "rk_mem.hex").read_text().split()]
    print(f"rk transfers: {'PASS' if ok else 'FAIL'} {res.stdout.strip().splitlines()[-2:][0][:60] if res.stdout.strip() else ''}")
    if SIMH:
        dimg = WORK / "rk0_simh.dsk"; dimg.write_bytes(b"")
        lines = ["set cpu 4k", "set rk enabled", f"attach rk0 {dimg}"]
        for a, v in sorted(w.items()):
            lines.append(f"dep {a:o} {v:o}")
        lines += ["dep pc 200", "go"]
        lines += [f"ex 2000-2777", "ex 3000-3377", "exit"]
        sc = WORK / "rk.simh"; sc.write_text("\n".join(lines) + "\n")
        o = subprocess.run([SIMH, str(sc)], capture_output=True, text=True).stdout
        raw = dimg.read_bytes()
        sim_words = [int.from_bytes(raw[i:i+2], "little") & 0o7777 for i in range(0, len(raw) - 1, 2)]
        sim_words += [0] * (0o10000 - len(sim_words))
        same = sim_words[:0o10000] == rtl_disk[:0o10000]
        print(f"rk disk image vs SIMH: {'PASS' if same else 'FAIL'} (simh words {len(raw)//2})")
        if not same:
            for i,(a,b) in enumerate(zip(sim_words, rtl_disk)):
                if a != b: print(f"  first diff word {i:o}: simh={a:04o} rtl={b:04o}"); break
        # memory read-back regions
        simmem = {}
        last = None
        for line in o.splitlines():
            m = re.match(r"^([0-7]{4}):\s+([0-7]{4})\s*$", line)
            if m:
                last = int(m.group(2), 8); simmem[int(m.group(1), 8)] = last; continue
            m = re.match(r"^([0-7]{4}): thru ([0-7]{4}): same as above", line)
            if m and last is not None:
                for a_ in range(int(m.group(1), 8), int(m.group(2), 8) + 1): simmem[a_] = last
        bad = [a for a in simmem if mem[a] != simmem[a]]
        mem_ok = len(simmem) > 100 and not bad
        print(f"rk read-back memory vs SIMH: {'PASS' if mem_ok else 'FAIL'} ({len(simmem)} words compared, {len(bad)} differ)")
        ok = ok and same and mem_ok
    return ok

def mt_program():
    w = {}
    pc = [0o200]
    zp = [0o20]
    consts = {}
    def const(v):
        if v not in consts:
            consts[v] = zp[0]; w[zp[0]] = v; zp[0] += 1
        return consts[v]
    def emit(x):
        w[pc[0]] = x; pc[0] += 1
    def op(code, v):
        emit(0o7200); emit(0o1000 | const(v & 0o7777)); emit(code)
    def mt(cu, fn, wc, ca, wait="done"):
        op(0o6705, cu); op(0o6701, -wc); op(0o6703, ca); op(0o6706, fn)
        if wait == "done":
            emit(0o6723); emit(jmp(pc[0] - 1))     # SKJD
        else:
            emit(0o6724); emit(jmp(pc[0] - 1))     # SKTR (rewind complete)
    GO = 0o100
    mt(0o0001, (4 << 9) | GO, 8, 0o0777)            # write A, 8 words unpacked
    mt(0o0000, (4 << 9) | GO, 4, 0o1077)            # write B, 4 words packed
    mt(0o0001, (5 << 9) | GO, 0, 0)                 # write tapemark
    mt(0o0000, (1 << 9) | GO, 0, 0, wait="tr")      # rewind
    mt(0o0001, (2 << 9) | GO, 8, 0o1777)            # read A -> 2000
    mt(0o0000, (2 << 9) | GO, 4, 0o2077)            # read B -> 2100
    mt(0o0000, (2 << 9) | GO, 4, 0o2177)            # read tapemark (RLE/EOF)
    emit(0o7200); emit(0o6714); emit(0o3000 | 0o40)  # RMSR; DCA 40 (status)
    mt(0o0000, (7 << 9) | GO, 1, 0)                 # space reverse 1 (over tapemark)
    mt(0o0000, (6 << 9) | GO, 1, 0)                 # space forward 1
    emit(0o7402)
    for i in range(8):
        w[0o1000 + i] = 0o0101 * (i + 1) & 0o377
    for i in range(4):
        w[0o1100 + i] = (0o1234 + i * 0o111) & 0o7777
    return w

def mt_test():
    w = mt_program()
    img = WORK / "mt.hex"; r.write_image(img, w)
    tape = WORK / "mt0.hex"
    tape.write_text("\n".join(["00"] * 4096) + "\n")
    out = WORK / "mt0_out.hex"
    res = subprocess.run([TB, f"+prog={img}", f"+trace={WORK/'mt.trace'}", f"+mt0={tape}",
                          f"+mt0out={out}", f"+memout={WORK/'mt_mem.hex'}", "+start=128",
                          "+maxcyc=2000000"], capture_output=True, text=True)
    ok = "PASS: stopped" in res.stdout
    m = re.search(r"MTEND (\d+)", res.stdout)
    end = int(m.group(1)) if m else 0
    rtl_tape = bytes(int(x, 16) for x in out.read_text().split())[:end]
    mem = [int(x, 16) if x != "xxx" else None for x in (WORK / "mt_mem.hex").read_text().split()]
    print(f"mt run: {'PASS' if ok else 'FAIL'} tape_end={end}")
    if SIMH:
        timg = WORK / "mt0_simh.tap"; timg.write_bytes(b"")
        lines = ["set cpu 4k", "set mt enabled", f"attach mt0 {timg}"]
        for a, v in sorted(w.items()):
            lines.append(f"dep {a:o} {v:o}")
        lines += ["dep pc 200", "step 3000", "ex 2000-2203", "ex 40", "detach mt0", "exit"]
        sc = WORK / "mt.simh"; sc.write_text("\n".join(lines) + "\n")
        o = subprocess.run([SIMH, str(sc)], capture_output=True, text=True).stdout
        sim_tape = timg.read_bytes()
        same = sim_tape == rtl_tape
        print(f"mt tape image vs SIMH: {'PASS' if same else 'FAIL'} (simh {len(sim_tape)} bytes, rtl {len(rtl_tape)})")
        simmem = {}; last = None
        for line in o.splitlines():
            mm = re.match(r"^([0-7]{4}):\s+([0-7]{4})\s*$", line)
            if mm: last = int(mm.group(2), 8); simmem[int(mm.group(1), 8)] = last; continue
            mm = re.match(r"^([0-7]{4}): thru ([0-7]{4}): same as above", line)
            if mm and last is not None:
                for a_ in range(int(mm.group(1), 8), int(mm.group(2), 8) + 1): simmem[a_] = last
        bad = [a for a in simmem if mem[a] != simmem[a]]
        mem_ok = len(simmem) > 100 and not bad
        print(f"mt read-back memory vs SIMH: {'PASS' if mem_ok else 'FAIL'} ({len(simmem)} words, {len(bad)} differ; first {[ (oct(a), oct(simmem[a]), oct(mem[a]) if mem[a] is not None else None) for a in bad[:4]]})")
        ok = ok and same and mem_ok
    return ok

if __name__ == "__main__":
    ok = lpt_test()
    ok = clock_test() and ok
    ok = rx_test() and ok
    ok = rk_test() and ok
    ok = mt_test() and ok
    sys.exit(0 if ok else 1)
