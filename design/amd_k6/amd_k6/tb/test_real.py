#!/usr/bin/env python3
"""Real mode: random programs with far transfers, interrupts, faults, I/O and segment limits.

usage: test_real.py SIMULATOR SEED COUNT

Unicorn runs the instructions. What it does not do comes from this file: segment limits,
delivery through the interrupt table, ports. All segments lie apart, so that the address
of an access tells its segment.
"""
import random
import struct
import sys

import capstone
import unicorn
from unicorn import x86_const as ux

from test_core import CS16, PINS, FILL, HLT, IDEAL, SMM, SNOOPS, SPACE, poke, ranges, simulate
from test_decode import PREFIXES, REGS, SEGS, random_instruction
from test_exec import pack, unpack
from vectors import invalid_ext, below, FLAGS, STRINGS, correct, lock_neg, repeats, test_alias, undefined, vague, vector_instruction

REAL, HANDLERS, STOPS = 0x1000000, 0x2000000, 0x4000000
IF, TF, DF, AC, RF = 0x200, 0x100, 0x400, 0x40000, 0x10000
SYSTEM = 0x247700                                       # that are kept outside of the scheduler
SLOT = 0x12000
LOCK = 0xF0
UD, DE, BR, GP, SS_ = 6, 0, 5, 13, 12


def port_byte(a):
    """What the ports of the simulator give."""
    return (a * 37 + 11 ^ a >> 8) & 0xFF


def head(code):
    """The prefixes."""
    return code[:next((i for i, b in enumerate(code) if b not in PREFIXES), 0)]


