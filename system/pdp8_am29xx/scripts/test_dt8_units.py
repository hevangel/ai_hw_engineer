#!/usr/bin/env python3
"""TC08 units 1-7, off reel and write lock against SIMH.

Units 0, 1 and 2 are attached with different patterns, unit 2 write-locked,
unit 3 not attached. The program reads block 5 of unit 1, turns unit 1 into
a reverse search and deselects it at speed (it runs off the reel, after
which SIMH and the RTL detach it), reads block 3 of unit 0 meanwhile, waits,
then selects unit 1 again (select error: no longer attached), tries a write
on unit 2 (select error: write lock) and selects unit 3 (select error: not
attached), and reads block 5 of unit 2. It then searches on unit 0, which
deselects unit 2 at speed, and issues CAF: both units decelerate, so unit 2
stays attached, and status A and B read zero. After the tapes stop, one
search on unit 2 and one on unit 0 record the next block each finds. Core
memory (the blocks, the status words, the block numbers and the per-wait poll
counts) and the tape images are compared.

Usage: TB=<Vtb_top> SIMH_PDP8=<pdp8> python3 scripts/test_dt8_units.py
"""
import os, pathlib, re, subprocess, sys
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import run_isa_tests as r
from test_dt8 import Asm

SYSTEM = pathlib.Path(__file__).resolve().parents[1]
WORK = SYSTEM / "work"
TB = os.environ.get("TB", str(WORK / "obj_tb_top" / "Vtb_top"))
SIMH = os.environ.get("SIMH_PDP8")
NWORDS = 1474 * 129
UNITS = (0, 1, 2)


