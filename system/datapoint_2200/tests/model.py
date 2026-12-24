"""Reference model of the Version I instruction set.

Written from the Datapoint 2200 Programmer's Manual of August 1971 (chapters 2
and 3) alone. It is not derived from the RTL or from the board netlist, which
`oracle/netlist` checks separately. Undefined codes raise `Undefined`.

`run()` also gives the instruction time in 8.13 us memory words, from the
description of the recirculating memory in section 2.4: 16 us for an
instruction without a memory reference, 24 us for an untaken jump, one
revolution of 64 words for a memory reference, and for a jump the distance
round the 64-word circle to the target.
"""
A, B, C, D, E, H, L, M = range(8)
CARRY, ZERO, SIGN, PARITY = 1, 2, 4, 8
MASK = 0o17777


class Undefined(Exception):
    pass


class Model:
    def __init__(self, memory, p=0, position=0):
        self.mem = bytearray(memory)
        self.r = [0] * 7
        self.p, self.flags, self.sp, self.stack = p, 0, 0, [0] * 16
        self.depth = 0                # return addresses held; more than 15 overwrites the oldest
        self.position = position      # word at the output of the shift registers
        self.time = 0                 # memory words since the start
        self.halted = False
        self.input = lambda: 0
        self.external = lambda code, a: None

    # ---- memory as the processor sees it: a wait, then one word
    def word(self, address):
        self.time += ((address - self.position) & 63) + 1
        self.position = (address + 1) & 63

    def fetch(self):
        self.word(self.p)
        v = self.mem[self.p]
        self.p = (self.p + 1) & MASK
        return v

    @property
    def hl(self):
        return (self.r[H] << 8 | self.r[L]) & MASK

    def get(self, s):
        if s == M:
            self.word(self.hl)
            return self.mem[self.hl]
        self.time += 1
        return self.r[s]

    def result(self, v, carry):
        self.flags = ((CARRY if carry else 0) | (ZERO if v & 255 == 0 else 0) | (SIGN if v & 128 else 0)
                      | (PARITY if bin(v & 255).count('1') & 1 else 0))
        return v & 255

    def alu(self, op, v):
        a, c = self.r[A], self.flags & CARRY
        if op == 0:
            a = self.result(a + v, a + v > 255)
        elif op == 1:
            a = self.result(a + v + c, a + v + c > 255)
        elif op == 2:
            a = self.result(a - v, a < v)
        elif op == 3:
            a = self.result(a - v - c, a < v + c)
        elif op == 4:
            a = self.result(a & v, False)
        elif op == 5:
            a = self.result(a ^ v, False)
        elif op == 6:
            a = self.result(a | v, False)
        else:
            self.result(a - v, a < v)
        self.r[A] = a

    def push(self):
        self.sp = (self.sp + 1) & 15
        self.stack[self.sp] = self.p
        self.depth = min(self.depth + 1, 15)

    def pop(self):
        if not self.depth:
            raise Undefined('RETURN with an empty stack')
        self.depth -= 1
        self.p = self.stack[self.sp]
        self.sp = (self.sp - 1) & 15

    def test(self, field):
        """Condition field: 0-3 the flag is false, 4-7 the flag is true."""
        return bool(self.flags >> (field & 3) & 1) == (field >= 4)

    def step(self):
        op = self.fetch()
        x, y, z = op >> 6, op >> 3 & 7, op & 7
        if op in (0o000, 0o001, 0o377):
            self.time += 1
            self.halted = True
        elif op == 0o002:                                    # SLC
            a = self.r[A]
            self.r[A] = (a << 1 | a >> 7) & 255
            self.flags = self.flags & ~CARRY | (a >> 7)
            self.time += 1
        elif op == 0o012:                                    # SRC
            a = self.r[A]
            self.r[A] = a >> 1 | (a & 1) << 7
            self.flags = self.flags & ~CARRY | (a & 1)
            self.time += 1
        elif op == 0o007:
            self.time += 1
            self.pop()
        elif x == 0 and z == 3:
            self.time += 1
            if self.test(y):
                self.pop()
        elif x == 0 and z == 4:
            self.alu(y, self.fetch())
        elif x == 0 and z == 6 and y != 7:
            self.r[y] = self.fetch()
        elif x == 1 and (op in (0o104, 0o106) or z in (0, 2)):
            low, taken = self.fetch(), op in (0o104, 0o106) or self.test(y)
            if not taken:
                self.p = (self.p + 1) & MASK       # the third word passes before the next fetch
            else:
                high = self.fetch()
                if z in (2, 6):
                    self.push()
                self.p = (high << 8 | low) & MASK
        elif op == 0o101:
            self.r[A] = self.input()
            self.time += 1
        elif x == 1 and z & 1 and op >= 0o121 and op not in (0o141, 0o143, 0o145, 0o147, 0o165):
            self.external(op, self.r[A])
            self.time += 1
        elif x == 2:
            self.alu(y, self.get(z))
        elif x == 3:
            if y == M:
                self.word(self.hl)
                self.mem[self.hl] = self.r[z]
            else:
                self.r[y] = self.get(z)
        else:
            raise Undefined(oct(op))

    def state(self):
        return (self.p, *self.r, self.flags, self.sp)
