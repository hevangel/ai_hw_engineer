"""Memory types as AMD's optimization guide (22007J, appendix E) prints them. The tests of the type registers and of the
memory system compare with this; it has nothing from the RTL."""

NAMES = {0: "UC", 1: "WC", 4: "WT", 5: "WP", 6: "WB", 7: "UC-"}
CODES = {v: k for k, v in NAMES.items()}

# Table 15: type of the PAT, type of the MTRRs: effective type. What is not there is reserved: CD (note 3)
TABLE_15 = {}
for pat, rows in {
    "UC-": {"WB": "UC-Page", "WT": "UC-Page", "WP": "UC-Page", "WC": "UC-Page", "UC": "UC-MTRR"},
    "WC": {"WB": "WC", "WT": "WC", "WP": "WC", "WC": "WC", "UC": "WC"},
    "WT": {"WB": "WT", "WT": "WT", "UC": "UC-MTRR", "WC": "CD", "WP": "CD"},
    "WP": {"WB": "WP", "WP": "WP", "UC": "UC-MTRR", "WC": "CD", "WT": "CD"},
    "WB": {"WB": "WB", "UC": "UC-MTRR", "WC": "WC", "WT": "WT", "WP": "WP"},
}.items():
    for mtrr, effective in rows.items():
        TABLE_15[pat, mtrr] = effective

# Table 16: RdMem, WrMem: {type: output}. The last group is for devices (ASSUMPTION A41). With forceCD all are CD
SAME = {t: t for t in ("UC", "CD", "WC", "WT", "WP", "WB")}
TABLE_16 = {
    (1, 1): SAME,
    (1, 0): {**SAME, "WT": "CD", "WB": "CD"},
    (0, 1): {**SAME, "WT": "CD", "WP": "CD", "WB": "CD"},
    (0, 0): {**SAME, "WB": "WT"},
}


def effective(pat, mtrr, rd, wr, off):
    """UC for UC-MTRR, CD for UC-Page: the difference is if the caches are probed (notes 1 and 2 of table 15)."""
    t = TABLE_15.get((pat if pat != "UC" else "UC-", mtrr), "CD")
    t = {"UC-MTRR": "UC", "UC-Page": "CD"}.get(t, t)
    return "CD" if off else TABLE_16[rd, wr][t]


def fixed():
    """Table 17: register: first address, size of each of its eight ranges."""
    out = {0x250: (0, 0x10000), 0x258: (0x80000, 0x4000), 0x259: (0xA0000, 0x4000)}
    for i in range(8):
        out[0x268 + i] = (0xC0000 + 0x8000 * i, 0x1000)
    return out


FIXED = fixed()
RESET_PAT = 0x0007040600070406


class Registers:
    def __init__(self):
        self.r = {a: 0 for a in [*range(0x200, 0x210), *FIXED, 0x2FF, 0xC0010010, 0xC001001A]}
        self.r[0x277] = RESET_PAT

    @staticmethod
    def bytes(d):
        return [d >> 8 * i & 255 for i in range(8)]

    def refused(self, a, d):
        """#GP: reserved bits and undefined types."""
        legal = {0, 1, 4, 5, 6}
        if a in range(0x200, 0x210):
            return bool(d >> 36) or (bool(d & 0x7FF) if a & 1 else bool(d & 0xF00) or d & 255 not in legal)
        if a in FIXED:
            return any(b & ~0x18 not in legal for b in self.bytes(d))
        if a == 0x2FF:
            return bool(d & ~0xCFF) or d & 255 not in legal
        if a == 0x277:
            return any(b not in legal | {7} for b in self.bytes(d))
        if a == 0xC0010010:
            return bool(d & ~(7 << 18))
        if a == 0xC001001A:
            return bool(d & ~0xFFF800000)
        return True

    def write(self, a, d):
        if self.refused(a, d):
            return False
        if a in FIXED and not self.r[0xC0010010] >> 19 & 1:        # bits 4 and 3 are hidden
            d = d & 0x0707070707070707 | self.r[a] & 0x1818181818181818
        self.r[a] = d
        return True

    def read(self, a):
        if a == 0xFE:
            return 0x508
        d = self.r[a]
        return d & 0x0707070707070707 if a in FIXED and not self.r[0xC0010010] >> 19 & 1 else d

    def mtrr(self, x):
        """Type, RdMem, WrMem of an address."""
        r = self.r
        sys, on = r[0xC0010010], r[0x2FF] >> 11 & 1
        rd = wr = int(x < 0xA0000 if x < 0x100000 else bool(sys >> 20 & 1 and x < r[0xC001001A]))
        if on and r[0x2FF] >> 10 & 1 and x < 0x100000:
            a, (first, size) = next((a, v) for a, v in FIXED.items() if v[0] <= x < v[0] + 8 * v[1])
            b = self.bytes(r[a])[(x - first) // size]
            if sys >> 18 & 1:
                rd, wr = b >> 4 & 1, b >> 3 & 1
            return NAMES[b & 7], rd, wr
        if not on:
            return "UC", rd, wr
        hits = set()
        for i in range(8):
            base, mask = r[0x200 + 2 * i], r[0x201 + 2 * i]
            if mask >> 11 & 1 and x & mask & 0xFFFFFF000 == base & mask & 0xFFFFFF000:
                hits.add(NAMES[base & 255])
        if not hits:
            t = NAMES[r[0x2FF] & 255]
        elif len(hits) == 1:
            t = hits.pop()
        else:
            t = "WT" if hits == {"WT", "WB"} else "UC"
        return t, rd, wr

    def page(self, x, index, off=False, flat=False):
        """What the TLB has to hold: type, RdMem, WrMem. `index`: PAT, PCD, PWT."""
        t, rd, wr = self.mtrr(x)
        return effective("WB" if flat else NAMES[self.bytes(self.r[0x277])[index]], t, rd, wr, off), rd, wr

    def border(self, x, size):
        """Does a range begin or end inside the large page?"""
        first = x & -size
        if first < 0x100000:
            return True
        for i in range(8):
            base, mask = self.r[0x200 + 2 * i], self.r[0x201 + 2 * i]
            if mask >> 11 & 1:
                n = sum(y & mask & 0xFFFFFF000 == base & mask & 0xFFFFFF000 for y in range(first, first + size, 4096))
                if 0 < n < size >> 12:
                    return True
        return False


def commands(a, be):
    """Table 10: a line's write buffer with these valid bytes (64 bits). Commands: name, address, mask."""
    full = lambda i, n: be >> i * n & (1 << n) - 1 == (1 << n) - 1
    none = lambda i, n: be >> i * n & (1 << n) - 1 == 0
    if all(full(i, 8) or none(i, 8) for i in range(8)):                         # rule 1
        return [("QWs", a, sum(full(i, 8) << i for i in range(8)))]
    if all(full(i, 4) or none(i, 4) for i in range(16)):                        # rule 2
        masks = [sum(full(i + 8 * h, 4) << i for i in range(8)) for h in range(2)]
        return [("LWs", a + 32 * h, m) for h, m in enumerate(masks) if m]
    out = []                                                                    # rule 3
    for i in range(8):
        b = be >> 8 * i & 255
        if b == 255:
            out.append(("QWs", a, 1 << i))
        elif b in (15, 240):
            out.append(("LWs", a + (32 if i > 3 else 0), 1 << (2 * (i & 3) + (b == 240))))
        elif b:
            out.append(("Bytes", a + 8 * i, b))
    return out
