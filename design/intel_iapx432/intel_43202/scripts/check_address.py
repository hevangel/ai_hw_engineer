#!/usr/bin/env python3
"""Compare the address model (gdp_address.py) with the AdaPX emulator.

check_address.py PATH/libadapx.so [cases per process]

Each case is a move instruction with random data references of any form on a random object
space. The resulting memory, the stack pointer, the fault code and the fault's access
selector and displacement must agree. See check_adapx.py in the 43201 folder.
"""
import collections
import ctypes as C
import multiprocessing
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "..", "intel_43201", "scripts")]
import check_microcode as mc                           # noqa: E402
import gdp_address as adr                              # noqa: E402
import gdp_encoder as enc                              # noqa: E402
import gdp_image as img                                # noqa: E402
import gdp_space as space                              # noqa: E402

SIZE, POOL = 0x10000, img.DATA + 0x100                 # POOL: free double-bytes for indirect values
MOVES = {1: "MOV_C", 2: "MOV_SO", 4: "MOV_O", 8: "MOV_R", 10: "MOV_TR"}


class Case:
    """An image, its random objects and the parts of an instruction."""
    selector = img.DATA_SELECTOR                       # of the object DATA, as the program sees it now
    aims = None                                        # (selector, data length) of other objects that it sees

    def __init__(self, rng, faulty):
        self.rng, self.image = rng, img.Image(size=SIZE)
        i = self.image
        for a in range(0x4000, SIZE, 4):
            i.put(a, rng.getrandbits(32), 4)
        i.put(img.DIRECTORY + 32, img.descriptor(img.DIRECTORY, 15 * 16, 0, 1), 16)
        self.space = space.Space(rng, i, img.DIRECTORY, 0x4000, 0x8000, SIZE, faulty, huge=False)
        self.used, self.stack = 0, []
        for k in range(16, 32):                        # slots of environment 0
            i.slot(img.CONTEXT, k, self.space.any_ad())
        with_access = [k for k in self.space.valid if self.space.kind[k][1][1] >= 32]
        self.objects = {}
        for env in (1, 2, 3):
            if with_access and (not faulty or rng.randrange(12)):
                k = rng.choice(with_access)
                i.slot(img.CONTEXT, 4 + env, space.ad(*k, space.rights(rng)))
            else:
                i.slot(img.CONTEXT, 4 + env, rng.choice([0, self.space.any_ad()]))
        for k in with_access:                          # access parts hold descriptors
            o = adr.Unit(i)
            o.set_base(7, img.DIRECTORY, 15 * 16)
            o.resolve(8, space.ad(*k))
            for n in range(o.s[8].access_length // 4):
                i.put(o.s[8].access - 4 * n - 4, self.space.any_ad(), 4)

    def pool(self, value):
        """Put a value into the object DATA; returns its place."""
        self.used += 2
        self.image.put(POOL + self.used, value & 0xFFFF, 2)
        return self.selector, POOL + self.used - img.DATA

    def indirect(self, value, later, target):
        """An indirect part with this value. later: stack elements in the order of the pops."""
        k = self.rng.randrange(8)
        if k < 3:
            later.append(value & 0xFFFF)
            return "stack"
        if k == 3 and target:
            at, room = target
            offset = self.rng.randrange(room - 1)
            self.image.put(at + offset, value & 0xFFFF, 2)
            return "same", offset
        if k == 3 and self.rng.randrange(8) == 0:
            return "same", self.rng.getrandbits(16)
        return self.pool(value)

    def reference(self, size, writing, pops):
        """A data reference: the model's form and the bits of the instruction."""
        rng = self.rng
        env = rng.choice([0, 0, 0, 0, 0, 1, 2, 3])
        index = rng.randrange(16, 32) if env == 0 else rng.randrange(0, 9)
        if rng.randrange(40) == 0:
            index = rng.randrange(64)
        selector, room, target = index << 2 | env, 0, None
        if env == 0 and index < 32:                    # aim inside the object
            slot = self.image.get(img.CONTEXT - 4 * index - 4, 4)
            key = slot >> 20, slot >> 4 & 0xFFF
            if key in self.space.valid:
                room = self.space.kind[key][1][0]
                target = (self.space.data(key), room) if room > 1 else None
        if self.aims and rng.randrange(8):
            selector, room = rng.choice(self.aims)
            target = None
        displacement = rng.randrange(max(room - size + 1, 1))
        if rng.randrange(4) == 0:
            displacement = rng.choice([room, max(room - size + 1, 0), rng.randrange(256), rng.getrandbits(16)])
        mode, scale, base, step = rng.randrange(4), 16 if size == 10 else size, None, None
        i, b = rng.choice([0, 1, rng.randrange(8), rng.getrandbits(16)]), rng.choice([0, 3, rng.getrandbits(16)])
        if mode == 0:
            direct = displacement
        elif mode == 1:
            direct = displacement - b & 0xFFFF
            base = self.indirect(b, pops, target)
        elif mode == 2:
            direct = displacement - i * scale & 0xFFFF
            step = self.indirect(i, pops, target)
        else:
            direct = 0
            base = self.indirect(displacement - i * scale, pops, target)
            step = self.indirect(i, pops, target)
        k = rng.randrange(4)                           # access selection
        if k == 1:
            pops.append(selector)
            chosen, field = "stack", []
        elif k == 3:
            chosen = self.pool(selector)
            field = self.general(chosen)
        else:
            chosen, field = selector, [(selector, 8)]
            if k == 0 and selector < 16:
                field = [(selector, 4)]
            else:
                k = 2
        out = [(mode, 2), (k, 2)]
        long = [(1, 1)]
        if mode < 3:
            out += long
        out += field
        if mode < 3:
            out.append((direct, 16))
        for p in (base, step):
            if p == "stack":
                out.append((1, 1))
            elif p and p[0] == "same":
                out += [(2, 2), (1, 1), (p[1], 16)]
            elif p:
                out += [(0, 2)] + self.general(p)
        return (mode, chosen, direct, base, step), out

    @staticmethod
    def general(place):
        return [(1, 1), (1, 1), (place[0], 8), (place[1], 16)]

    def start(self, code):
        """Place stack and code; returns the model."""
        i, depth = self.image, img.STACK
        for v in reversed(self.stack):                 # the first pop takes the last push
            i.put(img.CONTEXT + depth, v, 2)
            depth += 2
        i.put(img.CONTEXT + 2, depth, 2)
        i.put(img.CODE + 8, code, 64)
        memory = img.Image(size=0)
        memory.ram = bytearray(i.ram)
        u = adr.Unit(memory, registers=img.Image(size=0))
        u.registers_space.ram = bytearray(0x1000)
        u.set_base(7, img.DIRECTORY, 15 * 16)
        u.resolve(0, i.context)
        for env in (1, 2, 3):
            try:
                u.resolve(env, i.get(img.CONTEXT - 4 * (5 + env), 4))
            except adr.Fault:
                pass
        self.places = iter(self.stack)
        return u


def compare(case, lib, unit, fault, name):
    """The case on AdaPX; returns a difference or None, and what kind of case it was."""
    image = case.image
    status, code = mc.run_adapx(lib, image)
    if fault is None:
        if status or code is not None:
            return f"{name}: no fault, AdaPX {status} {code}", "ok"
        a, b = mc.comparable(image.ram), bytearray(mc.comparable(unit.memory.ram))
        a = bytearray(a)
        for d in range(16):                            # Accessed and Altered of all tables
            for r in (a, b):
                r[img.DIRECTORY + 16 * d] &= 0x3F
        for t in range(len(space.TABLES) * space.ENTRIES):
            for r in (a, b):
                r[0x4000 + 16 * t] &= 0x3F
        if a != b:
            return f"{name}: memory differs at {[hex(k) for k in range(len(a)) if a[k] != b[k]][:6]}", "ok"
        sp = image.get(img.CONTEXT + 2, 2)
        want = img.STACK + 2 * sum(1 for _ in case.places)
        return (f"{name}: stack pointer {sp}, model {want}" if sp != want else None), "ok"
    if code is None:
        return f"{name}: fault {fault}, AdaPX none", f"{fault.code:04x}"
    if code == "no code" or code == 0:
        return None, f"{fault.code:04x} without a code in AdaPX"
    record = image.get(img.FAULT_AREA + 20, 2), image.get(img.FAULT_AREA + 22, 2)
    if code != fault.code:
        return f"{name}: fault {fault}, AdaPX {code:04x} {record}", f"{fault.code:04x}, AdaPX {code:04x}"
    if record != (fault.selector, fault.displacement):
        return f"{name}: fault {fault}, AdaPX selector and displacement {record}", f"{fault.code:04x}"
    return None, f"{fault.code:04x}"


# Codes that the manual lists and AdaPX merges into one: see 43202 ledger B34.
KNOWN = {(0x008D, 0x0201), (0x008F, 0x0201), (0x405F, 0x0201), (0xC041, 0x0201)}


def run(job):
    library, seed, count = job
    lib, rng, rows = C.CDLL(library), random.Random(seed), {r["mnemonic"]: r for r in enc.load()}
    kinds, errors, events = collections.Counter(), [], collections.Counter()
    for _ in range(count):
        case = Case(rng, rng.randrange(3) == 0)
        size = rng.choice(list(MOVES))
        if rng.randrange(8) == 0:                      # interconnect: only the checks
            name, fault = rng.choice(["MOV_FM_ICT", "MOV_TO_ICT"]), None
            row, k = rows[name], rng.randrange(16, 32)
            kinds_ = [x for x, v in case.space.kind.items() if "interconnect" in v[0]]
            if kinds_ and rng.randrange(8):
                case.image.slot(img.CONTEXT, k, space.ad(*rng.choice(kinds_), space.rights(rng)))
            offset = rng.choice([0, 1, 2, 4, 2 * rng.randrange(40)])
            refs = [enc.scalar(*case.pool(v)) for v in (k << 2, offset, 0x1234)]
            case.image.put(img.DATA + refs[2][4][0], 0, 2)
            unit = case.start(enc.encode(row, "0000", refs)[0])
            try:
                unit.resolve(8, unit.select(k << 2), interconnect=True, selector=k << 2, displacement=offset)
                v = unit.part(8, "ICT", offset, 2, name == "MOV_TO_ICT", 0)
                if name == "MOV_FM_ICT":
                    unit.memory.put(img.DATA + refs[2][4][0], v, 2)
            except adr.Fault as f:
                fault = f
                if fault.code >= 0x200 and unit.s[8]:  # the register does not know the selector
                    fault.selector = k << 2
            if fault is None:                          # AdaPX has only the first registers
                kinds["interconnect access"] += 1
                continue
        else:
            name, fault = MOVES[size], None
            row, pops = rows[name], case.stack
            m1, e1 = case.reference(size, False, pops)
            m2, e2 = case.reference(size, True, pops)
            unit = case.start(enc.encode(row, "00", [e1, e2])[0])
            pop = lambda: next(case.places)            # noqa: E731
            try:
                adr.reference(unit, 1, m1, size, False, pop)
                value = unit.get(1)
                adr.reference(unit, 2, m2, size, True, pop)
                unit.put(2, value)
            except adr.Fault as f:
                fault = f
        error, kind = compare(case, lib, unit, fault, name)
        kinds[kind] += 1
        events.update(unit.events)
        if error and not (fault and ", AdaPX" in kind and
                          (fault.code, int(kind[-4:], 16)) in KNOWN) and not (
                fault and fault.code == 0x8040):       # AdaPX ignores the type of a refinement (B34)
            errors.append(f"seed {seed}: {error}")
    return kinds, errors, events


def main():
    library, count = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 1000
    with multiprocessing.Pool(4) as pool:
        results = pool.map(run, [(library, 432 + s, count) for s in range(4)])
    kinds, events = (sum((r[k] for r in results), collections.Counter()) for k in (0, 2))
    errors = [e for r in results for e in r[1]]
    for k, v in sorted(kinds.items()):
        print(f"  {v:6} {k}")
    print("  seen:", ", ".join(f"{k} {v}" for k, v in sorted(events.items())))
    for e in errors[:20]:
        print("ERROR", e)
    print(f"{sum(kinds.values())} instructions, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
