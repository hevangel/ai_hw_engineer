#!/usr/bin/env python3
"""Programs for tb_intel_gdp_programs, executed by the reference model gdp_core.py.

gen_program_vectors.py FILE SEED INSTRUCTIONS OBJECT_ENTRIES TABLE_ENTRIES

FILE.bin holds the first memory image of each program, IMAGE bytes each. FILE is text, in hex:
  P  status start sp code_ad context_ad env1 env2 env3 process_ad processor_ad dai code_base code_length
     bad_code accesses clock                                      status: process status, context status
  I  ip sp tos_valid tos new_stream stop code selector displacement exceptional? result code_base code_length
     accesses ticks    (an instruction, a fault, a trace event, a timeout or the wake-up of an idle processor;
     stop: 1 a fault without a handler, 2 idle; ticks: of the system clock, before or during it)
  A  other write rmw address length modifier data error     (the accesses of the line before)
  K  address size value                                     (an answer known without the model)
  E  end of a program
Accesses to instructions are not listed: the testbench derives them. bad_code is the address of a
byte whose fetch gives a bus error, or ffffffff. stop: a fault without a handler. Fails if an
operator, an event or a row of the table of data operator faults never happens.
"""
import collections
import random
import sys

import gdp_programs as programs                        # noqa: I001  (sets the path of the 43202)
import gdp_address as adr
import gdp_core as core
import gdp_create
import gdp_handwritten as hand
import gdp_image as img
import gdp_port
import gdp_storage
import gdp_switch
import gen_address_vectors as av

IMAGE = img.MEMORY
EVENTS = {"spill", "pop from the register", "forward", "backward", "not taken", "handwritten", "bus error in the code",
          "bus error 0600", "exceptional result", "no error", "IP at the end", "handler", "trace event 1",
          "trace event 4", "trace event 5", "to an open object", "to a closed object", "not a context-level fault",
          "fault inside a fault", "fault of a trace event", "trace event 2", "trace event 3", "call", "return",
          "call through a refinement", "storage given back", "descriptors given back", "environment left", "lock taken",
          "change by another processor", "bus error in an operator on objects", "object lock taken",
          "object lock refused", "long block", "region beyond one move",
          "object created from the stack", "object created from a heap", "refinement created from the stack",
          "refinement created from a heap", "refinement of a refinement", "block too small", "large object", "queued", "receiver waiting",
          "sender blocked", "sender released", "forwarded", "wake-up", "port empty", "port full",
          "surrogate waits", "surrogate through a refinement",
          "suspended", "bound", "idle", "carrier waits", "timeout", "delay over", "woken by the clock", "IPC sent", "IPC refused: busy", "IPC refused: locked", "message taken along", "restart"} | {
              f"fault {c:04x}" for c in (0, 1, 2, 3, 0x20, 0x400, 0x600, 0x3880, 0x7880, 0x2080, 0x60E0, 0x20C0, 0x5F,
                                         core.DOMAIN_INDEX, 0x8043)}


JUMPS = {"forward", "backward", "to an open object", "to a closed object", "trace event 5", "trace event 2",
         "trace event 3", "call", "return", "bound"}
