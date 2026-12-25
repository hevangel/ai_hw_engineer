"""Random programs for the GDP, made while the reference model executes them.

Each new instruction is tried on a copy of the model. One that faults is mostly dropped, so
programs grow long. Values that an instruction needs on the stack are pushed by moves before
it. The finished program is then executed again from its first memory image; that second run
is the one that tests use.

A program has up to four instruction objects in its domain: the main one, the fault handler, the
trace routine and another one, each reached through descriptors with and without trace rights.
"""
import copy
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "intel_43202", "scripts"))
import check_address as ca                             # noqa: E402
import check_adapx as adapx                            # noqa: E402
import check_float as cf                               # noqa: E402
import gdp_address as adr                              # noqa: E402
import gdp_core as core                                # noqa: E402
import gdp_encoder as enc                              # noqa: E402
import gdp_image as img                                # noqa: E402
import gdp_model as model                              # noqa: E402

ROWS = [r for r in enc.load() if core.built(r)]
BY_NAME = {r["mnemonic"]: r for r in ROWS}
MOVE = {1: "MOV_C", 2: "MOV_SO", 4: "MOV_O", 8: "MOV_R", 10: "MOV_TR"}
HIGH_CODE = ca.SIZE                                    # an instruction object of 8 Kbytes goes here
POOL_END = img.DATA + 0x1000 - 16


PROCESSOR_AD = img.ad(1, 1)                            # of processor 1, in the table of processors
PROCESS_SLOT = 13                                      # of the context: the handler reads the fault data area
MAIN, FAULT, TRACE, OTHER = range(4)
PLACES = {FAULT: 0x2400, TRACE: 0x2800, OTHER: 0x2C00}
CLOSED = img.RIGHTS & ~4                               # without trace rights


def make_unit(ram, code_ad, context_ad, **caches):
    """The registers as the test loads them; environments may stay empty."""
    memory = img.Image(size=0)
    memory.ram = ram
    u = adr.Unit(memory, registers=img.Image(size=0), **caches)
    u.registers_space.ram = bytearray(0x1000)
    u.set_base(7, img.DIRECTORY, 15 * 16)
    u.resolve(6, code_ad)
    u.resolve(0, context_ad)
    u.resolve(4, img.Image.ad("PROCESS"))
    u.resolve(5, PROCESSOR_AD)
    for env in (1, 2, 3):
        try:
            u.resolve(env, memory.get(img.CONTEXT - 4 * (5 + env), 4))
        except adr.Fault:
            pass
    return u


def make_core(image, unit, start, sp):
    """The processor at the start of a program, with its state from the memory image."""
    return core.Core(unit, start, sp, image.get(img.CONTEXT, 2), image.get(img.PROCESS + 20, 2),
                     image.get(img.CONTEXT + 4, 2))


class Tee(img.Image):
    """Writes also go to a second memory."""
    live = None

    def put(self, address, value, size):
        super().put(address, value, size)
        if self.live is not None:
            self.live[address:address + size] = value.to_bytes(size, "little")


class Code:
    """One instruction object."""
    def __init__(self, base, size, used_to=64):
        self.base, self.size = base, size
        self.used_to, self.taken = used_to, 0          # taken: bits of the instructions, as a mask
        self.last = {}