def program():
    a = Asm()
    for n in ("neg", "blkw", "cntlo", "cnthi", "sb1", "sb2", "sb3", "sb4", "dly",
              "sac", "sbc", "bk2", "bk0"):
        a.zword(n)
    a.words[0o10] = 0o3777                       # autoindex: poll log at 4000-5377
    wc, ca = 0o7754, 0o7755

    def setwc(n, buf):
        a.op("cla"); a.op("tad", a.const(-n)); a.op("dca", wc)
        a.op("tad", a.const(buf - 1)); a.op("dca", ca)

    def xor(v):                                  # DTXA: A ^= v, clear flags
        a.op("cla"); a.op("tad", a.const(v)); a.op("dtxa")

    def find(blk):
        a.op("cla"); a.op("tad", a.const(blk)); a.op("jms", "FIND")

    def blkca():
        a.op("cla"); a.op("tad", a.const(a.labels["blkw"])); a.op("dca", ca)

    def clear():                                 # stop unit 0, clear errors and flags
        a.op("cla"); a.op("dtca"); a.op("dtxa")

    def status(name):
        a.op("cla"); a.op("dtrb"); a.op("dca", name)

    a.org(0o200)
    a.label("START")
    blkca()
    a.op("cla"); a.op("tad", a.const(0o1210)); a.op("dtca"); a.op("dtxa")   # unit 1 fwd search
    find(5)
    setwc(129, 0o1000); xor(0o030)               # read block 5 forward
    a.op("jms", "WAIT")
    blkca()
    xor(0o0430)                                  # unit 1: reverse search
    find(3)                                      # at speed in reverse
    blkca()
    xor(0o1400)                                  # deselect: unit 0, forward search
    find(3)
    setwc(129, 0o2000); xor(0o030)               # unit 0: read block 3
    a.op("jms", "WAIT")
    a.op("cla"); a.op("dtca")                    # stop unit 0
    a.op("cla"); a.op("tad", a.const(-120)); a.op("dca", "dly")   # ~1M instructions
    a.label("D1"); a.op("isz", "cntlo"); a.op("jmp", "D1")
    a.op("isz", "dly"); a.op("jmp", "D1")
    a.op("cla"); a.op("tad", a.const(0o1210)); a.op("dtxa")       # unit 1 again
    status("sb1")
    clear()
    a.op("cla"); a.op("tad", a.const(0o2240)); a.op("dtxa")       # unit 2 write: locked
    status("sb2")
    clear()
    a.op("cla"); a.op("tad", a.const(0o3210)); a.op("dtxa")       # unit 3: not attached
    status("sb3")
    clear()
    blkca()
    a.op("cla"); a.op("tad", a.const(0o2210)); a.op("dtxa")       # unit 2 fwd search
    find(5)                                      # blocks 0-2 pass while accelerating
    setwc(129, 0o3000); xor(0o030)               # read block 5
    a.op("jms", "WAIT")
    status("sb4")
    blkca()
    xor(0o2030)                                  # unit 2 read -> unit 0 fwd search
    a.op("jms", "WAIT")                          # one block: unit 0 at speed, unit 2 running off
    a.word(0o6007)                               # CAF
    a.op("cla"); a.op("dtra"); a.op("dca", "sac")
    status("sbc")
    a.op("cla"); a.op("tad", a.const(-8)); a.op("dca", "dly")     # ~65K instructions
    a.label("D2"); a.op("isz", "cntlo"); a.op("jmp", "D2")
    a.op("isz", "dly"); a.op("jmp", "D2")
    blkca()
    a.op("cla"); a.op("tad", a.const(0o2210)); a.op("dtxa")       # unit 2 fwd search
    a.op("jms", "WAIT")
    a.op("cla"); a.op("tad", "blkw"); a.op("dca", "bk2")
    xor(0o2000)                                  # unit 0 fwd search
    a.op("jms", "WAIT")
    a.op("cla"); a.op("tad", "blkw"); a.op("dca", "bk0")
    a.op("cla"); a.op("dtca")
    a.label("END")
    a.op("hlt")

    a.org(0o5400)                                # above the buffers and the poll log
    a.label("WAIT")                              # wait for DTF/ERF, log polls
    a.word(0)
    a.label("W1"); a.op("dtsf"); a.op("jmp", "W2")
    a.op("cla"); a.op("tad", "cntlo"); a.op("dca", 0o10, ind=True)
    a.op("cla"); a.op("dtrb"); a.op("and", a.const(0o4000)); a.op("szacla"); a.op("hlt")
    a.word(0o5600)                               # JMP I WAIT (WAIT is 5400)
    a.label("W2"); a.op("isz", "cntlo"); a.op("jmp", "W1")
    a.op("isz", "cnthi"); a.op("jmp", "W1")

    a.label("FIND")                              # AC = block; search until seen
    a.word(0)
    a.op("cia"); a.op("dca", "neg")
    a.label("F1"); a.op("jms", "WAIT")
    a.op("cla"); a.op("tad", "blkw"); a.op("tad", "neg"); a.op("szacla"); a.op("jmp", "F2")
    a.word(0o5600 | (a.labels["FIND"] & 0o177))  # JMP I FIND (found, DTF set)
    a.label("F2"); a.op("cla"); a.op("dtxa"); a.op("jmp", "F1")
    return a.link(), a.labels


def tape_pattern(u):
    t = [0] * NWORDS
    for blk in range(0o20):
        for i in range(129):
            t[blk * 129 + i] = (u * 0o1111 + blk * 0o101 + i * 0o23 + 0o4000) & 0o7777
    return t


