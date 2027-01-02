#!/usr/bin/env python3
"""Tests of the microcode in real mode: all integer instructions, segment limits, exceptions with their handlers, strings, ports.

usage: test_real.py SIMULATOR SEED COUNT [part ...]     parts: rules speed mixed vector strings faults ports show

Unicorn runs the instructions one by one. What it does not do comes from the manuals and is done here: it does not compare with
segment limits, and does not start handlers of interrupts and exceptions. A fault puts back registers and memory.
"""
import random
import re
import subprocess
import sys

import capstone
import unicorn
from capstone import x86 as cx
from unicorn import x86_const as ux

from test_core import AF, ALL, CF, NAMES, OF, PF, REGS, SEGS, SF, ROWS, ZF, page_bytes
from test_decode import make
import test_core as tc
import test_l1 as tl

SIM = sys.argv[1]
REAL = 32768                                    # flag of l1.cpp
PORTS = 0x1FC000000
IF, TF, DF, NT, RF, AC = 0x200, 0x100, 0x400, 0x4000, 0x10000, 0x40000
SYSTEM = 0x247700 | 2                           # the bits of EFLAGS that can change, besides the arithmetic ones. RF: test_events.py
FULL = 0xFFFFFFFF
SIZE = 0x110000                                 # what real mode can reach
STACK = set("push pop pusha pushal pushaw popa popal popaw pushf pushfd popf popfd call ret lcall retf enter leave iret iretd".split())
PROTECTED = set("arpl lar lsl sldt str lldt ltr verr verw".split())     # no opcodes in real mode
KNOWN = set("""aaa aad aam aas daa das add adc sub sbb and or xor cmp test inc dec not neg shl shr sar rol ror rcl rcr mul imul div idiv
    bsf bsr bt bts btr btc shld shrd xchg xadd cmpxchg cmpxchg8b lahf sahf cld std cli sti clc stc cmc pushf popf pushfd popfd lea xlatb bound
    push pop pusha pushal pushaw popa popal popaw leave enter call ret jmp jcxz jecxz loop loope loopne mov movsx movzx lds les lss lfs lgs
    ljmp lcall retf int3 int int1 into iret iretd in out insb insw insd outsb outsw outsd movsb movsw movsd cmpsb cmpsw cmpsd scasb scasw scasd
    stosb stosw stosd lodsb lodsw lodsd smsw lmsw clts sgdt sidt lgdt lidt invlpg nop cwd cdq cbw cwde bswap ud2 salc prefetch prefetchw prefetchnta prefetcht0 prefetcht1 prefetcht2""".split())
KNOWN |= {p + c for p in ("j", "set", "cmov") for c in "o no b ae e ne be a s ns p np l ge le g".split()} | PROTECTED


def port_byte(port, reads):
    k = reads[port] = reads.get(port, -1) + 1
    return (port * 167 + k * 59 + (k >> 3) * 13 ^ 0x5A) & 255


class Stop(Exception):
    """Not for this comparison."""


class Fault(Exception):
    def __init__(self, vector):
        self.vector = vector


