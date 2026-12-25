"""Random programs for the GDP, made while the reference model executes them.

Each new instruction is tried on a copy of the model. One that faults is mostly dropped, so
programs grow long. Values that an instruction needs on the stack are pushed by moves before
it. The finished program is then executed again from its first memory image; that second run
is the one that tests use.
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


def make_unit(ram, code_ad, context_ad, **caches):
    """The registers as the test loads them; environments may stay empty."""
    memory = img.Image(size=0)
    memory.ram = ram
    u = adr.Unit(memory, registers=img.Image(size=0), **caches)
    u.registers_space.ram = bytearray(0x1000)
    u.set_base(7, img.DIRECTORY, 15 * 16)
    u.resolve(6, code_ad)
    u.resolve(0, context_ad)
    for env in (1, 2, 3):
        try:
            u.resolve(env, memory.get(img.CONTEXT - 4 * (5 + env), 4))
        except adr.Fault:
            pass
    return u


class Tee(img.Image):
    """Writes also go to a second memory."""
    live = None

    def put(self, address, value, size):
        super().put(address, value, size)
        if self.live is not None:
            self.live[address:address + size] = value.to_bytes(size, "little")


class Program:
    def __init__(self, rng, faulty=False, low_stack=False):
        self.rng = rng
        self.case = ca.Case(rng, faulty)
        i = self.image = self.case.image
        i.__class__ = Tee
        self.high = rng.randrange(6) == 0
        base, size = img.CODE, rng.choice([512, 512, rng.randrange(60, 512)])
        start = 64 + rng.randrange(16)
        if self.high:                                  # near the end of the largest object
            i.ram += bytes(8192)
            base, size = HIGH_CODE, 8192
            start = 65536 - rng.randrange(200, 2500)
            i.put(base + 4, img.STACK, 2)              # initial stack pointer in the header
        entry = img.Image.entry("CODE")
        i.put(entry, img.descriptor(base, size, 0, 3, 1), 16)
        self.code, self.size, self.start = base, size, start
        length = img.OBJECT["CONTEXT"][2]
        self.sp = img.STACK + 2 * rng.choice([0, 0, rng.randrange(20), (length - img.STACK) // 2 - rng.randrange(9)])
        if low_stack and rng.randrange(4) == 0:        # AdaPX does not go below the first element (B35)
            self.sp = 2 * rng.randrange(8)
        for k in range(img.STACK, length, 2):
            i.put(img.CONTEXT + k, rng.getrandbits(16), 2)
        i.put(img.CONTEXT + 2, self.sp, 2)
        self.status = rng.choice([0, 0, 1, 2]) << 12 | rng.choice([0, 0, 1, 2, 3]) << 14
        self.trap = rng.randrange(5) == 0
        i.put(img.CONTEXT, self.status, 2)
        i.inexact_fault(self.trap)
        self.near = None
        i.live = bytearray(i.ram)
        self.instructions, self.last = {}, {}
        self.unit = make_unit(i.live, i.code, i.context)
        self.core = core.Core(self.unit, start, self.sp, self.status, self.trap)
        self.used_to, self.taken = start, 0            # taken: bits of the instructions, as a mask

    # ------------------------------------------------------------ making it
    def grow(self, steps, fault_rate=60):
        executed = 0
        while executed < steps:
            if self.core.ip in self.instructions:
                n = self.attempt(None)
            else:
                state = self.save()
                n = self.attempt(self.invent())
                if n == -2 or n < 0 and self.rng.randrange(fault_rate):
                    self.restore(state)
                    executed += 0.05                   # never without an end
                    continue
            if n <= 0:
                break
            executed += n
        self.image.live = None

    def save(self):
        u, c, i = self.unit, self.core, self.image
        memory, u.memory = u.memory, None
        copies = copy.deepcopy(u)
        u.memory = memory
        return copies, (c.ip, c.sp, c.tos), bytes(i.ram), bytes(i.live), dict(self.instructions), self.case.used, \
            self.used_to, self.taken

    def restore(self, state):
        copies, regs, ram, live, self.instructions, self.case.used, self.used_to, self.taken = state
        copies.memory = self.unit.memory
        self.unit = self.core.unit = copies
        self.core.ip, self.core.sp, self.core.tos = regs
        self.image.ram[:], self.image.live[:] = ram, live

    def attempt(self, new):
        """Place the instructions and execute them. Returns their number, or -1 after a fault, or
        -2 if the program would no longer be what the model executes."""
        c, count = self.core, 0
        if new is None:
            new = [self.instructions[c.ip]]
        else:
            at = c.ip
            for ins in new:
                bits = (1 << ins["length"]) - 1 << at
                if self.taken & bits:
                    return -2
                self.taken |= bits
                self.place(ins, at)
                at += ins["length"]
        for _ in new:
            try:
                c.run(self.instructions[c.ip])
            except adr.Fault:
                return -1
            count += 1
            inside = c.ip not in self.instructions and self.taken >> c.ip & 1
            if self.touched_code() or inside or c.ip < 64:         # 64: end of the header
                return -2
        return count

    def touched_code(self):
        """A write into the instruction object is seen only after a branch: not tested here."""
        return bytes(self.unit.memory.ram[self.code:self.code + self.size]) != \
            bytes(self.image.ram[self.code:self.code + self.size])

    def place(self, ins, at):
        end = 8 * self.size
        value, room = ins["bits"], max(end - at, 0)
        if ins["length"] > room:                       # the object ends inside it
            ins = {"fault": core.FETCH_FAULT, "length": ins["length"], "name": "cut"}
            value &= (1 << room) - 1
        if room:
            first, shift = self.code + at // 8, at % 8
            size = min((shift + ins["length"] + 7) // 8, self.code + self.size - first)
            old = self.image.get(first, size)
            mask = (1 << ins["length"]) - 1 << shift
            self.image.put(first, (old & ~mask | value << shift) & (1 << 8 * size) - 1, size)
        self.instructions[at] = ins
        self.used_to = max(self.used_to, at + ins["length"])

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
        if op in ("BR", "MIR") or t not in model.SIZE:
            return [None] * len(sizes)
        return (src or [t] * len(sizes)) + [None] * len(sizes)

    def number(self, name, k, size):
        """A value for operand k: corner cases of its type, or small numbers."""
        rng, op = self.rng, name.split("_")[0]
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

    def invent(self):
        """The next instruction, with the moves that push what it takes from the stack."""
        rng = self.rng
        if not self.free_pool():
            return [self.make("BR", branch=(1, 0xFFFF))]
        if self.core.ip in self.last:
            return [self.last[self.core.ip]]
        if self.high and rng.randrange(8) == 0:
            return [self.at_the_end()]
        k = rng.randrange(100)
        if k < 14:
            return self.invent_branch()
        if k == 14 and rng.randrange(12) == 0:           # A8: 01111, 10111, 11111 of class 0100
            return [{"fault": core.FETCH_FAULT, "name": "undefined", "bits": rng.choice([15, 23, 31]) << 7 |
                     7 << 4 | 4, "length": 12}]
        row = rng.choice(ROWS)
        while row["mnemonic"] in core.FLOW:
            row = rng.choice(ROWS)
        name = row["mnemonic"]
        fmt = rng.choice(list(enc.FORMATS[row["order"]]))
        return self.with_operands(name, fmt)

    def at_the_end(self):
        """Go to an instruction whose last bit is mostly the last one that can be addressed."""
        rng = self.rng
        name, fmt = rng.choice([("ZRO_SO", "1"), ("ONE_C", "1"), ("XOR_SO", "1011"), ("MOV_O", "111"), ("BR", None),
                                ("BR_T", "1"), ("BR_F", "1"), ("BR_INDIRECT", "1")])
        length = self.make(name, fmt, branch=(0, 0) if name in ("BR", "BR_T", "BR_F") else None)["length"]
        at = 65536 - length - (rng.randrange(6) == 0)
        branch = None
        if name in ("BR", "BR_T", "BR_F"):
            branch = 0, rng.choice([a for a in self.instructions if a > at - 512] or [at - 300]) - at & 0x3FF
        self.last[at] = self.make(name, fmt, branch=branch)
        return self.make("BR", branch=(1, at))

    def with_operands(self, name, fmt, branch=None, wanted=None):
        rng, row = self.rng, BY_NAME[name]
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
                value = self.number(name, n - 1, size) if wanted is None else wanted
                if wanted is not None or k < (0 if target else 4):       # a good value in the pool
                    place = self.value(size, value)
                    refs[p], encoded[p] = (0, place[0], place[1], None, None), enc.scalar(*place)
                else:
                    refs[p], encoded[p] = self.case.reference(size, target, stack)
                pops += [(2, v) for v in stack]
            elif not target or name in core.MODIFIES:
                pops.append((size, self.number(name, n - 1, size) if wanted is None else wanted))
        if name[:3] == "SAV":
            pops.append((sizes[0], rng.getrandbits(8 * sizes[0])))
        order = sorted(refs)
        main = self.make(name, fmt, [refs[p] for p in order], [encoded[p] for p in order], branch)
        if pops and rng.randrange(12) == 0:
            pops = pops[:rng.randrange(len(pops))]     # take what is there
        return [self.move(*v) for v in reversed(pops)] + [main]

    def invent_branch(self):
        rng, here = self.rng, self.core.ip
        name = rng.choice(["BR", "BR_T", "BR_T", "BR_F", "BR_F", "BR_INDIRECT"])
        k = rng.randrange(20)
        old = [a for a in self.instructions if a < here]
        if k < 9:
            target = max(here, self.used_to) + rng.randrange(150, 300)
        elif k < 15 and old:
            target = rng.choice(old)
        elif k == 15:
            target = rng.getrandbits(16)
        elif k == 16:
            target = 8 * self.size - rng.choice([0, 0, 0, 1, rng.randrange(-20, 100)]) & 0xFFFF
        else:
            target = max(here, self.used_to) + rng.randrange(120, 400)
        target &= 0xFFFF
        if name == "BR_INDIRECT":
            return self.with_operands(name, rng.choice("01"), wanted=target)
        branch = (1, target)
        if name == "BR":
            if -512 <= target - here < 512 and rng.randrange(4) or rng.randrange(20) == 0:
                branch = (0, target - here & 0x3FF)
            return [self.make(name, branch=branch)]
        flag = rng.getrandbits(8) if rng.randrange(4) == 0 else rng.getrandbits(1)
        out = self.with_operands(name, rng.choice("01"), branch, flag)
        at = here + sum(i["length"] for i in out[:-1])
        if -512 <= target - at < 512 and rng.randrange(4) or rng.randrange(20) == 0:
            out[-1] = self.make(name, out[-1]["fmt"], out[-1]["refs"], self.again(out[-1]), (0, target - at & 0x3FF))
        return out

    @staticmethod
    def again(ins):
        """The encoded references of a branch, whose operand is always a pool value."""
        return [enc.scalar(r[1], r[2]) for r in ins["refs"]]

    # ------------------------------------------------------- the second run
    def replay(self, **caches):
        """Fresh model of the finished program, with its own memory."""
        u = make_unit(bytearray(self.image.ram), self.image.code, self.image.context, **caches)
        return core.Core(u, self.start, self.sp, self.status, self.trap)
