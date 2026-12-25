#!/usr/bin/env python3
"""Random programs with task switches and V86 mode, against QEMU.

usage: test_tasks.py SIMULATOR SEED COUNT

The programs of test_levels.py, with up to 30 more tasks: state segments of 16 and 32 bits, most
of them good and some not, reached by JMP, CALL, INT and exceptions, directly and through task
gates, and left by IRET. Tasks run at all levels and in V86 mode. IRETD enters V86 mode too, and
there the programs load segments, jump, use flags and ports, and return through interrupts.

QEMU 8.2.2 has no VME and no debug trap by bit T, and JMP to a task leaves NT as the image has it;
those have rules in test_switch.py. So have the limit of the old state segment, which it does not
check, and the way from V86 mode to a 16-bit task, where it leaves VM on. It runs a new task at level 0
until SS is loaded, whatever CS says: only tasks of level 0 with 32 bits have a bad CS, SS or LDT here.
Its IRETD enters V86 mode from any level, its interrupts leave V86 mode for level 1 and 2 too, and a
task gate with a selector of the LDT gives it exception 10. It refuses conforming code of an inner level
in a state segment, and a fault of a new task after JMP and CALL saves the EIP of that instruction. The
programs avoid all that.
"""
import struct
import sys

import test_levels
from test_levels import BUFFER, CODE, LAST, PDIR, Program, STACKS, STUBS, descriptor, gate

# 16-bit tasks: QEMU leaves the upper halves of the registers and flags as they were, the K6 has FFFFh and 0. This makes them
# equal: MOVZX for each, PUSH 0 and PUSHF of 16 bits, POPFD. With the prefix 66h in 16-bit code, and in the other the reverse
EXTEND = ["0fb7c0", "0fb7c9", "0fb7d2", "0fb7db", "0fb7e4", "0fb7ed", "0fb7f6", "0fb7ff", "666a00", "669c", "9d"]


def extend(big):
    return bytes.fromhex("".join(x if big else x[2:] if x[:2] == "66" else "66" + x for x in EXTEND))


ENTRY = 0xF100
TASKS = 0x5000                                  # 100h bytes for each state segment
VM, NT = 0x20000, 0x4000