class Oracle:
    def __init__(self):
        self.md = capstone.Cs(capstone.CS_ARCH_X86, capstone.CS_MODE_16)
        self.md.detail = True
        self.uc = uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_16)
        uc.mem_map(0, SIZE)
        uc.hook_add(unicorn.UC_HOOK_MEM_WRITE, self.write)
        uc.hook_add(unicorn.UC_HOOK_MEM_READ, self.read)
        uc.hook_add(unicorn.UC_HOOK_MEM_UNMAPPED, self.unmapped)
        uc.hook_add(unicorn.UC_HOOK_INTR, self.interrupt)
        uc.hook_add(unicorn.UC_HOOK_INSN, self.port_in, None, 1, 0, ux.UC_X86_INS_IN)
        uc.hook_add(unicorn.UC_HOOK_INSN, self.port_out, None, 1, 0, ux.UC_X86_INS_OUT)
        self.clean = uc.context_save()
        self.image = b"".join(page_bytes(p) for p in range(SIZE >> 12))

    # What an instruction does
    def write(self, uc, kind, a, n, v, x):
        self.access.append((True, a, n))
        if a + n <= SIZE:
            self.undo.append((a, bytes(uc.mem_read(a, n))))
        self.writes.append((a, (v & (1 << 8 * n) - 1).to_bytes(n, "little")))

    def read(self, uc, kind, a, n, v, x):
        self.access.append((False, a, n))

    def unmapped(self, uc, kind, a, n, v, x):
        if kind == unicorn.UC_MEM_FETCH_UNMAPPED:       # behind the instruction
            self.beyond = True
            return False
        self.access.append((kind == unicorn.UC_MEM_WRITE_UNMAPPED, a, n))
        return False

    def interrupt(self, uc, number, x):
        self.number = number
        uc.emu_stop()

    def port_in(self, uc, port, n, x):
        self.reads_ports = True
        return sum(port_byte(port + i, self.ports) << 8 * i for i in range(n))

    def port_out(self, uc, port, n, v, x):
        self.out += [(port + i, v >> 8 * i & 255) for i in range(n)]

    def far_return(self, i, s):
        """RETF. Unicorn's does not wrap the stack pointer between its two words, and its EIP is wrong with a hook for reads."""
        n, sp, ss, v = 4 if 0x66 in self.prefixes(i.bytes) else 2, s[1][4] & 0xFFFF, s[3][2] << 4, []
        for _ in range(2):
            if sp + n > 0x10000:
                raise Fault(12)
            v.append(int.from_bytes(self.uc.mem_read(ss + sp, n), "little"))
            sp = sp + n & 0xFFFF
        sp += i.operands[0].imm & 0xFFFF if i.operands else 0
        now = v[0], [r if k != 4 else r & 0xFFFF0000 | sp & 0xFFFF for k, r in enumerate(s[1])], s[2], [v[1] & 0xFFFF if k == 1 else g for k, g in enumerate(s[3])]
        self.restore(now)
        return now

    def poke(self, a, b):
        self.uc.mem_write(a, b)
        self.uc.ctl_remove_cache(a, a + len(b))         # Unicorn keeps translated code

    def forget(self):
        """Unicorn remembers the last exception and would make a double fault of the next one."""
        system = [(x, self.uc.reg_read(x)) for x in (ux.UC_X86_REG_CR0, ux.UC_X86_REG_CR2, ux.UC_X86_REG_CR3, ux.UC_X86_REG_GDTR, ux.UC_X86_REG_IDTR)]
        self.uc.context_restore(self.clean)
        for x, v in system:
            self.uc.reg_write(x, v)

    def state(self):
        r = self.uc.reg_read
        return (r(ux.UC_X86_REG_EIP), [r(x) for x in REGS], r(ux.UC_X86_REG_EFLAGS) & (ALL | SYSTEM), [r(x) for x in SEGS])

    def restore(self, s):
        w = self.uc.reg_write
        for x, v in zip(SEGS, s[3]):
            w(x, v)
        for x, v in zip(REGS, s[1]):
            w(x, v)
        w(ux.UC_X86_REG_EFLAGS, s[2])
        w(ux.UC_X86_REG_EIP, s[0])

    def limits(self, i, name, s):
        """Fault, if one of the accesses of the instruction is not within 64 Kbytes from its segment's base. The first one counts."""
        seg = {cx.X86_REG_ES: 0, cx.X86_REG_CS: 1, cx.X86_REG_SS: 2, cx.X86_REG_DS: 3, cx.X86_REG_FS: 4, cx.X86_REG_GS: 5}
        ops = []
        for o in i.operands:
            if o.type == cx.X86_OP_MEM:
                default = 2 if o.mem.base in (cx.X86_REG_BP, cx.X86_REG_EBP, cx.X86_REG_ESP) else 3
                ops.append(seg[o.mem.segment] if o.mem.segment else default)
        if name[:4] == "cmps" and len(self.access) == 2 and self.dest(self.access[0][1], s):       # ASSUMPTION A77: the source first
            self.access.reverse()
        for number, (wr, a, n) in enumerate(() if name.startswith("prefetch") else self.access):       # these never fault
            if name in STACK:
                g = ops[0] if ops and wr == (name == "pop") else 2
            elif name[:4] in ("movs", "cmps") and len(ops) == 2 and i.opcode[0] in (0xA4, 0xA5, 0xA6, 0xA7):
                g = 0 if (wr if name[:4] == "movs" else self.dest(a, s)) else self.override(i)
            elif name[:4] in ("scas", "stos") or name[:3] == "ins":
                g = 0
            elif name in ("xlatb",) or name[:4] in ("lods", "outs"):
                g = self.override(i)
            else:
                g = ops[0]
            off = (a - (s[3][g] << 4)) & FULL
            if off + n - 1 > 0xFFFF:
                raise Fault(12 if g == 2 else 13)

    def dest(self, a, s):
        di = s[1][7] if self.a32 else s[1][7] & 0xFFFF
        return a == (s[3][0] << 4) + di & FULL

    @staticmethod
    def override(i):
        return {0x26: 0, 0x2E: 1, 0x36: 2, 0x3E: 3, 0x64: 4, 0x65: 5}.get(i.prefix[1], 3)

    def decode(self, s):
        cs = s[3][1] << 4
        room = 0x10000 - s[0]
        if room <= 0:
            raise Fault(13)
        code = bytes(self.uc.mem_read(cs + s[0], 15))
        i = next(self.md.disasm(code, s[0]), None)
        if i is None or not re.fullmatch(rb"(?s)(?!.*([\x26\x2e\x36\x3e\x64\x65].*){2})(\x66|\x67|\xf0|\xf2|\xf3|[\x26\x2e\x36\x3e\x64\x65]){0,4}", self.prefixes(code)) or \
                len(set(self.prefixes(code))) != len(self.prefixes(code)):
            raise Stop
        name = i.mnemonic.split()[-1]
        rep = [x for x in self.prefixes(code) if x in (0xF2, 0xF3)]
        string = i.opcode[0] in (0x6C, 0x6D, 0x6E, 0x6F, 0xA4, 0xA5, 0xA6, 0xA7, 0xAA, 0xAB, 0xAC, 0xAD, 0xAE, 0xAF) and i.opcode[0] != 0x0F
        if name not in KNOWN or (rep and not string) or (0xF0 in self.prefixes(code) and rep):
            raise Stop
        if i.size > room:
            raise Fault(13)
        if name == "nop" and i.opcode[0] == 0x0F and i.opcode[1] != 0x18:       # of later processors (A16)
            name = "ud2"
        return i, name, rep and string

    @staticmethod
    def prefixes(code):
        return re.match(rb"[\x26\x2e\x36\x3e\x64-\x67\xf0\xf2\xf3]*", code).group(0)

    def one(self, i, name, s):
        """The instruction, or one element of a string, by Unicorn."""
        self.access, self.undo, self.writes, self.number, self.reads_ports = [], [], [], None, False
        error, self.beyond = None, False
        if name in ("int", "int3", "int1", "into"):     # Unicorn takes INT 6 for an undefined opcode
            if name != "into" or s[2] & OF:
                self.number = i.operands[0].imm & 255 if name == "int" else {"int3": 3, "int1": 1}.get(name, 4)
                return s
            return s[0] + i.size, *s[1:]
        if name == "retf":
            return self.far_return(i, s)
        alias = i.opcode[0] in (0xF6, 0xF7) and i.modrm & 0x38 == 8                     # TEST (A16): Unicorn knows /0 only
        where = (s[3][1] << 4) + s[0] + i.modrm_offset
        if alias:
            self.poke(where, bytes([i.modrm & 0xC7]))
        try:
            self.uc.emu_start((s[3][1] << 4) + s[0], FULL, count=1)
            now = self.state()
            if now[0] == s[0] and now[1] == s[1] and self.number is None and self.writes:       # flags may have changed
                # It has changed code of the block that Unicorn translated with it, and Unicorn would begin again
                for a, b in reversed(self.undo):
                    self.poke(a, b)
                self.restore(s)
                self.access, self.undo, self.writes = [], [], []
                at = (s[3][1] << 4) + s[0]
                self.uc.ctl_remove_cache(at, at + 64)
                self.uc.emu_start(at, at + i.size, count=1)
                if self.state()[:2] == now[:2] and self.number is None and self.writes:   # it changes itself: this never ends
                    raise Stop
        except unicorn.UcError as e:
            error = e
        if alias:
            self.poke(where, bytes([i.modrm]))
        self.a32 = i.addr_size == 4
        self.limits(i, name, s)
        if error is not None and not self.beyond:
            if error.errno == unicorn.UC_ERR_INSN_INVALID:
                raise Fault(6)
            raise AssertionError("%s: %s %s" % (error, i.mnemonic, i.op_str))
        if name[:3] == "ins":                       # first a 0, to find page faults
            del self.writes[:-1]
        if name == "enter" and s[1][4] & 0xFFFF < 4 and i.operands[1].imm & 31 and len(self.writes[-1][1]) == 4:
            # The frame pointer on the stack: the first push wraps SP and leaves the upper half of ESP (PRM, ENTER). Unicorn subtracts 32 bits
            a, b = self.writes[-1]
            self.writes[-1] = a, b[:2] + (s[1][4] >> 16).to_bytes(2, "little")
            self.poke(*self.writes[-1])
        return self.state()

    def deliver(self, vector, s, eip):
        """Real mode: APM vol. 2, 8.6. Raises Fault without a change. Returns the state at the handler."""
        base, limit = self.uc.reg_read(ux.UC_X86_REG_IDTR)[1:3]
        if 4 * vector + 3 > limit:
            raise Fault(13)
        v = bytes(self.uc.mem_read(base + 4 * vector, 4))
        sp, ss = s[1][4] & 0xFFFF, s[3][2] << 4
        pushes = [(sp - 2 * k - 2 & 0xFFFF, w) for k, w in enumerate((s[2] & 0xFFFF, s[3][1], eip & 0xFFFF))]
        if any(a == 0xFFFF for a, w in pushes):
            raise Fault(12)
        for a, w in pushes:
            self.poke(ss + a, w.to_bytes(2, "little"))
            self.log.append((len(self.states), ss + a, w.to_bytes(2, "little")))
        regs = list(s[1])
        regs[4] = regs[4] & 0xFFFF0000 | sp - 6 & 0xFFFF
        sels = list(s[3])
        sels[1] = int.from_bytes(v[2:], "little")
        s = (int.from_bytes(v[:2], "little"), regs, s[2] & ~(IF | TF | AC | RF), sels)
        self.restore(s)
        return s

    def shifted(self, i, name, before, after):
        """O after a shift by more than 1 follows the rule for 1. A is 0."""
        o, count = i.operands[0], i.operands[-1]
        n = 8 * o.size
        c = (count.imm if count.type == cx.X86_OP_IMM else before[1][1]) & 31 if len(i.operands) > 1 else 1
        if c == 0:
            return after
        r = int.from_bytes(self.writes[-1][1], "little") if o.type == cx.X86_OP_MEM else self.register(i, o, after)
        high, next_, carry = r >> n - 1 & 1, r >> n - 2 & 1, after[2] & CF
        old = int.from_bytes(self.undo[0][1], "little") if o.type == cx.X86_OP_MEM else self.register(i, o, before)
        of = {"rol": high ^ carry, "rcl": high ^ carry, "shl": high ^ carry, "shld": high ^ carry, "sar": 0, "shr": old >> n - 1 & 1}.get(name, high ^ next_)
        f = after[2] & ~OF | of * OF
        if name[0] == "s":
            f &= ~AF
        self.uc.reg_write(ux.UC_X86_REG_EFLAGS, f)
        return after[0], after[1], f, after[3]

    @staticmethod
    def register(i, o, s):
        name = i.reg_name(o.reg)
        if o.size == 1:
            return s[1]["acdb".index(name[0])] >> 8 * (name[1] == "h") & 255
        return s[1][NAMES.index(name[-2:])] & (1 << 8 * o.size) - 1

    def exception(self, vector, s):
        """Starts the handler; a fault on the way counts as in APM table 8-3. None: shutdown."""
        serious = lambda v: v == 0 or 10 <= v <= 13
        self.traps.append((vector, s[0]))
        while True:
            try:
                return self.deliver(vector, s, s[0])
            except Fault as f:
                self.traps.append((f.vector, s[0]))
                if vector == 8:
                    return None
                vector = 8 if serious(vector) and serious(f.vector) else f.vector

    def run(self, p, limit):
        """States after 0, 1, 2 ... instructions."""
        uc = self.uc
        uc.mem_write(0, self.image)
        for a in p.zero:
            uc.mem_write(a << 12, bytes(4096))
        for a, b in p.memory:
            uc.mem_write(a, b)
        uc.ctl_flush_tb()
        uc.context_restore(self.clean)
        uc.reg_write(ux.UC_X86_REG_GDTR, (0, 0, 0xFFFF, 0))
        uc.reg_write(ux.UC_X86_REG_IDTR, (0, 0, 0xFFFF, 0))
        uc.reg_write(ux.UC_X86_REG_CR0, 0x10)
        now = (p.eip, [0] * 8, 2, list(p.sels))
        self.restore(now)
        self.ports, self.out, self.log, self.traps, self.elements, self.shutdown = {}, [], [], [], {}, False
        self.states, self.outs, self.names = [now], [0], []         # names: what ran, with the state in front of it
        steps = step = 0                                            # step: a trap of TF is due
        while len(self.states) <= limit and steps < 10 * limit and (now[3][1] << 4) + now[0] != p.stop:
            self.undo, self.reads_ports, name, rep = [], False, "?", False
            outs = len(self.out)
            steps += 1
            before = now
            try:
                i, name, rep = self.decode(now)
                self.names.append((len(self.states) - 1, now[0], "%s %s" % (i.mnemonic, i.op_str)))
                if name in PROTECTED or name in ("ud2", "salc"):         # SALC: A16
                    raise Fault(6)
                while True:
                    steps += 1
                    before, outs = now, len(self.out)
                    after = self.one(i, name, before)
                    if name == "lmsw" and uc.reg_read(ux.UC_X86_REG_CR0) & 1:      # a handler has changed AX: protected mode is for test_prot.py
                        raise Stop
                    soft = name in ("int", "int3", "int1", "into") and self.number is not None
                    if before[2] & TF and not soft:
                        step = 1
                        if self.number == 1:                        # Unicorn stops there, too
                            self.number = None
                    if self.number is not None and name in ("int", "int3", "int1", "into"):
                        after = self.deliver(self.number, before, before[0] + i.size)
                    elif self.number is not None:
                        raise Fault(self.number)
                    else:
                        after = self.defined(i, name, before, after)
                    if after[0] > 0xFFFF and after[0] != before[0] + i.size:        # the branch itself faults
                        raise Fault(13)
                    if name == "pushfd":                            # RF is 0 in the image (Intel 243191, PUSHFD); Unicorn stores it
                        (a, b), = self.writes
                        self.writes = [(a, (int.from_bytes(b, "little") & ~RF).to_bytes(4, "little"))]
                        self.poke(*self.writes[0])
                    self.log += [(len(self.states), a, b) for a, b in self.writes]
                    now = after
                    if steps > 10 * limit:
                        raise Stop
                    if not rep or now[0] != before[0] or now[1][1] == before[1][1]:
                        break
                    self.elements.setdefault(len(self.states) - 1, []).append((now[1], now[2] & ALL))
                    if step:
                        break
            except Stop:
                if rep:
                    self.elements[len(self.states) - 1] = None      # in the middle of a string: what follows is not known
                break
            except Fault as f:
                if self.reads_ports or (name in ("enter", "pusha", "pushal", "pushaw") and self.undo):
                    break                                           # INS; ASSUMPTION A67: it may leave words below the stack
                for a, b in reversed(self.undo):
                    self.poke(a, b)
                del self.out[outs:]
                self.forget()
                self.restore(before)
                step = 0
                now = self.exception(f.vector, before)
                if now is None:
                    self.shutdown = True
                    break
                continue
            # In the middle of a string (now[0] is still that of the string) the state counts as one of its elements
            if not (rep and step and now[0] == before[0] and now[1][1] != before[1][1]):
                self.states.append(now)
                self.outs.append(len(self.out))
            # The trap after MOV SS comes with the next instruction's (A105)
            if step and not (name in ("mov", "pop") and i.operands and i.operands[0].type == cx.X86_OP_REG and i.reg_name(i.operands[0].reg) == "ss"):
                step = 0
                self.forget()
                self.restore(now)
                now = self.exception(1, now)
                if now is None:
                    self.shutdown = True
                    break
        return self.states

    def defined(self, i, name, before, after):
        """Flags that the architecture leaves undefined: as the specification has them (A26, A73)."""
        if name == "bswap" and i.operands[0].size == 2:             # A119
            n = ("ax", "cx", "dx", "bx", "sp", "bp", "si", "di").index(i.op_str)
            x = before[1][n]
            regs = list(after[1])
            regs[n] = x & 0xFFFF0000 | x >> 24 | (x >> 16 & 255) << 8
            self.uc.reg_write(REGS[n], regs[n])
            return after[0], type(after[1])(regs), after[2], after[3]
        if name in ("bsf", "bsr"):
            keep = ALL & ~ZF
        elif name in ("bt", "bts", "btr", "btc"):
            keep = ALL & ~CF
        elif name in ("div", "idiv"):
            keep = ALL
        elif name in ("aaa", "aas", "daa", "das", "aam", "aad"):    # S, Z and P of the result; the rest 0, or C and A as defined
            ax, old = after[1][0] & 0xFFFF, before[1][0] & 0xFFFF
            r, n, f = (ax, 16, after[2] & (CF | AF)) if name in ("aaa", "aas") else (ax & 255, 8, after[2] & (CF | AF))
            if name == "aam":
                f = 0
            elif name == "aad":                                     # the flags of the addition
                x, y = old & 255, (old >> 8) * (i.operands[0].imm & 255 if i.operands else 10) & 255
                f = CF * (x + y > 255) | AF * ((x ^ y ^ r) >> 4 & 1) | OF * (((x ^ r) & (y ^ r)) >> 7)
            f |= SF * (r >> n - 1) | ZF * (r == 0) | PF * (bin(r & 255).count("1") % 2 == 0)
            after = (after[0], after[1], after[2] & ~ALL | f, after[3])
            self.uc.reg_write(ux.UC_X86_REG_EFLAGS, after[2])
            return after
        elif name in ("rol", "ror", "rcl", "rcr", "shl", "shr", "sar", "shld", "shrd"):
            return self.shifted(i, name, before, after)
        else:
            return after
        after = (after[0], after[1], after[2] & ~keep | before[2] & keep, after[3])
        self.uc.reg_write(ux.UC_X86_REG_EFLAGS, after[2])
        return after


