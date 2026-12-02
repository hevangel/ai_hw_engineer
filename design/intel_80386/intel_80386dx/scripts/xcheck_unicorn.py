#!/usr/bin/env python3
"""Second oracle: cross-check a Bochs rtltrace against Unicorn (QEMU TCG).

  xcheck_unicorn.py TRACE[.gz|.zst] [--max-steps N] [--examples K]

For every traced step, the checker loads Bochs's state before the instruction
into Unicorn, executes one instruction, and compares the result with Bochs's
state after it:
  - general registers, EIP, the segment selectors, CR0/CR2/CR3;
  - EFLAGS, apart from the flags the instruction leaves undefined (the same
    table as tb/tb_trace.cpp);
  - every byte Bochs wrote to memory.
It needs Unicorn 2 (pip install unicorn).

A step is checked only when QEMU can represent it. These are skipped and
counted by reason:
  - external interrupts, exception deliveries, reset;
  - virtual-8086 mode;
  - x87 and WAIT instructions (the 80387 has its own oracle);
  - descriptor caches that differ from what loading the selector would give
    (stale real-mode caches such as unreal mode, or a table changed after
    the load);
  - steps that leave the 16 MB of mapped memory.
INT, INTO and INT3 are not compared, because Unicorn reports interrupts to a
hook instead of delivering them through the IDT.

Mismatches are grouped by instruction (opcode bytes after prefixes) and
field. The checker prints one SUMMARY line and the groups, with examples.
"""
import collections
import io
import struct
import subprocess
import sys

from unicorn import Uc, UcError, UC_ARCH_X86, UC_MODE_32, UC_HOOK_CODE, UC_HOOK_INSN, UC_HOOK_INTR
from unicorn import x86_const as X

NF = 56
F = {n: i for i, n in enumerate((
    "eax ecx edx ebx esp ebp esi edi eip eflags es cs ss ds fs gs "
    "es.base cs.base ss.base ds.base fs.base gs.base "
    "es.limit cs.limit ss.limit ds.limit fs.limit gs.limit "
    "es.attr cs.attr ss.attr ds.attr fs.attr gs.attr "
    "cr0 cr2 cr3 gdtr.base gdtr.limit idtr.base idtr.limit "
    "ldtr ldtr.base ldtr.limit tr tr.base tr.limit tr.attr "
    "dr6 dr7 dr0 dr1 dr2 dr3 icount inhibit").split())}
GPR = ["eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi"]
UGPR = [X.UC_X86_REG_EAX, X.UC_X86_REG_ECX, X.UC_X86_REG_EDX, X.UC_X86_REG_EBX,
        X.UC_X86_REG_ESP, X.UC_X86_REG_EBP, X.UC_X86_REG_ESI, X.UC_X86_REG_EDI]
SEGS = ["es", "cs", "ss", "ds", "fs", "gs"]
USEG = {"es": X.UC_X86_REG_ES, "cs": X.UC_X86_REG_CS, "ss": X.UC_X86_REG_SS,
        "ds": X.UC_X86_REG_DS, "fs": X.UC_X86_REG_FS, "gs": X.UC_X86_REG_GS}
MEM = 16 << 20
PFX = {0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65, 0x66, 0x67, 0xF0, 0xF2, 0xF3}
CF, PF, AF, ZF, SF, OF = 1, 4, 0x10, 0x40, 0x80, 0x800
CMP_FLAGS = 0x00007FD5          # CF PF AF ZF SF TF IF DF OF IOPL NT


