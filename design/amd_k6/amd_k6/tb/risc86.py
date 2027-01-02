"""Interpreter of the integer RISC86 operations.

It knows the operation formats (US 5,926,642 and src/k6_pkg.sv) but nothing
about x86 instructions.
"""
SIZE = {0: 1, 1: 2, 2: 4}
MASK = {1: 0xFF, 2: 0xFFFF, 4: 0xFFFFFFFF}
CF, PF, AF, ZF, SF, OF = 1, 4, 0x10, 0x40, 0x80, 0x800
EZF, ECF = 1 << 32, 1 << 33


class Op:
    def __init__(self, text):
        op, val = (int(x, 16) for x in text.split(":"))
        self.val, self.raw = val, op
        f = lambda hi, lo: op >> lo & ((1 << (hi - lo + 1)) - 1)
        top = f(37, 36)
        self.kind = {0: "reg", 1: "mem", 3: "limm"}.get(top) or ("spec" if f(35, 35) else "fp")
        if self.kind == "reg":
            self.type, self.ext, self.r1, self.dsz = f(35, 30), f(29, 26), f(25, 25), f(23, 22)
            self.dst, self.src1, self.li, self.ss, self.i = f(21, 17), f(16, 12), f(10, 10), f(9, 9), f(8, 8)
            self.src2 = f(7, 0)
        elif self.kind == "mem":
            self.type, self.isf, self.seg, self.asz, self.dsz = f(35, 32), f(31, 30), f(29, 26), f(25, 24), f(23, 22)
            self.data, self.base, self.index = f(21, 17), f(15, 12), f(3, 0)
        elif self.kind == "limm":
            self.dst = f(19, 16)
        elif self.kind == "spec":
            self.type, self.cc, self.dsz, self.dst = f(34, 31), f(30, 26), f(23, 22), f(21, 17)
        else:
            self.mm = f(34, 34)

    def name(self):
        """The name of the operation type in AMD's tables."""
        if self.kind == "reg":
            return "load" if self.type == 0x30 else "alux" if self.r1 else "alu"
        if self.kind == "mem":
            return {0: "load", 1: "fload", 2: "load", 3: "mload", 8: "store", 9: "fstore", 10: "store",
                    11: "mstore", 15: "lea"}[self.type]
        if self.kind == "limm":
            return "nop" if self.dst == 15 else "limm"
        if self.kind == "spec":
            return "branch" if self.type == 0 else "limm"
        return "meu" if self.mm else "float"


