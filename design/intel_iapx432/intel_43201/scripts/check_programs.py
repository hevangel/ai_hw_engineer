#!/usr/bin/env python3
"""Compare the model of whole instructions (gdp_core.py) with the AdaPX emulator.

check_programs.py PATH/libadapx.so [instructions per process]

Programs run on both, one step at a time: random ones, and one for each fault of each data
operator. After each step the place of the next instruction, the stack pointer, the stack, the
context and process status and the rest of the memory must agree; after a fault with a handler
also every field of the fault data area. See check_adapx.py for AdaPX.
"""
import collections
import ctypes as C
import multiprocessing
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE]
import gdp_programs as programs                        # noqa: E402  (sets the path of the 43202)
import check_microcode as mc                           # noqa: E402
import gdp_address as adr                              # noqa: E402
import gdp_core as core                                # noqa: E402
import gdp_image as img                                # noqa: E402
import gdp_space as space                              # noqa: E402

U32 = C.c_uint32


class AdaPX:
    def __init__(self, lib, image, start):
        self.lib, self.image, self.ram = lib, image, bytearray(image.ram)
        self.buffer = (C.c_uint8 * len(self.ram)).from_buffer(self.ram)
        self.state = lib.adapx_create(start)

    def get(self, address, size):
        return int.from_bytes(self.ram[address:address + size], "little")

    def step(self):
        ip, detail = U32(), U32()
        status = self.lib.adapx_machine_step(self.state, self.buffer, len(self.ram), 1, self.image.code,
                                             self.image.context, C.byref(ip), C.byref(detail))
        return status, ip.value


AREA = img.FAULT_AREA


def comparable(ram):
    r = bytearray(ram)
    for at in [img.DIRECTORY + 16 * d for d in range(16)] + [img.OBJECTS + 16 * k for k in range(16)] + [img.PROCESSORS + 16] + \
              [0x4000 + 16 * t for t in range(len(space.TABLES) * space.ENTRIES)]:
        r[at] &= 0x3F                                  # Accessed and Altered
    sp = int.from_bytes(r[img.CONTEXT + 2:img.CONTEXT + 4], "little")
    r[img.CONTEXT + sp:img.CONTEXT + 0x410] = bytes(max(0x410 - sp, 0))  # above the stack
    return bytes(r)


def flushed(c):
    """Our memory with what the context cache holds."""
    r = bytearray(c.unit.memory.ram)
    for k, v in ((2, c.sp), (4, c.dai), (6, c.ip)):
        r[img.CONTEXT + k:img.CONTEXT + k + 2] = v.to_bytes(2, "little")
    if c.tos is not None:
        r[img.CONTEXT + c.sp - 2:img.CONTEXT + c.sp] = c.tos.to_bytes(2, "little")
    return r


def different_rule(ins, c):
    """Cases in which AdaPX follows another rule on purpose or by its construction."""
    if any(a[5] == 3 and (img.CONTEXT <= a[3] < img.CONTEXT + 8 or img.CONTEXT + 14 <= a[3] < img.CONTEXT + 0x410)
           for a in c.unit.log):
        return "context data part as an operand"       # not defined while it runs [p.6-3]
    if "row" not in ins:
        return None
    if not ins["fmt"]:
        return None
    places, sizes = programs.enc.FORMATS[ins["row"]["order"]][ins["fmt"]], ins["row"]["bytes"]
    for n, r in enumerate(ins["refs"], 1):             # A9: AdaPX scales the index for each operand
        if r[4] is not None and len({z for p, z in zip(places, sizes) if p == n}) > 1:
            return "index shared by operands of different length"
    return None