# ---------------------------------------------------------------- programs

INTEGER = [r for r in ROWS if r[0][:2] not in ("9B", "D8", "D9", "DA", "DB", "DC", "DD", "DE", "DF") and not re.search(r"\bx?mm", r[5].lower()) and
           not re.match(r"J\w+ |CALL|RET|JMP|LOOP|HLT|INT|IRET|CPUID|INVD|WBINVD|RD|WR|SYS|RSM|MOVNT|MASKMOV|P(?!OP|USH|REFETCH)|SFENCE|FEMMS|EMMS|"
                    r"LGDT|LIDT|LMSW|MOV \S*CR|MOV \S*DR|MOV CR|MOV DR|INVLPG|POPF|CLTS|CMOV|IN |INS|OUT|SMSW|S[GI]DT", r[5]) and not re.search(r"\b[cd]r", r[5], re.I)]
VECTOR = [r for r in INTEGER if r[2] == "vector"]
STRINGS = {0xA4: "movs", 0xA6: "cmps", 0xAA: "stos", 0xAC: "lods", 0xAE: "scas"}


class Builder:
    """Pieces of a program: bytes, or (kind, number of a unit) for an address that is known later."""
    def __init__(self, rng, part):
        self.rng, self.part = rng, part
        self.old = tc.Builder(rng, 0)

    def label(self, near=6):
        rng = self.rng
        n = self.at + rng.randrange(1, near) if rng.random() < 0.85 else rng.randrange(max(0, self.at - 8), self.at + 1)
        return min(n, self.units)

    def insn(self, row):
        """With prefixes, the address mostly near a register."""
        rng = self.rng
        if rng.random() < 0.05:                         # on the direct path, but nothing else has an address that may be anywhere
            row = rng.choice([r for r in INTEGER if r[5].startswith("PREFETCH")])
        p = (b"\x66" if rng.random() < 0.35 else b"") + (b"\x67" if rng.random() < 0.15 else b"")
        if rng.random() < 0.1:
            p += bytes([rng.choice([0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65])])
        m = None
        if row[1][:2] == "mm" and rng.random() < 0.8:
            reg = rng.randrange(8) if row[1][3:6] == "xxx" else int(row[1][3:6], 2)
            m = 0x40 | reg << 3 | rng.choice([0, 1, 2, 3, 4, 5, 6, 7])
        return make(rng, row, 0x66 in p, 0x67 in p, p, m)[0]

    def reload(self):
        rng = self.rng
        r = rng.randrange(8)
        v = rng.choice([rng.choice(self.near) + rng.randrange(-32, 32), rng.getrandbits(16), rng.randrange(20), 0xFFFF - rng.randrange(8)]) & 0xFFFF
        if r == 4 and rng.random() < 0.9:
            v = rng.randrange(0x100, 0xFF00) & ~1
        if rng.random() < 0.4:                          # 32 bits, seldom with an upper half
            return b"\x66" + bytes([0xB8 + r]) + (v | (rng.getrandbits(16) << 16 if rng.random() < 0.1 else 0)).to_bytes(4, "little")
        return bytes([0xB8 + r]) + v.to_bytes(2, "little")

    def string(self):
        rng = self.rng
        op = rng.choice([0xA4, 0xA4, 0xA4, 0xA6, 0xAA, 0xAC, 0xAE]) | rng.choice([0, 1, 1])
        out = b""
        if rng.random() < 0.5:
            out += rng.choice([b"\xfc", b"\xfc", b"\xfd"])
        if rng.random() < 0.7:                          # near each other, or at an end of the segment
            a = rng.choice([rng.choice(self.near), rng.randrange(0xFFC0, 0x10000), rng.randrange(0x40)])
            out += bytes([0xBE]) + a.to_bytes(2, "little") + bytes([0xBF]) + (a + rng.choice([rng.randrange(-16, 17), rng.randrange(-300, 300)]) & 0xFFFF).to_bytes(2, "little")
        p = b"\x66" * (rng.random() < 0.3) + b"\x67" * (rng.random() < 0.1)
        if rng.random() < 0.15:
            p += bytes([rng.choice([0x26, 0x2E, 0x36, 0x3E, 0x64, 0x65])])
        if rng.random() < 0.75:
            n = rng.choice([0, 1, 2, 3, 4, 5, 6, 7, 9, 16, 33])
            out += (b"\x66\xb9" + n.to_bytes(4, "little")) if 0x67 in p else b"\xb9" + n.to_bytes(2, "little")
            p += bytes([rng.choice([0xF2, 0xF3])] if op & 0xFE in (0xA6, 0xAE) else [0xF3])
        return out + p + bytes([op])

    def port(self):
        rng = self.rng
        k = rng.random()
        p = b"\x66" * (rng.random() < 0.35)
        if k < 0.3:
            return p + bytes([rng.choice([0xE4, 0xE5, 0xE6, 0xE7]), rng.randrange(256)])
        out = b"\xba" + rng.choice([rng.getrandbits(16), rng.randrange(0x400), 0xFFF0 + rng.randrange(12)]).to_bytes(2, "little")
        if k < 0.6:
            return out + p + bytes([rng.choice([0xEC, 0xED, 0xEE, 0xEF])])
        op = rng.choice([0x6C, 0x6D, 0x6E, 0x6F])
        if rng.random() < 0.6:
            out += b"\xb9" + rng.randrange(7).to_bytes(2, "little")
            p += b"\xf3"
        return out + p + bytes([op])

    def tf(self):
        """Single step for the part of that name alone"""
        return TF if self.part == "steps" and self.rng.random() < 0.7 else 0

    def transfer(self):
        """CALL, RET, JMP, LOOP, INT, IRET with a target in the program."""
        rng = self.rng
        k, t = rng.randrange(16), self.label()
        big = rng.random() < 0.25
        o = b"\x66" if big else b""
        near = ("abs32" if big else "abs16", t)
        if k == 0:
            return [o + b"\xe8", ("rel32" if big else "rel16", t)]
        if k == 1:
            return [o + bytes([rng.choice([0xE0, 0xE1, 0xE2, 0xE3])]), ("rel8", t)]
        if k == 2:
            return [b"\xb9" + rng.choice([0, 1, 2, 3]).to_bytes(2, "little") + o + bytes([rng.choice([0xE0, 0xE1, 0xE2, 0xE3])]), ("rel8", t)]
        if k in (3, 4):
            return [o + b"\x68", near, o + (b"\xc3" if k == 3 else b"\xc2" + rng.choice([0, 2, 4, 6]).to_bytes(2, "little"))]
        if k == 5:
            return [o + b"\xe8", ("rel32" if big else "rel16", self.at + 1)]       # CALL to the next instruction
        if k == 6:
            r = rng.choice([0, 1, 2, 3, 5, 6, 7])
            return [o + bytes([0xB8 + r]), near, o + bytes([0xFF, rng.choice([0xD0, 0xE0]) + r])]
        if k == 7:
            return [o + rng.choice([b"\x9a", b"\xea"]), near, ("sel", t)]
        if k in (8, 9):                                 # PUSH selector, offset; RETF
            return [o + b"\x68", ("sel32" if big else "sel", t), o + b"\x68", near, o + (b"\xcb" if k == 8 else b"\xca" + rng.choice([0, 2, 6]).to_bytes(2, "little"))]
        if k in (10, 11):
            f = (rng.getrandbits(32) & ~TF | self.tf()) & (0xFFFFFFFF if big else 0xFFFF) & ~0x3A0000
            return [o + b"\x68" + f.to_bytes(4 if big else 2, "little"), o + b"\x68", ("sel32" if big else "sel", t), o + b"\x68", near, o + b"\xcf"]
        if k == 12:                                     # through memory
            a = rng.randrange(0x100, 0xFF00)
            m = rng.choice([0x16, 0x26])
            return [b"\xc7\x06" + a.to_bytes(2, "little"), ("abs16", t), bytes([0xFF, m]) + a.to_bytes(2, "little")]
        if k == 13:
            a = rng.randrange(0x100, 0xFF00)
            return [b"\xc7\x06" + a.to_bytes(2, "little"), ("abs16", t), b"\xc7\x06" + (a + 2).to_bytes(2, "little"), ("sel", t),
                    bytes([0xFF, rng.choice([0x1E, 0x2E])]) + a.to_bytes(2, "little")]
        return [rng.choice([b"\xcc", b"\xf1", b"\xce", b"\x70\x01\xce", b"\xcd" + bytes([rng.randrange(256)])])]

    def fault(self):
        """What raises an exception, always or often."""
        rng = self.rng
        k = rng.randrange(12)
        o = b"\x66" * (rng.random() < 0.3)
        end = 0xFFFF - rng.randrange(1)
        if k == 0:
            return b"\x31\xc9" + o + bytes([rng.choice([0xF6, 0xF7]), rng.choice([0xF1, 0xF9])])       # division by 0
        if k == 1:
            return o + bytes([rng.choice([0xF6, 0xF7]), 0xF0 | rng.randrange(16)])
        if k == 2:                                      # the last byte of a segment
            return o + bytes([rng.choice([0x8B, 0x89, 0x01, 0x03, 0x87, 0xFF]), rng.choice([0x06, 0x0E, 0x16]) & 0x0F]) + end.to_bytes(2, "little")
        if k == 3:                                      # [BP] beyond the end
            return b"\xbd\xff\xff" + o + bytes([rng.choice([0x8B, 0x89, 0x31]), 0x46 | rng.randrange(8) << 3, 0])
        if k == 4:
            return b"\xbc" + rng.choice([1, 3, 5, 0xFFFF]).to_bytes(2, "little") + o + rng.choice([b"\x50", b"\x58", b"\x9c", b"\x60", b"\x61", b"\xcc", b"\x0e", b"\xc3",
                                                                                          b"\xe8\x00\x00", b"\xc8\x04\x00\x00", b"\xcb", b"\xcf", b"\x1f"])
        if k == 5:
            return rng.choice([b"\x0f\x0b", b"\x63\xc0", b"\x0f\x00\xc0", b"\x0f\x02\xc1", b"\x8e\xc8", b"\x8c\xf0", b"\xc5\xc0", b"\x8d\xc0", b"\x62\xc1", b"\x0f\xc7\xc8",
                               b"\x0f\x20\xc8", b"\xff\xd8", b"\xfe\xd0", b"\xff\xe8", b"\x0f\x01\xd0", b"\x0f\x01\xf8", b"\xc6\xc8\x00", b"\x8f\xc8", b"\x0f\xba\xc0\x00"])
        if k == 6:                                      # a large address
            return b"\x66" + bytes([0xB8 + 3]) + rng.choice([0x10000, 0xFFFF, 0xFFFFFFFF, 0x80000000]).to_bytes(4, "little") + o + b"\x67" + bytes([rng.choice([0x8B, 0x89, 0x11]), 0x03])
        if k == 7:                                      # BOUND
            a = rng.randrange(0x100, 0xFF00)
            r = rng.randrange(4)
            return b"\xc7\x06" + a.to_bytes(2, "little") + rng.randrange(-9, 3).to_bytes(2, "little", signed=True) + b"\xc7\x06" + (a + 2).to_bytes(2, "little") + \
                rng.randrange(-2, 9).to_bytes(2, "little", signed=True) + bytes([0xB8 + r]) + rng.randrange(-9, 9).to_bytes(2, "little", signed=True) + bytes([0x62, 6 | r << 3]) + a.to_bytes(2, "little")
        if k == 8:                                      # strings over the end
            up = rng.random() < 0.7
            n = rng.randrange(1, 20)
            a, b = [(0xFFFF - rng.randrange(24)) if up else rng.randrange(24) for _ in range(2)]
            if rng.random() < 0.5:
                b = rng.choice(self.near) & 0xFFFF
            if rng.random() < 0.3:
                a, b = b, a
            return (b"\xfc" if up else b"\xfd") + b"\xbe" + a.to_bytes(2, "little") + b"\xbf" + b.to_bytes(2, "little") + b"\xb9" + n.to_bytes(2, "little") + \
                rng.choice([b"", b"", b"\x36"]) + o + bytes([rng.choice([0xF3, 0xF3, 0xF2])]) + bytes([rng.choice([0xA4, 0xA5, 0xA5, 0xA6, 0xA7, 0xAA, 0xAB, 0xAE, 0xAF])])
        if k == 9:
            return bytes([0xCD, rng.choice([0, 5, 6, 8, 12, 13, 14])])
        if k == 10:                                     # LOCK where it is not allowed
            return rng.choice([b"\xf0\x01\xc0", b"\xf0\x90", b"\xf0\x8b\x07", b"\xf0\x87\xc1"])
        return b"\x31\xc0" + bytes([rng.choice([0xD4, 0xD5]), 0])                                      # AAM, AAD with 0

    def segment(self):
        rng = self.rng
        s = rng.choice([0, 0, 2, 3, 3, 4, 5])
        v = rng.choice(self.pool)
        k = rng.random()
        r = rng.choice([0, 1, 2, 3, 6, 7])
        if k < 0.5:
            return bytes([0xB8 + r]) + v.to_bytes(2, "little") + bytes([0x8E, 0xC0 | s << 3 | r])
        a = rng.randrange(0x100, 0xFF00)
        if k < 0.75:
            return b"\x68" + v.to_bytes(2, "little") + {0: b"\x07", 2: b"\x17", 3: b"\x1f", 4: b"\x0f\xa1", 5: b"\x0f\xa9"}[s]
        return b"\xc7\x06" + (a + 2).to_bytes(2, "little") + v.to_bytes(2, "little") + {0: b"\xc4", 2: b"\x0f\xb2", 3: b"\xc5", 4: b"\x0f\xb4", 5: b"\x0f\xb5"}[s] + \
            bytes([6 | r << 3]) + a.to_bytes(2, "little")

    def system(self):
        rng = self.rng
        r = rng.choice([0, 1, 2, 3, 5, 6, 7])
        k = rng.randrange(9)
        a = rng.randrange(0x100, 0xFF00).to_bytes(2, "little")
        if k == 0:
            return b"\x66\x68" + (rng.getrandbits(32) & 0x244CD7 | self.tf()).to_bytes(4, "little") + b"\x66\x9d"
        if k == 1:
            return b"\x68" + (rng.getrandbits(16) & ~TF | self.tf()).to_bytes(2, "little") + b"\x9d"
        if k == 2:
            return b"\x0f\x20" + bytes([0xC0 | rng.choice([0, 2, 3]) << 3 | r])
        if k == 3:                                      # MOV CR2, CR3 and back
            n = rng.choice([2, 3])
            return b"\x0f\x22" + bytes([0xC0 | n << 3 | r]) + b"\x0f\x20" + bytes([0xC0 | n << 3 | rng.choice([0, 1, 2])])
        if k == 4:                                      # LMSW with MP, EM, TS
            return bytes([0xB8 + r]) + (rng.randrange(8) << 1).to_bytes(2, "little") + b"\x0f\x01" + bytes([0xF0 | r]) + b"\x0f\x01" + bytes([0xE0 | rng.choice([0, 1])]) + b"\x0f\x06"
        if k == 5:
            return b"\x0f\x01" + bytes([rng.choice([0x06, 0x0E])]) + a                                  # SGDT, SIDT
        if k == 6:
            return b"\x0f\x01" + bytes([rng.choice([0xE0 | r, 0x3E, 0x26])]) + a if rng.random() < 0 else b"\x0f\x01\x3e" + a       # INVLPG
        if k == 7:                                      # LGDT, SGDT
            return b"\x0f\x01\x16" + a + b"\x0f\x01\x06" + a
        return rng.choice([b"\xfa", b"\xfb", b"\xfc", b"\xfd", b"\x9c", b"\x9f", b"\x9e"])

    def unit(self):
        rng = self.rng
        w = {"mixed": (30, 12, 25, 6, 3, 10, 3, 4, 3), "vector": (8, 14, 70, 2, 0, 4, 1, 2, 1), "strings": (8, 6, 6, 60, 0, 3, 3, 6, 1),
             "faults": (10, 10, 15, 5, 1, 8, 30, 5, 2), "ports": (10, 8, 8, 6, 50, 3, 1, 3, 1), "steps": (20, 8, 18, 10, 4, 14, 3, 8, 15)}[self.part]
        k = rng.choices(range(9), w)[0]
        if k == 0:
            while True:
                u = self.old.unit()
                if isinstance(u, bytes):
                    return u
        if k == 2:
            row = rng.choice(VECTOR)
            b = self.insn(row)
            if (b[0] == 0xF0) or "mem" not in row[5] or rng.random() > 0.1 or not re.match(r"XADD|CMPXCHG|XCHG|BT[SRC]", row[5]):
                return b
            return b"\xf0" + b
        if k == 5 and rng.random() < 0.3:               # a branch that can be predicted
            return [bytes([0x70 + rng.randrange(16)]), ("rel8", self.label())]
        return [None, self.reload, None, self.string, self.port, self.transfer, self.fault, self.segment, self.system][k]()