class Machine:
    def __init__(self, case):
        self.code_sel, eip, regs, eflags, self.sel, memory, self.idt, self.idtl, self.known = case
        self.uc = uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_16)
        uc.mem_map(0, SPACE)
        uc.mem_write(0, FILL)
        for a, data in memory:
            uc.mem_write(a, data)
        for r, v in zip(REGS, regs):
            uc.reg_write(r, v)
        for r, v in zip(SEGS, self.sel):
            uc.reg_write(r, v)
        uc.reg_write(ux.UC_X86_REG_EFLAGS, eflags)
        uc.reg_write(ux.UC_X86_REG_IDTR, (0, self.idt, self.idtl, 0))
        uc.reg_write(ux.UC_X86_REG_GDTR, (0, 0, 0xFFFF, 0))
        uc.reg_write(ux.UC_X86_REG_CR0, 0x14)           # ET is always 1, EM: see head in test_core.py
        self.pc, self.vector, self.ios, self.wrapped, self.loose = eip, None, [], False, set()
        self.stack = []
        # Single step. Unicorn does not see TF. due: a trap waits, shadow: until MOV SS and the next instruction are complete
        self.tf, self.due, self.shadow = bool(eflags & TF), False, False
        uc.reg_write(ux.UC_X86_REG_EFLAGS, eflags & ~TF)
        uc.hook_add(unicorn.UC_HOOK_INTR, self.interrupt)
        uc.hook_add(unicorn.UC_HOOK_MEM_WRITE, self.write)
        uc.hook_add(unicorn.UC_HOOK_MEM_READ, self.read)
        uc.hook_add(unicorn.UC_HOOK_INSN, self.port_in, None, 1, 0, ux.UC_X86_INS_IN)
        uc.hook_add(unicorn.UC_HOOK_INSN, self.port_out, None, 1, 0, ux.UC_X86_INS_OUT)

    def interrupt(self, uc, n, x):
        self.vector = n
        uc.emu_stop()

    def access(self, a, n):
        base = max((s << 4 for s in self.bases if s << 4 <= a), default=0)
        stack = self.sel[2] << 4
        if 0 <= a - stack < 0x10000 and any((a - stack - x + 64) & 0xFFFF < 128 for x in self.stack):
            base = stack                                # another segment may begin between it and this address
        if a - base >= 0x10000:                         # RETF, IRET: Unicorn does not wrap SP between two words
            self.wrapped = True
        elif a - base + n > 0x10000:
            self.over.add(SS_ if base == self.sel[2] << 4 else GP)
            if base in [s << 4 for i, s in enumerate(self.sel) if i != 2]:
                self.over.add(GP)

    def write(self, uc, access, a, n, value, x):
        self.undo.append((a, bytes(uc.mem_read(a, n))))
        self.access(a, n)

    def read(self, uc, access, a, n, value, x):
        self.access(a, n)

    def port_in(self, uc, port, size, x):
        self.io.append(("i", port, size, 0))
        return int.from_bytes(bytes(port_byte(port + i & 0xFFFF) for i in range(size)), "little")

    def port_out(self, uc, port, size, value, x):
        self.io.append(("o", port, size, value & (1 << 8 * size) - 1))

    def get(self, r):
        return self.uc.reg_read(r)

    def regs(self):
        return [self.get(r) for r in REGS]

    def bytes(self):
        return bytes(self.uc.mem_read((self.sel[1] << 4) + self.pc, 15))

    def instruction(self):
        return next(CS16.disasm(self.bytes(), self.pc, 1), None)

    def beyond(self, ins):
        """Vectors that the operands named by a mod r/m byte ask for: with 32-bit addresses
        they may lie anywhere."""
        out = set()
        if ins.bytes[len(head(ins.bytes))] in STRINGS:
            esi, edi, ecx = [self.get(x) for x in (ux.UC_X86_REG_ESI, ux.UC_X86_REG_EDI, ux.UC_X86_REG_ECX)]
            op = ins.bytes[len(head(ins.bytes))]
            size = 1 if not op & 1 else 4 if 0x66 in head(ins.bytes) else 2
            if ins.addr_size == 2:
                esi, edi, ecx = [x & 0xFFFF for x in (esi, edi, ecx)]
            if ecx or not repeats(ins):
                if op & 0xFE in (0xA4, 0xA6, 0xAC, 0x6E) and esi + size > 0x10000:
                    out.add(SS_ if 0x36 in head(ins.bytes) else GP)
                if op & 0xFE in (0xA4, 0xA6, 0xAA, 0xAE, 0x6C) and edi + size > 0x10000:
                    out.add(GP)
            return out
        if ins.mnemonic in ("lea", "nop"):
            return out
        if ins.mnemonic == "xlatb" and ins.addr_size == 4 and self.get(ux.UC_X86_REG_EBX) + self.get(ux.UC_X86_REG_AL) & 0xFFFF0000:
            return {GP, SS_} if 0x36 in head(ins.bytes) else {GP}
        if ins.mnemonic == "enter":                     # Unicorn reads the frames before without a wrap
            size, bp = 4 if 0x66 in head(ins.bytes) else 2, self.get(ux.UC_X86_REG_BP)
            sp, level = self.get(ux.UC_X86_REG_SP), ins.operands[1].imm & 31
            out = {SS_ for i in range(1, level) if (bp - size * i & 0xFFFF) + size > 0x10000}
            # Unicorn wraps a push that crosses the limit, too
            return out | {SS_ for i in range(1, level + 2 if level else 2) if (sp - size * i & 0xFFFF) + size > 0x10000}
        if ins.bytes[len(head(ins.bytes))] in (0xCB, 0xCA, 0xCF) and 0x66 in head(ins.bytes):
            sp = self.get(ux.UC_X86_REG_SP)             # 32-bit RETF and IRET: Unicorn wraps within the items
            if any((sp + 4 * i & 0xFFFF) + 4 > 0x10000 for i in range(3 if ins.bytes[len(head(ins.bytes))] == 0xCF else 2)):
                return {SS_}
        for o in ins.operands:
            if o.type == capstone.x86.X86_OP_MEM:
                reg = lambda n: self.get(getattr(ux, "UC_X86_REG_" + ins.reg_name(n).upper())) if n else 0
                a = reg(o.mem.base) + reg(o.mem.index) * o.mem.scale + o.mem.disp & (0xFFFFFFFF if ins.addr_size == 4 else 0xFFFF)
                size = {"cmpxchg8b": 8, "sgdt": 6, "sidt": 6, "lgdt": 6, "lidt": 6}.get(ins.mnemonic.split()[-1], o.size)
                if ins.mnemonic in ("bt", "bts", "btr", "btc") or ins.mnemonic[:5] == "lock " and ins.mnemonic[5:7] == "bt":
                    second = ins.operands[1]
                    if second.type == capstone.x86.X86_OP_REG:
                        n = reg(second.reg)
                        n -= (n >> 8 * size - 1) << 8 * size
                        a = a + (n >> (5 if size == 4 else 4)) * size & (0xFFFFFFFF if ins.addr_size == 4 else 0xFFFF)
                if ins.mnemonic in ("bound", "lds", "les", "lfs", "lgs", "lss"):
                    size = ins.operands[0].size + 2 if ins.mnemonic[0] == "l" else ins.operands[0].size * 2
                if ins.mnemonic in ("lcall", "ljmp") or ins.bytes[len(head(ins.bytes))] == 0xFF and ins.bytes[len(head(ins.bytes)) + 1] >> 3 & 7 in (3, 5):
                    size = (4 if 0x66 in ins.prefix else 2) + 2
                name = ins.reg_name(o.mem.segment) if o.mem.segment else None
                stack = name == "ss" or name is None and o.mem.base and ins.reg_name(o.mem.base) in ("bp", "ebp", "esp")
                if stack:
                    self.stack.append(a & 0xFFFF)
                if a + size > 0x10000:
                    out.add(SS_ if stack else GP)
        return out

    def once(self):
        """One instruction, or one repetition. Returns the vectors that are allowed for its fault."""
        self.undo, self.over, self.io, self.vector = [], set(), [], None
        self.bases = {s for s in self.sel} | {self.idt >> 4}
        ins, alias = self.instruction(), None
        name = ins.mnemonic if ins else ""
        self.stack = [self.get(ux.UC_X86_REG_SP)] if name[:3] in ("pus", "cal", "lca", "pop") else []
        code = self.bytes()
        start = head(code)
        before = self.regs(), self.get(ux.UC_X86_REG_EFLAGS)
        top = struct.unpack("<I", self.uc.mem_read((self.sel[2] << 4) + (before[0][4] & 0xFFFF), 4))[0]
        top &= 0xFFFFFFFF if 0x66 in start else 0xFFFF
        if ins:
            self.over |= self.beyond(ins)
            if self.pc + ins.size > 0x10000:                # the instruction itself
                self.over.add(GP)
        if self.sel and (name[:5] == "lock " and not lockable(ins) or name in ("pop", "mov") and invalid_ext(ins) or name == "arpl") or \
                LOCK in start and not (ins and lockable(ins)) or not ins and code[len(start)] in (0x8F, 0xC6, 0xC7):
            self.vector = UD                            # Unicorn does not mind
            # A reg field that is not defined, in an instruction that may run past the limit: which comes first is not said (A119)
            if not ins and self.pc > 0x10000 - 15:
                self.over = {UD, GP}
        elif ins and 0xD8 <= code[len(start)] <= 0xDF and self.pc + ins.size <= 0x10000:
            self.vector, self.over = 7, set()           # CR0.EM: before any fault of the operand
        elif name == "int1":
            self.vector = 1
        elif not self.over:
            alias = test_alias(self.bytes())
            if alias:
                alias += (self.sel[1] << 4) + self.pc
                self.uc.mem_write(alias, bytes([self.uc.mem_read(alias, 1)[0] & ~8]))
            self.uc.ctl_flush_tb()
            try:
                self.uc.emu_start((self.sel[1] << 4) + self.pc, 0xFFFFFFFF, count=1)
            except unicorn.UcError as e:
                if e.errno == unicorn.UC_ERR_INSN_INVALID:
                    self.vector = UD
                elif e.errno == unicorn.UC_ERR_FETCH_UNMAPPED:      # a jump beyond the limit
                    self.over.add(GP)
                else:                                   # wild addresses
                    self.wrapped = True
                    return None
            to = top if name[:4] == "retf" else self.get(ux.UC_X86_REG_EIP)
            if ins and to == self.pc + ins.size == 0x10000:
                self.wrapped = True                     # the next instruction has the fault
            elif to > 0xFFFF:
                self.over.add(GP)
        if alias:
            self.uc.mem_write(alias, bytes([self.uc.mem_read(alias, 1)[0] | 8]))
        if name[:4] in ("popf", "iret") and self.vector is None:
            loaded = self.get(ux.UC_X86_REG_EFLAGS)
            self.uc.reg_write(ux.UC_X86_REG_EFLAGS, loaded & ~TF)
        trap = ins and ins.mnemonic[:3] == "int" and self.vector is not None
        if self.vector == UD and not trap and self.over != {UD, GP}:
            self.over = set()
        if self.over or (self.vector is not None and not trap):
            self.loose |= {(self.sel[2] << 4) + x for x in below(ins, before[0][4], 0xFFFF)}
            for a, data in reversed(self.undo):
                self.uc.mem_write(a, data)
            for r, v in zip(REGS, before[0]):
                self.uc.reg_write(r, v)
            for r, v in zip(SEGS, self.sel):
                self.uc.reg_write(r, v)
            self.uc.reg_write(ux.UC_X86_REG_EFLAGS, before[1])
            return self.over or {self.vector}
        self.ios += self.io
        if name[:5] == "pushf" and self.tf:
            at = (self.sel[2] << 4) + self.get(ux.UC_X86_REG_SP) + 1
            self.uc.mem_write(at, bytes([self.uc.mem_read(at, 1)[0] | TF >> 8]))
        if trap and self.get(ux.UC_X86_REG_SP) in (1, 3, 5):
            return {SS_}
        if trap:
            # Unicorn has not delivered it
            self.deliver(self.vector, self.pc + ins.size)
            return None
        was, self.shadow = self.pc, bool(ins and name in ("mov", "pop") and ins.op_str[:2] == "ss")
        self.due |= self.tf
        if name[:4] in ("popf", "iret"):
            self.tf = bool(loaded & TF)
        self.sel = [self.get(r) for r in SEGS]
        if any(s not in self.known for s in self.sel):  # wild code; the way to tell the segment does not work
            self.wrapped = True
        self.pc = self.get(ux.UC_X86_REG_EIP) & 0xFFFF
        if ins and ins.mnemonic[:4] == "retf":
            self.pc = top                               # with a hook for reads, Unicorn forgets it
        if ins and self.pc == was and not repeats(ins) and name[0] != "j" and any(abs(a - (self.sel[1] << 4) - was) < 64 for a, _ in self.undo):
            self.wrapped = True                         # Unicorn starts again after a store to the same block of code
        return None

    def step(self):
        ins, self.text = self.instruction(), self.bytes()[:8]
        pc = self.pc
        ebp, cl = self.get(ux.UC_X86_REG_EBP), self.get(ux.UC_X86_REG_CL)
        while True:
            got = self.once()
            if got or not ins or not repeats(ins) or self.pc != pc:
                break
            if self.tf and self.count(ins):
                break
        if not got and ins:
            self.wrapped |= bool(vague(ins, cl))
            correct(self.uc, ins, 4 if 0x66 in ins.prefix else 2, ebp, False,
                    lambda at, b: self.uc.mem_write((self.sel[2] << 4) + at, bytes([b])))
            if ins.mnemonic == "lock neg":
                a, n = self.undo[0][0], ins.operands[0].size
                self.uc.reg_write(ux.UC_X86_REG_EFLAGS, self.get(ux.UC_X86_REG_EFLAGS) & ~FLAGS |
                                  lock_neg(int.from_bytes(self.uc.mem_read(a, n), "little"), n))
        return got, undefined(ins, cl) if ins else 0

    def count(self, ins):
        return self.get(ux.UC_X86_REG_ECX if ins.addr_size == 4 else ux.UC_X86_REG_CX)

    def trap(self):
        """Single step"""
        if self.due and not self.shadow:
            self.due = False
            self.wrapped |= self.get(ux.UC_X86_REG_SP) in (1, 3, 5)
            self.deliver(1, self.pc)

    def catch_up(self, pc):
        """Iterations of a string instruction, each with its trap, are not in the trace"""
        self.trap()
        for _ in range(0x10000):
            ins = self.instruction()
            if pc == self.pc or not self.tf or not ins or not repeats(ins) or self.once():
                break
            self.trap()

    def deliver(self, vector, back):
        """An interrupt or exception in real mode."""
        flags, sp = self.get(ux.UC_X86_REG_EFLAGS) | TF * self.tf, self.get(ux.UC_X86_REG_SP)
        self.tf = self.shadow = False
        for v in flags, self.sel[1], back:
            sp = sp - 2 & 0xFFFF
            self.uc.mem_write((self.sel[2] << 4) + sp, struct.pack("<H", v & 0xFFFF))
        self.uc.reg_write(ux.UC_X86_REG_SP, sp)
        self.uc.reg_write(ux.UC_X86_REG_EFLAGS, flags & ~(IF | TF | RF | AC))
        self.pc, cs = struct.unpack("<HH", self.uc.mem_read(self.idt + 4 * vector, 4))
        self.uc.reg_write(ux.UC_X86_REG_CS, cs)
        self.sel[1] = cs