def undefined_flags(b):
    """Flags an instruction leaves undefined (tb/tb_trace.cpp)."""
    i = 0
    while i < len(b) and b[i] in PFX:
        i += 1
    if i >= len(b):
        return 0
    op = b[i]
    reg = (b[i + 1] >> 3) & 7 if i + 1 < len(b) else 0
    if op == 0x0F:
        op2 = b[i + 1] if i + 1 < len(b) else 0
        if op2 == 0xAF:
            return SF | ZF | AF | PF
        if op2 in (0xA3, 0xAB, 0xB3, 0xBB, 0xBA):
            return OF | SF | AF | PF
        if op2 in (0xBC, 0xBD):
            return CF | OF | SF | AF | PF
        if op2 in (0xA4, 0xA5, 0xAC, 0xAD):
            return OF | AF
        return 0
    grp = (op >> 3) & 7
    if (op <= 0x3F and grp in (1, 4, 6) and (op & 7) <= 5) or op in (0x84, 0x85, 0xA8, 0xA9):
        return AF
    if 0x80 <= op <= 0x83 and reg in (1, 4, 6):
        return AF
    if op in (0xF6, 0xF7):
        if reg <= 1:
            return AF
        if reg in (4, 5):
            return SF | ZF | AF | PF
        if reg >= 6:
            return CF | PF | AF | ZF | SF | OF
    if op in (0x69, 0x6B):
        return SF | ZF | AF | PF
    if op in (0xC0, 0xC1, 0xD2, 0xD3):
        return OF | AF
    if op in (0xD0, 0xD1):
        return AF
    if op in (0x37, 0x3F):
        return OF | SF | ZF | PF
    if op in (0x27, 0x2F):
        return OF
    if op in (0xD4, 0xD5):
        return OF | AF | CF
    return 0


def opkey(b):
    i = 0
    while i < len(b) and b[i] in PFX:
        i += 1
    if i >= len(b):
        return "?"
    op = b[i]
    if op == 0x0F and i + 1 < len(b):
        k = "0F%02X" % b[i + 1]
        if b[i + 1] in (0x00, 0x01, 0xBA) and i + 2 < len(b):
            k += "/%d" % ((b[i + 2] >> 3) & 7)
        return k
    if op in (0x80, 0x81, 0x83, 0xC0, 0xC1, 0xD0, 0xD1, 0xD2, 0xD3, 0xF6, 0xF7, 0xFE, 0xFF) and i + 1 < len(b):
        return "%02X/%d" % (op, (b[i + 1] >> 3) & 7)
    return "%02X" % op


class Trace:
    def __init__(self, path):
        if path.endswith(".gz"):
            import gzip
            self.f = io.BufferedReader(gzip.open(path, "rb"), 1 << 22)
        elif path.endswith(".zst"):
            self.p = subprocess.Popen(["zstd", "-dc", path], stdout=subprocess.PIPE, bufsize=1 << 22)
            self.f = self.p.stdout
        else:
            self.f = open(path, "rb", buffering=1 << 22)
        self.state = [0] * 64
        self.fpu_seen = False
        c = self.f.read(1)
        if c == b"F":
            self.f.read(8 + 8 + 4 + 80)
            c = self.f.read(1)
        if c != b"S":
            sys.exit("trace does not start with a state record")
        self.read_state()

    def u(self, fmt, n):
        d = self.f.read(n)
        if len(d) != n:
            raise EOFError
        return struct.unpack(fmt, d)

    def read_state(self):
        (mask,) = self.u("<Q", 8)
        idx = [i for i in range(NF) if mask >> i & 1]
        if idx:
            vals = self.u("<%dI" % len(idx), 4 * len(idx))
            for i, v in zip(idx, vals):
                self.state[i] = v

    def mem(self):
        a, n = self.u("<IB", 5)
        return a, self.f.read(n)

    def next(self):
        """Records of one step; returns a dict, or None at the end."""
        s = {"sync": [], "writes": [], "zero": [], "ins": [], "outs": [],
             "hwint": -1, "exc": [], "a20": -1, "reset": False}
        try:
            while True:
                c = self.f.read(1)
                if not c or c == b"E":
                    return None
                c = c[0]
                if c == 0x53:      # S
                    self.read_state()
                    return s
                if c == 0x4D:      # M
                    s["sync"].append(self.mem())
                elif c == 0x57:    # W
                    s["writes"].append(self.mem())
                elif c == 0x52:    # R
                    self.u("<IB", 5)
                elif c == 0x50:    # P
                    s["zero"].append(self.u("<I", 4)[0])
                elif c == 0x49:    # I
                    s["ins"].append(self.u("<HBI", 7))
                elif c == 0x4F:    # O
                    s["outs"].append(self.u("<HBI", 7))
                elif c == 0x48:    # H
                    s["hwint"] = self.u("<B", 1)[0]
                elif c == 0x58:    # X
                    s["exc"].append(self.u("<BH", 3)[0])
                elif c == 0x4E:    # N
                    self.u("<B", 1)
                elif c == 0x41:    # A
                    s["a20"] = self.u("<B", 1)[0]
                elif c == 0x46:    # F
                    self.f.read(8 + 8 + 4 + 80)
                elif c == 0x5A:    # Z
                    s["reset"] = True
                else:
                    sys.exit("bad trace record 0x%02x" % c)
        except EOFError:
            return None


