#!/usr/bin/env python3
"""Programs for tb_intel_gdp_programs, executed by the reference model gdp_core.py.

gen_program_vectors.py FILE SEED INSTRUCTIONS OBJECT_ENTRIES TABLE_ENTRIES

FILE.bin holds the first memory image of each program, IMAGE bytes each. FILE is text, in hex:
  P  mode start sp code_ad context_ad env1 env2 env3 code_base code_length bad_code accesses
  I  ip sp tos_valid tos new_stream fault code selector displacement post_sp exceptional? result accesses
  A  other write rmw address length modifier data error     (the accesses of the line before)
  K  address size value                                     (an answer known without the model)
  E  end of a program
Accesses to instructions are not listed: the testbench derives them. bad_code is a byte whose
fetch gives a bus error, or ffffffff. Fails if an operator or an event never happens.
"""
import collections
import random
import sys

import gdp_programs as programs                        # noqa: I001  (sets the path of the 43202)
import gdp_address as adr
import gdp_core as core
import gdp_handwritten as hand
import gdp_image as img
import gen_address_vectors as av

IMAGE = 0x12000
EVENTS = {"spill", "pop from the register", "forward", "backward", "not taken", "handwritten", "bus error in the code",
          "bus error 0600", "exceptional result", "no error", "IP at the end"} | {
              f"fault {c:04x}" for c in (0, 1, 2, 3, 0x20, 0x400, 0x600, 0x3880, 0x7880, 0x2080, 0x60E0, 0x20C0, 0x5F)}


class Writer:
    def __init__(self, path, rng, caches):
        self.rng, self.caches = rng, caches
        self.text, self.binary = open(path, "w"), open(path + ".bin", "wb")
        self.seen, self.names, self.steps, self.programs = collections.Counter(), collections.Counter(), 0, 0

    def line(self, kind, *values):
        self.text.write(kind + "".join(f" {int(v):x}" for v in values) + "\n")

    def accesses(self, log):
        for other, write, half, address, size, modifier, value, error in log:
            self.line("A", other, write, half > 0, address, av.BUS_LENGTH[size], modifier, value, error)

    def program(self, image, start, sp, instructions, code_base, limit, end=None, answers=(), status=0, trap=False):
        """Write one program. Random ones get a bus error now and then."""
        rng = self.rng
        self.binary.write(bytes(image.ram).ljust(IMAGE, b"\0"))
        u = programs.make_unit(bytearray(image.ram), image.code, image.context, data_entries=self.caches[0],
                               table_entries=self.caches[1])
        c = core.Core(u, start, sp, status, trap)
        length = u.s[6].data_length
        bad = rng.randrange(8, length - 4) if end is None and rng.randrange(6) == 0 and length > 20 else None
        envs = [image.get(img.CONTEXT - 4 * (5 + e), 4) for e in (1, 2, 3)]
        self.line("P", trap << 4 | (status >> 14) << 2 | status >> 12 & 3, start, sp, image.code, image.context, *envs, code_base, length,
                  0xFFFFFFFF if bad is None else bad, len(u.log))
        self.accesses(u.log)
        first = bytes(u.memory.ram[code_base:code_base + length])
        stream, fault = (start >> 4) * 2, None
        u.log = []
        u.mark(u.s[6], False, (0, 0))                  # the first fetch sets Accessed
        fetch = u.log
        for _ in range(limit):
            ins = instructions.get(c.ip)
            if ins is None:
                break
            before, u.log, u.accesses = (c.ip, c.sp, c.tos), [], 0
            u.fail_at = rng.randrange(1, 8) if end is None and rng.randrange(150) == 0 else None
            last = min((c.ip + ins["length"] - 1) // 8, length - 1)
            c.events = set()
            try:
                if bad is not None and bad >= stream and last >= bad - (bad - stream) % 4:
                    self.seen["bus error in the code"] += 1
                    c.post_sp = c.sp
                    raise adr.Fault(adr.BUS_ERROR)
                c.run(ins)
            except adr.Fault as f:
                fault = f
            if bytes(u.memory.ram[code_base:code_base + length]) != first:
                # Instructions that are in the buffer already would still be the old ones.
                self.seen["program changes itself"] += 1
                break
            flow = bool(c.events & {"forward", "backward"}) and fault is None
            if flow:
                stream = (c.ip >> 4) * 2
            u.log, fetch = fetch + u.log, []
            place = (fault.code, fault.selector, fault.displacement, c.post_sp) if fault else (0, 0, 0, 0)
            special = getattr(fault, "exceptional", None)
            self.seen["exceptional result"] += special is not None
            self.line("I", c.ip, c.sp, c.tos is not None, c.tos or 0, flow, fault is not None, *place,
                      special is not None, special or 0, len(u.log))
            self.accesses(u.log)
            self.steps += 1
            self.names[ins["name"]] += 1
            self.seen.update(c.events)
            if c.ip > 65500:
                self.seen["IP at the end"] += 1
            if fault:
                self.seen[f"fault {fault.code:04x}"] += 1
                if fault.code == adr.BUS_ERROR and u.log and u.log[-1][-1]:
                    self.seen["bus error 0600"] += 1
                break
            if before[0] == end:                       # the last instruction of a hand-written one
                break
        for address, size, value in answers:
            if u.memory.get(address, size) != value:
                raise SystemExit(f"model: {address:x} holds {u.memory.get(address, size):x}, not {value:x}")
            self.line("K", address, size, value)
        self.seen["no error" if fault is None else "ended by a fault"] += 1
        self.line("E")
        self.programs += 1


def main():
    path, seed, count, *caches = sys.argv[1], *map(int, sys.argv[2:6])
    rng = random.Random(seed)
    w = Writer(path, rng, caches)
    for make in hand.ALL:
        image, start, instructions, end, answers = make()
        w.program(image, start, img.STACK, instructions, img.CODE, 100000, end, answers, image.get(img.CONTEXT, 2))
        w.seen["handwritten"] += 1
    while w.steps < count:
        p = programs.Program(rng, faulty=rng.randrange(3) == 0, low_stack=True)
        p.grow(60, rng.choice([5, 60]))
        w.program(p.image, p.start, p.sp, p.instructions, p.code, 200, status=p.status, trap=p.trap)
    print(f"{w.programs} programs, {w.steps} instructions;", ", ".join(f"{k} {v}" for k, v in sorted(w.seen.items())))
    missing = sorted(EVENTS - set(w.seen)) + [r["mnemonic"] for r in programs.ROWS if not w.names[r["mnemonic"]]]
    if missing:
        print("NEVER HAPPENED:", missing)
    return bool(missing)


if __name__ == "__main__":
    sys.exit(main())
