"""Random programs for the GDP, made while the reference model executes them.

Each new instruction is tried on a copy of the model. One that faults is mostly dropped, so
programs grow long. Values that an instruction needs on the stack are pushed by moves before
it. The finished program is then executed again from its first memory image; that second run
is the one that tests use.

A program starts in a domain with up to four instruction objects: the main one, the fault handler,
the trace routine and another one, each reached through descriptors with and without trace rights.
It calls into two further domains and a refinement of one of them, with two more instruction
objects, and has five contexts for that.
"""
import copy
import os
import sys

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "intel_43202", "scripts"))
import check_address as ca                             # noqa: E402
import check_adapx as adapx                            # noqa: E402
import check_float as cf                               # noqa: E402
import gdp_address as adr                              # noqa: E402
import gdp_create                                      # noqa: E402
import gdp_core as core                                # noqa: E402
import gdp_encoder as enc                              # noqa: E402
import gdp_image as img                                # noqa: E402
import gdp_model as model                              # noqa: E402
import gdp_port                                        # noqa: E402
import gdp_process                                     # noqa: E402
import gdp_storage                                     # noqa: E402
import gdp_switch                                      # noqa: E402
import gdp_space as space                              # noqa: E402

ROWS = [r for r in enc.load() if core.built(r)]
BY_NAME = {r["mnemonic"]: r for r in ROWS}
MOVE = {1: "MOV_C", 2: "MOV_SO", 4: "MOV_O", 8: "MOV_R", 10: "MOV_TR"}
HIGH_CODE = ca.SIZE                                    # an instruction object of 8 Kbytes goes here
POOL_END = img.DATA + 0x1000 - 16


PROCESSOR_AD = img.ad(1, 1)                            # of processor 1, in the table of processors
PROCESS_SLOT = 13                                      # of the context: the handler reads the fault data area
MAIN, FAULT, TRACE, OTHER, SUB1, SUB2 = range(6)
PLACES = {FAULT: 0x2400, TRACE: 0x2800, OTHER: 0x2C00, SUB1: 0x6000, SUB2: 0x6200}
AT = {MAIN: (img.TABLE, 2), FAULT: (img.TABLE, 7), TRACE: (img.TABLE, 12), OTHER: (img.TABLE, 13),
      SUB1: (img.SYSTEM_TABLE, 22), SUB2: (img.SYSTEM_TABLE, 23)}
# Domain entries behind those of the instruction objects, in every domain
SHARED = {11: "OTHER", 12: "DOMAIN2", 13: "DATA", 14: "PROCESS", 15: "TYPED1"}
CONSTANTS = 4 << 2                                     # the local constants: mostly the object DATA
ENTERED = 3                                            # environment in which a routine for all contexts works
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
            u.resolve(env, memory.get(u.s[0].access - 4 * (5 + env), 4))
        except adr.Fault:
            pass
    return u


def make_core(image, unit, start, sp):
    """The processor at the start of a program, with its state from the memory image."""
    at = unit.s[0].data
    c = core.Core(unit, start, sp, image.get(at, 2), image.get(img.PROCESS + 20, 2), image.get(at + 4, 2))
    c.period = image.get(img.PROCESS + 18, 2)
    return c


class Snapshot(img.Image):
    """The memory of a running program and what its registers need to go on from here."""
    def __init__(self, c):
        ram, context = c.unit.memory, c.unit.s[0]
        self.ram = bytearray(ram.ram)
        self.start, self.sp = c.ip, c.sp
        self.context = ram.get(img.PROCESS - 16, 4)
        self.code = ram.get(c.unit.s[0].access - 16, 4)                  # the defining domain
        fence = self.get(self.entry_of(self.code), 8) >> 8 & 0xFFFFFF
        self.code = ram.get(fence - 4 * (c.dai >> 2) - 4, 4)
        if c.tos is not None:
            self.put(context.data + c.sp - 2, c.tos, 2)
        self.put(context.data, c.status, 2)
        self.put(context.data + 4, c.dai, 2)

    def entry_of(self, ad):
        """Address of the object descriptor, None if there is no such table."""
        table = self.get(img.DIRECTORY + 16 * (ad >> 20), 8)
        return (table >> 8 & 0xFFFFFF) + 16 * (ad >> 4 & 0xFFF) if ad >> 20 in (img.TABLE, img.SYSTEM_TABLE) else None

    def copy(self):
        other = copy.copy(self)
        other.ram = bytearray(self.ram)
        return other


