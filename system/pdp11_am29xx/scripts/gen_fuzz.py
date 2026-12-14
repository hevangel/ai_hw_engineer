#!/usr/bin/env python3
"""Random PDP-11/20 programs for the SIMH comparison (scripts/oracle.py).

Each block loads the registers it uses (data values, or pointers into a
data area), sometimes sets the condition codes, runs one random
instruction and sometimes branches over the next block. Other templates
call subroutines (JSR/RTS with every linkage register), push and pop the
stack, take traps (EMT, TRAP, IOT, BPT, reserved instructions, JMP to a
register, odd-address reads) through handlers that return with RTI, read
and write the PSW, and trace with the T bit.

Excluded on purpose, because SIMH differs from a real 11/20 there (see
spec/spec.md): writes that abort (odd word address, no device), byte
access to 177777. Interrupts, WAIT and the console devices have directed
tests instead.

With --m40 the programs are for the 11/40 build (oracle.py --kt11,
management off): SOB, SXT, XOR, MARK, MFPI/MTPI and RTT join the mix, the
handlers return with RTT (an RTI that sets T traps at once on the 11/40),
the T bit is set and cleared through RTT/RTI (an explicit PSW write keeps
T), JMP/JSR (R)+ use the register before the increment, and the PSW's
high byte at 177777 is read and cleared. With --eis (11/40 with the KE11-E,
oracle.py --eis) MUL, DIV, ASH and ASHC join as well, on random register
pairs (odd ones included) with any source mode, dividends that often fit,
and small shift counts both ways. With --fis (oracle.py --fis) FADD, FSUB,
FMUL and FDIV join too, on four-word blocks of random, near-exponent and
zero operands, with a handler at 244 and the reserved forms (bit 5 set).

Usage: python3 gen_fuzz.py [--fis | --eis | --m40] SEED COUNT OUT.img [OUT.s]
"""
import random
import subprocess
import sys
from pathlib import Path

SYSTEM = Path(__file__).resolve().parent.parent

DATA = 0o20000          # 256-word data area (written by the program)
PTRS = 0o21000          # 64 pointers into the data area (never written)
NPTR = 64
RESUME = 0o500          # trap-4 handler continues at the address stored here

DOUBLE = ["MOV", "CMP", "BIT", "BIC", "BIS", "ADD", "SUB",
          "MOVB", "CMPB", "BITB", "BICB", "BISB"]
SINGLE = ["CLR", "COM", "INC", "DEC", "NEG", "ADC", "SBC", "TST",
          "ROR", "ROL", "ASR", "ASL", "SWAB"]
BRANCHES = ["BR", "BNE", "BEQ", "BGE", "BLT", "BGT", "BLE", "BPL", "BMI",
            "BHI", "BLOS", "BVC", "BVS", "BCC", "BCS"]
CCOPS = ["CLC", "CLV", "CLZ", "CLN", "CCC", "SEC", "SEV", "SEZ", "SEN", "SCC", "NOP"]
# Reserved on the 11/20: RTT, MFPT, SPL, MARK, MFPI, MTPI, SXT, MUL, DIV,
# ASH, ASHC, XOR, SOB, FADD, MTPS, MFPD, MTPD, MFPS and others.
RESERVED = [0o000006, 0o000007, 0o000010, 0o000077, 0o000210, 0o000227, 0o000232,
            0o006400, 0o006500, 0o006600, 0o006700, 0o007000, 0o070000, 0o071000,
            0o072000, 0o073000, 0o074000, 0o077001, 0o075000, 0o106400, 0o106500,
            0o106600, 0o106700, 0o107000, 0o170000, 0o177777]
# Still reserved on the 11/40 without EIS: MFPT, SPL, CSM, EIS, FIS, MTPS,
# MFPS, FPP and the unused codes.
RESERVED40 = [0o000007, 0o000010, 0o000077, 0o000210, 0o000227, 0o000232,
              0o007000, 0o070000, 0o071000, 0o072000, 0o073000, 0o075000,
              0o106400, 0o106700, 0o107000, 0o170000, 0o177777]
M40 = False
EIS = False                 # --eis: the KE11-E on the 11/40 build
FIS = False                 # --fis: the KE11-F as well