class Machine:
    def __init__(self, regs, flags, selectors, bases, read):
        self.r = list(regs) + [0xDEAD0000 + i for i in range(16)]
        self.flags = flags & 0x3FFFFFFFF
        self.selectors, self.bases, self.read = selectors, bases, read
        self.mem, self.undefined, self.branch = {}, 0, None
        self.ext, self.product, self.wide = 0, 0, False
        self.rem, self.quo, self.divisor = 0, 0, 1
        self.stop = 0                           # a trap or interrupt waits
        self.special, self.ip = [], None        # writes of special registers; WRIP

    def get(self, n, size):
        if n == 15 and size != 1 or n == 15:
            return 0
        if size == 1:
            n, high = (n & ~4, 1) if n & 4 else (n, 0)
            return self.r[n] >> (8 * high) & 0xFF
        return self.r[n] & MASK[size]

    def put(self, n, size, v):
        if n == 15:
            return
        if size == 1:
            n, s = (n & ~4, 8) if n & 4 else (n, 0)
            self.r[n] = self.r[n] & ~(0xFF << s) | (v & 0xFF) << s
        else:
            self.r[n] = self.r[n] & ~MASK[size] | v & MASK[size]

    def load(self, a, n):
        return sum((self.mem[a + i] if a + i in self.mem else self.read(a + i)) << (8 * i) for i in range(n))

    def cc(self, c):
        f = lambda b: bool(self.flags & b)
        idle = not self.stop
        special = {3: f(EZF) or f(ZF) == bool(c & 1), 7: not f(EZF) and idle and f(ZF) != bool(c & 1)}
        if c >> 1 in special:                   # bit 0 inverts only the zero flag
            return special[c >> 1]
        t = {4: not f(EZF) and idle, 5: not f(EZF) and idle, 6: not f(ECF) and idle,
             0: True, 1: f(ECF), 2: f(EZF), 8: f(OF), 9: f(CF), 10: f(ZF), 11: f(CF) or f(ZF), 12: f(SF), 13: f(PF),
             14: f(SF) != f(OF), 15: f(SF) != f(OF) or f(ZF)}[c >> 1]
        used = {8: OF, 14: OF, 15: OF}.get(c >> 1, 0)
        if used & self.undefined:
            return None
        return t != bool(c & 1)

    def step(self, o):
        if o.kind == "limm":
            self.put(o.dst, 4, o.val)
        elif o.kind == "spec":
            if o.type == 0:
                self.branch = self.cc(o.cc)
            else:
                self.put(o.dst, SIZE[o.dsz], o.val)
        elif o.kind == "mem":
            size, am = SIZE[o.dsz], MASK[SIZE[o.asz]]
            ea = (self.get(o.base, 4) + (self.get(o.index, 4) << o.isf) + o.val) & am
            a = self.bases[o.seg] + ea & 0xFFFFFFFF if o.type != 15 else 0
            if o.type in (0, 2):
                self.put(o.data, size, self.load(a, size))
            elif o.type == 15:
                self.put(o.data, size, ea)
            else:
                v = self.get(o.data, size)
                for i in range(size):
                    self.mem[a + i] = v >> (8 * i) & 0xFF
                if o.type == 10:
                    self.put(o.base, SIZE[o.asz], ea)
        else:
            self.reg_op(o)

    def reg_op(self, o):
        size = SIZE[o.dsz]
        bits, m = 8 * size, MASK[size]
        sign = 1 << (bits - 1)
        a = self.get(o.src1, size)
        if o.i:
            b = (o.val if o.li else (o.src2 ^ 0x80) - 0x80) & m
        else:
            b = self.get(o.src2 & 31, size)
        cin, t, new = self.flags & CF, o.type, {}
        if t in (0, 4):
            r = a + b + (cin if t == 4 else 0)
            new = {CF: r > m, AF: (a ^ b ^ r) & 16, OF: ~(a ^ b) & (a ^ r) & sign}
        elif t in (6, 10):
            r = a - b - (cin if t == 6 else 0)
            new = {CF: r < 0, AF: (a ^ b ^ r) & 16, OF: (a ^ b) & (a ^ r) & sign}
        elif t in (2, 8, 12):
            r = {2: a | b, 8: a & b, 12: a ^ b}[t]
            new = {CF: 0, OF: 0, AF: 0}
        elif t in (0x10, 0x12, 0x1A):
            n = b & 31
            if n == 0:
                self.put(o.dst, size, a)
                return
            s = a - (1 << bits) if a & sign else a
            if t == 0x10:
                r = a << n
                new = {CF: r >> bits & 1, OF: ((r >> bits) ^ (r >> (bits - 1))) & 1 if n == 1 else None}
            else:
                v = s if t == 0x1A else a
                r = v >> n
                new = {CF: v >> (n - 1) & 1, OF: (a & sign if t == 0x12 else 0) if n == 1 else None}
            new[AF] = 0
        elif t in (0x22, 0x23):
            k = 2 if o.ext & 1 else 1
            r = self.get(o.src2, k)
            if t == 0x22 and r >> (8 * k - 1):
                r -= 1 << (8 * k)
        elif t == 0x32:
            r = int.from_bytes(b.to_bytes(4, "little"), "big")
        elif t == 0x30:
            r = self.selectors[o.ext] if o.ext < 6 else 0x5EED0000 + o.ext
        elif t in (0x14, 0x16):                 # rotate through carry, bit by bit
            r, c = a, cin
            for _ in range(b & 31):
                if t == 0x14:
                    r, c = (r << 1 | c) & m, r >> (bits - 1)
                else:
                    r, c = r >> 1 | c << (bits - 1), r & 1
            if not b & 31:
                self.put(o.dst, size, a)
                return
            top = r >> (bits - 1)
            new = {CF: c, OF: (top ^ c if t == 0x14 else top ^ r >> (bits - 2) & 1), AF: 0}
        elif t in (0x1C, 0x1D, 0x1E, 0x1F):     # rotate; bit 0 clear: with the extension register
            n, r, other = b & 31, a, self.ext & m
            if not n:
                self.put(o.dst, size, a)
                return
            for i in range(n):
                if t < 0x1E:
                    c = r >> (bits - 1)
                    r = (r << 1 | (c if t & 1 else other >> (bits - 1))) & m
                    other = other << 1 & m
                else:
                    c = r & 1
                    r = r >> 1 | (c if t & 1 else other & 1) << (bits - 1)
                    other >>= 1
            top = r >> (bits - 1)
            of = {0x1C: top ^ a >> (bits - 1), 0x1D: top ^ c, 0x1E: top ^ a >> (bits - 1),
                  0x1F: top ^ r >> (bits - 2) & 1}[t]
            new = {CF: c, OF: of, AF: 0}
        elif t == 0x24:
            r = self.flags & 0x8D5 | 2
        elif t in (0x26, 0x27):
            r = b if self.cc(o.ext << 1 | t & 1) else a
        elif t in (0x28, 0x29):
            if t == 0x28:
                a, b = ((v ^ sign) - sign for v in (a, b))
            self.product = a * b
            low = self.product & m
            self.wide = self.product != ((low ^ sign) - sign if t == 0x28 else low)
            self.product &= (1 << 64) - 1
            return
        elif t in (0x2A, 0x2B):
            r = self.product >> (bits if t == 0x2A else 0)
            new = {CF: self.wide, OF: self.wide, AF: 0}
        elif t == 0x2C:
            self.dividend, self.divisor, self.size = a << bits | self.ext & m, b, bits
            if o.ss and o.ext & 8:
                self.flags = self.flags & ~(ECF | EZF) | (ECF if a >= b else 0)
            return
        elif t == 0x2D:
            return
        elif t in (0x2E, 0x2F):
            r = divmod(self.dividend, self.divisor)[0x2F - t]
        elif t == 0x33:
            self.ext = b
            return
        elif 0x34 <= t < 0x38:
            lo, hi = a & 15 > 9 or bool(self.flags & AF), a & 0xFF > 0x99 or bool(cin)
            if t < 0x36:
                k = (6 if lo else 0) + (0x60 if hi else 0)
                r = a & ~0xFF | ((a + k if t == 0x34 else a - k) & 0xFF)
                new = {CF: hi or t == 0x35 and lo and a & 0xFF < 6, AF: lo, OF: 0}
            else:
                k = 0x106 if lo else 0
                r = (a + k if t == 0x36 else a - k) & 0xFF0F
                new = {CF: lo, AF: lo, OF: 0}
        elif t == 0x3A:
            if o.ss:
                group = [CF] * (o.ext & 1) + [SF, ZF, AF, PF] * (o.ext >> 1 & 1) + [OF] * (o.ext >> 2 & 1)
                for g in group:
                    self.flags = self.flags & ~g | b & g
            else:
                self.special.append((o.ext, b))
            self.put(o.dst, size, b)
            return
        elif t == 0x3E:
            self.ip = r = b
        else:
            raise ValueError("RegOp type %x" % t)
        r &= m
        self.put(o.dst, size, r)
        if o.ss:
            if 0x34 <= t < 0x38:                # only AL counts
                m, sign = 0xFF, 0x80
            new.update({ZF: r & m == 0, SF: r & sign, PF: bin(r & 0xFF).count("1") % 2 == 0})
            groups = [CF] * (o.ext & 1) + [SF, ZF, AF, PF] * (o.ext >> 1 & 1) + [OF] * (o.ext >> 2 & 1)
            for g in groups:
                self.undefined &= ~g
                if new[g] is None:
                    self.undefined |= g
                else:
                    self.flags = self.flags & ~g | (g if new[g] else 0)
            if o.ext & 8:
                self.flags = self.flags & ~(EZF | ECF) | (EZF if r == 0 else 0) | (ECF if new[CF] else 0)