def compare_area(c, ins, ours, theirs, kinds):
    """The fault data area. Returns the fields that differ, and makes both areas equal."""
    def get(r, at, size=2):
        return int.from_bytes(r[AREA + at:AREA + at + size], "little")

    wrong, code = [], get(ours, 18)
    mine, other = [get(ours, 2 * k) for k in range(12)], [get(theirs, 2 * k) for k in range(12)]
    # The stack pointer does not count the top-of-stack register, a bit of the status does [p.12-6].
    # AdaPX has no such register: its bits are 0.
    mine[3] += 2 * (mine[5] >> 3 & 1)
    mine[4] += 2 * (mine[5] >> 2 & 1)
    mine[5] &= ~0xC
    mine[6] &= ~0x40                                   # AdaPX updates trace enable at other times
    other[6] &= ~0x40
    if mine[8] == 0 and "fault" in ins:
        mine[1] = other[1]                             # not defined after a fault during decoding [p.12-6]
    if code == 0x0020:
        kinds["0020: address after the last one"] += 1
        mine[1] = other[1]
    data = code < 4
    if code in (core.DOMAIN_INDEX, 0x0400, 0x7880, 0x3880) or code & 0x8040 == 0x8040:
        mine[10:] = other[10:]                         # selector and displacement not defined [pp.12-12 to 12-15]
    elif not data:
        kinds["place of the fault compared"] += 1
    if code in (0x7880, 0x0020) and other[3] == mine[4] != mine[3]:
        kinds["7880, 0020: AdaPX leaves out the pops"] += 1              # B35
        return None
    if data and mine[5] != other[5] and mine[5] == other[5] | 2 and code == 1 and ins["name"] in ("CVT_TR_O", "CVT_TR_I") \
            and c.fault.exceptional >> 64 & 0x7FFF >= 16383 + 32:
        kinds["a number beyond 2**32: not inexact in AdaPX"] += 1        # B42
        mine[5] = other[5]
    wrong += [f"field {2 * k}: {a:x}, AdaPX {b:x}" for k, (a, b) in enumerate(zip(mine, other)) if a != b]
    if data:
        sizes = ins["row"]["bytes"][:-1] if ins["row"]["order"] > 1 else []
        items = [(28, sizes[0])] + ([(38, sizes[1])] if len(sizes) > 1 else []) if code == 0 and sizes else []
        if getattr(c.fault, "exceptional", None) is not None:
            items = [(38, 10)]
        for at, size in items:
            kinds["fault data item compared"] += 1
            if get(ours, at, size) != get(theirs, at, size):
                wrong.append(f"item {at}: {get(ours, at, size):x}, AdaPX {get(theirs, at, size):x}")
    return wrong


