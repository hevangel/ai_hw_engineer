#!/usr/bin/env python3
"""Compare CONDITIONAL SEND and CONDITIONAL RECEIVE of gdp_port.py with the AdaPX emulator.

check_ports.py PATH/libadapx.so [cases]

The library must be built from a copy of AdaPX whose port queue entries have 8 bytes, as the
manual draws them (43202 ledger B9): change Entry_At, Entry_AD and the delay port test in
core/src/gdp-process_operators.adb from 6 to 8. One instruction runs on a random port state:
FIFO and priority queues, waiting receivers, blocked senders whose carriers are forwarded, and
a wake-up message. The memory must agree afterwards, apart from Accessed and Altered, the
context's own data part, the port time (B72) and the current port slot of carriers (B70).
"""
import collections
import ctypes as C
import random
import sys

import check_programs as cp                            # noqa: I001  (sets the path of the 43202)
import gdp_address as adr
import gdp_encoder as enc
import gdp_image as img
import gdp_objects
import gdp_port
import gdp_programs as programs

TABLE, AT = 12, 0x8000                                 # directory index of the objects of this test
CAPACITY = img.CAPACITY
# name: segment index, fence, data bytes, access bytes, system type
OBJECTS = {"PORT": (1, 0x8200, 16 + 8 * CAPACITY, 4 * (2 + CAPACITY), 7),
           "PORT2": (2, 0x8300, 16 + 8 * CAPACITY, 4 * (2 + CAPACITY), 7),
           **{f"W{k}": (3 + k, 0x8400 + 0x100 * k, 12, 64, 8) for k in range(4)},
           **{f"M{k}": (7 + k, 0x8900 + 0x40 * k, 8, 0, 0) for k in range(6)}}
PORT_SLOT, MESSAGE_SLOT = 24, 25                       # of the context
SECOND_SLOT, CARRIER_SLOT, WORD_AT = 26, 27, 0x106
PORT_AT, MESSAGE_AT, RESULT_AT = 0x100, 0x102, 0x104   # in the object DATA


def ad(name):
    return img.ad(TABLE, OBJECTS[name][0])


def build(rng, name):
    i = img.Image(size=0x10000, domain=False)
    i.add_system()
    i.put(img.DIRECTORY + 32, img.descriptor(img.DIRECTORY, 15 * 16, 0, 1), 16)    # all directory entries
    i.put(img.DIRECTORY + 16 * TABLE, img.descriptor(AT, 16 * 16, 0, 1), 16)
    i.put(AT, img.HEADER, 16)
    for _, (index, fence, data, access, kind) in OBJECTS.items():
        level = rng.choice([0, 0, 0, 1]) if kind == 0 else int(kind == 7 and rng.randrange(6) == 0)
        i.put(AT + 16 * index, img.descriptor(fence, data, access, kind, int(kind != 0), level), 16)
    for k, carrier in enumerate(("W0", "W1", "W2", "W3")):
        at = OBJECTS[carrier][1]
        processor = k >= 2                             # W2, W3 wait at the second port: processors
        i.put(at + 2, 0 if processor else 1, 2)
        i.slot(at, 8, img.Image.ad("PCO"))
        if not processor:                              # what Forward Carrier takes
            i.slot(at, 2, rng.choice([0, ad("PORT2"), ad("PORT2")]))
            i.slot(at, 4, ad(f"M{rng.randrange(6)}"))
            i.put(at + 8, rng.randrange(4) << 16 | rng.choice([0, 0, 1, 3, 200, 0xFFFF]), 4)
    for port, waiting, senders in (("PORT", ["W0", "W1"], True), ("PORT2", ["W2", "W3"], False)):
        i.fill_port(rng, OBJECTS[port][1], ad(port), [(OBJECTS[w][1], ad(w)) for w in waiting], senders,
                    lambda: ad(f"M{rng.randrange(6)}"))
    for port in ("PORT", "PORT2"):
        if rng.randrange(20) == 0:                     # locked by another processor
            i.put(OBJECTS[port][1], 0x0201, 2)
    pco = img.OBJECT["PCO"][1]
    i.put(pco, rng.choice([0, 0, 0, 0x0201]), 2)
    i.put(pco + 4, rng.choice([0, 0, 1]), 2)
    i.put(pco + 6, 1, 2)
    i.put(pco + 8, 1, 2)
    i.put(img.PROCESS + 20, rng.getrandbits(16) & ~0x70, 2)
    rights = img.RIGHTS if rng.randrange(12) else img.RIGHTS & ~(rng.choice([2, 4]))
    i.slot(img.CONTEXT, PORT_SLOT, ad("PORT") & ~0xE | rights & 0xE)
    i.slot(img.CONTEXT, MESSAGE_SLOT, ad(f"M{rng.randrange(6)}"))
    i.put(img.DATA + PORT_AT, PORT_SLOT << 2, 2)
    i.put(img.DATA + MESSAGE_AT, MESSAGE_SLOT << 2, 2)
    i.put(img.DATA + RESULT_AT, 0xEE, 1)
    i.add_surrogates(rng)
    second = rng.choice([0, ad("PORT2"), ad("PORT2"), ad("PORT2"), ad("PORT")])
    if second and rng.randrange(12) == 0:
        second &= ~2                                   # no Send Rights
    i.slot(img.CONTEXT, SECOND_SLOT, second)
    carrier = i.ad(rng.choice(["SC1", "SC1", "SC2", "SC2R"]))
    i.slot(img.CONTEXT, CARRIER_SLOT, rng.choice([carrier] * 14 + [0, carrier & ~2]))
    i.put(img.DATA + WORD_AT, SECOND_SLOT << 2 | CARRIER_SLOT << 18, 4)
    row = programs.BY_NAME.get(name) or next(r for r in enc.load() if r["mnemonic"] == name)
    places = {"COND_SEND": [PORT_AT, MESSAGE_AT, RESULT_AT], "COND_RECEIVE": [PORT_AT, RESULT_AT],
              "SUR_SEND": [PORT_AT, MESSAGE_AT, WORD_AT], "SUR_RECEIVE": [PORT_AT, WORD_AT]}[name]
    fmt = "00" if len(places) == 2 else "0000"
    code, _ = enc.encode(row, fmt, [enc.scalar(img.DATA_SELECTOR, at) for at in places])
    i.put(img.CODE + 8, code, 16)
    return i