WIDTH = {"rel8": 1, "rel16": 2, "rel32": 4, "abs16": 2, "abs32": 4, "sel": 2, "sel32": 4}


def program(rng, part):
    b = Builder(rng, part)
    # Selectors: areas of 64 Kbytes without overlap, some of them more than once, and any others
    slots = [0x1000 + 0x1011 * i + rng.randrange(0x10) for i in range(13)]
    rng.shuffle(slots)
    cs = slots[0]
    b.pool = slots[1:4] + [rng.randrange(0x1000, 0xE000)]
    sels = [rng.choice(b.pool), cs, rng.choice(b.pool), rng.choice(b.pool), rng.choice(b.pool), rng.choice(b.pool)]
    b.near = [rng.randrange(0x40, 0xFFC0) for _ in range(2)]
    b.units = rng.randrange(20, 90)
    start = b"".join(bytes([0xB8 + r]) + ((rng.randrange(0x200, 0xFF00) & ~1) if r == 4 else rng.choice(b.near) + rng.randrange(-32, 32)).to_bytes(2, "little")
                     for r in rng.sample(range(8), 8))
    units = [[start]]
    # Handlers that go on with the program, and handlers that return
    for h in range(8):
        b.at = b.units
        if h < 4:
            body = [b"\xb8" + sels[2].to_bytes(2, "little") + b"\x8e\xd0\xbc" + (rng.randrange(0x200, 0xFF00) & ~1).to_bytes(2, "little")] if rng.random() < 0.9 else [b""]
            t = rng.randrange(1, b.units + 1)
            body += [b"\x50" * rng.randrange(3), b"\xea", ("abs16", t), ("sel", t)]
        else:
            body = [rng.choice([b"", b"\x40", b"\x50\x58", b"\xb8\x34\x12", b"\x55\x89\xe5\x8b\x46\x02\x5d", b"\xfb\xfc"]), b"\xcf"]
        units.append(body)
    handlers, units = units[1:], units[:1]
    for b.at in range(1, b.units + 1):
        u = b.unit()
        units.append(u if isinstance(u, list) else [u])
    units[-1].append(b"\x0f\x0b")
    units += handlers
    size = lambda x: len(x) if isinstance(x, bytes) else WIDTH[x[0]]
    at = [0]
    for u in units:
        at.append(at[-1] + sum(map(size, u)))
    eip = rng.randrange(0x40, 0xFFF0 - at[-1]) if rng.random() < 0.96 or part == "ports" else 0x10000 - rng.randrange(20, at[-1])
    p = tl.Program(1 & 0 | REAL | rng.choice([0, 0, tl.SLOW]) | (tl.CALM if rng.random() < 0.7 else 0) | rng.choice([0, 1, 2, 3]) << 8, eip, rng.randrange(1 << 30))
    code = b""
    for u in units:
        for x in u:
            if isinstance(x, bytes):
                code += x
                continue
            kind, t = x
            n = WIDTH[kind]
            goal = at[t]
            if kind.startswith("rel"):
                end = len(code) + n
                off = goal - end
                if not -1 << 8 * n - 1 <= off < 1 << 8 * n - 1:
                    off, goal = 0, end
                if rng.random() < 0.5:
                    p.pred[(cs << 4) + eip + end - 1] = eip + goal & 0xFFFF
                code += off.to_bytes(n, "little", signed=True)
            elif kind.startswith("abs"):
                code += (eip + goal & 0xFFFF).to_bytes(n, "little")
            else:
                code += cs.to_bytes(n, "little")
    if rng.random() < 0.3:                              # any prediction behind any instruction
        for _ in range(6):
            p.pred[(cs << 4) + eip + rng.randrange(len(code))] = eip + at[rng.randrange(len(units))] & 0xFFFF
    p.sels, p.bases = sels, [s << 4 for s in sels]
    vectors = [rng.randrange(4) if v in (0, 5, 6, 7, 8, 12, 13) else rng.randrange(4, 8) if rng.random() < 0.9 else rng.randrange(8) for v in range(256)]
    if part == "steps":
        vectors[1] = rng.randrange(4, 8)
    where = [eip + at[b.units + 1 + h] & 0xFFFF for h in range(8)]
    p.memory = [(0, b"".join(where[h].to_bytes(2, "little") + cs.to_bytes(2, "little") for h in vectors)), ((cs << 4) + eip, code)]
    return p


