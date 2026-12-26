#!/usr/bin/env python3
"""Tests for the address unit, from the reference model gdp_address.py.

gen_address_vectors.py FILE SEED OPERATIONS OBJECT_ENTRIES TABLE_ENTRIES

Each line C is one operation with its expected result; the lines A behind it are the bus
accesses that it must make, in order, with the data that the memory returns. Descriptors
change in memory with and without a flush, so an entry used too long or too briefly shows
up as a wrong access. Fails if a fault or an event of the lists below never happened.
"""
import collections
import random
import sys

import gdp_address as adr
import gdp_space as space

OPS = {n: i for i, n in enumerate(["form", "get", "put", "select", "resolve", "load", "store", "copied", "flush",
                                   "clear", "base", "level", "slot level", "entry", "move"])}
SIZES, BUS_LENGTH = [1, 2, 4, 8, 10], {1: 0, 2: 1, 4: 2, 6: 3, 8: 4, 10: 5}
PARTS = ["DP", "AP", "SLOT", "ICT"]
A, W = adr.ENVIRONMENT, 0x4000
CODES = {adr.AD_INVALID, adr.OD_INVALID, adr.ODD_BASE, adr.ODD_OFFSET, adr.BUS_ERROR,
         0x005F, 0x004E, 0x0057, 0x004C, 0x405F, 0xC041, 0x8040, 0x008D, 0x008F, 0x008E, 0x308E,
         A | 0x80, A | 0xA0, A | 0xC0, W | A | 0x80, W | A | 0xA0, W | A | 0xE0, 0x3080, 0x7080, 0x00AF, 0x00AD,
         0xB080, 0xF080, 0xB0A0, 0xB0C0, 0xF0E0, 0x008C, 0x408C, 0x0087, 0x0085, 0x0088, 0x3087, 0x3085, 0x3088,
         adr.STACK | 0x80, W | adr.STACK | 0x80}
EVENTS = {"table hit", "table miss", "object hit", "object miss", "table marked", "accessed set", "altered set",
          "refinement", "stale object", "stale table", "read-modify-write", "nothing formed", "base object", "use as code", "use as stack",
          "level of a base object", "length of a refinement", "descriptor as an object", "register copied", "no object copied"}


class Memory:
    def __init__(self):
        self.bytes = {}

    def get(self, address, size):
        return sum(self.bytes.get(a, a * 0x9E3779B1 >> 13 & 0xFF) << 8 * k
                   for k, a in enumerate(range(address, address + size)))

    def put(self, address, value, size):
        for k in range(size):
            self.bytes[address + k] = value >> 8 * k & 0xFF


