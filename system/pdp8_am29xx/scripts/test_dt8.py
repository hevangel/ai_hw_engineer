#!/usr/bin/env python3
"""TC08 DECtape (devices 76/77) against SIMH.

The program searches forward for block 12, writes it, searches back and
reads it in reverse (complement-obverse), turns round, reads it forward,
then reads-all from block 11 through block 12's trailer (headers, trailers
and the checksum word). Every DTSF wait counts its polls into a log, so the
DECtape timing is compared at instruction granularity, as well as core
memory and the tape image.

Usage: TB=<Vtb_top> SIMH_PDP8=<pdp8> python3 scripts/test_dt8.py
"""
import os, pathlib, re, subprocess, sys
sys.path.insert(0, str(pathlib.Path(__file__).parent))
import run_isa_tests as r

SYSTEM = pathlib.Path(__file__).resolve().parents[1]
WORK = SYSTEM / "work"
TB = os.environ.get("TB", str(WORK / "obj_tb_top" / "Vtb_top"))
SIMH = os.environ.get("SIMH_PDP8")
NWORDS = 1474 * 129

OPS = {"and": 0, "tad": 1, "isz": 2, "dca": 3, "jms": 4, "jmp": 5}
IOT = {"dtra": 0o6761, "dtca": 0o6762, "dtxa": 0o6764, "dtsf": 0o6771, "dtrb": 0o6772,
       "cla": 0o7200, "cia": 0o7041, "szacla": 0o7640, "hlt": 0o7402, "nop": 0o7000}


class Asm:
    """Two-pass assembler: labels, page-zero constants, cross-page indirection."""

    def __init__(self):
        self.items = []          # (addr, kind, payload)
        self.labels = {}
        self.pc = 0o200
        self.zp = 0o20
        self.consts = {}
        self.words = {}

    def org(self, a):
        self.pc = a

    def label(self, name):
        self.labels[name] = self.pc

    def word(self, v):
        self.items.append((self.pc, "w", v)); self.pc += 1

    def op(self, name, target=None, ind=False):
        if name in IOT:
            self.word(IOT[name]); return
        self.items.append((self.pc, "m", (name, target, ind))); self.pc += 1

    def zword(self, name, v=0):
        self.labels[name] = self.zp; self.words[self.zp] = v & 0o7777; self.zp += 1

    def const(self, v):
        v &= 0o7777
        if v not in self.consts:
            self.consts[v] = self.zp; self.words[self.zp] = v; self.zp += 1
        return self.consts[v]

    def link(self):
        for addr, kind, p in self.items:
            if kind == "w":
                self.words[addr] = p & 0o7777; continue
            name, target, ind = p
            t = self.labels[target] if isinstance(target, str) else target
            base = OPS[name] << 9
            if t < 0o200:
                self.words[addr] = base | (0o400 if ind else 0) | t
            elif (t >> 7) == (addr >> 7) and not ind:
                self.words[addr] = base | 0o200 | (t & 0o177)
            else:
                assert not ind
                self.words[addr] = base | 0o400 | self.const(t)
        return self.words


def program():
    a = Asm()
    for n in ("neg", "blkw", "cntlo", "cnthi", "sbsave"):
        a.zword(n)
    a.words[0o10] = 0o0577                       # autoindex: poll log at 0600
    wc, ca = 0o7754, 0o7755

    def setwc(n, buf):
        a.op("cla"); a.op("tad", a.const(-n)); a.op("dca", wc)
        a.op("tad", a.const(buf - 1)); a.op("dca", ca)

    def xor(v):                                  # DTXA: A ^= v, clear flags
        a.op("cla"); a.op("tad", a.const(v)); a.op("dtxa")

    def find(blk):
        a.op("cla"); a.op("tad", a.const(blk)); a.op("jms", "FIND")

    a.org(0o200)
    a.label("START")
    a.op("cla"); a.op("tad", a.const(a.labels["blkw"])); a.op("dca", ca)
    a.op("cla"); a.op("tad", a.const(0o0210)); a.op("dtca"); a.op("dtxa")   # fwd search
    find(0o12)
    setwc(129, 0o1000); xor(0o050)               # search -> write
    a.op("jms", "WAIT")
    a.op("cla"); a.op("tad", a.const(a.labels["blkw"])); a.op("dca", ca)
    xor(0o0450)                                  # reverse search
    find(0o12)
    setwc(129, 0o2000); xor(0o030)               # reverse read
    a.op("jms", "WAIT")
    a.op("cla"); a.op("tad", a.const(a.labels["blkw"])); a.op("dca", ca)
    xor(0o0430)                                  # forward search
    find(0o12)
    setwc(129, 0o2400); xor(0o030)               # forward read
    a.op("jms", "WAIT")
    a.op("cla"); a.op("tad", a.const(a.labels["blkw"])); a.op("dca", ca)
    xor(0o0430)                                  # reverse search
    find(0o10)
    xor(0o0400)                                  # forward search
    find(0o11)
    setwc(300, 0o3000); xor(0o0120)              # read all, continuous
    a.op("jms", "WAIT")
    a.op("cla"); a.op("dtrb"); a.op("dca", "sbsave")
    a.op("cla"); a.op("dtca")                    # stop
    a.label("END")
    a.op("hlt")

    a.org(0o400)
    a.label("WAIT")                              # wait for DTF/ERF, log polls
    a.word(0)
    a.label("W1"); a.op("dtsf"); a.op("jmp", "W2")
    a.op("cla"); a.op("tad", "cntlo"); a.op("dca", 0o10, ind=True)
    a.op("cla"); a.op("dtrb"); a.op("and", a.const(0o4000)); a.op("szacla"); a.op("hlt")
    a.word(0o5600)                               # JMP I WAIT (WAIT is 0400)
    a.label("W2"); a.op("isz", "cntlo"); a.op("jmp", "W1")
    a.op("isz", "cnthi"); a.op("jmp", "W1")

    a.label("FIND")                              # AC = block; search until seen
    a.word(0)
    a.op("cia"); a.op("dca", "neg")
    a.label("F1"); a.op("jms", "WAIT")
    a.op("cla"); a.op("tad", "blkw"); a.op("tad", "neg"); a.op("szacla"); a.op("jmp", "F2")
    a.word(0o5600 | (a.labels["FIND"] & 0o177))  # JMP I FIND (found, DTF set)
    a.label("F2"); a.op("cla"); a.op("dtxa"); a.op("jmp", "F1")
    w = a.link()
    for i in range(129):
        w[0o1000 + i] = (0o1357 * i + 0o0123) & 0o7777
    return w, a.labels