def lockable(ins):
    return ins.operands and ins.operands[0].type == capstone.x86.X86_OP_MEM and ins.mnemonic.split()[-1] in (
        "add or adc sbb and sub xor not neg inc dec xchg cmpxchg cmpxchg8b xadd bts btr btc").split()


# ---- Programs ----------------------------------------------------------------------------------


def program(rng, cs, other, slots):
    """Parts of known length; those with addresses are filled in at the end.
    other: another selector and offset for the same code."""
    parts = []                                          # bytes, or (length, how to make them, part that it goes to)
    def ahead(n):
        return lambda i: min(i + n, len(parts) - 1)
    def far(rng):
        return rng.choice([(cs, 0), other])
    for _ in range(rng.randrange(5, 40)):
        k = rng.randrange(24)
        wide = rng.random() < 0.3
        p, n = (b"\x66", 4) if wide else (b"", 2)
        word = lambda v, n=n: (v & (1 << 8 * n) - 1).to_bytes(n, "little")
        if k < 8:
            parts += vector_instruction(rng, 0, True)
        elif k < 12:
            parts.append(random_instruction(rng, 0))
        elif k == 12:                                   # near CALL, RET
            to = rng.randrange(1, 6)
            if rng.random() < 0.5:
                pop = rng.choice([b"\xc3", b"\xc2\x04\0"])
                parts += [(len(p) + 1 + n, lambda at, end, to, p=p, w=word: p + b"\x68" + w(to), ahead(rng.randrange(2, 6))), p + pop]
            else:
                parts.append((len(p) + 1 + n, lambda at, end, to, p=p, w=word: p + b"\xe8" + w(to - end), ahead(to)))
        elif k == 13:                                   # indirect jumps and calls, by a register
            r = rng.choice([0, 1, 2, 3, 6, 7])
            ext = rng.choice([2, 4])
            parts += [(len(p) + 1 + n, lambda at, end, to, p=p, w=word, r=r: p + bytes([0xB8 | r]) + w(to), ahead(rng.randrange(2, 6))),
                      p + bytes([0xFF, 0xC0 | ext << 3 | r])]
        elif k == 14:                                   # far JMP and CALL
            op, (s, off) = rng.choice([b"\xea", b"\x9a"]), far(rng)
            parts.append((len(p) + 3 + n, lambda at, end, to, p=p, w=word, op=op, s=s, off=off:
                          p + op + w(to + off & 0xFFFF) + struct.pack("<H", s), ahead(rng.randrange(1, 5))))
        elif k == 15:                                   # RETF, IRET
            s, off = far(rng)
            iret = rng.random() < 0.5
            flags = rng.getrandbits(22) & (0x247FD5 if rng.random() < 0.3 else 0x247ED5)
            if iret:
                parts.append(p + b"\x68" + word(flags))
            last = b"\xcf" if iret else rng.choice([b"\xcb", b"\xca\x02\0"])
            parts += [p + b"\x68" + word(s),
                      (len(p) + 1 + n, lambda at, end, to, p=p, w=word, off=off: p + b"\x68" + w(to + off & 0xFFFF), ahead(rng.randrange(2, 5))),
                      p + last]
        elif k == 16:                                   # through memory on the stack
            s, off = far(rng)
            ext = rng.choice([3, 5])
            parts += [b"\x68" + struct.pack("<H", s),
                      (len(p) + 1 + n, lambda at, end, to, p=p, w=word, off=off: p + b"\x68" + w(to + off & 0xFFFF), ahead(rng.randrange(3, 7))),
                      b"\x89\xe5", p + bytes([0xFF, 0x46 | ext << 3, 0])]
        elif k == 17:                                   # segment registers
            s = rng.choice(slots) >> 4
            n2 = rng.choice([0, 2, 3, 3, 4, 5])
            if rng.random() < 0.5:
                parts += [b"\xb8" + struct.pack("<H", s), bytes([0x8E, 0xC0 | n2 << 3])]
            else:
                parts += [b"\x68" + struct.pack("<H", s), [b"\x07", b"", b"\x17", b"\x1f", b"\x0f\xa1", b"\x0f\xa9"][n2]]
        elif k == 18:                                   # LDS and the like
            s = rng.choice(slots) >> 4
            parts += [b"\x68" + struct.pack("<H", s), p + b"\x68" + word(rng.getrandbits(32)), b"\x89\xe5",
                      p + rng.choice([b"\xc4", b"\xc5", b"\x0f\xb2", b"\x0f\xb4", b"\x0f\xb5"]) + bytes([0x46 | rng.choice([0, 1, 2, 3, 7]) << 3, 0])]
        elif k == 19:                                   # INT, INTO
            parts.append(rng.choice([b"\xcc", b"\xce", b"\xcd" + bytes([rng.randrange(256)]), b"\xcd" + bytes([rng.randrange(256)])]))
        elif k == 20:                                   # loops
            op = rng.choice([0xE0, 0xE1, 0xE3])
            parts.append((2, lambda at, end, to, op=op: bytes([op, to - end & 0xFF]), ahead(rng.randrange(1, 5))))
        elif k == 21:                                   # pointers near the ends of the segments
            r = rng.choice([3, 4, 5, 6, 7])
            parts.append(bytes([0xB8 | r]) + struct.pack("<H", rng.randrange(-24, 24) & 0xFFFF))
        elif k == 22:
            parts.append(rng.choice([bytes([0x70 | rng.randrange(16), 1]) + b"\x90", b"\x0f\x0b", b"\x62\xc0"][:1 + 2 * (rng.random() < 0.1)]))
        else:                                           # an offset with a limited upper half
            r = rng.randrange(8)
            parts.append(b"\x66\x81" + bytes([0xE0 | r]) + b"\xff\xff\0\0")
    parts.append(HLT)
    parts = [p for p in parts if p]
    return parts