class Alone(gdp_port.Ports):
    base_of = gdp_objects.Objects.base_of

    def __init__(self, unit):
        self.unit, self.events = unit, set()
        self.system_clock = 1                          # AdaPX counts its steps


def comparable(ram):
    r = bytearray(ram)
    for at in [img.DIRECTORY + 16 * d for d in range(16)] + [img.OBJECTS + 16 * k for k in range(16)] + \
            [AT + 16 * k for k in range(16)] + [img.SYSTEM + 16 * k for k in range(img.SYSTEM_ENTRIES)] + \
            [img.PROCESSORS + 16]:
        r[at] &= 0x3F
    r[img.CONTEXT:img.CONTEXT + 0x40] = bytes(0x40)
    for name in ("PORT", "PORT2"):                     # AdaPX writes the time in priority ports too (B72)
        r[OBJECTS[name][1] + 10:OBJECTS[name][1] + 12] = bytes(2)
    return r


def main():
    lib, count = C.CDLL(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 20000
    lib.adapx_create.restype = C.c_void_p
    lib.adapx_destroy.argtypes = [C.c_void_p]
    u = C.c_uint32
    lib.adapx_machine_step.argtypes = [C.c_void_p, C.c_void_p, u, u, u, u, C.POINTER(u), C.POINTER(u)]
    kinds, errors = collections.Counter(), []
    for seed in range(count):
        rng = random.Random(seed)
        name = rng.choice(["COND_SEND", "COND_RECEIVE", "SUR_SEND", "SUR_RECEIVE"])
        image = build(rng, name)
        unit = programs.make_unit(bytearray(image.ram), image.code, image.context)
        ports, fault, done = Alone(unit), None, None
        try:
            if name == "COND_SEND":
                done = ports.op_cond_send(PORT_SLOT << 2, MESSAGE_SLOT << 2)
            elif name == "COND_RECEIVE":
                done = ports.op_cond_receive(PORT_SLOT << 2)
            elif name == "SUR_SEND":
                ports.op_sur_send(PORT_SLOT << 2, MESSAGE_SLOT << 2, SECOND_SLOT << 2 | CARRIER_SLOT << 18)
            else:
                ports.op_sur_receive(PORT_SLOT << 2, SECOND_SLOT << 2 | CARRIER_SLOT << 18)
            if done is not None:
                unit.memory.put(img.DATA + RESULT_AT, done, 1)
        except adr.Fault as f:
            fault = f.code
        except gdp_port.Unmodelled:
            kinds["not modelled"] += 1
            continue
        other = cp.AdaPX(lib, image, 64)
        status, _ = other.step()
        lib.adapx_destroy(other.state)
        kinds[f"{name} {'fault %04x' % fault if fault is not None else done}"] += 1
        kinds.update(ports.events)
        if (fault is None) != (status == 0):
            errors.append(f"seed {seed}: {name} fault {fault}, AdaPX status {status}")
        elif fault is None:
            a, b = comparable(unit.memory.ram), comparable(other.ram)
            if a != b:
                errors.append(f"seed {seed}: {name} {sorted(ports.events)} memory "
                              f"{[(hex(k), a[k], b[k]) for k in range(len(a)) if a[k] != b[k]][:6]}")
    print("  seen:", ", ".join(f"{k} {v}" for k, v in sorted(kinds.items())))
    for e in errors[:12]:
        print("ERROR", e)
    print(f"{count} cases, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