class Gen:
    def __init__(self, seed):
        self.r = random.Random(seed)
        self.out = []
        self.n = 0
        self.avoid = set()      # registers a block must not touch (JSR linkage)
        self.odd = False        # the current block may take an odd-address trap

    def label(self):
        self.n += 1
        return f"L{self.n}"

    def emit(self, s):
        self.out.append("        " + s)

    def word(self):
        r = self.r
        return r.choice([0, 1, 0o177777, 0o100000, 0o77777, 0o377, 0o200, 0o177600,
                         r.randrange(0o200000), r.randrange(0o200000), r.randrange(0o400)])

    def ptr(self, byte, odd_ok):
        """An address inside the data area, leaving room for small offsets."""
        a = DATA + 0o100 + self.r.randrange(0o1000 - 0o200)
        if not byte and not odd_ok:
            a &= ~1
        elif not byte and self.r.random() > 0.03:
            a &= ~1
        if a & 1 and not byte:
            self.odd = True
        return a

    def operand(self, regs, byte, write_only, mode_ok=range(8)):
        """Pick an operand; record register setup in regs (reg -> value)."""
        r = self.r
        mode = r.choice([m for m in mode_ok])
        odd_ok = not write_only
        if r.random() < 0.15 and mode in (2, 3, 6, 7):
            # PC addressing: immediate, absolute, relative, relative deferred.
            kind = r.choice(["#", "@#", "rel", "@rel"] if not write_only else ["@#", "rel", "@rel"])
            a = self.ptr(byte, False)
            if kind == "#":
                return f"#{self.word():o}"
            if kind == "@#":
                return f"@#{a:o}"
            if kind == "rel":
                return f"{a:o}"
            p = PTRS + 2 * r.randrange(NPTR)
            return f"@{p:o}"
        usable = [x for x in range(6) if x not in self.avoid]
        free = [x for x in usable if x not in regs or mode != 0]
        reg = r.choice(free if free else usable)
        if mode == 0:
            regs.setdefault(reg, ("val", self.word()))
            return f"R{reg}"
        if mode in (3, 5, 7):
            # Deferred: the register points into the pointer table.
            if reg in regs and regs[reg][0] != "ptrtab":
                reg = self._fresh(regs)
            base = PTRS + 0o20 + 2 * r.randrange(NPTR - 0o20)
            regs[reg] = ("ptrtab", base)
        else:
            if reg in regs and regs[reg][0] != "data":
                reg = self._fresh(regs)
            regs.setdefault(reg, ("data", self.ptr(byte, odd_ok)))
        if mode == 1:
            return f"(R{reg})"
        if mode == 2:
            return f"(R{reg})+"
        if mode == 3:
            return f"@(R{reg})+"
        if mode == 4:
            return f"-(R{reg})"
        if mode == 5:
            return f"@-(R{reg})"
        x = (r.randrange(-0o20, 0o20) * 2) + (r.randrange(2) if byte else 0)
        if mode == 7:
            x = 2 * r.randrange(-8, 8)
            return f"@{x & 0o177777:o}(R{reg})"
        return f"{x & 0o177777:o}(R{reg})"

    def _fresh(self, regs):
        for x in range(6):
            if x not in regs and x not in self.avoid:
                return x
        return self.r.choice([x for x in range(6) if x not in self.avoid])

    def setup(self, regs):
        if self.odd:
            # An odd-address trap aborts mid-instruction: the trap-4 handler
            # resumes after the block instead of returning into it.
            self.resume = self.label()
            self.emit(f"MOV #{self.resume}, @#{RESUME:o}")
        for reg, (_kind, v) in sorted(regs.items()):
            self.emit(f"MOV #{v & 0o177777:o}, R{reg}")

    def maybe_cc(self):
        r = self.r
        if r.random() < 0.3:
            self.emit(r.choice(CCOPS))
        elif r.random() < 0.08:
            self.emit(f"MOV #{r.randrange(16):o}, @#177776")

    def op_block(self):
        r = self.r
        regs = {}
        if r.random() < 0.6:
            op = r.choice(DOUBLE)
            byte = op.endswith("B") and op != "SUB"
            wo = op.startswith("MOV")
            s = self.operand(regs, byte, False)
            d = self.operand(regs, byte, wo)
            text = f"{op} {s}, {d}"
        else:
            op = r.choice(SINGLE)
            byte = r.random() < 0.4 and op != "SWAB"
            wo = op == "CLR"
            d = self.operand(regs, byte, wo)
            text = f"{op}{'B' if byte else ''} {d}"
        self.setup(regs)
        self.maybe_cc()
        self.emit(text)
        if self.odd:
            self.out.append(f"{self.resume}:")
            self.odd = False

    def branch_block(self):
        lab = self.label()
        self.maybe_cc()
        self.emit(f"{self.r.choice(BRANCHES)} {lab}")
        self.op_block()
        self.out.append(f"{lab}:")

    def subroutine_block(self):
        r = self.r
        link = r.choice([0, 1, 2, 3, 4, 5, 7])
        sub, over = self.label(), self.label()
        self.emit(f"BR {over}")
        self.out.append(f"{sub}:")
        self.avoid = {link}
        self.op_block()
        self.avoid = set()
        self.emit(f"RTS {'PC' if link == 7 else 'R%d' % link}")
        self.out.append(f"{over}:")
        how = r.randrange(4)
        ptr = r.choice([x for x in range(6) if x != link])
        if how == 0:
            self.emit(f"JSR {'PC' if link == 7 else 'R%d' % link}, {sub}")
        elif how == 1:
            self.emit(f"MOV #{sub}, R{ptr}")
            self.emit(f"JSR {'PC' if link == 7 else 'R%d' % link}, (R{ptr})")
        elif how == 2:
            # JSR R,(R)+ uses the incremented register on the 11/20.
            self.emit(f"MOV #{sub}{'' if M40 else '-2'}, R{ptr}")
            self.emit(f"JSR {'PC' if link == 7 else 'R%d' % link}, (R{ptr})+")
        else:
            self.emit(f"JSR {'PC' if link == 7 else 'R%d' % link}, @#{sub}")

    def jmp_block(self):
        r = self.r
        tgt = self.label()
        ptr = r.randrange(6)
        how = r.randrange(3)
        if how == 0:
            self.emit(f"JMP {tgt}")
        elif how == 1:
            self.emit(f"MOV #{tgt}, R{ptr}")
            self.emit(f"JMP (R{ptr})")
        else:
            # JMP (R)+ jumps to the incremented register on the 11/20.
            self.emit(f"MOV #{tgt}{'' if M40 else '-2'}, R{ptr}")
            self.emit(f"JMP (R{ptr})+")
        self.emit("HALT")
        self.out.append(f"{tgt}:")

    def stack_block(self):
        r = self.r
        a, b = r.randrange(6), r.randrange(6)
        self.emit(f"MOV #{self.word():o}, R{a}")
        self.emit(r.choice([f"MOV R{a}, -(SP)", f"MOVB R{a}, -(SP)", f"CLR -(SP)"]))
        if r.random() < 0.5:
            self.emit(r.choice(["INC (SP)", "ASR (SP)", "COMB 1(SP)", "TST (SP)",
                                f"ADD (SP), R{b}", "NEG (SP)"]))
        self.emit(r.choice([f"MOV (SP)+, R{b}", f"MOVB (SP)+, R{b}", "TST (SP)+",
                            f"CMP (SP)+, R{b}"]))

    def trap_block(self):
        r = self.r
        k = r.randrange(8)
        if k == 0:
            self.emit(f"EMT {r.randrange(256):o}")
        elif k == 1:
            self.emit(f"TRAP {r.randrange(256):o}")
        elif k == 2:
            self.emit("IOT")
        elif k == 3:
            self.emit("BPT")
        elif k == 4:
            pool = RESERVED40 if M40 else RESERVED
            if EIS:
                pool = [x for x in pool if not 0o070000 <= x <= 0o073777]
            if FIS:
                pool = [x for x in pool if x != 0o075000] + [0o075040, 0o075067, 0o075100]
            self.emit(f".word {r.choice(pool):o}")
        elif k == 5:
            lab = self.label()
            self.emit(f"MOV #{lab}, @#{RESUME:o}")
            self.emit(f"JMP R{r.randrange(6)}")       # reserved: trap 4
            self.out.append(f"{lab}:")
        elif k == 6:
            # Odd word address read: trap 4 (no write before the abort).
            reg = r.randrange(6)
            lab = self.label()
            self.emit(f"MOV #{lab}, @#{RESUME:o}")
            self.emit(f"MOV #{(self.ptr(False, False) | 1):o}, R{reg}")
            self.emit(r.choice([f"TST (R{reg})", f"MOV (R{reg})+, R{(reg + 1) % 6}",
                                f"INC (R{reg})", f"CMP 2(R{reg}), R{reg}"]))
            self.out.append(f"{lab}:")
        else:
            lab = self.label()
            self.emit(f"MOV #{lab}, @#{RESUME:o}")
            self.emit(f"JSR R{r.randrange(6)}, R{r.randrange(6)}")
            self.out.append(f"{lab}:")

    def psw_block(self):
        r = self.r
        reg = r.randrange(6)
        k = r.randrange(4)
        if k == 0:
            self.emit(f"MOV @#177776, R{reg}")
        elif k == 1:
            self.emit(f"MOVB @#177776, R{reg}")
        elif k == 2:
            self.emit(f"MOV #{r.randrange(16) | (r.randrange(8) << 5):o}, @#177776")
            self.emit(f"MOV @#177776, R{reg}")
            self.emit("CLR @#177776")
        elif M40 and r.random() < 0.5:
            # 11/40: the high byte answers at 177777.
            self.emit(r.choice([f"MOVB @#177777, R{reg}", "CLRB @#177777",
                                f"BITB #{r.randrange(256):o}, @#177777"]))
        else:
            self.emit(f"BISB #{r.randrange(16):o}, @#177776")

    def tbit_block(self):
        if M40:
            # Trace a few instructions: T set by RTT or RTI (which traps
            # before the first one), cleared by RTI.
            on, off = self.label(), self.label()
            self.emit(f"MOV #{0o20 | self.r.randrange(16):o}, -(SP)")
            self.emit(f"MOV #{on}, -(SP)")
            self.emit(self.r.choice(["RTT", "RTI"]))
            self.out.append(f"{on}:")
            for _ in range(self.r.randrange(1, 4)):
                self.op_block()
            self.emit("CLR -(SP)")
            self.emit(f"MOV #{off}, -(SP)")
            self.emit("RTI")
            self.out.append(f"{off}:")
            return
        # Trace a few instructions: T set through an explicit PSW write.
        self.emit(f"MOV #{0o20 | self.r.randrange(16):o}, @#177776")
        for _ in range(self.r.randrange(1, 4)):
            self.op_block()
        self.emit("CLR @#177776")

    def m40_block(self):
        """The 11/40 instructions."""
        r = self.r
        k = r.randrange(6)
        if k == 0:
            regs = {}
            d = self.operand(regs, False, True)
            self.setup(regs)
            self.maybe_cc()
            self.emit(f"SXT {d}")
        elif k == 1:
            regs = {}
            s = r.choice([x for x in range(6)])
            regs[s] = ("val", self.word())
            d = self.operand(regs, False, False)
            self.setup(regs)
            self.maybe_cc()
            self.emit(f"XOR R{s}, {d}")
        elif k == 2:
            # SOB loop around a short body.
            cnt, other = r.sample(range(6), 2)
            lab = self.label()
            self.emit(f"MOV #{r.randrange(1, 6)}, R{cnt}")
            self.emit(f"MOV #{self.word():o}, R{other}")
            self.maybe_cc()
            self.out.append(f"{lab}:")
            if r.random() < 0.7:
                self.emit(r.choice([f"ADD R{cnt}, R{other}", f"INC R{other}",
                                    f"ASL R{other}", f"COM R{other}"]))
            self.emit(f"SOB R{cnt}, {lab}")
        elif k == 3:
            # MARK in DEC's calling sequence; the callee returns by RTS R5.
            n = r.randrange(4)
            sub, over = self.label(), self.label()
            self.emit(f"BR {over}")
            self.out.append(f"{sub}:")
            self.avoid = {5}
            self.op_block()
            self.avoid = set()
            self.emit("RTS R5")
            self.out.append(f"{over}:")
            self.emit(f"MOV #{self.word():o}, R5")
            self.emit("MOV R5, -(SP)")
            for _ in range(n):
                self.emit(f"MOV #{self.word():o}, -(SP)")
            self.emit(f"MOV #{0o6400 + n:o}, -(SP)")
            self.emit("MOV SP, R5")
            self.emit(f"JSR PC, {sub}")
        elif k == 4:
            # MFPI/MTPI with both modes kernel: a push and a pop.
            regs = {}
            s = self.operand(regs, False, False)
            d = self.operand(regs, False, True)
            self.setup(regs)
            self.maybe_cc()
            self.emit(f"{r.choice(['MFPI', 'MFPD'])} {s}")
            self.emit(f"{r.choice(['MTPI', 'MTPD'])} {d}")
        else:
            regs = {}
            d = self.operand(regs, False, False)
            self.setup(regs)
            self.emit("SEV")
            self.emit(f"SWAB {d}")
        if self.odd:
            self.out.append(f"{self.resume}:")
            self.odd = False

    def eis_block(self):
        """MUL, DIV, ASH, ASHC with a register pair and any source mode."""
        r = self.r
        op = r.choice(["MUL", "DIV", "ASH", "ASHC"])
        reg = r.randrange(6)
        regs = {}
        hi, lo = self.word(), self.word()
        if op == "DIV" and r.random() < 0.6:
            # A dividend that often fits: the high word the low word's sign.
            lo = r.choice([lo, lo & 0o777, -(lo & 0o777) & 0o177777])
            hi = 0o177777 if lo & 0o100000 else 0
        regs[reg] = ("val", hi)
        regs[reg | 1] = ("val", lo)
        src = self.operand(regs, False, False)
        self.setup(regs)
        if op in ("ASH", "ASHC") and r.random() < 0.5:
            # Small counts both ways through an immediate.
            src = f"#{r.choice([r.randrange(1, 20), 64 - r.randrange(1, 20)]):o}"
        self.maybe_cc()
        self.emit(f"{op} {src}, R{reg}")
        if self.odd:
            self.out.append(f"{self.resume}:")
            self.odd = False

    def fis_block(self):
        """FADD, FSUB, FMUL, FDIV on a fresh four-word block."""
        r = self.r
        op = r.choice(["FADD", "FSUB", "FMUL", "FDIV"])
        reg = r.randrange(6)

        def num(ex):
            return ((r.randrange(2) << 15) | ((ex & 0o377) << 7) | r.randrange(0o200),
                    r.randrange(0o200000))
        k = r.random()
        ea = r.randrange(256)
        if k < 0.4:
            eb = r.randrange(256)
        elif k < 0.85:
            eb = min(255, max(0, ea + r.randrange(-30, 31)))
        else:
            eb = r.choice([0, 1, 255, ea])
        src, fac = num(eb), num(ea)
        if r.random() < 0.1:
            src = r.choice([(0, 0), (0o100000, 0), fac])
        self.emit(f"MOV #FBLK, R{reg}")
        for i, w in enumerate(src + fac):
            self.emit(f"MOV #{w:o}, @#FBLK+{2 * i}")
        self.maybe_cc()
        self.emit(f"{op} R{reg}")

    def program(self, count):
        r = self.r
        o = self.out
        o.append("        . = 0")
        o.append("        .word 0, 0")
        vecs = ((4, "H4"), (0o10, "H10"), (0o14, "H14"), (0o20, "H20"),
                (0o30, "H30"), (0o34, "H34")) + (((0o244, "H244"),) if FIS else ())
        for vec, h in vecs:
            o.append(f"        . = {vec:o}")
            o.append(f"        .word {h}, {r.randrange(16):o}")
        o.append("        . = 400")
        ret = "RTT" if M40 else "RTI"
        o.append(f"H4:     MOV @#{RESUME:o}, (SP)")
        o.append(f"        {ret}")
        for h in ("H10", "H14", "H20", "H30", "H34") + (("H244",) if FIS else ()):
            o.append(f"{h}:     {ret}")
        o.append("        . = 1000")
        o.append("START:  MOV #776, SP")
        for _ in range(count):
            k = r.random()
            if k < 0.55:
                if FIS and r.random() < 0.2:
                    self.fis_block()
                elif EIS and r.random() < 0.2:
                    self.eis_block()
                elif M40 and r.random() < 0.2:
                    self.m40_block()
                else:
                    self.op_block()
            elif k < 0.68:
                self.branch_block()
            elif k < 0.75:
                self.subroutine_block()
            elif k < 0.79:
                self.jmp_block()
            elif k < 0.85:
                self.stack_block()
            elif k < 0.93:
                self.trap_block()
            elif k < 0.98:
                if M40 and r.random() < 0.6:
                    self.m40_block()
                else:
                    self.psw_block()
            else:
                self.tbit_block()
        self.emit("HALT")
        o.append(f"        . = {DATA:o}")
        for _ in range(256):
            o.append(f"        .word {self.word():o}")
        o.append(f"        . = {PTRS:o}")
        for _ in range(NPTR):
            o.append(f"        .word {DATA + 0o100 + 2 * r.randrange(0o300):o}")
        if FIS:
            o.append("FBLK:   .blkw 4")
        o.append("        .end START")
        return "\n".join(o) + "\n"


def main():
    global M40, EIS, FIS
    if len(sys.argv) > 1 and sys.argv[1] == "--fis":
        M40 = EIS = FIS = True
        del sys.argv[1]
    if len(sys.argv) > 1 and sys.argv[1] == "--eis":
        M40 = EIS = True
        del sys.argv[1]
    if len(sys.argv) > 1 and sys.argv[1] == "--m40":
        M40 = True
        del sys.argv[1]
    if len(sys.argv) < 4:
        print(__doc__)
        sys.exit(2)
    seed, count, out = int(sys.argv[1]), int(sys.argv[2]), Path(sys.argv[3])
    src = Path(sys.argv[4]) if len(sys.argv) > 4 else out.with_suffix(".s")
    src.write_text(Gen(seed).program(count))
    subprocess.run([sys.executable, str(SYSTEM / "scripts/pdp11asm.py"), str(src), str(out)],
                   check=True)


if __name__ == "__main__":
    main()