class Tasks(Program):
    def build(self):
        r = self.r
        self.tss_limit = max(self.tss_limit, 0x67)
        self.gdt[self.tr >> 3] = descriptor(test_levels.TSS_, self.tss_limit, self.gdt[self.tr >> 3][5], 0)
        self.strict, self.slim = False, not self.wide_tss
        self.lost = []
        self.seen, self.extends = False, []     # V86 mode; where extend() lies
        self.v86, self.images, self.nested, self.vio = False, [], [], self.iopl
        ops = [self.load, self.jump, self.gated, self.gated, self.ret, self.ret, self.inter, self.inter, self.flags, self.ports, self.system,
               self.table, self.memory] + [self.switch] * 7 + [self.enter] * 5 + [self.leave] * 4
        vops = [self.vload, self.vload, self.vjump, self.vjump, self.vret, self.vret, self.vret, self.vint, self.vint, self.vint, self.flags,
                self.flags, self.vports, self.vports, self.vsystem, self.vmemory, self.switch, self.switch, self.leave, self.leave]
        for _ in range(r.randrange(1, 9)):
            r.choice(vops if self.v86 else ops)()
            if r.random() < 0.3:
                self.put(r.choice(["90", "40", "f7d8", "85c0", "f9"]))
        self.nested = self.lost + self.nested
        while self.nested:
            self.put("cd%02x" % LAST)
            self.land()
        self.strict = self.seen
        self.put("cd%02x" % LAST)
        # Some exceptions are tasks
        self.may_fail = True
        for n in (0, 6, 8, 10, 11, 12, 13, 14):
            if self.idt[n] is None and r.random() < 0.2:
                sel = self.image(STUBS + 48 * n, 0, 1, False, r.getrandbits(32) & 0x3CD5)
                self.idt[n] = gate(self.selector(sel) & ~4 if r.random() < 0.1 else sel, r.getrandbits(32), 0x85 | r.randrange(4) << 5)
        self.tables()
        struct.pack_into("<H", self.m, test_levels.TSS_ + (0x60 if self.wide_tss else 0x2A), self.lt)
        if self.wide_tss:
            struct.pack_into("<I", self.m, test_levels.TSS_ + 0x1C, PDIR)
        for k, data in enumerate(self.images):
            self.m[TASKS + 256 * k:TASKS + 256 * k + 256] = data

    # ---- Task state segments ----
    may_fail = False                            # INT and exceptions only

    def image(self, eip, level, big, v86, flags):
        """A new one; returns its selector"""
        r = self.r
        wide = v86 or r.random() < 0.7 or self.v86 or eip < CODE and self.seen
        self.seen |= v86
        if not wide and eip < CODE:             # a handler
            old, eip = eip, ENTRY + 64 * len(self.images)
            code = extend(1)
            self.extends.append((eip, eip + len(code), 1))
            self.m[eip:eip + 64] = (code + b"\xe9" + struct.pack("<i", old - eip - len(code) - 5)).ljust(64, b"\x90")
        if len(self.images) == 30:
            return self.tr
        self.narrow = not wide
        t = bytearray(r.getrandbits(8) if r.random() < 0.02 else 0 for _ in range(256))
        some = wide and not v86 and self.may_fail and r.random() < 0.4        # some fields may be bad
        seg = lambda n, b=1: self.selector(self.data[n, b]) if some and r.random() < 0.25 else self.data[n, b]
        cs = self.code[level, big]
        if r.random() < 0.1:
            cs = self.conforming[level] & ~3 | level
        ss, sp = self.data[level, 1 if wide and r.random() < 0.8 else 0], self.stack(level)
        if some and level == 0:
            cs, ss = self.selector(cs) & ~3, self.selector(ss)
        data = [r.choice([0, 0, seg(r.randrange(level, 4)), seg(level)]) for _ in range(4)]             # ES DS FS GS
        if v86:
            cs, sp = self.vseg(eip)
            eip -= cs * 16
            ss, sp = 0x1300, r.choice([0xF00, 0xF01, 0xF10])
            data = [r.choice([0, 0x1800, 0x1E00, r.getrandbits(16)]) for _ in range(4)]
            flags |= VM
        flags |= 2
        ldt = self.lt if not some or level or r.random() < 0.7 else r.choice([0, self.selector(self.lt), self.tr])
        regs = [r.getrandbits(32) for _ in range(8)]
        regs[4] = sp
        order = [data[0], cs, ss, data[1], data[2], data[3]]
        if wide:
            for n in range(3):
                struct.pack_into("<II", t, 4 + 8 * n, self.stack(n), seg(n))
            struct.pack_into("<I", t, 0x1C, PDIR)
            struct.pack_into("<II8I", t, 0x20, eip, flags, *regs)
            for i, s in enumerate(order):
                struct.pack_into("<I", t, 0x48 + 4 * i, s | r.choice([0, 0, r.getrandbits(16)]) << 16)
            struct.pack_into("<I", t, 0x60, ldt)
            struct.pack_into("<HH", t, 0x64, 0, r.choice([0x68, 0x68, 0x70, 0xE0, 0xD7]))
            for i in range(0x68, 0x100):
                t[i] = r.choice([0, 0, 0, 0, 0xFF, 1 << r.randrange(8), r.randrange(256)])
        else:
            for n in range(3):
                struct.pack_into("<HH", t, 2 + 4 * n, self.stack(n) & 0xFFFF, seg(n))
            struct.pack_into("<HH8H4HH", t, 0x0E, eip & 0xFFFF, flags & 0xFFFF, *[x & 0xFFFF for x in regs], *order[:4], ldt)
        self.images.append(t)
        limit, access = 0xFF, 0x89 if wide else 0x81
        if r.random() < 0.06:
            limit = r.choice([0x67, 0x66, 0x2B, 0x2A])
        if r.random() < 0.06:
            access ^= r.choice([2, 0x80, 0x10])
        self.gdt.append(descriptor(TASKS + 256 * (len(self.images) - 1), limit, access | r.choice([0, 3, 3]) << 5, 0))
        return 8 * (len(self.gdt) - 1)

    def selector(self, good):
        """While `strict` is on, code is of level 0"""
        s = Program.selector(self, good)
        d = (self.ldt if s & 4 else self.gdt)[s >> 3:][:1]
        return good if self.strict and d and d[0][5] & 0x78 not in (0x18, 0x10, 0) else s

    def switch(self):
        """JMP, CALL or INT to a new task, which goes on right here; what comes back from it jumps behind the IRET"""
        r = self.r
        kind = "int" if self.v86 or r.random() < 0.3 else r.choice(["call", "jmp"])
        n = next((i for i in range(0x20, LAST) if self.idt[i] is None), None) if kind == "int" else None
        if kind == "int" and n is None or len(self.gdt) > 200 or len(self.out) > 0x1800:
            return
        wide = not self.v86 and r.random() < 0.7
        self.put("90eb00")                      # else QEMU may save old arithmetic flags
        size = 2 if kind == "int" else (wide != bool(self.big)) + 1 + (4 if wide else 2) + 2
        jump = 0 if kind == "jmp" else 5 if self.big else 3
        entry = self.here() + size + jump
        level, big, v86 = r.randrange(4), r.random() < 0.7, r.random() < 0.35
        flags = r.getrandbits(32) & (0x250ED5 if r.random() < 0.3 else 0x240ED5) | r.choice([0, 0, 1, 2, 3, 3]) << 12
        if kind != "jmp" and r.random() < 0.1:
            flags |= NT
        old = self.level, self.big, self.v86, self.vio, self.slim
        self.may_fail = kind == "int"
        sel = self.image(entry, level, int(big), v86, flags)
        if kind == "int" or r.random() < 0.4:
            g = gate(self.selector(sel) & ~4 if r.random() < 0.05 else sel, r.getrandbits(32), r.choice([0x85, 0xE5, 0xE5, 0xE5, 0xE5]) ^ r.choice([0] * 20 + [0x80, 1]))
            if kind == "int":
                self.idt[n] = g
            else:
                sel = self.add(g, r.choice([0, self.level]))
        if kind == "int":
            self.put("cd%02x" % n)
        else:
            self.put(self.sized(wide), "9a" if kind == "call" else "ea", self.imm(wide, r.getrandbits(32)), self.imm(0, sel))
        if jump:
            self.put("e9", self.imm(self.big, 0))
            self.nested.append((len(self.out),) + old)
        else:
            self.lost += self.nested            # the way back is lost, but a task may get there by chance
            self.nested = []
        self.slim = self.narrow
        self.equal(big)
        self.level, self.big, self.v86, self.vio = (3, 0, True, flags >> 12 & 3) if v86 else (level, int(big), False, flags >> 12 & 3)

    def equal(self, big):
        if self.slim:
            self.extends.append((self.here(), self.here() + len(extend(big)), int(big)))
            self.put(extend(big))

    def land(self):
        at, self.level, self.big, self.v86, self.vio, self.slim = self.nested.pop()
        n = 4 if self.big else 2
        if self.slim:
            self.extends.append((CODE + at - n - 1, CODE + at, int(self.big)))
        self.out[at - n:at] = self.imm(self.big, len(self.out) - at)
        self.equal(self.big)

    def leave(self):
        """IRET with NT, back to the task before"""
        if self.nested:
            if self.v86:                        # NT means nothing there: by an interrupt to level 0
                self.vint()
                if self.v86:
                    return
            self.put("90eb00", self.r.choice(["cf", "66cf"]))
            self.land()

    # ---- V86 mode ----
    def vseg(self, a):
        """CS for the linear address, and the offset"""
        cs = (CODE >> 4) - self.r.choice([0, 0, 0, 1, 0x80, 0x400])
        return cs, a - cs * 16

    def ret(self):
        self.put("90eb00")                      # IRET with NT, see switch()
        Program.ret(self)

    def jump(self):                             # the selector may be that of a task by chance
        self.put("90eb00")
        Program.jump(self)

    def gated(self):
        self.put("90eb00")
        Program.gated(self)

    def blind(self, lines):
        """What QEMU does not check in returns, and single step, which comes in step 5d"""
        cs = 8
        for i, w in enumerate(lines):
            if w[0] == "k":
                cs = int(w[3], 16)
                if int(w[1], 16) & 0x100:
                    return True
            if w[0] == "x" and self.m[int(w[1], 16) % len(self.m):][:2].lstrip(b"\x66")[:1] == b"\xCF" and w[3] in ("20", "30") and \
                    (cs & 3 or int(w[2], 16) & 0xFF == 0x2D):
                return True                     # IRETD to V86 mode from level 1 to 3, or beyond 64 Kbytes; test_levels.py has the others
            if w[0] == "c" and lines[i - 1][0] == "k" and self.m[int(w[2], 16):][:2].lstrip(b"\x66")[:1] == b"\xCF" and \
                    cs & 3 and cs & ~3 in [s & ~3 for s in self.conforming[:cs & 3]] and not int(lines[i - 1][1], 16) & VM:
                return True                     # back to conforming code of an inner level
        return False

    def enter(self):
        """IRETD to V86 mode, from level 0"""
        r = self.r
        if self.level:
            return self.ret()
        self.seen = True
        self.put("90eb00")                      # it may be a return to another task, see switch()
        flags = r.getrandbits(32) & (0x254ED5 if r.random() < 0.3 else 0x244ED5) | VM | 2 | r.choice([0, 1, 2, 3, 3, 3]) << 12
        if r.random() < 0.05:
            flags &= ~VM
        slot = 5 if self.big else 6
        at = self.here() + 9 * slot + (1 if self.big else 2)
        cs, ip = self.vseg(at)
        for v in [r.choice([0, 0x1800, 0x1E00, r.getrandbits(16)]) | r.choice([0, r.getrandbits(16) << 16]) for _ in range(4)] + \
                [0x1300, r.choice([0xF00, 0xF01, 0x10F00]), flags, cs, ip]:
            self.push(1, v)
        self.put(self.sized(1), "cf")
        if flags & VM:
            self.level, self.big, self.v86, self.vio = 3, 0, True, flags >> 12 & 3

    def vload(self):
        r = self.r
        n, how = r.choice([0, 3, 4, 5, 2]), r.randrange(3)
        s = r.choice([0x1300, 0x1200] if n == 2 else [0, 0x1000, 0x1800, 0x1E00, r.getrandbits(16)])
        wide = r.randrange(2)
        if how == 0:
            self.put("b8", self.imm(0, s), "8e%02x" % (0xC0 | n << 3))
        elif how == 1:
            self.push(wide, s | r.getrandbits(16) << 16)
            self.put(self.sized(wide), {0: "07", 2: "17", 3: "1f", 4: "0fa1", 5: "0fa9"}[n])
        else:
            self.push(wide, s)
            self.push(wide, r.getrandbits(32))
            self.put("67", self.sized(wide), {0: "c4", 2: "0fb2", 3: "c5", 4: "0fb4", 5: "0fb5"}[n], "1c24")
        if n != 2 and r.random() < 0.5:         # read there
            self.put({0: "26", 3: "3e", 4: "64", 5: "65"}[n], "a1", self.imm(0, r.getrandbits(8)), "8c%02x" % (0xC1 | n << 3))

    def vjump(self):
        r = self.r
        call, wide = r.randrange(2), r.randrange(2)
        cs, ip = self.vseg(self.here() + (8 if wide else 5))
        self.put(self.sized(wide), "9a" if call else "ea", self.imm(wide, ip), self.imm(0, cs))

    def vret(self):
        r = self.r
        iret, wide = r.randrange(2), r.randrange(2)
        slot = 6 if wide else 3
        cs, ip = self.vseg(self.here() + (3 if iret else 2) * slot + (2 if wide else 1))
        if iret:
            self.push(wide, r.getrandbits(32) & 0x3F7ED5 | 2)
        self.push(wide, cs | r.getrandbits(16) << 16)
        self.push(wide, ip)
        self.put(self.sized(wide), "cf" if iret else "cb")

    def vint(self):
        """To level 0, if it is allowed"""
        free = [i for i in range(0x20, LAST) if self.idt[i] is None]
        if not free:
            return
        n = self.r.choice(free)
        if self.r.random() < 0.15 and self.idt[3] is None:
            n = 3
        self.level, self.strict = 0, True
        self.idt[n] = self.new_gate(True, self.here() + (1 if n == 3 else 2))
        self.strict = False
        self.put("cc" if n == 3 else "cd%02x" % n)
        if n == 3 or self.vio == 3:
            self.level, self.big = self.arrive
            self.v86 = False
        else:
            self.level = 3

    def vports(self):
        r = self.r
        w, wide = r.randrange(2), r.randrange(2)
        self.put("ba", self.imm(0, r.randrange(0x100, 0x140)))
        if r.random() < 0.7:
            self.put(self.sized(wide), r.choice(["ed" if w else "ec", "ef" if w else "ee"]))
            self.put("b80000", self.sized(1), "98" if r.randrange(2) else "33c0")
        else:
            self.put("b8", self.imm(0, BUFFER >> 4), "8ec0", "31ff", "31f6", "b9", self.imm(0, r.randrange(4)))
            self.put(self.sized(wide), r.choice(["", "f3"]), r.choice(["36" + ("6f" if w else "6e"), "6d" if w else "6c"]))

    def vsystem(self):
        self.put(self.r.choice(["0f06", "0f20c0", "0f22d8", "0f01e1", "0f01f0", "0f0117", "0f00c1", "0f00cb", "0f00d0", "0f00d8", "0f00e0", "0f02c1",
                                "0f03c1", "63c8", "f4", "0f09", "0f08", "0f20e0", "0f013f", "f00107", "ce", "0f0107"]))

    def vmemory(self):
        r = self.r
        a = STACKS + 0x8000 + r.randrange(6) * 0x1000 + r.choice([0, 0xFFC, 0xFFE, 0xFFF, 0x800])
        a = a if a < BUFFER - 32 else a - 0x40
        self.put("b8", self.imm(0, a >> 4), "8ec0", "bb", self.imm(0, a & 15), self.sized(r.randrange(2)), "26",
                 r.choice(["8b07", "8907", "0107", "ff37", "8f07", "8a07", "8707", "0fb10f", "0fc107"]))


if __name__ == "__main__":
    sys.exit(test_levels.main(Tasks, "tasks"))