def tape_pattern():
    t = [0] * NWORDS
    for blk in range(0o20):
        for i in range(129):
            t[blk * 129 + i] = (blk * 0o101 + i * 0o23 + 0o4000) & 0o7777
    return t


def main():
    w, labels = program()
    img = WORK / "dt8.hex"; r.write_image(img, w)
    tape = tape_pattern()
    tin = WORK / "dt8_in.hex"; tin.write_text("\n".join(f"{x:03x}" for x in tape) + "\n")
    tout = WORK / "dt8_out.hex"; mem = WORK / "dt8_mem.hex"
    res = subprocess.run([TB, f"+prog={img}", f"+trace={WORK/'dt8.trace'}", "+tracemax=0",
                          f"+dt0={tin}", f"+dt0out={tout}", f"+memout={mem}", "+start=128",
                          "+maxcyc=60000000"], capture_output=True, text=True)
    mm = re.search(r"LAST rows=\d+ pc=(\d+)", res.stdout)
    ok = "PASS: stopped" in res.stdout and mm is not None and int(mm.group(1)) == labels["END"]
    rmem = [int(x, 16) if x != "xxx" else 0 for x in mem.read_text().split()]
    rtape = [int(x, 16) for x in tout.read_text().split()]
    log = [x for x in rmem[0o600:0o1000]]
    nlog = sum(1 for x in log if x)
    print(f"dt8 run: {'PASS' if ok else 'FAIL'} {mm.group(0) if mm else ''} end={labels['END']:o}"
          f" sb={rmem[labels['sbsave']]:04o} waits={nlog}")
    if not SIMH:
        return ok
    simg = WORK / "dt8_simh.dt8"
    simg.write_bytes(b"".join(x.to_bytes(2, "little") for x in tape))
    lines = ["set cpu 4k", "set dt enabled", f"attach dt0 {simg}"]
    for ad, v in sorted(w.items()):
        lines.append(f"dep {ad:o} {v:o}")
    lines += ["dep pc 200", "go", "ex pc", "ex 0-7777", "detach dt0", "exit"]
    sc = WORK / "dt8.simh"; sc.write_text("\n".join(lines) + "\n")
    o = subprocess.run([SIMH, str(sc)], capture_output=True, text=True).stdout
    smem = {}
    last = None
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
    print(f"dt8 SIMH halt at END: {'PASS' if simh_end else 'FAIL'}")
    raw = simg.read_bytes()
    stape = [int.from_bytes(raw[i:i + 2], "little") & 0o7777 for i in range(0, len(raw) - 1, 2)]
    stape += [0] * (NWORDS - len(stape))
    bad = [x for x in range(0o10000) if smem.get(x, 0) != rmem[x]]
    tbad = [x for x in range(NWORDS) if stape[x] != rtape[x]]
    print(f"dt8 memory vs SIMH: {'PASS' if not bad and len(smem) > 4000 else 'FAIL'} "
          f"({len(smem)} words, {len(bad)} differ; first "
          f"{[(oct(x), oct(smem.get(x, 0)), oct(rmem[x])) for x in bad[:6]]})")
    print(f"dt8 tape image vs SIMH: {'PASS' if not tbad else 'FAIL'} ({len(tbad)} words differ)")
    print(f"dt8 poll log: simh={[oct(smem.get(0o600 + i, 0)) for i in range(nlog)]}")
    return ok and simh_end and not bad and not tbad and len(smem) > 4000


if __name__ == "__main__":
    sys.exit(0 if main() else 1)