# ---------------------------------------------------------------- comparison

def codes():
    """exc_t to vector."""
    import pathlib
    text = (pathlib.Path(__file__).resolve().parent.parent / "src/k7_pkg.sv").read_text()
    names = re.findall(r"X_\w+", re.sub(r"//.*", "", re.search(r"typedef enum logic \[4:0\] \{([^}]*)\} exc_t", text).group(1)))
    v = {"X_UD": 6, "X_NM": 7, "X_LONG": 13, "X_LIMIT": 13, "X_PAGE": 14, "X_DPAGE": 14, "X_GP": 13, "X_SS": 12, "X_DE": 0, "X_BR": 5, "X_AC": 17,
         "X_GPS": 13, "X_SSS": 12, "X_NPS": 11, "X_TS": 10, "X_DB": 1}
    return {i: v[n] for i, n in enumerate(names) if n in v}


def compare(p, o, r):
    """Raises AssertionError. o: copy of what the oracle found; r: what the simulator printed."""
    table = codes()
    ids = lambda n: "\n" + "\n".join("%5d %04x:%04x %-28s %s f %x" % (k, o.states[k][3][1], e, t, " ".join("%x" % v for v in o.states[k][1]), o.states[k][2])
                                    for k, e, t in o.names if n - 8 <= k <= n + 1)
    assert r.error is None, "%s%s" % (r.error, ids(r.states[-1][0] if r.states else 0))
    last, part, end = 0, 0, False
    lines = iter([x for x in r.lines if x[0] in "RSr"])
    for x in lines:
        if x[0] == "r":
            have = (list(x[1:9]), tc.flags_of(x[9]))
            assert last >= len(o.states) - 1 or o.elements.get(last, []) is None or have in o.elements.get(last, []), "state between two elements %s, not in %s%s" % (
                have, o.elements.get(last), ids(last + 1))
            part += 1
            continue
        s = next(lines)
        assert s[0] == "S"
        n, eip, regs = x[1], x[2], list(x[3:11])
        if n >= len(o.states):
            end = True
            break
        flags = tc.flags_of(x[11]) | s[7] & ~RF | (DF if s[8] == FULL else 0)
        want = o.states[n]
        assert s[8] in (1, FULL) and (s[7] >> 10 & 1) == (s[8] == FULL), "DF" + ids(n)
        assert (eip, regs, list(s[1:7])) == (want[0], want[1], want[3]), "after %d instructions: %x %s %s\nexpected %x %s %s%s" % (
            n, eip, ["%x" % v for v in regs], ["%x" % v for v in s[1:7]], want[0], ["%x" % v for v in want[1]], ["%x" % v for v in want[3]], ids(n))
        assert flags == want[2], "after %d instructions: flags %x, expected %x%s" % (n, flags, want[2], ids(n))
        last = n
    traps = [(table[e], a) for e, a, *_ in r.traps]
    done = len(o.states) - 1
    k = min(len(traps), len(o.traps))
    assert traps[:k] == o.traps[:k] and (k == len(o.traps) or last < done or not o.shutdown), "exceptions %s, expected %s%s" % (traps, o.traps, ids(last + 1))
    assert end or last >= min(p.count, done), "only %d of %d instructions, exceptions %s, expected %s%s" % (last, done, traps, o.traps, ids(last + 1))
    if o.shutdown and p.count > done:
        assert any(x[0] == "Z" for x in r.lines), "no shutdown" + ids(last)
    # Writes: for each byte the values in their order
    want, need = {}, {}
    for n, a, b in o.log:
        for i, v in enumerate(b):
            want.setdefault(a + i, []).append(v)
            if n <= last:
                need[a + i] = len(want[a + i])
    have, outs = {}, []
    for a, be, d, *_ in r.writes:
        if a >> 17 == PORTS >> 17:
            continue
        for i in range(8):
            if be >> i & 1:
                have.setdefault(a + i, []).append(d >> 8 * i & 255)
    for a, n in need.items():
        x = have.get(a, [])
        k = min(len(x), len(want[a]))
        assert len(x) >= n and x[:k] == want[a][:k], "byte %x: written %s, expected %s (%d)%s" % (a, x, want[a], n, ids(last))
    if done > last + 90 or o.shutdown:
        for a, x in have.items():
            assert x == want.get(a, [])[:len(x)], "byte %x: written %s, expected %s%s" % (a, x, want.get(a), ids(last))
    for kind, a, be, *d in (x for x in r.lines if x[0] == "u"):
        if a >> 17 == PORTS >> 17:
            outs += [(a + i & 0x1FFFF, d[0] >> 8 * i & 255) for i in range(8) if be >> i & 1]
    k = min(len(outs), len(o.out))
    assert k >= o.outs[last] and outs[:k] == o.out[:k], "ports %s, expected %s%s" % (outs, o.out, ids(last))
    return last, len(traps), part


