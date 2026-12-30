#!/usr/bin/env python3
"""Compare SEND, RECEIVE, SEND PROCESS and DELAY PROCESS of gdp_switch.py, with suspension, selection and binding,
with the AdaPX emulator.

check_switch.py PATH/libadapx.so [cases]

The library is the one of check_ports.py, with port queue entries of 8 bytes. A process runs one
instruction on a random port state; if it blocks, the next ready process of the dispatching port is
bound, or the processor idles. AdaPX binds it in a second step and then refuses its instruction
object, which is too short on purpose, so that nothing more happens. The memory must agree, apart
from what check_ports.py leaves out and the process clock, which AdaPX advances (B67).
"""
import collections
import ctypes as C
import random
import sys

import check_ports as ports                            # noqa: I001  (sets the path of the 43202)
import check_programs as cp
import gdp_address as adr
import gdp_encoder as enc
import gdp_image as img
import gdp_objects
import gdp_programs as programs
import gdp_switch

TABLE, AT = 11, 0x9800                                 # of the processes of this test
READY = 2
# name: segment index, fence, data bytes, access bytes, system type
OBJECTS = {"DPORT": (1, 0x9A00, 48, 24, 7), "CODE": (2, 0x9B00, 8, 0, 3), "DOMAIN": (3, 0x9C00, 0, 16, 2),
           **{f"P{k}": (4 + k, 0xA000 + 0x400 * k, 96, 64, 5) for k in range(READY)},
           **{f"C{k}": (6 + k, 0xA100 + 0x400 * k, 72, 64, 8) for k in range(READY)},
           **{f"X{k}": (8 + k, 0xA200 + 0x400 * k, 0x100, 64, 4) for k in range(READY)},
           "LPORT": (10, 0x9D00, 48, 24, 7)}           # the delay port


def ad(name):
    return img.ad(TABLE, OBJECTS[name][0])


