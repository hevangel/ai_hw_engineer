"""Assembler for the microcode ROM of the K6.

Operations are written one after another. They are packed into groups of four, a
group ends where the next operation would break a rule for groups (specification,
"Scheduler and integer units" and "Microcode"), at a label, or at a branch.
Formats: US 5,926,642 and src/k6_pkg.sv; sequencing field: US 6,336,178.
"""
AX, CX, DX, BX, SP, BP, SI, DI = range(8)
AH = 4                                          # with size 1
T1, T2, T3, T4, T5, T6, T7, T0 = range(8, 16)
T8, T9, T10, T11, T12, T13, T14, T15 = range(16, 24)
RG, RM = 0b11000, 0b11100                       # the registers of the mod r/m byte
D, A, S = "D", "A", "S"                         # sizes of operands, addresses, stack
ES, CS, SS, DS, FS, GS, HS, TSS, TS = range(9)
LS, MS, OS = 10, 11, 12

ADD, MOV, ADC, SBB, AND, SUB, XOR = 0x00, 0x02, 0x04, 0x06, 0x08, 0x0A, 0x0C
SLL, SRL, SLC, SRC, SRA, SLD, RLD, SRD, RRD = 0x10, 0x12, 0x14, 0x16, 0x1A, 0x1C, 0x1D, 0x1E, 0x1F
SEXT, ZEXT, RDFLGS, MOVCC = 0x22, 0x23, 0x24, 0x26
MUL1S, MUL1U, MULEH, MULEL, DIV1, DIV2, DIVER, DIVEQ = range(0x28, 0x30)
RDSR, WRX, DAA, DAS, AAA, AAS = 0x30, 0x33, 0x34, 0x35, 0x36, 0x37
WRDR, WRDL, WRSR, CHKS, WRDH, WRIP = 0x38, 0x39, 0x3A, 0x3C, 0x3D, 0x3E
BOTH = {ADD, MOV, AND, SUB, XOR, SEXT, ZEXT}    # units X and Y

# Special registers
(GDTB, GDTL, IDTB, IDTL, CR0, EFL, FPC, CR2, CR3, CR4, CPL, FID, FADDR, TSCL, TSCH, SYNC, CACHE, IDX,
 DATA, EVT, EFLS, EFLI, EFLE) = range(9, 32)
# Bits of a write of EVT, see k6_pkg
(EV_NMI, EV_SMI, EV_INIT, EV_FLUSH, EV_SS, EV_HALT, EV_RAN, EV_ENV, EV_RSM, EV_DROP, EV_ENTER, EV_TRAP, EV_IRET, EV_STILL, EV_WAIT) = range(15)
EV_IO = 15

# Status groups: C carry, P sign, zero, auxiliary and parity, O overflow, E the two flags of the microcode
C, P, O, E = 1, 2, 4, 8
ALL = C | P | O

# Conditions. The lowest bit turns them around, except of FINISH and AGAIN.
ALWAYS, CARRY, ZERO, STOPPED = 0, 2, 4, 9       # CARRY, ZERO: the flags of the microcode; STOPPED: with ZERO = 0
# Of the x87 unit, see fp_decode in k6_pkg. LDF: 9 raw, 10 only a check
F2, F4, F8 = 1, 2, 3
(FI_TMP, FI_LD80, FI_BLD, FI_BST, FI_TAN, FI_SINCOS, FI_XTRACT, FI_CLEX, FI_INIT, FI_LDCW, FI_RAWLD, FI_EMMS) = range(12)
FS_ST, FS_STP, FS_LO, FS_HIP, FS_RAWLO, FS_RAWHI, FS_CONV = 0, 1, 2, 3, 4, 5, 8

FINISH, AGAIN = 6, 14                           # see cc_true in k6_pkg
XO, XC, XZ, XBE, XS, XP, XL, XLE = range(16, 32, 2)

BR, BSR, ERET, SRET = range(4)


class Group:
    def __init__(self):
        self.ops, self.info, self.act, self.next, self.alt, self.closed = [], [], BR, None, None, False