# Faults that the operators on objects find themselves [pp.12-18 to 12-30, spec/spec.md of the 43202]
STORE = {0x0203, 0x0204}
CALLS = {core.DOMAIN_INDEX, 0x0205, 0x0206, 0x0400, 0x8042, 0x8043, 0x8044}
RETURNS = {core.DOMAIN_INDEX, 0x0207, 0x0209, 0x0400, 0x0057, 0x0044, 0x8042, 0x8043, 0x8044, 0x804A}
# [pp.12-29 to 12-32]: OD and Store AD, and the faults of segment allocation
ALLOCATION = {0x0207, 0x8049, 0x0044, 0x020B, 0x0040, 0x0203}
SEGMENTS = {0x804B, 0x804A, 0x0209, 0x020D, 0x020E, 0x020F, 0x0208}
OWN_FAULTS = {
    "COPY_AD": STORE, "NULL_AD": {0x0203}, "MOV_TO_EDV": {0x0203}, "COPY_PRCS_GLOBALS": STORE,
    "RETRIEVE_TYPE_DEF": STORE | {0x0205}, "AMPLIFY_RIGHTS": {0x0203, 0x0206, 0x0208, 0x804E},
    "INSPECT_OBJ": {0x0205, 0x60E0, 0x6080}, "ADJ_SP": {0x3880, 0x7880}, "CALL": CALLS, "CALL_THRU_DOMAIN": CALLS,
    "RET": RETURNS, "RET_FAULT": {0x0004},
    "LOCK_OBJ": {0x0206}, "UNLOCK_OBJ": {0x0206, 0x0209}, "MOV_TO_ICT": {0x0205, 0x0206},
    "MOV_FM_ICT": {0x0205, 0x0206}, "BLK_MOV": {0x0001, 0x20C0, 0x60E0}, "COND_SEND": {0x0204, 0x0206, 0x020A},
    "COND_RECEIVE": {0x0206, 0x020A},
    "SEND": {0x0204, 0x0206, 0x020A}, "RECEIVE": {0x0206, 0x020A}, "SEND_PRCS": {0x0206, 0x020A},
    "SUR_SEND": {0x0204, 0x0205, 0x0206, 0x0207, 0x0209, 0x020A, 0x020C},
    "SUR_RECEIVE": {0x0204, 0x0205, 0x0206, 0x0207, 0x0209, 0x020A, 0x020C}, "SET_PRCS_MODE": {0x0206, 0x0208},
    "SEND_PSOR": {0x0206},
    **{name: {0x7880} for name in sorted(gdp_storage.ATOMIC)},
    "CREATE_OBJ": ALLOCATION | SEGMENTS, "CREATE_TYPED_OBJ": ALLOCATION | SEGMENTS | {0x0206, 0x0204, 0x804E},
    "CREATE_RFN": ALLOCATION | {0x0205, 0x0046, 0x0209, 0x020A, 0x0204},
    "CREATE_TYPED_RFN": ALLOCATION | {0x0206, 0x804E, 0x0205, 0x0046, 0x0208, 0x0209, 0x020A, 0x0204}}
# What the interconnect space holds: any value will do, but not 0 everywhere
INTERCONNECT = bytes((37 * k + 11) & 255 for k in range(0x1000))