def assemble(parts, eip):
    sizes = [p[0] if isinstance(p, tuple) else len(p) for p in parts]
    at = [eip + sum(sizes[:i]) for i in range(len(parts))]
    out = b""
    for i, p in enumerate(parts):
        b = p[1](at[i], at[i] + sizes[i], at[p[2](i)]) if isinstance(p, tuple) else p
        assert len(b) == sizes[i], b
        out += b
    return out


def make(rng):
    slots = [n * SLOT + rng.randrange(0x80) * 0x100 for n in rng.sample(range(1, 6), 5)]
    code = 7 * SLOT + rng.randrange(0x100) * 16
    cs = code >> 4
    sel = [rng.choice(slots) >> 4 for _ in range(6)]
    sel[1] = cs
    eip = 0x4000 + rng.choice([rng.randrange(64), 0xF00 + rng.randrange(256)])
    shift = rng.randrange(1, 0x300)
    text = assemble(program(rng, cs, (cs - shift, shift * 16), slots), eip)
    # Handlers: IRET for INT, HLT for faults
    idt = 0 if rng.random() < 0.5 else 9 * SLOT + rng.randrange(0x1000)
    table = b""
    stop, back = 0x100, 0x200
    memory = [(code + eip, text), (code + stop, HLT), (code + back, rng.choice([b"\xcf", b"\xf9\x40\xcf", b"\x9c\x58\xcf"]))]
    for n in range(256):
        table += struct.pack("<HH", stop if n in (0, 5, 6, 8, 12, 13) else back, cs)
    memory.append((idt, table))
    here = rng.randrange(0x4000, 0xF000)
    if rng.random() < 0.6:
        regs = [here + rng.randrange(0x60) for _ in range(8)]
        regs[1] = rng.randrange(4)
    else:
        regs = [rng.choice([rng.getrandbits(32), rng.getrandbits(16), 0, 1]) for _ in range(8)]
    regs[4] = rng.randrange(0x1000, 0xFFF0) & (-2 if rng.random() < 0.8 else -1)
    eflags = rng.getrandbits(22) & (FLAGS | 0x247600) | 2 | rng.choice([0, 0, 0, TF])
    case = cs, eip, regs, eflags, sel, memory, idt, 0x3FF, {s >> 4 for s in slots} | {cs, cs - shift}
    flags = REAL | HANDLERS | rng.choice([0, STOPS]) | rng.choice([0, 0, IDEAL]) | rng.choice([0, 0, SNOOPS]) | rng.choice([0, 0, PINS])
    text = "P%x %x %x 12c 80 %x 0\nR%s %x\nS%s\nX%x %x 3ff\n" % (
        flags, rng.getrandbits(31), eip, rng.choice([0, 0xFE]), " ".join("%x" % r for r in regs), pack(eflags),
        " ".join("%x" % x for x in [s << 4 for s in sel] + sel), eflags & SYSTEM, idt)
    return case, text + (SMM if flags & PINS else "") + ranges(rng) + poke(memory) + "E\n"