def build(rng, name):
    i = ports.build(rng, "COND_SEND")
    i.put(img.DIRECTORY + 16 * TABLE, img.descriptor(AT, 16 * 16, 0, 1), 16)
    i.put(AT, img.HEADER, 16)
    for _, (index, fence, data, access, kind) in OBJECTS.items():
        i.put(AT + 16 * index, img.descriptor(fence, data, access, kind, 1), 16)
    lock = 0x0101
    i.put(img.PROCESSOR + 2, img.pack("processor_status", processor_id=1, processor_state=4), 2)
    i.slot(img.PROCESSOR, 5, ad("DPORT") if rng.randrange(20) else 0)
    # the current process: locked by this processor, its carrier too
    i.put(img.PROCESS, lock, 2)
    i.slot(img.PROCESS, 6, ad("DPORT"))
    current = img.OBJECT["CARRIER"][1]
    i.put(current, lock, 2)
    i.slot(current, 2, ad("DPORT"))
    i.slot(current, 4, ports.ad(f"M{rng.randrange(6)}"))
    i.put(current + 8, rng.randrange(4) << 16, 4)
    for k in range(READY):
        process, carrier, context = (OBJECTS[f"{c}{k}"][1] for c in "PCX")
        status = rng.choice([1, 1, 1 | 128, 1 | 2])
        i.put(process + 20, status | rng.getrandbits(1) << 13, 2)
        i.slot(process, 3, ad(f"X{k}"))
        i.slot(process, 5, ad(f"C{k}"))
        i.slot(process, 6, ad("DPORT"))
        i.put(carrier + 2, 1 | (4 if status & 128 else 0), 2)
        i.slot(carrier, 7, ad(f"P{k}"))
        if status & 128:
            i.slot(carrier, 6, ports.ad(f"M{rng.randrange(6)}"))
        if status & 2 or rng.randrange(8) == 0:
            i.slot(carrier, 3, ports.ad("PORT2"))      # the saved second port
        if rng.randrange(8) == 0:                      # restart area: status, SP, DAI, IP
            for offset, value in ((16, 1), (18, 24), (20, 8), (22, 80)):
                i.put(carrier + offset, value, 2)
        i.slot(context, 0, ad(f"X{k}"))
        i.slot(context, 3, ad("DOMAIN"))
        for offset, value in ((2, 16), (4, 8), (6, 64)):
            i.put(context + offset, value, 2)
    i.slot(OBJECTS["DOMAIN"][1], 2, ad("CODE"))
    # the dispatching port: some of the ready processes wait there
    port_at = OBJECTS["DPORT"][1]
    queued = [16 + 8 * k for k in range(rng.choice([0, 1, READY]))]
    free = [16 + 8 * k for k in range(len(queued), 4)]
    for offset, value in ((2, rng.choice([0, 1])), (4, free[0]), (6, queued[0] if queued else 0),
                          (8, queued[-1] if queued else 0)):
        i.put(port_at + offset, value, 2)
    for chain in (queued, free):
        for k, at in enumerate(chain):
            i.put(port_at + at, chain[k + 1] if k + 1 < len(chain) else 0, 2)
    for k, at in enumerate(queued):
        i.put(port_at + at + 2, 0, 4)
        i.slot(port_at, at // 8, ad(f"C{k}"))
    for waiting in ("W0", "W1"):                       # some forwarded carriers go to the dispatching port
        fence = ports.OBJECTS[waiting][1]
        if i.get(fence - 12, 4) & 1 and rng.getrandbits(1):
            i.slot(fence, 2, ad("DPORT"))
            i.slot(fence, 4, ad(f"C{rng.randrange(READY)}"))
    rights = ports.ad("PORT") & ~0xE | (rng.choice([0xE] * 12 + [0xC, 0xA, 0x6]))
    i.slot(img.CONTEXT, ports.PORT_SLOT, rights)
    row = next(r for r in enc.load() if r["mnemonic"] == name)
    delay_port(i, rng, name, current, [k for k in range(READY) if 16 + 8 * k not in queued])
    places = [ports.PORT_AT, ports.MESSAGE_AT] if name == "SEND" else [ports.PORT_AT]
    code, _ = enc.encode({**row, "opcode": row["ch11_opcode"] if row["ch11_opcode"] != "none" else row["opcode"]},
                         "0" * len(places) if len(places) == 2 else "0",
                         [enc.scalar(img.DATA_SELECTOR, at) for at in places])      # AdaPX: chapter 11 (A1)
    i.ram[img.CODE + 8:img.CODE + 24] = code.to_bytes(16, "little")
    return i


class Alone(gdp_switch.Switching):
    base_of = gdp_objects.Objects.base_of

    def __init__(self, unit):
        self.unit, self.events, self.process_status = unit, set(), 0
        self.system_clock = 1                          # AdaPX counts its steps
        self.used = 0

    def dispatch(self):
        self.system_clock = 2                          # AdaPX selects in its second step
        return super().dispatch()

    def enter_context(self):
        pass                                           # AdaPX does this in the step that runs the next one

    def save_context(self):
        at = self.unit.s[0].data
        for offset, value in zip((2, 4, 6), self.registers):
            self.unit.memory.put(at + offset, value, 2)


def delay_port(i, rng, name, current, waiting):
    """The delay port with some of the ready processes that do not wait to be dispatched."""
    fence = OBJECTS["LPORT"][1]
    if name == "DELAY_PRCS":                           # it sends its own carrier, and so it is delayed
        i.slot(current, 4, img.ad(img.TABLE, img.OBJECT["CARRIER"][0]))
        i.put(img.DATA + ports.PORT_AT, rng.choice([1, 2, 5, 100, 0x7FFF]), 2)
        i.put(img.PROCESSOR + 2, img.pack("processor_status", processor_id=1, processor_state=4,
                                          dispatching_mode=rng.choice([0] * 6 + [1])), 2)
    waiting = [k for k in waiting if rng.getrandbits(1)]
    if name != "DELAY_PRCS" and not rng.randrange(3):
        return
    i.slot(img.PROCESSOR, 7, ad("LPORT"))
    offsets = [16 + 8 * k for k in range(4)]
    queued, free = offsets[:len(waiting)], offsets[len(waiting):]
    for offset, value in ((2, 3), (4, free[0]), (6, queued[0] if queued else 0), (8, queued[-1] if queued else 0),
                          (10, rng.choice([0, 1, 0xFFFF]))):
        i.put(fence + offset, value, 2)
    for chain in (queued, free):
        for k, at in enumerate(chain):
            i.put(fence + at, chain[k + 1] if k + 1 < len(chain) else 0, 2)
    for n, (k, at) in enumerate(zip(waiting, queued)):
        carrier = OBJECTS[f"C{k}"][1]
        i.put(fence + at + 2, rng.choice([-1, 0, 1, 2, 3] if not n else [0, 1, 3]) & 0xFFFF, 4)
        i.slot(fence, at // 8, ad(f"C{k}"))
        i.slot(carrier, 2, 0)
        i.slot(carrier, 3, rng.choice([ad("DPORT"), ad("DPORT"), 0]))
        i.slot(carrier, 4, ad(f"C{k}"))


def comparable(ram):
    r = ports.comparable(ram)
    r[img.CONTEXT:img.CONTEXT + 0x40] = ram[img.CONTEXT:img.CONTEXT + 0x40]
    r[img.CONTEXT:img.CONTEXT + 2] = bytes(2)          # status of the context: AdaPX writes it each time
    r[img.CONTEXT + 8:img.CONTEXT + 0x40] = bytes(0x38)
    for at in [AT + 16 * k for k in range(16)]:
        r[at] &= 0x3F
    for process in [img.PROCESS] + [OBJECTS[f"P{k}"][1] for k in range(READY)]:
        r[process + 22:process + 26] = bytes(4)        # process clock
    r[OBJECTS["DPORT"][1] + 10:OBJECTS["DPORT"][1] + 12] = bytes(2)     # port time, B72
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
        name = rng.choice(["SEND", "RECEIVE", "SEND_PRCS", "DELAY_PRCS"])
        image = build(rng, name)
        unit = programs.make_unit(bytearray(image.ram), image.code, image.context)
        model, fault, context = Alone(unit), None, None
        row = next(r for r in enc.load() if r["mnemonic"] == name)
        length = enc.encode(row, "00" if name == "SEND" else "0",
                            [enc.scalar(img.DATA_SELECTOR, ports.PORT_AT)] * (2 if name == "SEND" else 1))[1]
        model.registers = img.STACK, img.CODE_DAI, 64 + length
        try:
            if name == "SEND":
                context = model.op_send(ports.PORT_SLOT << 2, ports.MESSAGE_SLOT << 2)
            elif name == "RECEIVE":
                context = model.op_receive(ports.PORT_SLOT << 2)
            elif name == "SEND_PRCS":
                context = model.op_send_prcs(ports.PORT_SLOT << 2)
            else:
                context = model.op_delay_prcs(unit.memory.get(img.DATA + ports.PORT_AT, 2))
        except adr.Fault as f:
            fault = f.code
        except gdp_switch.port.Unmodelled:
            kinds["not modelled"] += 1
            continue
        other = cp.AdaPX(lib, image, 64)
        status, _ = other.step()
        if "suspended" in model.events and status == 0:
            status2, _ = other.step()                  # selection and binding
        lib.adapx_destroy(other.state)
        kinds[f"{name} {'fault %04x' % fault if fault is not None else 'blocks' if 'suspended' in model.events else 'goes on'}"] += 1
        kinds.update(model.events)
        if (fault is None) != (status == 0):
            errors.append(f"seed {seed}: {name} fault {fault and hex(fault)}, AdaPX status {status}")
        elif fault is None:
            a, b = comparable(unit.memory.ram), comparable(other.ram)
            if "suspended" not in model.events:        # AdaPX writes the instruction pointer every time
                b[img.CONTEXT:img.CONTEXT + 8] = a[img.CONTEXT:img.CONTEXT + 8]
            if {"wake-up", "suspended"} <= model.events:
                # The message is to this processor: AdaPX accepts it before it selects (stage 10)
                pco = img.OBJECT["PCO"][1]
                b[pco + 4:pco + 6] = a[pco + 4:pco + 6]
            if name in ("SEND_PRCS", "DELAY_PRCS"):    # the manual unlocks the carrier, AdaPX does not (B76)
                lock = img.OBJECT["CARRIER"][1]
                b[lock:lock + 2] = a[lock:lock + 2]
            if a != b:
                errors.append(f"seed {seed}: {name} {sorted(model.events)} memory "
                              f"{[(hex(k), a[k], b[k]) for k in range(len(a)) if a[k] != b[k]][:6]}")
    print("  seen:", ", ".join(f"{k} {v}" for k, v in sorted(kinds.items())))
    for e in errors[:12]:
        print("ERROR", e)
    print(f"{count} cases, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