class Found:
    pass


STORM = 262144                                  # SMI# and STPCLK# at random: no program may see them
STORMS = [0, 0]                                 # how often they came


def simulate(programs):
    p = subprocess.run([SIM], input="".join(p.text() for p in programs), capture_output=True, text=True)
    out, r = [], tl.Run()
    r.lines = []
    for line in p.stdout.splitlines():
        kind, *w = line.split()
        if kind == "!":
            r.error = r.error or line
            continue
        w = tuple(int(x) if x.lstrip("-").isdigit() else x for x in w)
        if kind == ".":
            r.clocks, r.seen = w[0], w[1]
            out.append(r)
            r = tl.Run()
            r.lines = []
        else:
            r.lines.append((kind,) + w)
            if kind == "E":
                r.traps.append(w)
            elif kind == "W":
                r.writes.append(w)
            elif kind == "G":
                STORMS[0] += w[0]
                STORMS[1] += w[1]
    assert p.returncode == 0 and len(out) == len(programs), "simulator stopped in program %d: %s" % (len(out), p.stderr[-300:])
    return out


def programs(rng, part, count):
    oracle = Oracle()
    while count:
        p = program(rng, part)
        states = oracle.run(p, 400)
        if len(states) < 25:
            continue
        n = len(states) - 1
        p.count = 100000 if oracle.shutdown else n - 100 if n > 200 else n
        o = Found()
        for x in "states elements names traps log out outs shutdown".split():
            setattr(o, x, getattr(oracle, x))
        if count % 5 == 1:
            p.flags |= STORM
        yield p, o
        count -= 1


SEEN = {}


# What each part has to have run, from 400 programs on: without it "PASS" would say nothing about these instructions
REQUIRED = {
    "vector": """aaa aad aam aas bound bsf bsr bt btc btr bts call cld cmpsb cmpsd cmpsw cmpxchg cmpxchg8b daa das div enter idiv imul int
        int3 into iret iretd jcxz jecxz lahf lcall lds leave les lfs lgs ljmp lodsb lodsd lodsw loop loope loopne lss movsb movsd movsw mul
        popal popaw pushaw pushf pushfd rcl rcr ret retf sahf scasb scasd scasw prefetch prefetchw prefetchnta sgdt shld shrd std sti stosb stosd stosw ud2 xadd xchg xlatb""",
    "strings": """rep_movsb rep_movsd rep_movsw rep_stosb rep_stosd rep_stosw rep_lodsb rep_lodsd rep_lodsw repe_cmpsb repe_cmpsd repe_cmpsw
        repne_cmpsb repne_cmpsd repne_cmpsw repe_scasb repe_scasd repe_scasw repne_scasb repne_scasd repne_scasw""",
    "steps": "rep_movsb rep_stosw pushf popf popfd iret iretd int3 int mov pop in out ret retf ljmp",
    "ports": "in out insb insw insd outsb outsw outsd rep_insb rep_insw rep_insd rep_outsb rep_outsw rep_outsd",
}


def part_(rng, count, name):
    found = list(programs(rng, name, count))
    instructions = traps = parts = clocks = 0
    used = {}
    for k, ((p, o), r) in enumerate(zip(found, simulate([p for p, o in found]))):
        try:
            a, b, c = compare(p, o, r)
        except AssertionError as e:
            raise AssertionError("program %d of %s: %s" % (k, name, e)) from None
        instructions += a
        traps += b
        parts += c
        clocks += r.clocks
        for n, _, t in o.names:
            if n < a:
                used[t.split()[0] if t.split()[0] not in ("rep", "repne", "repe", "lock") else " ".join(t.split()[:2])] = 1
    missing = set([x.replace("_", " ") for x in REQUIRED.get(name, "").split()]) - set(used)
    assert count < 400 or not missing, "never run: %s" % sorted(missing)
    print("PASS: %s, %d programs, %d instructions, %d kinds, %d exceptions, %d parts of strings, %.2f clocks per instruction, %d SMI#, %d STPCLK#" % (
        name, count, instructions, len(used), traps, parts, clocks / instructions, *STORMS))
    assert count < 400 or min(STORMS) >= count // 20, "the pins did nothing"
    return used


# ---------------------------------------------------------------- directed

CODE, DATA, STK = 0x2000, 0x3100, 0x4200


def directed(code, *, sp=0x1000, eip=0x500, memory=(), handler=b"\xf4", vectors={}, ds=DATA):
    """Code in real mode; each exception has its own handler, which ends in INT 3Fh ... UD2 of its number: `n * 16` in segment 2800h."""
    p = tl.Program(REAL | tl.CALM, eip, 1)
    p.sels = [DATA, CODE, STK, ds, DATA, DATA]
    p.bases = [s << 4 for s in p.sels]
    table = b"".join(vectors.get(v, (v * 16, 0x2800))[0].to_bytes(2, "little") + vectors.get(v, (v * 16, 0x2800))[1].to_bytes(2, "little") for v in range(256))
    p.memory = [(0, table), (0x28000, b"".join(b"\xbd" + v.to_bytes(2, "little") + b"\xeb\xfe" + b"\x90" * 11 for v in range(256)))]
    p.memory += [((CODE << 4) + eip, b"\xbc" + sp.to_bytes(2, "little") + code + b"\xbd\xaa\xaa\xeb\xfe")] + list(memory)
    return p