class Generator:
    def __init__(self, seed, objects, tables):
        self.rng, self.entries = random.Random(seed), (objects, tables)
        self.lines, self.codes, self.seen, self.count = [], collections.Counter(), collections.Counter(), 0

    def new_space(self):
        rng = self.rng
        self.memory = Memory()
        self.directory = rng.choice([8, 8 * rng.randrange(1, 1 << 12)])
        low = 0x10000 + 8 * rng.randrange(1 << 20)
        self.space = space.Space(rng, self.memory, self.directory, low, low + 0x4000, low + 0x20000,
                                 faulty=rng.randrange(3) > 0)
        # Tables that no access may pass
        good = space.pack("storage_descriptor", entry_type=3, od_valid=1, dp_valid=1, allocated=1, dp_length=0xFFFF,
                          base_address=low, system_type=1)
        for d, bad in ((9, good ^ 1), (10, good ^ rng.choice([4, 8, 16])), (11, good ^ 1 << rng.randrange(64, 69)),
                       (12, good ^ 2 << 69), (13, good & ~(0xFFFFFF << 8) | (1 << 24) - rng.choice([40, 44]) << 8)):
            self.memory.put(self.directory + 16 * d, bad, 16)
        old = getattr(self, "unit", None)
        self.unit = u = adr.Unit(self.memory, Memory(), *self.entries)
        if old:                                        # the registers outlive the change of the memory
            u.s, u.slot, u.operands, u.objects, u.tables = old.s, old.slot, old.operands, old.objects, old.tables
        u.changed = set()
        self.emit("flush", mode=3)
        self.emit("base", reg=7, ad=self.directory, disp=14 * 16 - 1 - rng.choice([0, 0, 1, 15]))
        if rng.randrange(8) == 0:                      # a directory at the end of the memory
            self.emit("base", reg=7, ad=(1 << 24) - 8 * rng.randrange(1, 12), disp=14 * 16 - 1)
            for _ in range(4):
                self.emit("resolve", reg=8, ad=space.ad(rng.randrange(14), rng.randrange(24)))
            self.emit("base", reg=7, ad=self.directory, disp=14 * 16 - 1)
        with_access = [k for k in self.space.valid if self.space.kind[k][1][1] >= 32]
        for reg in (0, 1, 2, 3, 4, 5, 6):
            if with_access and (reg < 4 or rng.randrange(4)):
                self.emit("resolve", reg=reg, ad=space.ad(*rng.choice(with_access), space.rights(rng)))
        for reg in range(4):
            o = u.s[reg]
            if o and o.access_length and o.access >= o.access_length and o.access < 1 << 24:
                self.fill = [self.space.any_ad() for _ in range(6)]
                for n in range(o.access_length // 4):
                    ad = rng.choice(self.fill) if rng.randrange(3) else self.space.any_ad()
                    if rng.randrange(40) == 0:
                        ad = space.ad(rng.randrange(9, 14), rng.randrange(8))
                    self.memory.put(o.access - 4 * n - 4, ad, 4)

    def emit(self, op, reg=0, operand=0, part=0, size=4, mode=0, half=0, change=0, test=0, kind=0, base=0, ict=0,
             selector=None, disp=0, ad=0, data=0):
        """Run one operation in the model and write it down. Returns True if it did not fault."""
        rng, u = self.rng, self.unit
        if selector is None:
            selector = rng.getrandbits(16)
        u.log, u.events, u.accesses = [], set(), 0
        u.fail_at = rng.randrange(1, 8) if rng.randrange(60) == 0 and op not in ("store", "put") else None
        where, result, fault = (selector, disp), 0, (0, 0, 0)
        try:
            if op == "form":
                key = self.key(selector)
                stale = u.objects.find_only(key) if key else None
                result = u.form(operand, selector, disp, size, mode != 0, mode != 1)
                if stale and key in u.changed:
                    u.events.add("stale object")
            elif op == "get":
                result = u.get(operand, half, where)
            elif op == "put":
                u.put(operand, data, half, where)
            elif op == "select":
                result = u.select(selector, bool(change))
            elif op == "resolve":
                u.resolve(reg, ad, kind if test else None, bool(base), bool(ict), selector, disp)
                if base:
                    u.events.add("base object")
            elif op in ("load", "store"):
                use = [None, "code", "stack"][mode] if part == 0 else None
                result = u.part(reg, PARTS[part], disp, size, op == "store", data, half, selector, use)
                if use:
                    u.events.add("use as " + use)
            elif op == "copied":
                u.copied(ad)
            elif op == "flush":
                u.flush(mode & 1, mode & 2)
            elif op == "clear":
                u.s[reg] = None
            elif op == "base":
                u.set_base(reg, ad & 0xFFFFFF, disp + 1)
            elif op == "level":
                if u.s[reg] is None:
                    raise adr.Fault(adr.AD_INVALID, *where)
                result = [u.s[reg].level, u.s[reg].base_level, u.s[reg].data_length][part]
                if part and u.s[reg].refined and result != u.s[reg].level:
                    u.events.add("level of a base object" if part == 1 else "length of a refinement")
            elif op == "entry":
                u.entry(reg, ad)
                u.events.add("descriptor as an object")
            elif op == "move":
                u.move(reg, disp)
                u.events.add("register copied" if u.s[reg] else "no object copied")
            elif op == "slot level":
                result = u.slot[2]
        except adr.Fault as f:
            fault = (1, f.code, f.selector << 16 | f.displacement)
            self.codes[f.code] += 1
        if op in ("store", "put"):
            result = 0
        if op in ("get", "put") and not u.log:
            u.events.add("nothing formed")
        if half and not fault[0]:
            u.events.add("read-modify-write")
        lengths = [u.s[r].data_length if u.s[r] else 0 for r in (0, 6)]
        self.seen.update(u.events)
        self.count += 1
        self.lines.append("C %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x %x" % (
            OPS[op], reg, operand, part, SIZES.index(size), mode, half, change, test, kind, base, ict, selector, disp,
            ad, data, *fault, result or 0, len(u.log), *lengths))
        for other, write, h, address, length, modifier, value, error in u.log:
            self.lines.append("A %x %x %x %x %x %x %x %x" % (other, write, int(h > 0), address, BUS_LENGTH[length],
                                                             modifier, value, error))
        return not fault[0]

    def key(self, selector):
        """Object of the descriptor that a selector names, if there is one."""
        o = self.unit.s[selector & 3]
        at = o.access - 4 * (selector >> 2) - 4 if o else -1
        if at < 0 or at >= 1 << 24:
            return None
        ad = self.memory.get(at, 4)
        return (ad >> 20, ad >> 4 & 0xFFF)

    def selector(self):
        rng = self.rng
        env = rng.choice([0, 0, 1, 2, 3])
        o = self.unit.s[env]
        n = o.access_length // 4 if o else 8
        return rng.randrange(max(n, 1) + (rng.randrange(8) == 0)) << 2 | env if rng.randrange(50) else rng.getrandbits(16)

    def across(self, data, room, size, disp):
        """Often: a displacement with only the first bytes below the end of the address space."""
        end = (1 << 24) - data
        if size > 1 and room >= end + size - 1 and end >= size and self.rng.randrange(2):
            return end - self.rng.randrange(1, size)
        return disp

    def change_memory(self):
        """Software changes a descriptor. It does not always flush the caches."""
        rng, s = self.rng, self.space
        if rng.randrange(6) == 0:                      # a table moves: copy it
            d = rng.choice(space.TABLES)
            at = self.directory + 16 * d
            old = self.memory.get(at, 16)
            base = old >> 8 & 0xFFFFFF
            to = s.end + 16 * space.ENTRIES * rng.randrange(1, 8)
            for k in range(space.ENTRIES):
                self.memory.put(to + 16 * k, self.memory.get(base + 16 * rng.randrange(space.ENTRIES), 16), 16)
            self.memory.put(at, old & ~(0xFFFFFF << 8) & ~0xC0 | to << 8 | rng.getrandbits(2) << 6, 16)
            if self.unit.tables.find_only(d):
                self.seen["stale table"] += 1
        else:
            key = rng.choice(list(s.kind))
            cached = [k for k, _ in self.unit.objects.items if k in s.kind]
            if cached and rng.randrange(3):
                key = rng.choice(cached)
            at = (self.memory.get(self.directory + 16 * key[0], 16) >> 8 & 0xFFFFFF) + 16 * key[1]
            self.memory.put(at, s.word[rng.choice(list(s.kind))] & ~0xC0 | rng.getrandbits(2) << 6, 16)
            self.unit.changed.add(key)
        if rng.randrange(3) == 0:
            mode = rng.choice([1, 2, 3, 3])
            self.emit("flush", mode=mode)
            if mode & 1:
                self.unit.changed.clear()

    def step(self):
        rng, u = self.rng, self.unit
        k = rng.randrange(100)
        size = rng.choice(SIZES)
        data = rng.getrandbits(80)
        if k < 45:                                     # a data operand
            n, mode, selector = rng.randrange(4), rng.choice([0, 0, 1, 2]), self.selector()
            key = self.key(selector)
            info = self.space.kind.get(key, (0, None))[1] if key else None
            room = info[0] if info else 8
            disp = rng.choice([0, rng.randrange(max(room - size + 1, 1)), max(room - size, 0), max(room - size + 1, 0),
                               rng.getrandbits(16)])
            word = self.space.word.get(key, 0)
            if word & 3 == 3:
                disp = self.across((word >> 8) & 0xFFFFFF, room, size, disp)
            if self.emit("form", operand=n, size=size, mode=mode, selector=selector, disp=disp):
                if mode == 2 and self.emit("get", operand=n, half=1):
                    self.emit("put", operand=n, data=data, half=1)
                elif mode == 0:
                    self.emit("get", operand=n)
                elif mode == 1:
                    self.emit("put", operand=n, data=data)
        elif k < 60:
            change = rng.getrandbits(1)
            if self.emit("select", selector=self.selector(), change=change):
                self.emit("slot level")
                half = rng.getrandbits(1)
                if self.emit("load", part=2, half=half, disp=rng.getrandbits(16)) and half:
                    self.emit("store", part=2, half=1, data=data)
                elif rng.getrandbits(1):
                    self.emit("store", part=2, data=data)
            else:                                      # a fault leaves no slot
                self.emit("load", part=2, disp=rng.getrandbits(16))
        elif k < 72:
            reg = rng.choice([8, 9, 10, 11, 12, 13, 14, 15, rng.randrange(1, 7)])
            ad = self.space.any_ad() if rng.randrange(8) else space.ad(rng.randrange(9, 15), rng.randrange(8))
            ict = int(rng.randrange(5) == 0)
            if ict and rng.randrange(4):
                k = [x for x, v in self.space.kind.items() if "interconnect" in v[0]]
                ad = space.ad(*rng.choice(k), space.rights(rng)) if k else ad
            word = self.space.word.get((ad >> 20, ad >> 4 & 0xFFF), 0)
            self.emit("resolve", reg=reg, ad=ad, test=int(rng.randrange(3) == 0), base=int(rng.randrange(4) == 0),
                      ict=ict, kind=word >> 64 & 31 if rng.randrange(5) else rng.randrange(32), disp=rng.getrandbits(16))
            for part in range(3):
                self.emit("level", reg=reg, part=part)
            if rng.randrange(3) == 0:                  # the copy keeps its own marks
                self.emit("move", reg=rng.randrange(8, 16), disp=rng.randrange(16))
            if rng.randrange(3) == 0:                  # the descriptor itself
                reg = rng.randrange(8, 16)
                if self.emit("entry", reg=reg, ad=ad, selector=0):  # as the execution unit does
                    self.emit("load", reg=reg, size=8, disp=rng.choice([0, 8]))
                    self.emit(rng.choice(["load", "store"]), reg=reg, size=4, disp=rng.choice([4, 12, 13]),
                              data=self.unit.memory.get(self.unit.s[reg].data + 4, 4))
        elif k < 90:                                   # through a register
            reg = rng.choice([r for r in range(16) if u.s[r] and r != 7] or [8]) if rng.randrange(20) else rng.randrange(16)
            o = u.s[reg]
            part = 3 if o and o.interconnect and rng.randrange(16) else rng.choice([0, 0, 0, 0, 1, 1, 1, 1, 3])
            room = 0 if o is None else o.access_length // 4 if part == 1 else o.data_length
            size = 4 if part == 1 else 2 if part == 3 else size
            top = room - (1 if part == 1 else size)
            disp = rng.choice([0, rng.randrange(max(top + 1, 1)), max(top, 0), max(top + 1, 0), rng.getrandbits(16)])
            if part == 3 and rng.randrange(8):
                disp &= 0xFFFE
            if part == 0 and o:
                disp = self.across(o.data, room, size, disp)
            if part == 3 and o and o.data + room > 1 << 24 and rng.randrange(2):
                disp = (1 << 24) - o.data              # inside the object, beyond the address space
            write, half = rng.getrandbits(1), rng.getrandbits(1)
            use = rng.choice([0, 0, 1, 2])
            if half and size in (2, 4):
                if self.emit("load", reg=reg, part=part, size=size, disp=disp, half=1, mode=use):
                    self.emit("store", reg=reg, part=part, size=size, disp=disp, data=data, half=1, mode=use)
            else:
                self.emit("store" if write else "load", reg=reg, part=part, size=size, disp=disp, data=data, mode=use)
        elif k < 93:
            self.emit("copied", ad=self.space.any_ad())
        elif k < 98:
            self.change_memory()
        elif k == 98:
            n = rng.randrange(4)
            half = 0 if rng.randrange(2) else 1
            o = u.operands[n]
            if not (half and o and o[2]):              # never leave the memory locked
                self.emit("get", operand=n, half=half)
        else:
            reg = rng.randrange(1, 16)
            if reg > 3 and reg != 7 or reg <= 3 and rng.randrange(8) == 0:
                self.emit("clear", reg=reg)


def find_only(cache, key):
    """As Cache.find, without making the entry the newest."""
    return next((v for k, v in cache.items if k == key), None)


adr.Cache.find_only = find_only


def main():
    path, seed, count, objects, tables = sys.argv[1], *map(int, sys.argv[2:6])
    g = Generator(seed, objects, tables)
    while g.count < count:
        g.new_space()
        for _ in range(150):
            g.step()
    with open(path, "w") as f:
        f.write("\n".join(g.lines) + "\n")
    print(f"{g.count} operations, {sum(line[0] == 'A' for line in g.lines)} accesses, {len(g.codes)} fault codes")
    missing = [f"{c:04x}" for c in CODES if not g.codes[c]] + [e for e in EVENTS if not g.seen[e]]
    print("  " + ", ".join(f"{k:04x}: {v}" for k, v in sorted(g.codes.items())))
    print("  " + ", ".join(f"{k}: {v}" for k, v in sorted(g.seen.items())))
    if missing:
        print("NEVER HAPPENED:", *missing)
    return bool(missing)


if __name__ == "__main__":
    sys.exit(main())