class Rom:
    def __init__(self):
        self.groups, self.labels, self.entries, self.open = [], {}, [], None

    # ---- Structure ----
    def close(self):
        self.open = None

    def group(self):
        if self.open is None:
            self.open = Group()
            self.groups.append(self.open)
        return self.open

    def label(self, name):
        assert name not in self.labels, name
        self.close()
        self.labels[name] = len(self.groups)

    def entry(self, name, op, two=0, **key):
        """What runs for an opcode; key: mem, ext, rm, rep, lock, pm, vm, d32. The first match counts, vm=1 before the others."""
        self.entries.append((dict(key, two=two, op=op), name))

    def routine(self, op, two=0, name=None, **key):
        name = name or "%s%02x%s" % ("0f" * two, op, "".join("_%s%x" % kv for kv in key.items()))
        self.entry(name, op, two, **key)
        self.label(name)

    def put(self, bits, **info):
        i = dict(reads=set(), writes=set(), flagr=False, flagw=False, sr=None, x=False, mem=False, store=False,
                 handler=False, br=False, risk=False)
        i.update(info)
        if self.open and not self.fits(self.open, i):
            self.close()
        g = self.group()
        g.ops.append(bits)
        g.info.append(i)

    @staticmethod
    def fits(g, i):
        if len(g.ops) == 4 or g.closed:
            return False
        before = g.info
        wrote = {r for j in before for r in j["writes"]}
        if i["flagr"]:
            if any(j["flagr"] or j["flagw"] or j["sr"] is not None for j in before):
                return False
            if any(j["x"] and j["reads"] & wrote for j in before):
                return False
        if i["sr"] is not None or i["br"]:
            if any(j["sr"] is not None or j["br"] for j in before):
                return False
            if i["sr"] is not None and 24 <= i["sr"] < 28 and any(j["store"] or j.get("fp") for j in before):
                return False
        if any(j["sr"] is not None for j in before) and (i["mem"] or i.get("rdsr")):
            return False
        if i["mem"] and not i["risk"]:
            if any(j["handler"] or (j["store"] and not j["risk"]) for j in before) or \
                    any(r < 8 or r in (RG, RM) for r in wrote):
                return False
        return True

    # ---- Control ----
    def br(self, cc, label, likely=False):
        """Go to label if cc. likely: that is the prediction."""
        after = "next%d" % len(self.labels)
        if not likely:
            assert cc >> 1 not in (3, 7), "this condition cannot be turned around"
            cc ^= 1
        self.put(0b101 << 35 | cc << 26, br=True)
        g = self.open
        g.next, g.alt = (label, after) if likely else (after, label)
        self.label(after)

    def jmp(self, label):
        self.group().next = label
        self.close()

    def call(self, label):
        after = "next%d" % len(self.labels)
        self.put(0b101 << 35, br=True)
        g = self.open
        g.act, g.next, g.alt = BSR, label, after
        self.label(after)

    def ret(self):
        self.group().act = SRET
        self.close()

    def end(self, again=False):
        g = self.group()
        assert g.alt is None                    # the scheduler takes it for the end of the instruction
        g.act, g.next = ERET, int(again)
        self.close()

    def fault(self, imm):
        self.close()
        self.put(0b10111 << 33 | T0 << 17 | imm)
        self.end()

    # ---- Operations ----
    @staticmethod
    def size(sz):
        return {1: 0, 2: 1, 4: 2, "D": 4, "A": 5, "S": 6}[sz]

    @staticmethod
    def names(*regs):
        return {r for r in regs if r != T0}

    def reg(self, typ, dst, a=T0, b=T0, sz=D, st=0, ext=0):
        """b: a register, or ("i", value)."""
        imm = isinstance(b, tuple)
        value = b[1] if imm else b
        assert not imm or -128 <= value < 128, value
        assert sz != 1 or not any(r > 8 and r & 4 and r not in (T0, RG, RM) for r in (dst, a, 0 if imm else b)), "high byte"
        srw = typ in (WRDR, WRDL, WRDH, WRSR, WRSR + 1)
        x = typ not in BOTH or sz == 1
        num = None
        if srw:
            num = -1 if st else ext | (typ == WRSR + 1) << 4
        self.put(typ << 30 | (st or ext) << 26 | x << 25 | self.size(sz) << 22 | dst << 17 | a << 12 | bool(st) << 9 |
                 imm << 8 | value & 255, reads=self.names(a) | (set() if imm else self.names(b)), writes=self.names(dst),
                 flagr=typ in (ADC, SBB, SLC, SRC, RDFLGS, MOVCC, MOVCC + 1, DAA, DAS, AAA, AAS), flagw=bool(st), sr=num, x=x,
                 rdsr=typ in (RDSR, RDSR + 1))

    def add(self, dst, a, b, sz=D, st=0): self.reg(ADD, dst, a, b, sz, st)
    def sub(self, dst, a, b, sz=D, st=0): self.reg(SUB, dst, a, b, sz, st)
    def and_(self, dst, a, b, sz=D, st=0): self.reg(AND, dst, a, b, sz, st)
    def xor(self, dst, a, b, sz=D, st=0): self.reg(XOR, dst, a, b, sz, st)
    def or_(self, dst, a, b, sz=D, st=0): self.reg(MOV, dst, a, b, sz, st)
    def mov(self, dst, b, sz=D): self.reg(MOV, dst, T0, b, sz)
    def movcc(self, cc, dst, no, yes, sz=D): self.reg(MOVCC | cc & 1, dst, no, yes, sz, ext=cc >> 1)
    def sext(self, dst, b, word, sz=4): self.reg(SEXT, dst, T0, b, sz, ext=int(word))
    def zext(self, dst, b, word, sz=4): self.reg(ZEXT, dst, T0, b, sz, ext=int(word))
    def rdsr(self, dst, num, sz=4): self.reg(RDSR | num >> 4, dst, sz=sz, ext=num & 15)
    def wrsr(self, num, b): self.reg(WRSR | num >> 4, T0, T0, b, 4, ext=num & 15)
    def wrflg(self, b, groups, sz=4): self.reg(WRSR, T0, T0, b, sz, st=groups)
    def wrip(self, b, sz=D): self.reg(WRIP, T0, T0, b, sz)

    def li(self, dst, value):
        """32-bit constant."""
        assert dst < 16
        value &= 0xFFFFFFFF
        self.put(3 << 36 | (value >> 16) << 20 | dst << 16 | value & 0xFFFF, writes={dst})

    def k(self, dst, value, sz=4, scaled=False):
        """17-bit signed constant; scaled: counted in words of an operand."""
        self.put(0b1011000 << 31 | scaled << 32 | (3 if sz == "D" else self.size(sz)) << 22 | dst << 17 | value & 0x1FFFF,
                 writes=self.names(dst))

    def mem(self, typ, data, seg, base=T0, disp=0, idx=T0, sc=0, sz=D, asz=None, risk=False):
        asz = asz if asz is not None else S if seg == SS else 4 if seg in (TSS, TS, LS, MS) else A
        assert -128 <= disp < 128 and base < 16 and idx < 16
        load, lea = typ < 8, typ == 15
        assert sz != 1 or not (data > 8 and data & 4 and data not in (T0, RG, RM)), "high byte"
        writes = self.names(data) if load or lea else {base} if typ == 10 else set()
        # The base that STUPD writes is not lost if it faults itself
        self.put(1 << 36 | typ << 32 | sc << 30 | seg << 26 | {"A": 0, "S": 1, 4: 2, "D": 3}[asz] << 24 |
                 {1: 0, 2: 1, 4: 2, "D": 3}[sz] << 22 | data << 17 | base << 12 | (disp & 255) << 4 | idx,
                 reads=self.names(data, base, idx), writes=writes, mem=not lea, store=typ in (8, 10), risk=risk)

    def ld(self, *a, **k): self.mem(0, *a, **k)
    def ldst(self, *a, **k): self.mem(2, *a, **k)
    def ldstl(self, *a, **k): self.mem(6, *a, **k)
    def cdaf(self, *a, **k): self.mem(4, T0, *a, **k)
    def st(self, *a, **k): self.mem(8, *a, **k)
    def stupd(self, *a, **k): self.mem(10, *a, **k)
    def cda(self, *a, **k): self.mem(12, T0, *a, **k)
    def cia(self, base, asz=D, seg=CS): self.mem(13, T0, seg, base, asz=asz)
    def tia(self, *a, **k): self.mem(14, T0, *a, risk=True, **k)
    def pre(self, seg, base):
        """K6-2: fetch the line, if nothing speaks against it. It never faults"""
        self.mem(5, T0, seg, base, sz=1, risk=True)
    def xlt(self, dst, seg, base):
        """K6-2: the physical page of an address, and in bit 0 whether there is one. It never faults"""
        self.mem(7, dst, seg, base, sz=4, risk=True)
    def lea(self, dst, base=T0, disp=0, idx=T0, sc=0, sz=4, asz=A): self.mem(15, dst, 0, base, disp, idx, sc, sz, asz)

    # x87. An operation with `mem` takes the operand of the LDF right before it, in the same group
    def fp(self, sub, mem=False, ip=False, dp=False):
        self.put(0b100 << 35 | 1 << 32 | dp << 30 | ip << 29 | sub << 21 | mem << 20, fp=True)

    def ldf(self, sub, size, seg, base, disp=0, raw=False, **flags):
        if self.open and len(self.open.ops) > 2:
            self.close()
        n = len(self.groups)
        self.fmem(1, 9 if raw else 8, size, seg, base, disp)
        self.fp(sub, True, **flags)
        assert self.open.ops[-2] >> 32 == 0b010001 and len(self.groups) - n < 2

    def stf(self, what, size, seg, base, disp=0, risk=True): self.fmem(9, what, size, seg, base, disp, risk)

    def fmem(self, typ, data, size, seg, base, disp=0, risk=False):
        """Kinds 1 LDF, 9 STF, 12 CDA. The base is a complete address, and what follows it does not wrap at 64 Kbytes"""
        self.put(1 << 36 | typ << 32 | seg << 26 | 2 << 24 | size << 22 | data << 17 | base << 12 | (disp & 255) << 4 | T0,
                 reads=self.names(base), mem=True, store=typ == 9, risk=risk, fp=typ == 9)

    def handler(self, label, alternate=False):
        """The fault handler from now on, or until the end of the instruction."""
        self.put(("handler", label, 0b10101 << 33 | alternate << 32 | T0 << 17), handler=True)

    # ---- Output ----
    def words(self):
        at = lambda n, here: here + 1 if n is None else n if isinstance(n, int) else self.labels[n]
        out = []
        for i, g in enumerate(self.groups):
            ops = [(o[2] | self.labels[o[1]]) if isinstance(o, tuple) else o for o in g.ops]
            if g.alt is not None:
                ops[-1] |= self.labels[g.alt]
            ops += [3 << 36 | T0 << 16] * (4 - len(ops))
            word = g.act << 164 | at(g.next, i) % 4096 << 152
            for k, o in enumerate(ops):
                word |= o << (38 * k)
            out.append(word)
        assert len(out) <= 4096
        return out

    def write(self, rom, entries):
        names = {}
        for n, i in self.labels.items():
            if not n.startswith("next"):
                names.setdefault(i, []).append(n)
        words = self.words()
        with open(rom, "w") as f:
            f.write("""// Microcode ROM of the K6. Generated by ucode/k6.py; do not edit.
// A group: sequencing field, then operations 3 to 0.
module k6_urom
    import k6_pkg::*;
(
    input  logic        clk,
    input  logic [11:0] addr,
    output uquad_t      q
);
    localparam logic [165:0] ROM [%d] = '{
""" % len(words))
            for i, w in enumerate(words):
                f.write("        166'h%042x%s  // %x%s\n" % (w, "," if i < len(words) - 1 else " ", i,
                                                          " " + " ".join(names[i]) if i in names else ""))
            f.write("""    };
    always_ff @(posedge clk) q <= ROM[addr < 12'd%d ? addr[%d:0] : '0];
endmodule
""" % (len(words), len(words).bit_length() - 1))
        with open(entries, "w") as f:
            f.write("""// Start of each microcoded instruction in the ROM. Generated by ucode/k6.py; do not edit.
module k6_uent (
    input  logic        event_v,        // not an instruction
    input  logic [2:0]  kind,
    input  logic        two,            // 0Fh opcode
    input  logic [7:0]  op,
    input  logic        mem,            // operand in memory
    input  logic [2:0]  ext, rm,        // fields of the mod r/m byte
    input  logic [1:0]  rep,            // 1: F2h, 2: F3h
    input  logic        lock, pm, vm, d32,  // protected mode, not V86 mode; V86 mode; operand size
    output logic [11:0] entry
);
    always_comb if (event_v) case (kind)
%s    endcase else
        casez ({two, op, mem, ext, rm, rep, lock, pm, vm, d32})
""" % "".join("        3'd%d: entry = 12'h%03x;  // %s\n" % (i, self.labels["evt_" + n], n) for i, n in enumerate(self.kinds)))
            seen = set()
            for key, name in sorted(self.entries, key=lambda e: not e[0].get("vm")):   # those of V86 mode first
                bits = "".join("?" * n if key.get(k) is None else format(key[k], "0%db" % n) for k, n in
                               (("two", 1), ("op", 8), ("mem", 1), ("ext", 3), ("rm", 3), ("rep", 2), ("lock", 1), ("pm", 1), ("vm", 1), ("d32", 1)))
                assert bits not in seen, name
                seen.add(bits)
                f.write("            22'b%s: entry = 12'h%03x;  // %s\n" % (bits, self.labels[name], name))
            f.write("            default: entry = 12'h%03x;  // invalid\n        endcase\nendmodule\n" % self.labels["invalid"])
        return len(words)
