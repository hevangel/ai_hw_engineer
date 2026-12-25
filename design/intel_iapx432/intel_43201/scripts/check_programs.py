#!/usr/bin/env python3
"""Compare the model of whole instructions (gdp_core.py) with the AdaPX emulator.

check_programs.py PATH/libadapx.so [instructions per process]

Random programs run on both, one instruction at a time. After each one the instruction
pointer, the stack pointer, the stack and the rest of the memory must agree; after a fault
its code and both pointers before and after. See check_adapx.py for AdaPX.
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
        code = None
        if status == 4:
            code = "no code"
        elif self.get(img.FAULT_AREA + 18, 2) or self.get(img.CONTEXT + 4, 2) != img.CODE_DAI:
            code = self.get(img.FAULT_AREA + 18, 2)
        return status, code, ip.value


def comparable(ram, sp, tos=None):
    r = bytearray(mc.comparable(ram))
    for at in [img.DIRECTORY + 16 * d for d in range(16)] + \
              [0x4000 + 16 * t for t in range(len(space.TABLES) * space.ENTRIES)]:
        r[at] &= 0x3F                                  # Accessed and Altered
    if tos is not None:
        r[img.CONTEXT + sp - 2:img.CONTEXT + sp] = tos.to_bytes(2, "little")
    r[img.CONTEXT + sp:img.CONTEXT + 0x410] = bytes(0x410 - sp)          # above the stack
    return bytes(r)


def different_rule(ins, c):
    """Cases in which AdaPX follows another rule on purpose or by its construction."""
    if any(a[5] == 3 and img.CONTEXT <= a[3] < img.CONTEXT + 0x410 for a in c.unit.log):
        return "context data part as an operand"       # not defined while it runs [p.6-3]
    if "row" not in ins:
        return None
    places, sizes = programs.enc.FORMATS[ins["row"]["order"]][ins["fmt"]], ins["row"]["bytes"]
    for n, r in enumerate(ins["refs"], 1):             # A9: AdaPX scales the index for each operand
        if r[4] is not None and len({z for p, z in zip(places, sizes) if p == n}) > 1:
            return "index shared by operands of different length"
    return None


def run(job):
    library, seed, count = job
    lib, rng = C.CDLL(library), random.Random(seed)
    lib.adapx_create.restype = C.c_void_p
    lib.adapx_destroy.argtypes = [C.c_void_p]
    lib.adapx_machine_step.argtypes = [C.c_void_p, C.c_void_p, U32, U32, U32, U32, C.POINTER(U32), C.POINTER(U32)]
    kinds, names, errors, done = collections.Counter(), collections.Counter(), [], 0
    while done < count:
        p = programs.Program(rng)
        p.grow(60)
        c, other = p.replay(), AdaPX(lib, p.image, p.start)
        for _ in range(200):
            ins = p.instructions.get(c.ip)
            if ins is None:
                break
            before, fault, c.unit.log = (c.ip, c.sp), None, []
            try:
                c.run(ins)
            except adr.Fault as f:
                fault = f
            ram = c.unit.memory.ram
            if ram[p.code:p.code + p.size] != p.image.ram[p.code:p.code + p.size]:
                break
            why = different_rule(ins, c)
            if why:
                kinds[why] += 1
                break
            low = c.lowest < img.STACK
            status, code, ip = other.step()
            done += 1
            names[ins["name"]] += 1
            kinds.update(c.events)
            where = f"seed {seed}: {ins['name']} {ins.get('fmt')} {ins.get('refs')} at {before[0]:x}, stack pointer {before[1]}"
            if ins["name"] == "undefined":
                kinds["undefined opcode: no rule in the manual"] += 1        # A8
                break
            if fault is None:
                if low:
                    kinds["below the first stack element"] += 1          # B35
                    break
                if status or code is not None or ip != c.ip:
                    errors.append(f"{where}: ip {c.ip:x}, AdaPX {status} {code} {ip:x} ")
                elif other.get(img.CONTEXT + 2, 2) != c.sp:
                    errors.append(f"{where}: sp {c.sp}, AdaPX {other.get(img.CONTEXT + 2, 2)}")
                else:
                    a, b = comparable(ram, c.sp, c.tos), comparable(other.ram, c.sp)
                    if a != b:
                        errors.append(f"{where}: memory {[hex(k) for k in range(len(a)) if a[k] != b[k]][:6]}")
                    else:
                        continue
                break
            kinds[f"{fault.code:04x}"] += 1
            if code is None and status:
                kinds[f"{fault.code:04x} without a code in AdaPX"] += 1
            elif code is None:
                errors.append(f"{where}: fault {fault}, AdaPX none")
            elif code == "no code":
                kinds[f"{fault.code:04x} without a code in AdaPX"] += 1
            elif code != fault.code:
                if low:
                    kinds["below the first stack element"] += 1
                elif fault.code == 0x0020 and code in (0x3880, 0x7880):
                    kinds["0020 and a stack fault: the other one first"] += 1
                elif (fault.code, code) not in mc_known:
                    errors.append(f"{where}: fault {fault}, AdaPX {code:04x}")
            else:
                got = tuple(other.get(img.FAULT_AREA + k, 2) for k in (4, 8, 6))
                special = getattr(fault, "exceptional", None)
                if special is not None:
                    kinds["exceptional result compared"] += 1
                    if other.get(img.FAULT_AREA + 38, 10) != special:
                        errors.append(f"{where}: exceptional result {special:x}, AdaPX {other.get(img.FAULT_AREA + 38, 10):x}")
                if code in (0x7880, 0x0020) and got[2] == before[1] != c.post_sp:
                    kinds["7880, 0020: AdaPX leaves out the pops"] += 1            # B35
                elif got != (*before, c.post_sp):
                    errors.append(f"{where}: fault {fault}: pointers {(*before, c.post_sp)}, AdaPX {got}")
            break
        lib.adapx_destroy(other.state)
    return done, kinds, names, errors


mc_known = programs.ca.KNOWN


def main():
    library, count = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 5000
    with multiprocessing.Pool(4) as pool:
        results = pool.map(run, [(library, 432 + s, count) for s in range(4)])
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