class Program:
    def __init__(self, rng, faulty=False, low_stack=False, handlers=None, wishes=(), trap=None):
        """handlers: fault handler and trace routine exist. wishes: (operator, values of its operands)
        for the main object, in this order; then trap says if an inexact
        result is a fault, and the modes are those of faulting_operands()."""
        self.rng, self.wishes = rng, list(wishes)
        self.case = ca.Case(rng, faulty)
        i = self.image = self.case.image
        i.directed = bool(wishes)
        i.__class__ = Tee
        self.high = not wishes and rng.randrange(6) == 0
        base, size = img.CODE, rng.choice([512, 512, rng.randrange(60, 512)]) if not wishes else 1000
        start = 64 + rng.randrange(16)
        if self.high:                                  # near the end of the largest object
            i.ram += bytes(8192)
            base, size = HIGH_CODE, 8192
            start = 65536 - rng.randrange(200, 2500)
            i.put(base + 4, img.STACK, 2)              # initial stack pointer in the header
        i.put(img.Image.entry("CODE"), img.descriptor(base, size, 0, 3, 1), 16)
        self.start = start
        self.codes = {MAIN: Code(base, size, start)}
        length = img.OBJECT["CONTEXT"][2]
        self.sp = img.STACK + 2 * rng.choice([0, 0, rng.randrange(20), (length - img.STACK) // 2 - rng.randrange(9)])
        if wishes:
            self.sp = img.STACK
        if low_stack and rng.randrange(4) == 0:        # AdaPX does not go below the first element (B35)
            self.sp = 2 * rng.randrange(8)
        for k in range(img.STACK, length, 2):
            i.put(img.CONTEXT + k, rng.getrandbits(16), 2)
        i.put(img.CONTEXT + 2, self.sp, 2)
        status = rng.choice([0, 0, 1, 2]) << 12 | rng.choice([0, 0, 1, 2, 3]) << 14
        i.put(img.CONTEXT, status if not wishes else SHORT if trap else UP, 2)
        self.make_domain(rng.randrange(4) > 0 if handlers is None else handlers, trap)
        i.live = bytearray(i.ram)
        self.instructions, self.near = {}, None
        self.unit = make_unit(i.live, i.code, i.context)
        self.core = make_core(i, self.unit, start, self.sp)

    def make_domain(self, handlers, trap):
        rng, i, domain = self.rng, self.image, img.OBJECT["DOMAIN"][1]
        for k, index in ((FAULT, 7), (TRACE, 12), (OTHER, 13)):
            size = rng.choice([512, 512, 512, rng.randrange(9, 300)])
            i.put(img.OBJECTS + 16 * index, img.descriptor(PLACES[k], size, 0, 3, 1), 16)
            i.put(PLACES[k] + 4, img.STACK, 2)
            self.codes[k] = Code(PLACES[k], size)
        i.slot(img.CONTEXT, PROCESS_SLOT, i.ad("PROCESS"))
        segment = {MAIN: 2, FAULT: 7, TRACE: 12, OTHER: 13}
        bad = [0, i.ad("DATA"), img.ad(img.TABLE, 15), i.ad("DOMAIN"), rng.getrandbits(31) << 1]
        self.slots = [FAULT, TRACE, MAIN, OTHER, MAIN, OTHER, FAULT, TRACE, None, None, None]     # by domain index
        for k, code in enumerate(self.slots):
            rights = img.RIGHTS if k in (2, 3) else CLOSED if k in (4, 5) else rng.choice([img.RIGHTS, CLOSED])
            i.slot(domain, k, rng.choice(bad) if code is None else img.ad(img.TABLE, segment[code], rights))
        for k in range(11, 16):
            i.slot(domain, k, 0)
        for k in (0, 1):
            if not handlers:
                i.slot(domain, k, rng.choice(bad))
        if handlers is None or rng.randrange(6) == 0:
            i.slot(domain, rng.randrange(2), rng.choice(bad))
        first = rng.choice([2, 2, 4])                  # main object: open for tracing, or closed
        i.put(img.CONTEXT + 4, first << 2 | rng.randrange(1), 2)
        trap = rng.randrange(5) == 0 if trap is None else trap
        vector = rng.randrange(8) == 0 and not self.wishes
        mode = rng.choice([0, 0, 0, 1, 2, 2, 3])
        i.put(img.PROCESS + 20, trap << 13 | vector << 3 | mode << 4 | (first == 2) << 6, 2)

    # ------------------------------------------------------------ making it
    @property
    def here(self):
        """The instruction object that the model executes now."""
        base = self.unit.s[6].data
        return next(c for c in self.codes.values() if c.base == base)

    @property
    def place(self):
        return self.unit.s[6].data, self.core.ip

    def grow(self, steps, fault_rate=60):
        executed, c, rng = 0, self.core, self.rng
        while executed < steps:
            if c.trace_next or self.place in self.instructions:
                try:
                    c.step(self.instructions.get(self.place))
                except adr.Fault:
                    break
                executed += 1
                if not self.sound():
                    break
                continue
            state, wished = self.save(), len(self.wishes)
            new = self.invent()
            wished = len(self.wishes) < wished
            result, count = self.attempt(new)
            keep = {"done": True, "unsound": False, "handled": wished or rng.randrange(6) == 0,
                    "stopped": rng.randrange(fault_rate) == 0}[result]
            if not keep:
                self.restore(state)
                executed += 0.05                       # never without an end
                continue
            executed += count
            if result == "stopped":
                break
        self.image.live = None

    def save(self):
        u, c, i = self.unit, self.core, self.image
        memory, u.memory = u.memory, None
        copies = copy.deepcopy(u)
        u.memory = memory
        return copies, {k: v for k, v in c.__dict__.items() if k != "unit"}, bytes(i.ram), bytes(i.live), \
            dict(self.instructions), self.case.used, [(x.used_to, x.taken) for x in self.codes.values()], list(self.wishes)

    def restore(self, state):
        copies, regs, ram, live, self.instructions, self.case.used, codes, self.wishes = state
        copies.memory = self.unit.memory
        self.unit = self.core.unit = copies
        self.core.__dict__.update(regs)
        self.image.ram[:], self.image.live[:] = ram, live
        for x, (x.used_to, x.taken) in zip(self.codes.values(), codes):
            pass

    def attempt(self, new):
        """Place the instructions and execute them, with the trace events and handlers between them,
        as far as these are known."""
        c, here, at, count = self.core, self.here, self.core.ip, 0
        for ins in new:
            bits = (1 << ins["length"]) - 1 << at
            if here.taken & bits:
                return "unsound", 0
            here.taken |= bits
            self.placing(here, ins, at)
            at += ins["length"]
        end, handled = (here.base, at - new[-1]["length"]), False
        while count < 40 and (c.trace_next or self.place in self.instructions):
            last = self.place == end and not c.trace_next
            try:
                c.step(self.instructions.get(self.place))
            except adr.Fault:
                return "stopped", count + 1
            count += 1
            handled |= c.fault is not None
            if not self.sound():
                return "unsound", count
            if last:
                break
        return "handled" if handled else "done", count

    def sound(self):
        """The model still executes what the processor would."""
        c, ram = self.core, self.unit.memory.ram
        code = self.here
        # A write into an instruction object is seen only after a branch: not tested here.
        return c.ip >= 64 and (self.place in self.instructions or not code.taken >> c.ip & 1) and \
            all(ram[x.base:x.base + x.size] == self.image.ram[x.base:x.base + x.size] for x in self.codes.values())

    def placing(self, code, ins, at):
        end = 8 * code.size
        value, room = ins["bits"], max(end - at, 0)
        if ins["length"] > room:                       # the object ends inside it
            ins = {"fault": core.FETCH_FAULT, "length": ins["length"], "name": "cut"}
            value &= (1 << room) - 1
        if room:
            first, shift = code.base + at // 8, at % 8
            size = min((shift + ins["length"] + 7) // 8, code.base + code.size - first)
            old = self.image.get(first, size)
            mask = (1 << ins["length"]) - 1 << shift
            self.image.put(first, (old & ~mask | value << shift) & (1 << 8 * size) - 1, size)
        self.instructions[code.base, at] = ins
        code.used_to = max(code.used_to, at + ins["length"])

    def make(self, name, fmt=None, refs=(), encoded=(), branch=None):
        row = BY_NAME[name]
        bits, length = enc.encode(row, fmt or "", encoded, branch and enc.branch_reference(*branch))
        return {"name": name, "row": row, "fmt": fmt or "", "refs": list(refs), "branch": branch,
                "bits": bits, "length": length}

    def free_pool(self):
        return ca.POOL + self.case.used + 24 < POOL_END

    def move(self, size, value):
        """Push a value."""
        place = self.value(size, value)
        return self.make(MOVE[size], "01", [(0, place[0], place[1], None, None)], [enc.scalar(*place)])

    def value(self, size, value):
        self.case.used += 2
        at = ca.POOL + self.case.used
        self.case.used += size + 1 & ~1
        self.image.put(at, value, size)
        return img.DATA_SELECTOR, at - img.DATA

    def operand_types(self, name, sizes):
        op, src, t = model.types_of(name)
        if op in ("BR", "MIR", "BREAKPOINT") or t not in model.SIZE:
            return [None] * len(sizes)
        return (src or [t] * len(sizes)) + [None] * len(sizes)

    def number(self, name, k, size):
        """A value for operand k: corner cases of its type, or small numbers."""
        rng, op = self.rng, name.split("_")[0]
        if name in core.SEGMENT_BRANCH:
            return self.target_word() if k == 0 else rng.getrandbits(32)
        t = self.operand_types(name, BY_NAME[name]["bytes"])[k]
        if op == "MIR" and k == 0:
            n = 4 * size
            low, high = sorted(model.signed(rng.getrandbits(n), n) for _ in range(2))
            return low & (1 << n) - 1 | (high & (1 << n) - 1) << n
        if t is None or model.SIZE[t] != size:
            return rng.getrandbits(8 * size)
        if t in model.FLOAT:                           # near: operands 1 and 2 of similar size
            value = cf.number(rng, t, self.near if k else None)
            valid = model.classify(t, value) != "invalid"
            self.near = model.widen(t, value) if valid else None
            return value
        if rng.getrandbits(1):
            return rng.randrange(1, 20)
        return adapx.number(rng, t)

    def target_word(self):
        """Operand 1 of the branches between instruction objects: domain access index and bit displacement."""
        rng = self.rng
        k = rng.choice([2, 2, 3, 3, 3, 4, 4, 5, 5, 0, 1, 6, 7, 8, 9, 10, 11, 15, 16, 17, 0x3FFF] if rng.randrange(3) == 0
                       else [2, 3, 3, 4, 5, 5])
        if rng.randrange(6) == 0:
            k = rng.choice([8, 9, 10])                 # an AD that is not one of an instruction object
        code = self.slots[k] if k < len(self.slots) else None
        code = self.codes[OTHER if code is None else code]
        known = [a for b, a in self.instructions if b == code.base]
        at = code.used_to + rng.randrange(150, 400)
        if known and rng.randrange(3) == 0:
            at = rng.choice(known)
        elif rng.randrange(10) == 0:
            at = rng.choice([rng.getrandbits(16), 8 * code.size, 8 * code.size - 1])
        return k << 2 | rng.getrandbits(2) | (at & 0xFFFF) << 16

    def from_memory(self, name, *places, to=None, fmt=None, branch=None):
        """An instruction with scalar operands (selector, offset)."""
        refs = [(0, *p, None, None) for p in places]
        return self.make(name, fmt or "0" * len(places), refs, [enc.scalar(*p) for p in places], branch)

    def back(self, place):
        """Return to the DAI and IP that lie there."""
        return self.from_memory(self.rng.choice(["BR_ISEG_WO_TRACE", "BR_ISEG_WO_TRACE", "BR_ISEG"]), place)

    def routine(self, here):
        """What a fault handler or a trace routine usually looks like."""
        rng, out = self.rng, []
        if here is self.codes[FAULT]:
            if rng.randrange(3) == 0:
                out.append(self.from_memory("MOV_TR", (PROCESS_SLOT << 2, 86), self.value(10, 0), fmt="00"))
            return out + [self.back((PROCESS_SLOT << 2, 48))]             # the instruction after the faulted one
        # Trace event 4 has no place to return to: it goes to the fault handler.
        four, handler = self.value(2, 4), self.value(4, 64 << 16 | rng.choice([0, 0, 6 << 2]))
        away = [self.from_memory("BR_ISEG_WO_TRACE", handler)]
        test = self.from_memory("EQL_SO", (0, 12), four, fmt="1100")
        back = self.back((0, 8))
        jump = self.make("BR_F", "1", branch=(0, 0))
        jump = self.make("BR_F", "1", branch=(0, jump["length"] + away[0]["length"]))
        return [test, jump, *away], back

    def invent(self):
        """The next instruction, with the moves that push what it takes from the stack."""
        rng, here = self.rng, self.here
        if not self.free_pool():
            return [self.make("BR", branch=(1, 0xFFFF))]
        if self.core.ip in here.last:
            return [here.last[self.core.ip]]
        if self.core.ip == 64 and (rng.randrange(5) or self.image.directed):
            if here is self.codes[FAULT]:
                return self.routine(here)
            if here is self.codes[TRACE]:
                first, back = self.routine(here)
                here.last[64 + sum(x["length"] for x in first)] = back
                return first
        if self.wishes and here is self.codes[MAIN]:
            name, values = self.wishes.pop(0)
            fmt = rng.choice(list(enc.FORMATS[BY_NAME[name]["order"]]))
            return self.with_operands(name, fmt, wanted=values)
        if self.high and here is self.codes[MAIN] and rng.randrange(8) == 0:
            return [self.at_the_end()]
        k = rng.randrange(100)
        if k < 14:
            return self.invent_branch()
        if k == 14 and rng.randrange(12) == 0:           # A8: 01111, 10111, 11111 of class 0100
            return [{"fault": core.FETCH_FAULT, "name": "undefined", "bits": rng.choice([15, 23, 31]) << 7 |
                     7 << 4 | 4, "length": 12}]
        if k < 21:
            name = rng.choice(["BR_ISEG", "BR_ISEG", "BR_ISEG_WO_TRACE", "BR_ISEG_LINK", "BREAKPOINT"])
        else:
            name = rng.choice(ROWS)["mnemonic"]
            while name in core.CONTROL:
                name = rng.choice(ROWS)["mnemonic"]
        return self.with_operands(name, rng.choice(list(enc.FORMATS[BY_NAME[name]["order"]])))

    def at_the_end(self):
        """Go to an instruction whose last bit is mostly the last one that can be addressed."""
        rng = self.rng
        name, fmt = rng.choice([("ZRO_SO", "1"), ("ONE_C", "1"), ("XOR_SO", "1011"), ("MOV_O", "111"), ("BR", None),
                                ("BR_T", "1"), ("BR_F", "1"), ("BR_INDIRECT", "1"), ("BR_ISEG", "1"),
                                ("BR_ISEG_LINK", "111"), ("BREAKPOINT", None)])
        length = self.make(name, fmt, branch=(0, 0) if name in ("BR", "BR_T", "BR_F") else None)["length"]
        at = 65536 - length - (rng.randrange(6) == 0)
        branch = None
        if name in ("BR", "BR_T", "BR_F"):
            branch = 0, rng.choice([a for b, a in self.instructions if b == HIGH_CODE and a > at - 512] or [at - 300]) - at & 0x3FF
        self.codes[MAIN].last[at] = self.make(name, fmt, branch=branch)
        return self.make("BR", branch=(1, at))

    def with_operands(self, name, fmt, branch=None, wanted=None):
        """wanted: values of the operands."""
        rng, row = self.rng, BY_NAME[name]
        wanted = dict(enumerate(wanted or (), 1))
        places, sizes = enc.FORMATS[row["order"]][fmt], row["bytes"]
        last, pops, refs, encoded = row["order"], [], {}, {}
        for n in [2, 1, 3] if places[:1] == ("s2",) else range(1, last + 1):
            p, size = places[n - 1], sizes[n - 1]
            target = n == last and name not in core.READS_LAST
            if p in (1, 2, 3):
                if p in refs:
                    continue
                stack = []
                k = rng.randrange(8)
                value = self.number(name, n - 1, size) if n not in wanted else wanted[n]
                if n in wanted or k < (0 if target else 4):       # a good value in the pool
                    place = self.value(size, value)
                    refs[p], encoded[p] = (0, place[0], place[1], None, None), enc.scalar(*place)
                else:
                    refs[p], encoded[p] = self.case.reference(size, target, stack)
                pops += [(2, v) for v in stack]
            elif not target or name in core.MODIFIES:
                pops.append((size, self.number(name, n - 1, size) if n not in wanted else wanted[n]))
        if name[:3] == "SAV":
            pops.append((sizes[0], rng.getrandbits(8 * sizes[0])))
        order = sorted(refs)
        main = self.make(name, fmt, [refs[p] for p in order], [encoded[p] for p in order], branch)
        if pops and not wanted and rng.randrange(12) == 0:
            pops = pops[:rng.randrange(len(pops))]     # take what is there
        return [self.move(*v) for v in reversed(pops)] + [main]

    def invent_branch(self):
        rng, code, here = self.rng, self.here, self.core.ip
        name = rng.choice(["BR", "BR_T", "BR_T", "BR_F", "BR_F", "BR_INDIRECT"])
        k = rng.randrange(20)
        old = [a for b, a in self.instructions if b == code.base and a < here]
        if k < 9:
            target = max(here, code.used_to) + rng.randrange(150, 300)
        elif k < 15 and old:
            target = rng.choice(old)
        elif k == 15:
            target = rng.getrandbits(16)
        elif k == 16:
            target = 8 * code.size - rng.choice([0, 0, 0, 1, rng.randrange(-20, 100)]) & 0xFFFF
        else:
            target = max(here, code.used_to) + rng.randrange(120, 400)
        target &= 0xFFFF
        if name == "BR_INDIRECT":
            return self.with_operands(name, rng.choice("01"), wanted=[target])
        branch = (1, target)
        if name == "BR":
            if -512 <= target - here < 512 and rng.randrange(4) or rng.randrange(20) == 0:
                branch = (0, target - here & 0x3FF)
            return [self.make(name, branch=branch)]
        flag = rng.getrandbits(8) if rng.randrange(4) == 0 else rng.getrandbits(1)
        out = self.with_operands(name, rng.choice("01"), branch, [flag])
        at = here + sum(i["length"] for i in out[:-1])
        if -512 <= target - at < 512 and rng.randrange(4) or rng.randrange(20) == 0:
            out[-1] = self.make(name, out[-1]["fmt"], out[-1]["refs"], self.again(out[-1]), (0, target - at & 0x3FF))
        return out

    @staticmethod
    def again(ins):
        """The encoded references of a branch, whose operand is always a pool value."""
        return [enc.scalar(r[1], r[2]) for r in ins["refs"]]

    # ------------------------------------------------------- the second run
    def faults(self, steps=60):
        """(operator, data operator fault) that the finished program shows."""
        c, seen = self.replay(), set()
        names = {code: kind for kind, code in core.DATA_FAULT.items()}
        for _ in range(steps):
            ins, traced = self.instructions.get((c.unit.s[6].data, c.ip)), c.trace_next
            if ins is None:
                break
            try:
                c.step(ins)
            except adr.Fault:
                break
            if c.fault and not traced and c.fault.code in names:
                seen.add((ins["name"], names[c.fault.code]))
        return seen

    def replay(self, **caches):
        """Fresh model of the finished program, with its own memory."""
        u = make_unit(bytearray(self.image.ram), self.image.code, self.image.context, **caches)
        return make_core(self.image, u, self.start, self.sp)


SHORT, UP = 2 << 12, 1 << 14                           # context status: precision of a short real; Round Up


def faulting_operands(rng, name, kind, trap):
    """Operands that give this fault, or None. An inexact result: with the precision of a short real,
    because the product of two short reals fits into any other. Else: with Round Up, because the
    largest temporary real plus a real overflows in no other mode."""
    op, src, t = model.types_of(name)
    row = BY_NAME[name]
    fpu, sizes = core.gdp_float.Exact(SHORT if trap else UP, trap), row["bytes"][:-1]
    types = src or [t] * len(sizes)
    for _ in range(20000):
        near, values = None, []
        for x, size in zip(types, sizes):
            if x in model.FLOAT and rng.randrange(3):
                top = 1 << (8 * size - 1)
                small = rng.choice([1 << 63 | 1 << 64, 5, 0x00800000, 0x10 << 48, (1 << 63 | rng.getrandbits(63)) + (1 << 64)])
                big = {"SR": 0x7F7FFFFF, "R": 0x7FEFFFFFFFFFFFFF, "TR": 0x7FFEFFFFFFFFFFFFFFFF}[x]
                v = rng.choice([small & 2 * top - 1, big, big | top, 0, cf.number(rng, x, near)])
            elif x in model.FLOAT:
                v = cf.number(rng, x, near)
            else:
                v = adapx.number(rng, x)
            values.append(v)
        if op == "MIR":
            n = 4 * sizes[0]
            low, high = sorted(rng.choice([1, 2, 9]) for _ in range(2))
            values = [low | high << n, rng.choice([0, 100])]
        try:
            model.execute(name, values, fpu)
        except model.Fault as f:
            if str(f) == kind:
                return values
    return None


def fault_rows():
    """(operator, fault) for each row of the table of data operator faults [pp.12-18 to 12-28]."""
    names = {"Domain Error": model.DOMAIN, "Overflow": model.OVERFLOW, "Underflow": model.UNDERFLOW, "Inexact": model.INEXACT}
    out, head = [], None
    with open(os.path.join(enc.SPEC, "..", "..", "intel_43202", "spec", "gdp_r32_data_faults.tsv")) as f:
        for line in f:
            cells = line.rstrip("\n").split("\t")
            if line.startswith("#"):
                continue
            if head is None:
                head = cells
            elif cells[head.index("fault")] != "None":
                name, fault = cells[head.index("mnemonic")], names[cells[head.index("fault")]]
                out.append((name, model.OVERFLOW if name == "CVT_I_O" else fault))       # B10
    return sorted(set(out))


def data_faults(rng, part=0, parts=1, each=8):
    """Programs in which every operator has every fault that the table lists, with a handler."""
    rows = fault_rows()
    rng.shuffle(rows)
    trapped = [r for r in rows if r[1] == model.INEXACT], [r for r in rows if r[1] != model.INEXACT]
    groups = [(trap, g[k:k + each]) for trap, g in zip((True, False), trapped) for k in range(0, len(g), each)][part::parts]
    for trap, group in groups:
        for _ in range(100):                           # a program can end early: then the rest again
            p = Program(rng, handlers=True, trap=trap,
                        wishes=[(n, faulting_operands(rng, n, f, trap)) for n, f in group])
            while p.wishes:
                left, p.image.live = len(p.wishes), p.unit.memory.ram
                p.grow(4, 1)
                if len(p.wishes) == left:
                    break
            seen = p.faults()
            if seen & set(group):
                yield p
                group = [g for g in group if g not in seen]
            if not group:
                break
        else:
            raise AssertionError(f"these faults do not happen: {group}")