def descriptor(mem, st, sel):
    """(base, limit) of a selector from the GDT or LDT in memory, or None."""
    if sel & 0xFFFC == 0:
        return None
    if sel & 4:
        tbase, tlim = st[F["ldtr.base"]], st[F["ldtr.limit"]]
    else:
        tbase, tlim = st[F["gdtr.base"]], st[F["gdtr.limit"]]
    off = sel & 0xFFF8
    if off + 7 > tlim or tbase + off + 8 > MEM:
        return None
    d = mem(tbase + off, 8)
    base = d[2] | d[3] << 8 | d[4] << 16 | d[7] << 24
    limit = d[0] | d[1] << 8 | (d[6] & 0xF) << 16
    if d[6] & 0x80:
        limit = limit << 12 | 0xFFF
    return base, limit


class Checker:
    def __init__(self, examples):
        self.uc = Uc(UC_ARCH_X86, UC_MODE_32)
        self.uc.mem_map(0, MEM)
        self.examples = examples
        self.skip = collections.Counter()
        self.checked = 0
        self.groups = collections.OrderedDict()
        self.ins = []
        self.intr = []
        self.uc.hook_add(UC_HOOK_INSN, self.h_in, None, 1, 0, X.UC_X86_INS_IN)
        self.uc.hook_add(UC_HOOK_INSN, self.h_out, None, 1, 0, X.UC_X86_INS_OUT)
        self.uc.hook_add(UC_HOOK_INTR, self.h_intr)
        self.nexec = 0
        self.uc.hook_add(UC_HOOK_CODE, self.h_code)

    def h_code(self, uc, addr, size, user):
        self.nexec += 1

    def h_in(self, uc, port, size, user):
        return self.ins.pop(0)[2] if self.ins else 0

    def h_out(self, uc, port, size, value, user):
        pass

    def h_intr(self, uc, intno, user):
        self.intr.append(intno)
        uc.emu_stop()

    def rd(self, a, n):
        return bytes(self.uc.mem_read(a, n))

    def linear_code(self, st, n=15):
        a = (st[F["cs.base"]] + st[F["eip"]]) & 0xFFFFFFFF
        if st[F["cr0"]] & 0x80000000:
            a = self.translate(st, a)
            if a is None:
                return None
        if a + n > MEM:
            return None
        return self.rd(a, n)

    def translate(self, st, lin):
        pd = st[F["cr3"]] & 0xFFFFF000
        pde = struct.unpack("<I", self.rd(pd + (lin >> 22) * 4, 4))[0]
        if not pde & 1 or (pde & 0xFFFFF000) >= MEM:
            return None
        pte = struct.unpack("<I", self.rd((pde & 0xFFFFF000) + ((lin >> 12) & 0x3FF) * 4, 4))[0]
        if not pte & 1 or (pte & 0xFFFFF000) >= MEM:
            return None
        return (pte & 0xFFFFF000) | (lin & 0xFFF)

    def representable(self, st):
        pe = st[F["cr0"]] & 1
        for s in SEGS:
            sel, base, lim = st[F[s]], st[F[s + ".base"]], st[F[s + ".limit"]]
            if not pe:
                if base != sel << 4 or lim != 0xFFFF:
                    return "real-mode cache (unreal or reset)"
            else:
                d = descriptor(self.rd, st, sel)
                if d is None:
                    if s in ("cs", "ss"):
                        return "null or unreadable CS/SS"
                    continue
                if d != (base, lim):
                    return "descriptor cache differs from table"
        return None

    def load(self, st):
        uc = self.uc
        uc.reg_write(X.UC_X86_REG_CR0, st[F["cr0"]] & 0x1F)
        uc.reg_write(X.UC_X86_REG_CR3, st[F["cr3"]])
        uc.reg_write(X.UC_X86_REG_CR2, st[F["cr2"]])
        uc.reg_write(X.UC_X86_REG_GDTR, (0, st[F["gdtr.base"]], st[F["gdtr.limit"]], 0))
        uc.reg_write(X.UC_X86_REG_IDTR, (0, st[F["idtr.base"]], st[F["idtr.limit"]], 0))
        uc.reg_write(X.UC_X86_REG_LDTR, (st[F["ldtr"]], st[F["ldtr.base"]], st[F["ldtr.limit"]], 0x82))
        uc.reg_write(X.UC_X86_REG_TR, (st[F["tr"]], st[F["tr.base"]], st[F["tr.limit"]], 0x8B))
        for i, r in enumerate(UGPR):
            uc.reg_write(r, st[i])
        uc.reg_write(X.UC_X86_REG_EFLAGS, st[F["eflags"]])
        for s in SEGS:
            if st[F[s]] & 0xFFFC or not st[F["cr0"]] & 1 or s not in ("cs", "ss"):
                uc.reg_write(USEG[s], st[F[s]])
        if st[F["cr0"]] & 0x80000000:
            # Only the 386 bits: Bochs reports the reserved bits as 1, and
            # loading them (CD, NW, WP, AM) changes QEMU's state.
            uc.reg_write(X.UC_X86_REG_CR0, st[F["cr0"]] & 0x8000001F)
        uc.reg_write(X.UC_X86_REG_EIP, st[F["eip"]])

    def mismatch(self, key, field, pre, exp, got, code):
        g = self.groups.setdefault((key, field), [0, []])
        g[0] += 1
        if len(g[1]) < self.examples:
            g[1].append("eip=%04x:%08x code=%s exp=%08x got=%08x mode=%s" % (
                pre[F["cs"]], pre[F["eip"]], code.hex(), exp, got,
                "pm" if pre[F["cr0"]] & 1 else "real"))

    def step(self, pre, s, post):
        for z in s["zero"]:
            if z < MEM:
                self.uc.mem_write(z, b"\0" * 4096)
        for a, d in s["sync"]:
            if a + len(d) <= MEM:
                self.uc.mem_write(a, d)
                self.uc.ctl_remove_cache(a, a + len(d))
        why = None
        if s["reset"]:
            why = "reset"
        elif s["hwint"] >= 0:
            why = "external interrupt"
        elif s["exc"]:
            why = "exception delivery"
        elif pre[F["eflags"]] & 0x20000:
            why = "virtual-8086 mode"
        code = None
        if why is None:
            code = self.linear_code(pre)
            if code is None:
                why = "code outside mapped memory"
        if why is None:
            i = 0
            while i < len(code) and code[i] in PFX:
                i += 1
            op = code[i]
            if 0xD8 <= op <= 0xDF or op == 0x9B:
                why = "x87 or WAIT"
            elif op in (0xCC, 0xCD, 0xCE, 0xF4):
                why = "INT/INTO/INT3/HLT"
        if why is None:
            why = self.representable(pre)
        if why is not None:
            self.skip[why] += 1
            self.apply_writes(s)
            return
        self.ins = list(s["ins"])
        self.intr = []
        self.nexec = 0
        try:
            self.load(pre)
            self.uc.emu_start(pre[F["eip"]], 0xFFFFFFFFFFFF, count=1)
            # Bochs traces a REP string instruction as one step; Unicorn
            # stops after each iteration.
            reps = 0
            while (not self.intr and self.uc.reg_read(X.UC_X86_REG_EIP) == pre[F["eip"]]
                   and (0xF2 in code[:4] or 0xF3 in code[:4]) and reps < (1 << 22)):
                self.uc.emu_start(pre[F["eip"]], 0xFFFFFFFFFFFF, count=1)
                reps += 1
        except UcError as e:
            self.skip["unicorn error: %s" % e] += 1
            self.apply_writes(s)
            return
        if not self.nexec and not self.intr:
            # QEMU took a fault while setting up the step (for example a
            # stale TLB entry) without reporting it; nothing was executed.
            self.skip["unicorn executed nothing"] += 1
            self.apply_writes(s)
            return
        self.checked += 1
        key = opkey(code)
        # MOV r32, CR0: Bochs reads the reserved bits 5-30 as 1, QEMU as 0.
        gmask = 0x8000001F if key == "0F20" and (code[code.index(0x0F) + 2] >> 3) & 7 == 0 else 0xFFFFFFFF
        if self.intr:
            self.mismatch(key, "unicorn raised interrupt %d" % self.intr[0], pre, 0, self.intr[0], code)
        else:
            for i, r in enumerate(UGPR):
                got = self.uc.reg_read(r)
                if (got ^ post[i]) & gmask:
                    self.mismatch(key, GPR[i], pre, post[i], got, code)
            got = self.uc.reg_read(X.UC_X86_REG_EIP)
            if got != post[F["eip"]]:
                self.mismatch(key, "eip", pre, post[F["eip"]], got, code)
            mask = CMP_FLAGS & ~undefined_flags(code)
            got = self.uc.reg_read(X.UC_X86_REG_EFLAGS)
            if (got ^ post[F["eflags"]]) & mask:
                self.mismatch(key, "eflags", pre, post[F["eflags"]] & mask, got & mask, code)
            for sg in SEGS:
                got = self.uc.reg_read(USEG[sg])
                if got != post[F[sg]]:
                    self.mismatch(key, sg, pre, post[F[sg]], got, code)
            for cr, r in (("cr0", X.UC_X86_REG_CR0), ("cr2", X.UC_X86_REG_CR2), ("cr3", X.UC_X86_REG_CR3)):
                if cr != "cr0" and pre[F[cr]] == post[F[cr]]:
                    continue        # compared only when the instruction writes it
                got = self.uc.reg_read(r)
                if cr == "cr0":
                    got &= 0x8000001F
                if got != post[F[cr]] & (0x8000001F if cr == "cr0" else 0xFFFFFFFF):
                    self.mismatch(key, cr, pre, post[F[cr]], got, code)
            for a, d in s["writes"]:
                if a + len(d) <= MEM:
                    have = self.rd(a, len(d))
                    if have != d:
                        self.mismatch(key, "memory write", pre, int.from_bytes(d[:4], "little"),
                                      int.from_bytes(have[:4], "little"), code)
                        break
        self.apply_writes(s)

    def apply_writes(self, s):
        for a, d in s["writes"]:
            if a + len(d) <= MEM:
                self.uc.mem_write(a, d)