def w16(*v):
    return b"".join((x & 0xFFFF).to_bytes(2, "little") for x in v)


def scenarios():
    """(name, program, exceptions as (vector, offset behind the start), last BP). BP: number of the handler; AAAAh: the end of the code;
    None: shutdown. All from APM volume 2, 8.2 and 8.6, and volume 3."""
    D, R = DATA << 4, 3                                         # R: the code begins 3 bytes behind EIP
    yield "last byte of DS", directed(b"\xa0\xff\xff"), [], 0xAAAA
    yield "word over the end of DS", directed(b"\x90\xa1\xff\xff"), [(13, R + 1)], 13
    yield "word over the end of SS", directed(b"\xbd\xff\xff\x8b\x46\x00"), [(12, R + 3)], 12
    yield "store over the end", directed(b"\x66\xa3\xfd\xff"), [(13, R)], 13
    yield "PUSH at SP 1", directed(b"\x50", sp=1), [(12, R)] * 2 + [(12, R)], None
    yield "PUSH at SP 0 wraps", directed(b"\x50\xa1\x00\x00", sp=0), [], 0xAAAA
    # MOV ESP,12340000h; ENTER with a 32-bit operand, level 1; POP EAX; CMP EAX,1234FFFCh; JE over UD2
    yield "ENTER at SP 0 keeps the upper half", directed(bytes.fromhex("66bc00003412 66c8000001 6658 663dfcff3412 7402 0f0b")), [], 0xAAAA
    yield "POP at SP FFFFh", directed(b"\x58", sp=0xFFFF), [(12, R)], 12
    yield "POPA over the end", directed(b"\x61", sp=0xFFF1), [(12, R)], 12
    yield "PUSHA at SP 7", directed(b"\x60", sp=7), [(12, R)], 12
    yield "INT behind the IDT limit", directed(b"\x0f\x01\x1e\x00\x01\xcd\x40", memory=[(D + 0x100, w16(0xFF, 0, 0))]), [(13, R + 5)], 13
    yield "no IDT", directed(b"\x0f\x01\x1e\x00\x01\xcd\x40", memory=[(D + 0x100, w16(0, 0, 0))]), [(13, R + 5)] * 3, None
    yield "double fault", directed(b"\x0f\x01\x1e\x00\x01\x0f\x0b", memory=[(D + 0x100, w16(0x33, 0, 0))]), [(6, R + 5)], 6
    yield "#GP without a handler", directed(b"\x0f\x01\x1e\x00\x01\xa1\xff\xff", memory=[(D + 0x100, w16(0x33, 0, 0))]), [(13, R + 5), (13, R + 5)], 8
    yield "IDT at another place", directed(b"\x0f\x01\x1e\x00\x01\xcd\x02", memory=[(D + 0x100, w16(0x3FF, 0x8000, 3)), (0x38008, w16(0x210, 0x2800))]), [], 0x21
    yield "end of the code segment", directed(b"\xe9\xf0\xfb", memory=[((CODE << 4) + 0xF6, b"\xe9\x04\xff"), ((CODE << 4) + 0xFFFD, b"\x90\x90\x90")], eip=0x500), [(13, 0x10000 - 0x500)], 13
    yield "instruction over the end of CS", directed(b"\xe9\xf0\xfb", memory=[((CODE << 4) + 0xF6, b"\xe9\x04\xff"), ((CODE << 4) + 0xFFFD, b"\x90\xb8\x00")], eip=0x500), [(13, 0xFFFE - 0x500)], 13
    yield "near jump wraps", directed(b"\xe9\xfa\xfa", eip=0x500, memory=[(CODE << 4, b"\xe9\x03\x05")]), [], 0xAAAA
    yield "32-bit jump behind the end", directed(b"\x66\xb8\x00\x00\x01\x00\x66\xff\xe0"), [(13, R + 6)], 13
    yield "far jump", directed(b"\xea\x50\x05\x00\x28"), [], 0x55
    yield "far CALL and RETF", directed(b"\x9a\x00\x01\x00\x30\xa1\xfe\x0f", memory=[(0x30100, b"\x40\xcb")]), [], 0xAAAA
    yield "TS", directed(b"\xb8\x08\x00\x0f\x01\xf0\xd9\xc0"), [(7, R + 6)], 7
    yield "EM and MMX", directed(b"\xb8\x04\x00\x0f\x01\xf0\x0f\x77"), [(6, R + 6)], 6
    yield "CLTS", directed(b"\xb8\x08\x00\x0f\x01\xf0\x0f\x06\x0f\x01\xe0\xa9\x08\x00\x74\x02\x0f\x0b"), [], 0xAAAA
    yield "SGDT after LGDT, 16 bits", directed(b"\x0f\x01\x16\x00\x01\x0f\x01\x06\x10\x01\x66\x81\x3e\x12\x01\x78\x56\x34\x00\x74\x02\x0f\x0b",
                                                memory=[(D + 0x100, w16(0x1234, 0x5678, 0x9934))]), [], 0xAAAA
    yield "SGDT after LGDT, 32 bits", directed(b"\x66\x0f\x01\x16\x00\x01\x0f\x01\x06\x10\x01\x66\x81\x3e\x12\x01\x78\x56\x34\x99\x74\x02\x0f\x0b",
                                                memory=[(D + 0x100, w16(0x1234, 0x5678, 0x9934))]), [], 0xAAAA      # A75
    for n, c in (("LOCK MOV", b"\xf0\x89\x07"), ("LOCK ADD register", b"\xf0\x01\xc0"), ("LEA register", b"\x8d\xc0"), ("LDS register", b"\xc5\xc0"), ("BOUND register", b"\x62\xc0"),
                 ("CALL far register", b"\xff\xd8"), ("CMPXCHG8B register", b"\x0f\xc7\xc8"), ("MOV CS", b"\x8e\xc8"), ("MOV segment 6", b"\x8c\xf0"),
                 ("MOV CR1", b"\x0f\x20\xc8"), ("ARPL", b"\x63\xc0"), ("SLDT", b"\x0f\x00\xc0"), ("VERR", b"\x0f\x00\xe0"), ("LAR", b"\x0f\x02\xc0"),
                 ("INVLPG register", b"\x0f\x01\xf8"), ("SGDT register", b"\x0f\x01\xc0"), ("PUSH /7", b"\xff\xf8"), ("SALC", b"\xd6")):
        yield "#UD " + n, directed(b"\x90" + c), [(6, R + 1)], 6
    yield "TEST by /1", directed(b"\xb0\x81\xf6\xc8\x7e\x74\x02\x0f\x0b"), [], 0xAAAA                         # A16
    yield "DR6 and DR7", directed(b"\x66\x31\xc0\x0f\x23\xf8\x0f\x21\xfb\x66\x81\xfb\x00\x04\x00\x00\x75\x0f\x66\x48\x0f\x23\xf0\x0f\x21\xf3\x66\x81\xfb\xff\xef\xff\xff\x74\x02\x0f\x0b"), [], 0xAAAA
    yield "far pointer over the end", directed(b"\xc4\x06\xfe\xff"), [(13, R)], 13
    yield "CMPXCHG8B over the end", directed(b"\x0f\xc7\x0e\xfc\xff"), [(13, R)], 13
    yield "SGDT over the end", directed(b"\x0f\x01\x06\xfe\xff"), [(13, R)], 13
    yield "DIV: quotient too large", directed(b"\xb8\x00\x02\xb1\x02\xf6\xf1"), [(0, R + 5)], 0
    yield "DIV: the largest quotient", directed(b"\xb8\xff\x01\xb1\x02\xf6\xf1\x3d\xff\x01\x74\x02\x0f\x0b"), [], 0xAAAA
    yield "IDIV: -128", directed(b"\xb8\x00\xff\xb1\x02\xf6\xf9\x3d\x80\x00\x74\x02\x0f\x0b"), [], 0xAAAA
    yield "IDIV: 128", directed(b"\xb8\x00\x01\xb1\x02\xf6\xf9"), [(0, R + 5)], 0
    yield "AAM 0", directed(b"\xd4\x00"), [(0, R)], 0
    yield "BOUND", directed(b"\xb8\x05\x00\x62\x06\x00\x01\x40\x62\x06\x00\x01", memory=[(D + 0x100, w16(-3, 5))]), [(5, R + 8)], 5
    yield "INTO", directed(b"\xb0\x7f\x04\x01\xce"), [], 4
    yield "INTO without O", directed(b"\x30\xc0\xce"), [], 0xAAAA
    yield "POPF and IOPL", directed(b"\x66\x68\x02\x70\x24\x00\x66\x9d\x66\x9c\x66\x58\x66\x3d\x02\x70\x24\x00\x74\x02\x0f\x0b"), [], 0xAAAA
    yield "POPF without V8086", directed(b"\x66\x68\x02\x00\x1a\x00\x66\x9d\x66\x9c\x66\x58\x66\x3d\x02\x00\x00\x00\x74\x02\x0f\x0b"), [], 0xAAAA
    yield "INS reads no port before a limit", directed(b"\xba\x34\x12\xbf\xff\xff\x6d", ds=DATA), [(13, R + 6)], 13
    yield "REP INSB to the end", directed(b"\xba\x34\x12\xbf\xfd\xff\xb9\x05\x00\xf3\x6c", ds=DATA), [], 0xAAAA            # DI wraps
    yield "REP INSW over the end", directed(b"\xba\x34\x12\xbf\xfb\xff\xb9\x05\x00\xf3\x6d", ds=DATA), [(13, R + 9)], 13
    yield "REP MOVSD over the end", directed(b"\xbe\x00\x10\xbf\xe5\xff\xb9\x20\x00\x66\xf3\xa5"), [(13, R + 9)], 13
    yield "REP MOVSW onto itself", directed(b"\xbe\x00\x10\xbf\x02\x10\xb9\x20\x00\xf3\xa5\xa1\x40\x10\x3b\x06\x00\x10\x74\x02\x0f\x0b"), [], 0xAAAA
    yield "DAS with a borrow of 6", directed(b"\xb0\x09\x04\x09\xb0\x03\x2f\x73\x04\x3c\xfd\x74\x02\x0f\x0b"), [], 0xAAAA
    far = [(D + 0x1000, bytes(0x2A5) + b"\x5a")]              # counts that need more than 8 and more than 16 bits
    yield "REPNE SCASB of 678 bytes", directed(b"\xb0\x5a\xbf\x00\x10\xb9\x01\x04\xf2\xae\x81\xff\xa6\x12\x75\x06\x81\xf9\x5b\x01\x74\x02\x0f\x0b", memory=far), [], 0xAAAA
    yield "REPNE SCASB with ECX 20001h", directed(b"\xb0\x5a\x66\xbf\x00\x10\x00\x00\x66\xb9\x01\x00\x02\x00\x67\xf2\xae\x81\xff\xa6\x12\x75\x09"
        b"\x66\x81\xf9\x5b\xfd\x01\x00\x74\x02\x0f\x0b", memory=far), [], 0xAAAA
    yield "PREFETCH behind the limit", directed(b"\x0f\x0d\x0e\xff\xff\x67\x0f\x18\x05\x45\x23\x01\x00\x66\xbb\xff\xff\xff\xff\x67\x36\x0f\x18\x0b\x90"), [], 0xAAAA
    yield "REP with CX 0 and a bad address", directed(b"\xbf\xff\xff\x31\xc9\xf3\xab"), [], 0xAAAA
    yield "code changed by STOS", directed(b"\x06\x0e\x07\xb8\x0f\x0b\xbf\x12\x05\xfc\xab\x07\x90\x90\x90\x90"), [(6, 0x12)], 6
    yield "code changed by REP MOVSB", directed(b"\x0e\x07\xbe\x00\x10\xbf\x14\x05\xb9\x02\x00\xf3\xa4\x90\x90\x90\x90\x90", memory=[(D + 0x1000, b"\x0f\x0b")]), [(6, 0x14)], 6