class Writer:
    def __init__(self, path, rng, caches):
        self.rng, self.caches = rng, caches
        self.text, self.binary = open(path, "w"), open(path + ".bin", "wb")
        self.rows, self.own = set(), set()
        self.seen, self.names, self.steps, self.programs = collections.Counter(), collections.Counter(), 0, 0

    def line(self, kind, *values):
        self.text.write(kind + "".join(f" {int(v):x}" for v in values) + "\n")

    def accesses(self, log):
        for other, write, half, address, size, modifier, value, error in log:
            self.line("A", other, write, half > 0, address, av.BUS_LENGTH[size], modifier, value, error)

    def program(self, image, start, sp, instructions, codes, limit, end=None, answers=(), errors=False, fail_at=None, intrude=None, bad_at=None,
                clocked=True):
        """Write one program. codes: (base, length) of the instruction objects, the first one is where it
        starts. errors: it may get a bus error. fail_at, intrude: a bus error, a change by another processor
        at this access of the first instruction. bad_at: address of a byte whose fetch gives a bus error."""
        rng = self.rng
        written = self.text.tell(), self.binary.tell(), self.steps
        self.binary.write(bytes(image.ram).ljust(IMAGE, b"\0"))
        u = programs.make_unit(bytearray(image.ram), image.code, image.context, data_entries=self.caches[0],
                               table_entries=self.caches[1])
        u.registers_space.ram[:] = INTERCONNECT
        c = programs.make_core(image, u, start, sp)
        clock = getattr(image, "clock", None)
        c.system_clock = rng.choice([rng.randrange(8)] * 15 + [300]) if clock is None else clock
        bad = bad_at
        if errors and rng.randrange(6) == 0:
            base, length = codes[0] if rng.randrange(2) else rng.choice(codes)
            bad = base + rng.randrange(8, length - 4) if length > 20 else None
        envs = [image.get(u.s[0].access - 4 * (5 + e), 4) for e in (1, 2, 3)]
        self.line("P", c.process_status << 16 | c.status, start, sp, image.code, image.context, *envs,
                  image.ad("PROCESS"), programs.PROCESSOR_AD, c.period << 16 | c.dai, u.s[6].data, u.s[6].data_length,
                  0xFFFFFFFF if bad is None else bad, len(u.log), c.system_clock)
        self.accesses(u.log)
        first = {b: bytes(u.memory.ram[b:b + n]) for b, n in codes}
        stopped, new = None, True
        for n in range(limit):
            code = u.s[6]
            place, traced = (code.data, c.ip), c.trace_next
            ins, late = instructions.get(place), c.expired  # late: the service period has ended instead
            if ins is None or "fault" not in ins and c.ip + ins["length"] > 8 * code.data_length or \
                    not (code.allocated and code.usable):
                break                                  # not known, or its descriptor has been changed
            fetch = []
            if new and not late:                       # the first fetch sets Accessed
                stream, u.log = code.data + (c.ip >> 4) * 2, []
                u.fail_at = None
                u.mark(code, False, (0, 0))
                fetch = u.log
            u.log, u.accesses = [], 0
            u.fail_at = rng.randrange(1, rng.choice([8, 8, 40, 110])) if errors and rng.randrange(150) == 0 else None
            u.intrude = {}
            if n == 0 and (fail_at or intrude):
                u.fail_at, u.intrude = fail_at, intrude or {}
            last = code.data + min((c.ip + ins["length"] - 1) // 8, code.data_length - 1)
            if bad is not None and not late and bad >= stream and last >= bad - (bad - stream) % 4 and not traced:
                self.seen["bus error in the code"] += 1
                ins = {"name": ins["name"], "fault": adr.BUS_ERROR, "length": ins["length"]}
            # the answers of a hand-written program hold for a clock that it sets itself
            c.ticks = ticks = getattr(image, "ticks", {}).get(n, 0) if answers or not clocked else \
                rng.choice([0] * 9 + [1, 1, 2, 5])
            try:
                c.step(ins)
            except gdp_port.Unmodelled:                # the processor would go on for ever, or stops
                self.forget(written)
                return
            except adr.Fault as f:
                stopped = f
            if any(bytes(u.memory.ram[b:b + len(x)]) != x for b, x in first.items()):
                # Instructions that are in the buffer already would still be the old ones.
                self.seen["program changes itself"] += 1
                stopped = None
                break
            fault = c.fault
            new = traced or fault is not None or bool(c.events & JUMPS) or late and new
            ticks = self.counted(c, u, ticks)
            u.log = fetch + u.log
            shown = (fault.code, fault.selector, fault.displacement) if stopped else (0, 0, 0)
            special = getattr(fault, "exceptional", None)
            self.seen["exceptional result"] += special is not None
            self.line("I", c.ip, c.sp, c.tos is not None, c.tos or 0, new, 2 if c.halted else stopped is not None, *shown,
                      stopped is not None and special is not None, special or 0, u.s[6].data, u.s[6].data_length, len(u.log),
                      ticks)
            self.accesses(u.log)
            self.steps += 1
            self.seen["change by another processor"] += any(a[-1] == 2 for a in u.log)
            self.names[ins["name"]] += not traced and not late
            self.seen.update(e for e in c.events if not e.startswith("no handler"))
            self.seen["fault inside a fault"] += any(e.startswith("no handler") for e in c.events)
            self.seen["fault of a trace event"] += traced and fault is not None
            if c.ip > 65500:
                self.seen["IP at the end"] += 1
            if fault:
                self.seen[f"fault {fault.code:04x}"] += 1
                if not traced and not late:
                    self.own.add((ins["name"], fault.code))
                if fault.code < 4:
                    self.rows.add((ins["name"], fault.code))
                if fault.code == adr.BUS_ERROR and u.log and u.log[-1][-1] == 1:
                    self.seen["bus error 0600"] += 1
                    self.seen["bus error in an operator on objects"] += n == 0 and fail_at is not None
            # an idle processor looks again when the system clock has advanced
            wakes = list(getattr(image, "wakes", []))
            while c.halted and not stopped and (wakes if answers else clocked and rng.randrange(4)):
                if not self.wake(c, u, wakes.pop(0) if answers else rng.choice([1, 1, 2, 4, 9]), written):
                    return
                new = True
            if stopped or c.halted or place == end and not traced and not late and not fault:  # the last one of a hand-written program
                break
        for address, size, value in answers:
            if u.memory.get(address, size) != value:
                raise SystemExit(f"model: {address:x} holds {u.memory.get(address, size):x}, not {value:x}")
            self.line("K", address, size, value)
        self.seen["idle at the end" if c.halted else "no error" if stopped is None else "stopped by a fault"] += 1
        self.line("E")
        self.programs += 1

    def forget(self, written):
        """The model does not cover what came: the program is left out."""
        self.text.seek(written[0])
        self.text.truncate()
        self.binary.seek(written[1])
        self.binary.truncate()
        self.steps = written[2]

    def counted(self, c, u, ticks):
        """The testbench gives the ticks at the first read of a step. A step without one gets none."""
        if ticks and not any(not a[1] for a in u.log):
            c.system_clock = c.system_clock - ticks & 0xFFFF
            c.used -= ticks
            return 0
        return ticks

    def wake(self, c, u, ticks, written):
        u.log, u.accesses, u.fail_at, u.intrude = [], 0, None, {}
        c.ticks = ticks
        try:
            c.look_again()
        except (gdp_port.Unmodelled, adr.Fault):
            self.forget(written)
            return False
        self.seen["woken by the clock"] += not c.halted
        self.seen.update(c.events)
        self.line("I", c.ip, c.sp, c.tos is not None, c.tos or 0, not c.halted, 2 if c.halted else 0, 0, 0, 0, 0, 0,
                  u.s[6].data, u.s[6].data_length, len(u.log), ticks)
        self.accesses(u.log)
        self.steps += 1
        return True

    def every_step(self, share):
        """Each operator on objects alone: with a bus error at each of its accesses, and with other
        values in each place that it reads. share: how many of these, as a fraction."""
        rng = self.rng
        for snap, instructions, codes, ins, events in programs.single_steps(rng, core.OBJECT,
                                                                  [make() for make in (*hand.CONTEXTS, hand.switching_away)]):
            def run(image, **what):
                limit = rng.randrange(1, 5)            # and what the new registers do next
                try:
                    self.program(image, image.start, image.sp, instructions, codes, limit, **what)
                except adr.Fault:                      # these registers cannot be loaded at all
                    self.undo()
            run(snap)
            u = programs.make_unit(bytearray(snap.ram), snap.code, snap.context, data_entries=self.caches[0],
                                   table_entries=self.caches[1])
            c, u.log = programs.make_core(snap, u, snap.start, snap.sp), []
            c.step(ins)                                # its accesses with empty caches
            log = u.log
            long = ins["name"] in ("BLK_MOV", *gdp_create.NAMES)
            part = min(1.0, 64 / len(log)) if long else 1.0       # not every access of a long one
            for k in range(1, len(log) + 1):
                if rng.random() < share * part:
                    run(snap, fail_at=k)
            places = {(a[3], a[4]): k for k, a in enumerate(log, 1) if not a[0] and not a[1]}
            if ins["name"] == "BLK_MOV" and len(places) > 24:
                first_ones = list(places.items())[:16]
                places = dict(first_ones + rng.sample(list(places.items())[16:], 8))
            for (address, size), k in places.items():
                bits = 8 * size
                old = snap.get(address, size)
                always, sometimes = set(), {old ^ 1 << rng.randrange(bits), rng.choice([0, rng.getrandbits(bits)])}
                if size == 4:                          # an access descriptor, or a header: rights and valid bit
                    always = {old ^ 1, old ^ 2, old ^ 4, old ^ 1 << 19}
                    sometimes |= {old ^ 1 << b for b in rng.sample([3, 16, 18], 2)}
                elif size == 8 and address % 16:       # an object descriptor: type, level
                    always = {old ^ 1 << rng.randrange(5)}
                    sometimes |= {old | 0xFFFF << 16}
                elif size == 8:                        # entry type, valid bit; both lengths
                    always = {old & ~(0xFFFF << 32) | 7 << 32, old & ~(0xFFFF << 48) | 3 << 48}
                    sometimes |= {old ^ 1 << rng.randrange(6)}
                elif ins["name"] == "ADJ_SP":
                    always = {0x7FF0, 0x8000}
                always |= self.limits(ins["name"], address, size, old, log, [b for b, _ in codes], snap)
                for value in always | {v for v in sometimes if rng.random() < 1.5 * share}:
                    other = snap.copy()
                    other.put(address, value, size)
                    run(other)
            if ins["name"] in ("RET", "RET_FAULT"):
                for mode in (2, 3):                    # with a trace event before it
                    other = snap.copy()
                    other.put(img.PROCESS + 20, mode << 4 | 1 << 6, 2)
                    run(other)
            for (address, size), k in places.items():  # an object of a high level, without Unchecked Copy Rights
                ad = snap.get(address, size)
                if ins["name"] in OWN_FAULTS and size == 4 and ad & 1 and snap.entry_of(ad):
                    for level in (0xFFFF, *range(6)):        # small ones: also the same level as the target's
                        other = snap.copy()
                        other.put(address, ad & ~(1 << 17), 4)
                        other.put(snap.entry_of(ad) + 10, level, 2)
                        run(other)
            store = log[-1][3] if log[-1][1] and log[-1][4] == 4 else None
            if store and ins["name"] in OWN_FAULTS:    # a place that must not be overwritten
                other = snap.copy()
                other.put(store, img.Image.ad("DATA") & ~(1 << 16), 4)
                run(other)
            halves = [k for k, a in enumerate(log, 1) if a[2] == 1 and not a[1] and a[4] != 1]
            if ins["name"] == "AMPLIFY_RIGHTS":
                run(snap, intrude={halves[-1]: rng.getrandbits(32)})
            if ins["name"] in gdp_port.NAMES | gdp_switch.NAMES:    # the port, or a later one, is locked by another processor
                ports = [k for k in halves
                         if log[k - 1][3] in [img.SYSTEM_OBJECT[n][1] for n in ("PORT", "PORT2", "SC1", "SC2")] + [img.READY_OBJECT["DPORT"][1]]]
                for k in ports:
                    for tries in (2, 33):
                        run(snap, intrude={k: rng.getrandbits(14) << 2 | 1, k + 2 * tries: 0})
            if ins["name"] == "LOCK_OBJ" and halves:      # not if it came to a fault first
                for tries in (1, 2, 32, 33):           # another one holds this lock for so many tries
                    run(snap, intrude={halves[-1]: rng.getrandbits(14) << 2 | rng.randrange(1, 4), halves[-1] + 2 * tries: 0})
            if ins["name"] in gdp_create.NAMES and halves:
                run(snap, intrude={halves[-1]: rng.getrandbits(8 * log[halves[-1] - 1][4])})
                for at in (k for k in halves if log[k - 1][3] == img.SYSTEM_OBJECT["HEAP"][1]
                           or log[k - 1][3] == img.SYSTEM_OBJECT["PSO"][1]):
                    for tries in (1, 32, 33):
                        run(snap, intrude={at: rng.getrandbits(14) << 2 | 1, at + 2 * tries: 0})
                    break
            if "storage given back" in events:
                at = next(k for k in halves if log[k - 1][3] == img.SYSTEM_OBJECT["PSO"][1])
                for tries in (1, 2, 32, 33):           # the lock of the storage object is taken so often
                    run(snap, intrude={at: rng.getrandbits(14) << 2 | rng.randrange(1, 4), at + 2 * tries: 0})

    @staticmethod
    def limits(name, address, size, old, log, codes, snap):
        """Values on both sides of a limit that the operator checks itself."""
        if name[:3] == "RET" and address == img.SYSTEM and size == 4:        # the object table header
            return {old ^ 4, old ^ 8}
        if name in gdp_create.NAMES:
            heap = [img.SYSTEM_OBJECT[n][1] for n in ("HEAP", "PSO")]
            if address in (img.SYSTEM, img.HEAP_AT) and size == 4:            # the header: no entry left
                return {old & 0xFFFFF, old & 0xFFFFF | img.STACK_END << 20}
            if address - 2 in heap or address - 4 in heap:                    # block indices of the storage
                return {0, 0xFFF, old + 1, old + 5}
            # The bytes that are taken, from the block that changes: a claim and a block of just this size
            total = 0
            for a in log:
                if a[1] and a[4] == 4 and any(a[3] - base - 16 * k in (0, 4) for base in heap for k in (1, 2, 3)):
                    total = abs(a[6] - snap.get(a[3], 4))
            if address == img.SYSTEM_OBJECT["SCO"][1]:
                return {0, 31, 32, 33, 1 << 31} | ({total, total - 1} if total else set())
            if total and size == 4 and any(address == base + 16 * k + 4 for base in heap for k in (1, 2, 3)):
                begin = snap.get(address - 4, 4)
                return {begin + total, begin + total - 8, 0x1000008}          # the last: beyond memory, B65
            if any(address == base + 16 * k + 8 for base in heap for k in (1, 2, 3)):
                return {old ^ 1, old ^ 2}
        mine = img.PROCESS_ID | gdp_storage.LONG_TERM
        if name in gdp_storage.LOCKS and size == 2:    # a lock of this process, and of others
            return {0, mine, mine ^ 1, mine ^ 3, mine ^ 4}
        if name == "AMPLIFY_RIGHTS" and size == 4:     # the upper bits of a type
            return {old ^ 1 << 13, old ^ 1 << 15}
        if name == "INSPECT_OBJ" and size == 4 and log[-1][1]:              # the displacement in the target
            base = log[-1][3] - 12 - (old >> 16)
            for ad in (snap.get(a[3], 4) for a in log if a[4] == 4 and not a[1]):
                entry = snap.get(snap.entry_of(ad), 8) if ad & 1 and snap.entry_of(ad) else 0
                if entry & 3 == 3 and entry >> 8 & 0xFFFFFF == base:
                    length = (entry >> 32 & 0xFFFF) + 1
                    return {old & 0xFFFF | length - n << 16 for n in (16, 19, 20) if length >= n}
        if name[:4] == "CALL" and size == 4 and address in codes:           # lengths of the new context
            most = snap.get(img.PROCESS + 4, 4)
            pairs = [(data, 79) for data in (14, 15, 16, most & 0xFFFF, (most & 0xFFFF) + 1)]
            pairs += [(127, access) for access in (62, 63, 64, most >> 16, (most >> 16) + 1)]
            return {access << 16 | data for data, access in pairs if data < 1 << 16 and access < 1 << 16}
        return set()

    def undo(self):
        """Take back the image of a program that could not start."""
        self.binary.seek(-IMAGE, 1)
        self.binary.truncate()


def main():
    path, seed, count, *caches = sys.argv[1], *map(int, sys.argv[2:6])
    rng = random.Random(seed)
    w = Writer(path, rng, caches)
    for make in hand.ALL:
        image, start, instructions, end, answers = make()
        w.program(image, start, img.STACK, instructions, [(b, 8) for b in {b for b, _ in instructions}], 100000, end, answers)
        w.seen["handwritten"] += 1
    for make in hand.ALL[:4]:                          # again, with a byte of the code that cannot be read
        image, start, instructions, end, _ = make()
        w.program(image, start, img.STACK, instructions, [(b, 8) for b in {b for b, _ in instructions}], 100000, end,
                  bad_at=img.CODE + 8 + rng.randrange(8))
    for p in programs.data_faults(rng):
        w.program(p.image, p.start, p.sp, p.instructions, [(c.base, c.size) for c in p.codes.values()], 200, clocked=False)
    w.every_step(0.4)
    data = [r["mnemonic"] for r in programs.ROWS if r["mnemonic"] not in core.CONTROL | core.OBJECT]
    while w.steps < count:
        p = programs.Program(rng, faulty=rng.randrange(3) == 0, low_stack=True)
        p.rare = sorted(data, key=lambda n: w.names[n])[:10]
        p.grow(60, rng.choice([5, 60]))
        w.program(p.image, p.start, p.sp, p.instructions, [(c.base, c.size) for c in p.codes.values()], 200, errors=True)
    print(f"{w.programs} programs, {w.steps} instructions;", ", ".join(f"{k} {v}" for k, v in sorted(w.seen.items())))
    missing = sorted(EVENTS - set(w.seen)) + [r["mnemonic"] for r in programs.ROWS if not w.names[r["mnemonic"]]]
    missing += [f"{n} {c:04x}" for n, codes in OWN_FAULTS.items() for c in sorted(codes) if (n, c) not in w.own]
    missing += [r for r in programs.fault_rows() if (r[0], core.DATA_FAULT[r[1]]) not in w.rows]
    if missing:
        print("NEVER HAPPENED:", missing)
    return bool(missing)


if __name__ == "__main__":
    sys.exit(main())