def main():
    path = sys.argv[1]
    maxs = int(sys.argv[sys.argv.index("--max-steps") + 1]) if "--max-steps" in sys.argv else 1 << 62
    ex = int(sys.argv[sys.argv.index("--examples") + 1]) if "--examples" in sys.argv else 3
    t = Trace(path)
    c = Checker(ex)
    steps = 0
    pre = list(t.state)
    while steps < maxs:
        s = t.next()
        if s is None:
            break
        post = list(t.state)
        c.step(pre, s, post)
        pre = post
        steps += 1
        if steps % 1000000 == 0:
            print("... %d steps, %d checked, %d mismatches" % (
                steps, c.checked, sum(g[0] for g in c.groups.values())), flush=True)
    nmis = sum(g[0] for g in c.groups.values())
    print("SUMMARY steps=%d checked=%d mismatches=%d groups=%d skipped=%d" % (
        steps, c.checked, nmis, len(c.groups), sum(c.skip.values())))
    for why, n in c.skip.most_common():
        print("SKIP %9d %s" % (n, why))
    for (key, field), (n, exs) in sorted(c.groups.items(), key=lambda kv: -kv[1][0]):
        print("GROUP %8d %-8s %s" % (n, key, field))
        for e in exs:
            print("    " + e)


if __name__ == "__main__":
    main()