def main():
    w, labels = program()
    img = WORK / "dt8u.hex"; r.write_image(img, w)
    args = [TB, f"+prog={img}", f"+trace={WORK/'dt8u.trace'}", "+tracemax=0", "+dtwlk=4",
            f"+memout={WORK/'dt8u_mem.hex'}", "+start=128", "+maxcyc=400000000"]
    tapes = {u: tape_pattern(u) for u in UNITS}
    for u in UNITS:
        (WORK / f"dt8u_in{u}.hex").write_text("\n".join(f"{x:03x}" for x in tapes[u]) + "\n")
        args += [f"+dt{u}={WORK / f'dt8u_in{u}.hex'}", f"+dt{u}out={WORK / f'dt8u_out{u}.hex'}"]
    res = subprocess.run(args, capture_output=True, text=True)
    mm = re.search(r"LAST rows=\d+ pc=(\d+)", res.stdout)
    ok = "PASS: stopped" in res.stdout and mm is not None and int(mm.group(1)) == labels["END"]
    rmem = [int(x, 16) if x != "xxx" else 0 for x in (WORK / "dt8u_mem.hex").read_text().split()]
    rtapes = {u: [int(x, 16) for x in (WORK / f"dt8u_out{u}.hex").read_text().split()] for u in UNITS}
    nlog = sum(1 for x in rmem[0o4000:0o5400] if x)
    sbs = " ".join(f"{n}={rmem[labels[n]]:04o}" for n in ("sb1", "sb2", "sb3", "sb4", "sac", "sbc", "bk2", "bk0"))
    print(f"dt8 units run: {'PASS' if ok else 'FAIL'} "
          f"{mm.group(0) if mm else ''} end={labels['END']:o} {sbs} waits={nlog}")
    if not SIMH:
        return ok
    lines = ["set cpu 4k", "set dt enabled"]
    for u in UNITS:
        f = WORK / f"dt8u_simh{u}.dt8"
        f.write_bytes(b"".join(x.to_bytes(2, "little") for x in tapes[u]))
        lines.append(f"attach dt{u} {f}")
    lines.append("set dt2 locked")
    for ad, v in sorted(w.items()):
        lines.append(f"dep {ad:o} {v:o}")
    lines += ["dep pc 200", "go", "ex pc", "ex 0-7777", "show dt", "detach dt0", "detach dt2", "exit"]
    sc = WORK / "dt8u.simh"; sc.write_text("\n".join(lines) + "\n")
    o = subprocess.run([SIMH, str(sc)], capture_output=True, text=True).stdout
    smem, last = {}, None
    for line in o.splitlines():
        m = re.match(r"^([0-7]+):\s+([0-7]+)\s*$", line)
        if m:
            last = int(m.group(2), 8); smem[int(m.group(1), 8)] = last; continue
        m = re.match(r"^([0-7]+): thru ([0-7]+): same as above", line)
        if m and last is not None:
            for x in range(int(m.group(1), 8), int(m.group(2), 8) + 1):
                smem[x] = last
    pm = re.search(r"^PC:\s+([0-7]+)", o, re.M)
    simh_end = pm is not None and int(pm.group(1), 8) == labels["END"] + 1
    bad = [x for x in range(0o10000) if smem.get(x, 0) != rmem[x]]
    tbad = 0
    for u in UNITS:
        raw = (WORK / f"dt8u_simh{u}.dt8").read_bytes()
        st = [int.from_bytes(raw[i:i + 2], "little") & 0o7777 for i in range(0, len(raw) - 1, 2)]
        st += [0] * (NWORDS - len(st))
        tbad += sum(1 for x in range(NWORDS) if st[x] != rtapes[u][x])
    detached = "DT1" in o and re.search(r"DT1\s.*not attached", o) is not None
    print(f"dt8 units SIMH halt at END: {'PASS' if simh_end else 'FAIL'}")
    print(f"dt8 units memory vs SIMH: {'PASS' if not bad and len(smem) > 4000 else 'FAIL'} "
          f"({len(smem)} words, {len(bad)} differ; first "
          f"{[(oct(x), oct(smem.get(x, 0)), oct(rmem[x])) for x in bad[:6]]})")
    print(f"dt8 units tape images vs SIMH: {'PASS' if not tbad else 'FAIL'} ({tbad} words differ); "
          f"SIMH unit 1 detached by running off the reel: {detached}")
    return ok and simh_end and not bad and not tbad and len(smem) > 4000 and detached


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