# Operators that store an access descriptor, and the least number of accesses with a valid one
STORES = {"COPY_AD": 8, "COPY_PRCS_GLOBALS": 8, "RETRIEVE_TYPE_DEF": 8, "AMPLIFY_RIGHTS": 8, "RESTRICT_RIGHTS": 3}


def single_steps(rng, names, first=(), wanted=3):
    """For each of these operators: programs that stop just before it, with what the operator does. They
    come from the programs in first, as gdp_handwritten.py makes them, and from random ones.
    (snapshot, instructions, codes, the instruction, its events)"""
    left = {n: wanted for n in names}
    left["RET, storage"] = left["RET, descriptors"] = left["AMPLIFY_RIGHTS, dynamic"] = left["RET_FAULT"] = 1


    def sources():
        for image, start, instructions, *_ in first:
            yield make_core(image, make_unit(bytearray(image.ram), image.code, image.context), start, img.STACK), \
                instructions, [(b, 8) for b in {b for b, _ in instructions}]
        for _ in range(400):
            p = Program(rng, handlers=True)
            p.grow(60)
            yield p.replay(), p.instructions, [(x.base, x.size) for x in p.codes.values()]
    for c, instructions, codes in sources():
        written = [bytes(c.unit.memory.ram[b:b + n]) for b, n in codes]
        for _ in range(80):
            ins = instructions.get((c.unit.s[6].data, c.ip))
            if ins is None:
                break
            traced = c.trace_next
            domain = c.unit.memory.get(c.unit.s[0].access - 16, 4)
            # a program that has overwritten its defining domain cannot be started again
            usable = domain & 1 and domain >> 20 in (img.TABLE, img.SYSTEM_TABLE) and \
                all(c.unit.memory.ram[b:b + n] == x for (b, n), x in zip(codes, written))     # and no changed code
            before = Snapshot(c) if ins["name"] in names and not traced and usable and c.unit.s[4].data == img.PROCESS else None
            c.unit.log = []
            try:
                c.step(ins)
            except (adr.Fault, gdp_port.Unmodelled):
                break
            if c.halted:
                if before is not None:
                    pass
                else:
                    break
            if before is None or c.fault and ins["name"] != "RET_FAULT" or c.events & {"trace event 2", "trace event 3"}:
                continue
            if ins["name"] in STORES and (len(c.unit.log) < STORES[ins["name"]] or not c.unit.log[-1][1]
                                          or not c.unit.log[-1][6] & 1):
                continue                               # it had almost nothing to do, or a null AD
            what = [ins["name"]] + [f"{ins['name']}, {e}" for e, on in (
                ("storage", "storage given back" in c.events), ("descriptors", "descriptors given back" in c.events),
                ("dynamic", "dynamic type" in c.events)) if on]
            use = [w for w in what if left.get(w, 0) > 0]
            for w in use:
                left[w] -= 1
            if use:
                yield before, instructions, codes, ins, set(c.events)
            if c.halted:
                break
        if not any(left.values()):
            return
    raise AssertionError(f"not found: {left}")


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
        self.rare = []                                 # data operators to choose more often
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
        i.add_system()
        i.add_ports(rng)
        i.add_surrogates(rng)
        i.add_processes(rng)
        for k in range(24, 32):                        # the program sees the new objects in its context
            if rng.randrange(3):
                i.slot(img.CONTEXT, k, self.system_ad())
        ports = [i.ad(name, img.RIGHTS & ~(3 << 18)) for name in ("PORT", "PORT2")] + \
            [i.ad("SC1"), i.ad(rng.choice(["SC2", "SC2R"])),     # two ports and two surrogate carriers
             i.ad("PCO2", img.RIGHTS if rng.randrange(8) else img.RIGHTS & ~2)]    # of another processor
        for k, value in enumerate(ports):
            i.slot(img.CONTEXT, 16 + k, value)
        for name in ("OTHER", "GLOBALS", "TYPED1"):    # objects that serve as an environment
            index, fence, _, access, _ = {**img.OBJECT, **img.SYSTEM_OBJECT}[name]
            for k in range(access // 4):
                i.slot(fence, k, rng.choice([0, self.system_ad(), self.case.space.any_ad()]))
            for k, value in enumerate(ports):
                i.slot(fence, 2 + k, value)
        self.every_context = rng.randrange(3) > 0      # the routines work in all contexts
        self.make_domain(rng.randrange(4) > 0 if handlers is None else handlers, trap)
        i.live = bytearray(i.ram)
        self.instructions, self.near = {}, None
        self.unit = make_unit(i.live, i.code, i.context)
        self.core = make_core(i, self.unit, start, self.sp)

    def system_ad(self):
        rng = self.rng
        name = rng.choice(["DOMAIN", "DOMAIN2", "DOMAIN3", "DOMAIN3R", "DOMAIN3R", "TCO1", "TCO2", "TCO3", "TDO1", "TYPED1",
                           "TYPED1R", "TYPED2", "LOCAL2", "GLOBALS", "OTHER", "OTHER", "DATA", "CONTEXT1", "ICT", "ICT", "ICT_ODD", "SRO", "SRO", "SRO0", "TCO1", "TCO2", "PROCESS", "SC1", "SC2", "SC2R"])
        return img.Image.ad(name, space.rights(rng) & ~rng.choice([0, 0, 0, 0, img.RIGHTS & 0xE]) | rng.choice([0, 0xE]))

    def make_domain(self, handlers, trap):
        rng, i, domain = self.rng, self.image, img.OBJECT["DOMAIN"][1]
        for k in (FAULT, TRACE, OTHER, SUB1, SUB2):
            size = rng.choice([512, 512, 512, rng.randrange(9, 300)])
            i.put((img.OBJECTS if k < SUB1 else img.SYSTEM) + 16 * AT[k][1], img.descriptor(PLACES[k], size, 0, 3, 1), 16)
            self.codes[k] = Code(PLACES[k], size)
        for k, code in self.codes.items():             # AdaPX takes the lowest stack element of the first object from it
            i.header(code.base, rng.choice([0x80, 0x100, 0x180]), rng.choice([64, 96, 128]),
                     img.STACK + 2 * rng.randrange(8) * (k != MAIN),
                     rng.choice([13, 13, 13, 13, 13, 11, 15]) << 2 | rng.randrange(4))
            if rng.randrange(10) == 0:                 # context sizes and constants that a CALL refuses
                at, value = rng.choice([(0, 14), (0, 0x180), (2, 59), (2, 128), (2, 62), (0, 0xFFFF), (6, 40 << 2)])
                i.put(code.base + at, value, 2)
        i.slot(img.CONTEXT, PROCESS_SLOT, i.ad("PROCESS"))
        i.slot(img.CONTEXT, CONSTANTS >> 2, i.ad("DATA"))
        bad = [0, i.ad("DATA"), img.ad(img.TABLE, 15), i.ad("DOMAIN"), rng.getrandbits(31) << 1]

        def fill(fence, first, slots):
            for k, code in enumerate(slots):
                rights = img.RIGHTS if k in (2, 3) else CLOSED if k in (4, 5) else rng.choice([img.RIGHTS, CLOSED])
                rights &= ~2 if rng.randrange(16) == 0 else ~0       # no Call Rights
                i.slot(fence, first + k, rng.choice(bad) if code is None else i.ad(code) if code in img.SYSTEM_OBJECT
                       else img.ad(*AT[code], rights))
            for k, name in SHARED.items():
                i.slot(fence, first + k, i.ad(rng.choice(["DOMAIN2", "DOMAIN3R", "DOMAIN"]) if k == 12 else name))
        fill(domain, 0, [FAULT, TRACE, MAIN, OTHER, MAIN, OTHER, FAULT, TRACE, rng.choice([SUB1, None]), None, None])
        fill(img.SYSTEM_OBJECT["DOMAIN2"][1], 0, [FAULT, TRACE, SUB1, SUB2, SUB1, SUB2, OTHER, "LOCAL2", SUB1, None, None])
        third = img.SYSTEM_OBJECT["DOMAIN3"][1]
        fill(third, 4, [SUB1, SUB2, SUB1, SUB2, SUB2, SUB1, OTHER, "LOCAL2", SUB1, None, None])
        for k, code in ((0, FAULT), (1, TRACE), (2, SUB2), (3, SUB1)):
            i.slot(third, k, img.ad(*AT[code], rng.choice([img.RIGHTS, CLOSED])))
        for k in (13, 14):                             # at these places in every defining domain
            i.slot(third, k, i.ad(SHARED[k]))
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
        if rng.randrange(12) == 0:                     # a return that is not allowed, or not possible
            k = rng.randrange(1, 4)
            i.slot(img.SYSTEM_OBJECT[f"CONTEXT{k}"][1], 8, rng.choice(
                [img.ad(img.TABLE, 1, img.RIGHTS & ~2), i.ad("DATA"), 0, 2]))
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
        executed, failed, c, rng = 0, 0, self.core, self.rng
        while executed < steps:
            if self.place in self.instructions:        # known before a trace event: it decides the code
                try:
                    c.step(self.instructions.get(self.place))
                except (adr.Fault, gdp_port.Unmodelled):
                    break
                executed += 1
                if c.halted or not self.sound():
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
                failed += 1
                if failed == 40:                       # nothing fits here any more
                    break
                continue
            executed, failed = executed + count, 0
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
        while count < 40 and self.place in self.instructions:
            last = self.place == end and not c.trace_next
            try:
                c.step(self.instructions.get(self.place))
            except gdp_port.Unmodelled:
                return "unsound", count
            except adr.Fault:
                return "stopped", count + 1
            count += 1
            if c.halted:
                return "handled", count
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

    # ------------------------------------------- what the program sees now
    def look(self):
        """The access descriptors of the present environments, by selector, and what they lead to."""
        ram, self.view, self.kinds = self.unit.memory, {}, {}
        for env, o in enumerate(self.unit.s[:4]):
            if o is None or env and not o.read or not o.allocated or o.interconnect:
                continue
            for k in range(min(o.access_length // 4, 40)):
                ad = ram.get(o.access - 4 * k - 4, 4)
                selector = k << 2 | env
                self.view[selector] = ad
                self.kinds[selector] = self.kind(ad) if ad & 1 else (None, 0)
        case, data = self.case, img.Image.ad("DATA")
        found = [s for s, ad in self.view.items() if (ad ^ data) & 0xFFFCFFF1 == 0]
        self.blind = not found
        case.selector = self.rng.choice(found) if found else img.DATA_SELECTOR
        case.aims = [(s, n) for s, (kind, n) in self.kinds.items() if kind in (0, 12) and n > 1 and s not in found]
        if self.unit.s[0].data == img.CONTEXT and self.rng.randrange(4):
            case.aims = None

    def kind(self, ad):
        """System type and length of the data part, None for what is not an object in use."""
        ram, table = self.unit.memory, self.unit.memory.get(img.DIRECTORY + 16 * (ad >> 20), 8) if ad >> 20 < 16 else 0
        at = (table >> 8 & 0xFFFFFF) + 16 * (ad >> 4 & 0xFFF)
        if table & 31 != 31 or 16 * (ad >> 4 & 0xFFF) + 15 > table >> 32 & 0xFFFF:
            return None, 0
        low = ram.get(at, 8)
        if low & 31 == 12:                             # an interconnect descriptor
            return "ict", (low >> 32 & 0xFFFF) + 1
        if not low & 2 or not low & 4:
            return None, 0
        return ram.get(at + 8, 1) & 31, (low >> 32 & 0xFFFF) + 1 if low & 8 else 0

    def pick(self, *kinds):
        """A selector, mostly of an object of one of these types."""
        rng = self.rng
        good = [s for s, (kind, _) in self.kinds.items() if kind in kinds]
        if not good or rng.randrange(12) == 0:
            return rng.choice([rng.choice(list(self.view)), rng.getrandbits(8), rng.getrandbits(16)])
        return rng.choice(good)

    def target(self):
        """A selector of a place for an access descriptor."""
        rng = self.rng
        if rng.randrange(40) == 0:
            return self.pick(*range(17))
        if rng.randrange(20) == 0:
            return rng.choice([10, 11]) << 2           # local descriptors and storage: a RETURN sees that
        keep = {img.Image.ad(n) & 0xFFF0FFF1 for n in ("DATA", "PROCESS")}
        good = [s for s, ad in self.view.items() if ad & 0xFFF0FFF1 not in keep and (s & 3 or s >> 2 > 13)
                and self.kinds[s][0] not in (2, 3)]
        done = [s for s in good if not self.view[s] & 1 or self.view[s] & 1 << 16]
        return rng.choice(done or good or [60]) if rng.randrange(8) else rng.choice(good or [60])

    def codes_of(self, ad):
        """Domain access indices of the instruction objects in a domain."""
        ram, segment = self.unit.memory, ad >> 4 & 0xFFF
        names = [n for n in ("DOMAIN", "DOMAIN2", "DOMAIN3", "DOMAIN3R") if (img.Image.ad(n) ^ ad) & 0xFFF0FFF0 == 0]
        if not names:
            return {}
        name, first, count = names[0], 0, 16
        if name == "DOMAIN3R":
            name, first = "DOMAIN3", 4
        elif name == "DOMAIN3":
            count = 32
        fence = {**img.OBJECT, **img.SYSTEM_OBJECT}[name][1]
        place = {img.ad(*v) & 0xFFF0FFF0: k for k, v in AT.items()}
        found = {k: place.get(ram.get(fence - 4 * (first + k) - 4, 4) & 0xFFF0FFF0) for k in range(count)}
        return {k: v for k, v in found.items() if v is not None}

    @property
    def domain(self):
        return self.unit.memory.get(self.unit.s[0].access - 16, 4)

    def object_operand(self, name, k):
        """Operand k of an operator on objects, contexts and domains."""
        rng = self.rng
        anything = lambda: self.pick(*range(17))       # noqa: E731
        if name in ("CALL", "CALL_THRU_DOMAIN"):
            if k == 0:
                return rng.choice([4, 4, anything()])
            ad = 0
            if name == "CALL":
                domain = rng.choice([12, self.pick(2), self.pick(2)])
                ad = self.view.get(domain, 0)
            else:
                domain = rng.choice([12, 12, rng.randrange(24)]) << 2
                fences = [f for n, (_, f, *_) in {**img.OBJECT, **img.SYSTEM_OBJECT}.items()
                          if (img.Image.ad(n) ^ self.domain) & 0xFFF0FFF0 == 0]
                if fences:
                    ad = self.unit.memory.get(fences[0] - domain - 4, 4)
            codes = self.codes_of(ad)
            good = [x for x, c in codes.items() if c >= OTHER] or [2]
            index = rng.choice(good) if rng.randrange(10) else rng.choice([rng.randrange(20), 0x3FFF, 32])
            return domain | (index << 2 | rng.randrange(4)) << 16
        if name == "DELAY_PRCS":
            return rng.choice([1, 2, 3, 5, 100, 0, 0xFFFF])
        if name in gdp_switch.NAMES:
            return self.pick(7) if k == 0 else self.pick(*range(17))
        if name in gdp_port.NAMES:
            if k == 0:
                return self.pick(7)
            if name in gdp_port.SURROGATES and (k == 2 or name == "SUR_RECEIVE"):
                second = rng.choice([16 << 2, 17 << 2, self.pick(7), self.pick(7), 0])
                return second | rng.choice([18 << 2, 19 << 2, 19 << 2, self.pick(8)]) << 16
            return self.pick(*range(17))
        if name == "SEND_PSOR":
            return self.pick(16) if k == 0 else rng.choice([rng.randrange(15), rng.randrange(15), rng.getrandbits(16)])
        if name == "SET_PRCS_MODE":
            if k == 0:
                return self.pick(5)
            # trace modes and inexact control often; fault vector mode, which stops the processor, rarely
            return rng.getrandbits(2) << 4 | rng.choice([0, 0, 1]) << 13 | (rng.randrange(12) == 0) << 3 | \
                rng.choice([0, 0, rng.getrandbits(16) & ~8])
        if name in gdp_create.NAMES:
            return self.create_operand(name, k)
        if name in gdp_storage.NAMES:
            return self.storage_operand(name, k)
        if name == "SET_CTXT_MODE":
            return rng.choice([0, 0, 1, 2]) << 12 | rng.getrandbits(2) << 14 | rng.choice([0, rng.getrandbits(12)])
        if name == "ADJ_SP":
            return rng.choice([2, 4, -2, -4, 2 * rng.randrange(-8, 9), rng.randrange(-20, 20), rng.getrandbits(16)]) & 0xFFFF
        if name == "RESTRICT_RIGHTS" and k == 0:
            return rng.choice([0xFFFFFFFF, 0, rng.getrandbits(32), 1 << rng.choice([1, 2, 3, 16, 17, 18, 19])])
        if name == "MOV_TO_EDV" and k == 0:
            return rng.getrandbits(32)
        if name == "INSPECT_OBJ" and k == 1:
            place = rng.choice(self.case.aims) if self.case.aims and rng.randrange(2) else (self.case.selector, 256)
            return place[0] | rng.choice([0, max(place[1] - 20, 0), rng.randrange(max(place[1], 1) + 2)]) << 16
        if name[:9] == "ENTER_ENV":
            return rng.choice([12, 4 << 2, 12 << 2, self.pick(0, 2, 12)])
        if name == "AMPLIFY_RIGHTS" and k == 0:
            return self.pick(14)
        if name in ("AMPLIFY_RIGHTS", "RESTRICT_RIGHTS"):
            typed = [s for s, (kind, _) in self.kinds.items() if kind == 12 or kind == 0 and s >> 2 > 15]
            return rng.choice(typed) if typed and rng.randrange(3) else self.target()
        if name == "EQL_ACCESS" and k == 1 and self.near in self.view:
            same = [s for s, ad in self.view.items() if (ad ^ self.view[self.near]) & 0xFFF0FFF1 == 0]
            return rng.choice(same) if rng.getrandbits(1) else anything()
        if name in ("NULL_AD", "COPY_PRCS_GLOBALS") or name in ("COPY_AD", "MOV_TO_EDV", "RETRIEVE_TYPE_DEF") and k == 1:
            return self.target()
        if name == "RETRIEVE_TYPE_DEF":
            return self.pick(0, 12)
        self.near = anything()
        return self.near

    def storage_operand(self, name, k):
        """Operand k of an operator on locks, the interconnect or blocks, and of an indivisible one."""
        rng = self.rng
        if name in gdp_storage.ATOMIC:
            return rng.choice([rng.getrandbits(32), rng.randrange(20), 0xFFFFFFFF])
        if name in gdp_storage.LOCKS:
            if k == 0:
                weak = [s for s, ad in self.view.items() if ad & 1 and self.kinds[s][0] in (0, 12)
                        and ad & (3 << 18) != 3 << 18]
                self.near = self.case.selector if rng.randrange(6) else \
                    rng.choice(weak) if weak and rng.getrandbits(1) else self.pick(*range(17))
                return self.near
            if self.near != self.case.selector or rng.randrange(12) == 0:
                return rng.choice([0, 0x20, rng.randrange(0x1100), 0xFFFF])
            mine = img.PROCESS_ID | gdp_storage.LONG_TERM
            often = [mine] * 6 if name == "UNLOCK_OBJ" else [0] * 6
            return self.value(2, rng.choice(often + [0, mine, mine ^ 1, mine ^ 4, rng.getrandbits(16)]))[1]
        if name in ("MOV_TO_ICT", "MOV_FM_ICT"):
            if k == 0:
                found = [s for s, (kind, _) in self.kinds.items() if kind == "ict"]
                return rng.choice(found) if found and rng.randrange(10) else self.pick(*range(17))
            if k == 1:
                return rng.choice([0, 2, 4, 14, 2 * rng.randrange(16), 30, 32, 1, rng.randrange(40)])
            return rng.getrandbits(16)
        count = rng.choice([rng.randrange(64)] * 24 + [rng.randrange(64, 512), 255, 256, 2047, 2048,
                                                       rng.randrange(2048, 2600), rng.getrandbits(16), 0xFFFF])
        if k == 2:
            return count
        objects = [s for s, (kind, n) in self.kinds.items() if kind in (0, 12) and n >= 8]
        selector = rng.choice(objects) if objects and rng.randrange(3) == 0 else self.case.selector
        if rng.randrange(12) == 0:
            selector = self.pick(*range(17))
        length = self.kinds.get(selector, (None, 0))[1] or 64
        if rng.randrange(20) == 0:                     # at the end of the largest object
            return selector | rng.choice([0xFFF8, 0xFFFF, 0x10000 - 64, rng.getrandbits(16)]) << 16
        return selector | rng.randrange(max(length - (count & 0x7FF), 1) + 4) << 16

    def create_operand(self, name, k):
        """Operand k of an operator that creates an object or a refinement."""
        rng = self.rng

        def sro():
            found = [s for s, (kind, _) in self.kinds.items() if kind == 9]
            return rng.choice([0, 0, rng.choice(found or [0])]) if rng.randrange(12) else self.pick(*range(17))

        def lengths():
            data = rng.choice([rng.randrange(48)] * 12 + [rng.randrange(400), 2303, 2304, rng.getrandbits(16)])
            access = rng.choice([0, 0, 1, rng.randrange(1, 8), rng.randrange(1, 8), rng.choice([63, 0x7FFF])])
            return data | (rng.randrange(5) != 0) << 16 | access << 17

        def refinable():
            found = [s for s, (kind, n) in self.kinds.items() if kind in (0, 2, 12) and n >= 0 and self.view[s] & 1]
            typed = [s for s, (kind, _) in self.kinds.items() if kind == 12]
            return rng.choice(typed if typed and name == "CREATE_TYPED_RFN" and rng.randrange(3) else found or [0]) \
                if rng.randrange(10) else self.pick(*range(17))

        def extent():
            data, offset = rng.choice([1, 2, 4, 8, rng.randrange(1, 40)]), rng.choice([0, 0, 2, rng.randrange(40)])
            access, at = rng.choice([0, 0, 1, rng.randrange(1, 8)]), rng.choice([0, 0, 4, 8, 4 * rng.randrange(8)])
            if rng.randrange(10) == 0:
                at = rng.choice([1, 2, 0xFFFC, rng.getrandbits(16)])
            if rng.randrange(10) == 0:
                offset = rng.choice([0xFFFF, rng.getrandbits(16)])
            if rng.randrange(16) == 0:
                data = rng.choice([0x10000, rng.randrange(1, 0x10000)])
            if rng.randrange(16) == 0:
                access = rng.choice([0x7FFF, rng.getrandbits(15)])
            return (rng.randrange(5) != 0) | access << 1 | at << 16 | (data - 1) << 32 | offset << 48

        if name == "CREATE_OBJ":
            return [sro, self.target, lengths][k]()
        if name == "CREATE_TYPED_OBJ":
            return [sro, lambda: self.pick(14) | self.target() << 16, lengths][k]()
        if name == "CREATE_RFN":
            return [sro, lambda: self.target() | refinable() << 16, extent][k]()
        if k == 0:
            return self.pick(14) | sro() << 16 | self.target() << 32 | refinable() << 48
        return extent()

    def value(self, size, value):
        self.case.used += 2
        at = ca.POOL + self.case.used
        self.case.used += size + 1 & ~1
        self.image.put(at, value, size)
        return self.case.selector, at - img.DATA

    def operand_types(self, name, sizes):
        op, src, t = model.types_of(name)
        if op in ("BR", "MIR", "BREAKPOINT") or t not in model.SIZE:
            return [None] * len(sizes)
        return (src or [t] * len(sizes)) + [None] * len(sizes)

    def number(self, name, k, size):
        """A value for operand k: corner cases of its type, or small numbers."""
        rng, op = self.rng, name.split("_")[0]
        if name in core.OBJECT:
            return self.object_operand(name, k) & (1 << 8 * size) - 1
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
        code = self.codes_of(self.domain).get(k)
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
        """What a fault handler or a trace routine usually looks like. One for every context finds its
        data as the local constants, AP 4, and the process object in the defining domain, AP 3."""
        rng, out, area = self.rng, [], PROCESS_SLOT << 2
        if self.every_context and CONSTANTS in self.view and (self.view[CONSTANTS] ^ img.Image.ad("DATA")) & 0xFFFFFFF1 == 0:
            self.case.selector, area = CONSTANTS, 14 << 2 | ENTERED
            out.append(self.from_memory(f"ENTER_ENV_{ENTERED}", self.value(2, 3 << 2)))
        if here is self.codes[FAULT]:
            if rng.randrange(3) == 0:
                out.append(self.from_memory("MOV_TR", (area, 86), self.value(10, 0), fmt="00"))
            return out + [self.back((area, 48))], None               # the instruction after the faulted one
        # Trace event 4 has no place to return to: it goes to the fault handler.
        four, handler = self.value(2, 4), self.value(4, 64 << 16 | rng.choice([0, 0, 6 << 2]))
        away = [self.from_memory("BR_ISEG_WO_TRACE", handler)]
        test = self.from_memory("EQL_SO", (0, 12), four, fmt="1100")
        back = self.back((0, 8))
        jump = self.make("BR_F", "1", branch=(0, 0))
        jump = self.make("BR_F", "1", branch=(0, jump["length"] + away[0]["length"]))
        return [*out, test, jump, *away], back

    def invent(self):
        """The next instruction, with the moves that push what it takes from the stack."""
        rng, here = self.rng, self.here
        self.look()
        if self.blind and rng.randrange(8):            # only what needs no memory
            return [self.make("RET")] if rng.randrange(3) == 0 else [self.make("ONE_SO", "1")]
        if not self.free_pool():
            return [self.make("BR", branch=(1, 0xFFFF))]
        if self.core.ip in here.last:
            return [here.last[self.core.ip]]
        if here.taken >> self.core.ip & (1 << 300) - 1 and rng.randrange(5):      # other instructions are near
            return [self.make("BR", branch=(1, max(here.used_to, self.core.ip) + rng.randrange(8, 100) & 0xFFFF))]
        if self.core.ip == 64 and (rng.randrange(5) or self.image.directed):
            if here is self.codes[FAULT] or here is self.codes[TRACE]:
                first, back = self.routine(here)
                if back:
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
        local = [s for s, ad in self.view.items() if (ad ^ img.Image.ad("LOCAL2")) & 0xFFF0FFF1 == 0]
        if 47 <= k < 51 and local and self.unit.s[0].data != img.CONTEXT and rng.randrange(2):
            fmt = rng.choice(["00", "01", "011", "111"])                 # as if it had made local objects
            return [x for place in (10, 11) for x in self.with_operands("COPY_AD", fmt, wanted=[local[0], place << 2])]
        if 21 <= k < 27:
            name = rng.choice(["CALL", "CALL", "CALL_THRU_DOMAIN"])
            if self.unit.s[0].data != img.CONTEXT and rng.randrange(3) or rng.randrange(20) == 0:
                name = rng.choice(["RET", "RET", "RET", "RET_FAULT"])
        elif 27 <= k < 47:
            name = rng.choice(sorted(core.OBJECT))
            while name in ("CALL", "CALL_THRU_DOMAIN", "RET", "RET_FAULT"):
                name = rng.choice(sorted(core.OBJECT))
        elif k < 21:
            name = rng.choice(["BR_ISEG", "BR_ISEG", "BR_ISEG_WO_TRACE", "BR_ISEG_LINK", "BREAKPOINT"])
        else:
            name = rng.choice(ROWS)["mnemonic"]
            while name in core.CONTROL | core.OBJECT:
                name = rng.choice(ROWS)["mnemonic"]
            if self.rare and rng.getrandbits(1):
                name = rng.choice(self.rare)
        row = BY_NAME[name]
        wanted = [self.number(name, n, z) for n, z in enumerate(row["bytes"][:row["order"] - (name in core.WRITES)])] \
            if name in core.OBJECT and rng.randrange(6) else None
        return self.with_operands(name, rng.choice(list(enc.FORMATS[row["order"]])), wanted=wanted)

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
            except (adr.Fault, gdp_port.Unmodelled):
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