def unknown(code):
    """Instructions that later milestones bring; jumps into the middle of others reach them."""
    while code[0] in PREFIXES:
        code = code[1:] + b"\0"
    return code[0] == 0x0F and not (
        code[1] in (0x01, 0x02, 0x03, 6, 8, 9, 0x20, 0x22) or 0x80 <= code[1] <= 0xCF and code[1] not in (0xA2, 0xAE, 0xB8, 0xB9, 0xC2, 0xC3, 0xC4, 0xC5, 0xC6))


def own(code):
    """CPUID, time stamp and model-specific registers: Unicorn has its own values. Reached by jumps into the middle of others"""
    code = code[len(head(code)):]
    return code[:1] == b"\x0F" and code[1] in (0xA2, 0x30, 0x31, 0x32)


def compare(case, lines, stats):
    m = Machine(case)
    message = follow(m, case, lines, stats)
    ins = m.instruction()
    message = message and message + " | %s" % getattr(m, "text", b"").hex()
    return message and "%s | next %x:%x %s %s" % (message, m.sel[1], m.pc, m.bytes()[:8].hex(), ins and ins.mnemonic + " " + ins.op_str)


def follow(m, case, lines, stats):
    system, sel, ios, end = case[3] & SYSTEM, list(case[4]), [], False
    pending = None
    for w in lines:
        v = [int(x, 16) for x in w[1:]] if w[0] in ("c", "k", "x", "v", "i", "o", "z", ".") else []
        if w[0] == "k":
            system, sel = v[0] & SYSTEM, v[1:]
        elif w[0] in "io":
            for i in range(8):                          # one entry for each byte
                if v[1] >> i & 1:
                    ios.append((w[0], v[0] + i & 0xFFFF, v[2] >> 8 * i & 0xFF if w[0] == "o" else 0))
        elif w[0] == "c":
            for i in range(v[0]):
                if pending is not None:                 # the handler was reached
                    m.deliver(pending, m.pc)
                    pending = None
                    free = 0
                    continue
                m.catch_up(v[1])
                if i == 0 and v[1] != m.pc:
                    return "commit at %x, Unicorn at %x" % (v[1], m.pc)
                if own(m.bytes()):
                    stats["left"] += 1
                    return None
                got, free = m.step()
                stats["stepped"] = stats.get("stepped", 0) + m.due
                if m.wrapped:
                    stats["left"] += 1
                    return None
                stats["instructions"] += 1
                if got:
                    return "commit at %x, exception %s in Unicorn" % (v[1], got)
            m.uc.reg_write(ux.UC_X86_REG_EFLAGS, m.get(ux.UC_X86_REG_EFLAGS) & ~free | unpack(v[2]) & free)
            want = m.regs(), m.get(ux.UC_X86_REG_EFLAGS) | TF * m.tf
            if v[3:] != want[0]:
                return "registers after %x: %s, Unicorn %s" % (v[1], w[4:], ["%x" % x for x in want[0]])
            if unpack(v[2]) & FLAGS != want[1] & FLAGS or system != want[1] & SYSTEM:
                return "flags after %x: %x %x, Unicorn %x" % (v[1], unpack(v[2]) & FLAGS, system, want[1])
            if sel != m.sel:
                return "segments after %x: %s, Unicorn %s" % (v[1], ["%x" % x for x in sel], ["%x" % x for x in m.sel])
        elif w[0] == "x":
            kind = v[2] >> 3
            vector = {1: GP, 2: SS_, 5: GP}.get(kind, v[1] & 31)
            m.catch_up(v[0])
            if m.wrapped:                               # a trap without room for its frame, for one
                stats["left"] += 1
                return None
            if v[0] != m.pc:
                return "%s, Unicorn at %x" % (" ".join(w), m.pc)
            at = m.bytes()
            got, _ = m.step()
            if vector == UD and unknown(at) or vector == GP and own(at):
                stats["left"] += 1                      # MMX and others that come later
                return None
            if not got or vector not in got:
                return "%s: vector %d, in Unicorn %s for %s" % (" ".join(w), vector, got, at.hex())
            stats["exception %d" % vector] = stats.get("exception %d" % vector, 0) + 1
            pending = vector
            if m.get(ux.UC_X86_REG_SP) in (1, 3, 5):    # a fault when the frame is written: test_rules
                return None
        elif w[0] == "v":
            end = True
            m.catch_up(v[0])
            if m.wrapped:                               # a trap without room for its frame, for one
                stats["left"] += 1
                return None
            if v[0] != m.pc:
                return "stopped at %x, Unicorn at %x" % (v[0], m.pc)
        elif w[0] == "limit":                           # endless: jumps go anywhere
            stats["left"] += 1
            return None
        elif w[0] == "hang" and m.get(ux.UC_X86_REG_CX) > 100 and repeats(m.instruction()):
            stats["left"] += 1                          # a long one
            return None
        elif w[0] in ("hang", "error:"):
            return " ".join(w)
        elif w[0] == "." and v[3:] != m.regs():
            return "registers at the end"
    if not end:
        return "no end"
    want = [(k, port + i & 0xFFFF, value >> 8 * i & 0xFF) for k, port, size, value in m.ios for i in range(size)]
    stats["ports"] += len(want)
    if sorted_parts(ios) != sorted_parts(want):
        return "ports: %s, Unicorn %s" % (ios[:20], want[:20])
    got = bytearray(FILL)
    for a, data in case[5]:
        got[a:a + len(data)] = data
    for w in lines:
        if w[0] == "m":
            got[int(w[1], 16):int(w[1], 16) + 32] = bytes.fromhex(w[2])
    want = m.uc.mem_read(0, SPACE)
    for x in m.loose:
        got[x] = want[x]
    if got != want:
        a = next(i for i in range(0, SPACE, 4096) if got[i:i + 4096] != want[i:i + 4096])
        a = next(i for i in range(a, a + 4096) if got[i] != want[i])
        return "memory at %x: %s, Unicorn %s" % (a, got[a:a + 8].hex(), want[a:a + 8].hex())
    return None


def sorted_parts(ios):
    return ios                                          # bytes come in rising order in all cycles


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    rng = random.Random(seed)
    cases = [make(rng) for _ in range(count)]
    results, _ = simulate([t for _, t in cases])
    stats, wrong = {"instructions": 0, "left": 0, "ports": 0}, 0
    for i, ((case, text), lines) in enumerate(zip(cases, results)):
        message = compare(case, lines, stats)
        if message:
            wrong += 1
            if wrong < 12:
                print("real %d: %s: %s" % (i, text.split("\n")[0], message))
    print("real: %d programs, %s, %d wrong" % (count, ", ".join("%d %s" % (v, k) for k, v in sorted(stats.items())), wrong))
    print("FAIL" if wrong else "PASS")
    sys.exit(bool(wrong))


if __name__ == "__main__":
    main()