def run_program(p, lib, kinds, names, errors, limit):
    c, other = p.replay(), AdaPX(lib, p.image, p.start)
    first, done = {b.base: bytes(p.image.ram[b.base:b.base + b.size]) for b in p.codes.values()}, 0
    visits = collections.Counter()
    while done < limit:
        place = c.unit.s[6].data, c.ip
        traced, ins = c.trace_next, p.instructions.get(place)
        visits[place, c.sp] += 1
        if ins is None or visits[place, c.sp] > 4:
            break
        c.unit.log, fault, before = [], None, (c.ip, c.sp)
        code = None
        try:
            c.step(ins)
            events = set(c.events)
            if ins["name"] in core.SEGMENT_BRANCH and not traced and not c.fault and c.trace_next \
                    and c.process_status >> 4 & 3 == 2:
                traced = True                          # AdaPX: part of the same step
                c.step(None)
                events |= c.events
        except adr.Fault as f:
            fault, events = f, c.events
        kinds.update(events)
        code = c.fault.code if c.fault else None
        ram = c.unit.memory.ram
        if any(ram[b:b + len(x)] != x for b, x in first.items()):
            break
        why = different_rule(ins, c)
        if why:
            kinds[why] += 1
            break
        low, zero = c.lowest < img.STACK, bytes(other.ram[AREA:AREA + 48])
        other.ram[AREA + 18:AREA + 20] = b"\xEE\xEE"
        status, ip = other.step()
        entered = other.get(AREA + 18, 2) != 0xEEEE
        if not entered:
            other.ram[AREA:AREA + 48] = zero
        done += 1
        names[ins["name"]] += 1
        where = f"{ins['name']} {ins.get('fmt')} {ins.get('refs')} at {place[0]:x} {before[0]:x}, stack pointer {before[1]}"
        theirs = other.get(AREA + 18, 2) if entered else None
        if ins["name"] == "undefined" and not traced:
            kinds["undefined opcode: no rule in the manual"] += 1        # A8
            break
        if low:
            kinds["below the first stack element"] += 1                  # B35
            break
        if code is not None:
            kinds[f"fault {code:04x}"] += 1
        if traced and code is not None:
            kinds["trace object not usable: AdaPX does not trace"] += 1  # B43
            break
        if ins["name"] in core.CONTROL and not traced and place[1] + ins["length"] > 0xFFFF and code != theirs:
            kinds["object operator that ends at the last address"] += 1  # B36
            break
        if code is not None and theirs is None:
            if status == 0 and fault is None:
                errors.append(f"{where}: fault {c.fault}, AdaPX none")
            else:
                kinds[f"fault {code:04x} without a code in AdaPX" if status else "stop"] += 1
            break
        if code != theirs:
            if code is None or code != 0x0020 or theirs not in (0x3880, 0x7880):
                if (code, theirs) not in mc_known:
                    errors.append(f"{where}: fault {c.fault}, AdaPX {theirs if theirs is None else hex(theirs)}")
            else:
                kinds["0020 and a stack fault: the other one first"] += 1
            break
        if fault is not None:                          # no handler here: AdaPX has none either, or goes on without a trace
            kinds["stop"] += 1
            break
        if status:
            errors.append(f"{where}: AdaPX {status}")
            break
        if ip != c.ip:
            errors.append(f"{where}: ip {c.ip:x}, AdaPX {ip:x}")
            break
        ours = flushed(c)
        if code is not None:
            wrong = compare_area(c, ins, ours, other.ram, kinds)
            if wrong is None:
                break
            if wrong:
                errors.append(f"{where}: fault {c.fault}: {wrong}")
                break
            kinds["fault data area compared"] += 1
            # Equal areas from here on, for handlers that read it
            other.ram[AREA:AREA + 48] = ram[AREA:AREA + 48]
        a, b = comparable(ours), comparable(other.ram)
        if a != b:
            errors.append(f"{where}: memory {[hex(k) for k in range(len(a)) if a[k] != b[k]][:6]}")
            break
    lib.adapx_destroy(other.state)
    return done


def run(job):
    library, part, count = job
    lib, rng = C.CDLL(library), random.Random(432 + part)
    lib.adapx_create.restype = C.c_void_p
    lib.adapx_destroy.argtypes = [C.c_void_p]
    lib.adapx_machine_step.argtypes = [C.c_void_p, C.c_void_p, U32, U32, U32, U32, C.POINTER(U32), C.POINTER(U32)]
    kinds, names, errors, done = collections.Counter(), collections.Counter(), [], 0
    for p in programs.data_faults(rng, part, 4):
        done += run_program(p, lib, kinds, names, errors, 60)
    while done < count:
        seed = rng.getrandbits(32)
        p = programs.Program(random.Random(seed))
        p.grow(60)
        n = len(errors)
        done += run_program(p, lib, kinds, names, errors, 120)
        errors[n:] = [f"seed {seed}: {e}" for e in errors[n:]]
    return done, kinds, names, errors


mc_known = programs.ca.KNOWN


def main():
    library, count = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 5000
    with multiprocessing.Pool(4) as pool:
        results = pool.map(run, [(library, s, count) for s in range(4)])
    kinds, names = (sum((r[k] for r in results), collections.Counter()) for k in (1, 2))
    errors = [e for r in results for e in r[3]]
    print("  seen:", ", ".join(f"{k} {v}" for k, v in sorted(kinds.items())))
    missing = [r["mnemonic"] for r in programs.ROWS if not names[r["mnemonic"]]]
    print(f"  operators: {len(names)}, least often {min(names.values())}, never {missing}")
    for e in errors[:15]:
        print("ERROR", e)
    print(f"{sum(r[0] for r in results)} instructions, {len(errors)} errors")
    return bool(errors or missing)


if __name__ == "__main__":
    sys.exit(main())