def test_rules(rng, count):
    """Scenarios with results written down here. The model has to agree as far as it goes: it does not know some undefined opcodes and INS."""
    oracle, found = Oracle(), []
    for name, p, traps, last in scenarios():
        oracle.run(p, 60)
        p.count = 100000 if last is None else 60
        o = Found()
        for x in "states elements names traps log out outs shutdown".split():
            setattr(o, x, getattr(oracle, x))
        want = [(v, p.eip + a) for v, a in traps]
        if name in ("SGDT after LGDT, 32 bits", "DR6 and DR7"):         # ASSUMPTION A75: Unicorn stores 24 bits. It does not know bit 12 of DR6
            del o.states[2:], o.names[2:]
            o.traps = []
            o.log = []
        elif len(o.states) > 60:
            assert o.traps == want and o.states[-1][1][5] == last, "%s: the model has %s and BP %x" % (name, o.traps, o.states[-1][1][5])
        else:
            assert o.shutdown == (last is None) and o.traps[:1] == want[:len(o.traps[:1])], "%s: the model has %s" % (name, o.traps)
        found.append((name, p, o, want, last))
    known = codes()
    for (name, p, o, want, last), r in zip(found, simulate([x[1] for x in found])):
        try:
            compare(p, o, r)
        except AssertionError as e:
            raise AssertionError("%s: %s" % (name, e)) from None
        traps, stop = [(known[e], a) for e, a, *_ in r.traps], any(x[0] == "Z" for x in r.lines)
        end = [x for x in r.lines if x[0] == "R"][-1][8]
        assert traps == want and stop == (last is None) and (stop or end == last), "%s: %s, BP %x, shutdown %d; expected %s, %s" % (name, traps, end, stop, want, last)
    print("PASS: rules, %d scenarios" % len(found))


def test_speed(rng, count):
    """Clocks of repeated strings from the decoder to the next instruction. OPT table 1: 15 + 4/3 c, 25 + 4/3 c with DF; 14 + c, 24 + c; 15 + 2 c; 15 + 5/2 c;
    16 + 10/3 c; 11 without a repetition. Ours may be faster (A69). Long MOVS: 3/2 per element."""
    imm = lambda v: v.to_bytes(4, "little")
    programs, keys = [], []
    for name, op, extra, each in (("MOVS", b"\xf3\xa5", 0, 3 / 2), ("STOS", b"\xf3\xab", 0, 1), ("LODS", b"\xf3\xad", 0, 2), ("SCAS", b"\xf2\xaf", 1, 5 / 2), ("CMPS", b"\xf3\xa7", 0, 10 / 3)):
        for df in (0, 1):
            for c in (0, 1, 2, 3, 24, 72, 150):
                up = 0x800 * df
                body = (b"\xfd" if df else b"\xfc") + b"\xb9" + imm(c) + b"\xbe" + imm(0x10000 + up) + b"\xbf" + imm(0x12000 + up) + b"\xb8" + imm(extra)
                body += b"\x90" * (60 + (-len(body) - 5) % 16)
                code = body + op + b"\x90" * 300
                code += b"\x4c\x0f\x85" + (-(len(code) + 7) & FULL).to_bytes(4, "little")
                p = tl.Program(tl.M32 | tl.TRACE | tl.CALM, 0x40000, 1)
                p.memory = [(0x40000, b"\xbc\x02\0\0\0" + code + tl.UD)]
                p.zero = list(range(0x30))
                p.pred = {0x40004 + len(code): 0x40005}
                programs.append(p)
                keys.append((name, df, c, each, 0x40005 + len(body)))
    tl.SIM = SIM
    result = {}
    for (name, df, c, each, at), r in zip(keys, tl.simulate(programs)):
        assert r.error is None, r.error
        d = [(e[1], e[3]) for e in r.events if e[0] == "D"]
        before = max(x for x, a in d if a == at - 1)                    # the second time round: from the caches
        clocks = max(x for x, a in d if a == at + 2) - min(x for x, a in d if a == at and x >= before)
        limit = 11 if c == 0 else 16 + 10 * (df and name in ("MOVS", "STOS")) + each * c * (4 / 3 if df and name == "MOVS" else 1)
        assert 0 < clocks <= limit + 1, "%s, DF %d, %d elements: %d clocks, more than %.1f" % (name, df, c, clocks, limit)
        result[name, df, c] = clocks
    slope = {n: (result[n, 0, 150] - result[n, 0, 72]) / 78 for n in ("MOVS", "STOS", "LODS", "SCAS", "CMPS")}
    print("PASS: speed, %d repetitions, clocks per element: %s" % (len(keys), ", ".join("%s %.2f" % x for x in slope.items())))


def show(seed, name, number):
    """One program, with all events."""
    found = list(programs(random.Random("%d %s" % (seed, name)), name, number + 1))
    p, o = found[number]
    p.flags |= tl.TRACE
    text = p.text()
    for x in o.names:
        print("# %d %x %s" % x)
    print("# %s\n# %s" % (o.traps, [(n, "%x" % a, b.hex()) for n, a, b in o.log]))
    print(text)
    print(subprocess.run([SIM], input=text, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True).stdout)


def main():
    seed, count = int(sys.argv[2]), int(sys.argv[3])
    if sys.argv[4:5] == ["show"]:
        return show(seed, sys.argv[5], int(sys.argv[6]))
    for name in sys.argv[4:] or "rules speed mixed vector strings faults ports steps".split():
        rng = random.Random("%d %s" % (seed, name))
        {"rules": test_rules, "speed": test_speed}[name](rng, count) if name in ("rules", "speed") else part_(rng, count, name)


if __name__ == "__main__":
    main()
