#!/usr/bin/env python3
"""Check the microinstruction table and run the trial microprogram.

check_microcode.py [PATH/libadapx.so]

Without an argument: codes do not overlap, assembler and decoder agree, every fault
name exists, and the operators run on the test image with legal memory accesses. With
the library (see check_adapx.py) the final memory and the fault code of every case must
equal those of the AdaPX emulator.
"""
import ctypes as C
import itertools
import os
import random
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import gdp_encoder as enc                              # noqa: E402
import gdp_image as img                                # noqa: E402
import gdp_uasm as uasm                                # noqa: E402
import gdp_usim as usim                                # noqa: E402

SOURCE = os.path.join(HERE, "..", "microcode", "trial.uc")


def check_table(asm):
    errors = []
    for name, op in asm.ops.items():
        fields = [] if op["fields"] == "-" else op["fields"].split()
        ext = "" if op["extension"] == "-" or name == "FORM" else op["extension"]
        letters = set(op["first"] + ext) - set("01")
        if letters != set(fields):
            errors.append(f"{name}: fields {fields}, pattern {sorted(letters)}")
        if len(op["first"]) != 16 or len(ext) not in (0, 16) or set(op["first"] + ext) - set("01acdefilmnopkstuwzb"):
            errors.append(f"{name}: pattern")
    for (a, x), (b, y) in itertools.combinations(asm.ops.items(), 2):
        (vx, mx), (vy, my) = uasm.fixed(x["first"]), uasm.fixed(y["first"])
        if (vx ^ vy) & mx & my == 0:
            (vx, mx), (vy, my) = ((0, 0) if o["extension"] == "-" else uasm.fixed(o["extension"]) for o in (x, y))
            if (vx ^ vy) & mx & my == 0:
                errors.append(f"{a} and {b} overlap")
    return errors


def check_round_trip(asm, rom, listing):
    errors = []
    for at, words, name, args in listing:
        got, fields, n = asm.decode(rom, at)
        if got != name or n != len(words) or len(fields) != len(args):
            errors.append(f"{at:03x}: {name} decodes as {got}")
    return errors


# ------------------------------------------------------------------ cases
def build(rng, name, row):
    """A random image and operand places for one instruction."""
    i = img.Image()
    level = rng.choice([0, 0, 3, 5])
    other_level = rng.choice([0, 3, 5])
    i.put(i.entry("DATA") + 10, level, 2)
    i.put(i.entry("OTHER") + 10, other_level, 2)
    rights = rng.choice([img.RIGHTS, img.RIGHTS & ~(1 << rng.choice([16, 17, 18, 19])), rng.getrandbits(4) << 16 | 14])
    i.slot(img.CONTEXT, 20, i.ad("DATA", rights))     # the AD that is copied, changed or used
    i.slot(img.CONTEXT, 21, rng.getrandbits(32) & ~1)
    env = rng.choice([1, 2, 3])
    env_rights = img.RIGHTS & ~rng.choice([0, 0, 0, 1 << 18, 1 << 19])
    i.slot(img.CONTEXT, 4 + env, i.ad("OTHER", env_rights))
    for k in range(16):
        i.slot(img.OTHER, k, rng.choice([0, i.ad("DATA", rights), i.ad("DATA"), rng.getrandbits(31) << 1]))
    selectors = [20 << 2, 20 << 2, 21 << 2, 22 << 2, rng.randrange(16) << 2 | env, rng.randrange(14, 18) << 2 | env]
    values = [rng.choice(selectors), rng.choice(selectors)]
    if name in ("MOV_TO_EDV", "RESTRICT_RIGHTS"):
        values[0] = rng.getrandbits(32)
    if name.startswith("INDIV"):
        values = [rng.getrandbits(32), rng.getrandbits(32)]
    if "LOCK" in name:
        values[1] = rng.choice([0x40, 0x41, 0xFFE, 0xFFF, 0x1000])
        i.put(img.DATA + 0x40, rng.choice([0, img.PROCESS_ID | 2, img.PROCESS_ID | 1, 0x1236, 0x1234, 0xFFFF]), 4)
    operands, refs = [], []
    order = row["order"]
    fmt = rng.choice(["0"] if order == 1 else ["00", "01"] if order == 2 else ["0000", "1100"])
    for k, size in enumerate(row["bytes"]):
        value = values[k] if k < 2 else 0
        if k == order - 1 and fmt in ("01", "1100"):
            if name in ("INSPECT_AD", "LOCK_OBJ"):
                operands.append(("stack", size))       # result
                continue
            if order == 2 and not name.startswith("INDIV"):
                i.put(img.CONTEXT + img.STACK, value & (1 << 8 * size) - 1, size)
                i.put(img.CONTEXT + 2, img.STACK + size, 2)
                operands.append(("stack", size))
                continue
            fmt = "00" if order == 2 else fmt
        at = 0x100 + 0x20 * k
        i.put(img.DATA + at, value & (1 << 8 * size) - 1, size)
        operands.append((img.DATA + at, size))
        refs.append(enc.scalar(img.DATA_SELECTOR, at))
    code, length = enc.encode(row, fmt, refs)
    i.put(img.CODE + 8, code, 64)
    return i, operands


def run_adapx(lib, image):
    ram = (C.c_uint8 * len(image.ram)).from_buffer(image.ram)
    u, ip, detail = C.c_uint32, C.c_uint32(), C.c_uint32()
    lib.adapx_create.restype = C.c_void_p
    lib.adapx_destroy.argtypes = [C.c_void_p]
    lib.adapx_machine_step.argtypes = [C.c_void_p, C.c_void_p, u, u, u, u, C.POINTER(u), C.POINTER(u)]
    state = lib.adapx_create(64)
    status = lib.adapx_machine_step(state, ram, len(image.ram), 1, image.code, image.context, C.byref(ip),
                                    C.byref(detail))
    lib.adapx_destroy(state)
    code = None
    if status == 4:
        code = "no code"
    elif image.get(img.FAULT_AREA + 18, 2) or image.get(img.CONTEXT + 4, 2) != img.CODE_DAI:
        code = image.get(img.FAULT_AREA + 18, 2)
    return status, code


def comparable(ram):
    """Memory without the parts that may differ: see memory_accesses.md, section 5."""
    r = bytearray(ram)
    r[img.CONTEXT:img.CONTEXT + 8] = bytes(8)          # context cache
    r[img.PROCESS - 4 * 12:img.PROCESS + 96] = bytes(48 + 96)        # fault areas and process cache
    for e in range(img.OBJECTS, img.OBJECTS + 256, 16):
        r[e] &= 0x3F                                   # Accessed and Altered; AdaPX does not set them
    return bytes(r)


def legal(p, name, faulted):
    """Rules of memory_accesses.md that the log can show."""
    errors = [] if p.locked is None else ["read-modify-write left open"]
    for kind, address, size, tag in p.log:
        if size not in (1, 2, 4, 6, 8, 10):
            errors.append(f"length {size}")
        if kind.startswith("rmw") and size not in (2, 4):
            errors.append("read-modify-write length")
    writes = [k for k in p.log if k[0].endswith("write") and k[3] not in ("mark", "copied")]
    if faulted and any(k[0] == "write" for k in writes):
        errors.append("write before a fault")
    if name == "COPY_AD" and not faulted and not any(k[3] == "copied" for k in p.log[:p.log.index(writes[-1])]):
        if p.w[8] & 1:
            errors.append("Copied not set before the store")
    return errors


def check_operators(asm, rom, entries, lib, count):
    rows = {r["mnemonic"]: r for r in enc.load()}
    rng, errors, cases, codes, uncoded = random.Random(432), [], 0, {}, {}
    for name, (at, page) in entries.items():
        row = rows[name]
        if row["page"] != page:
            errors.append(f"{name}: page {page}, opcode table {row['page']}")
        for _ in range(count):
            image, operands = build(rng, name, row)
            other = img.Image()
            other.ram = bytearray(image.ram)
            p, fault = usim.Processor(image, asm), None
            try:
                p.run(rom, at, operands)
            except usim.Fault as f:
                fault = f.code
            cases += 1
            codes[fault] = codes.get(fault, 0) + 1
            errors += [f"{name}: {e}" for e in legal(p, name, fault is not None)]
            if lib:
                status, code = run_adapx(lib, other)
                if code == "no code" and fault is not None:
                    uncoded[name] = uncoded.get(name, 0) + 1
                    code = fault
                same = comparable(image.ram) == comparable(other.ram)
                if code != fault or (fault is None and not same):
                    diff = [(hex(k), x, y) for k, (x, y) in
                            enumerate(zip(comparable(image.ram), comparable(other.ram))) if x != y]
                    errors.append(f"{name}: fault {fault and hex(fault)}, AdaPX {status} "
                                  f"{hex(code) if isinstance(code, int) else code}, memory {diff[:4]}")
    shown = {("none" if k is None else f"{k:04x}"): v for k, v in codes.items()}
    print(f"{len(entries)} operators, {cases} cases, fault codes {shown}" + (", compared with AdaPX" if lib else ""))
    if uncoded:
        print(f"AdaPX faults without giving a code, so only the fault itself is compared: {uncoded}")
    return errors


def check_lock(asm, rom, entries):
    """LOCK OBJECT against another processor that releases the lock late or never."""
    errors = []
    for release in (0, 1, 31, 32, 99):
        i = img.Image()
        i.put(img.DATA + 0x40, 0x1235, 2)
        i.put(img.DATA + 0x100, img.DATA_SELECTOR, 2)
        i.put(img.DATA + 0x120, 0x40, 2)
        p = usim.Processor(i, asm)

        def other(cpu, release=release):
            if cpu.waits == 300 * release:
                cpu.image.put(img.DATA + 0x40, 0, 2)
        p.other = other
        if release == 0:
            i.put(img.DATA + 0x40, 0, 2)
        p.run(rom, entries["LOCK_OBJ"][0], [(img.DATA + 0x100, 2), (img.DATA + 0x120, 2), (img.DATA + 0x140, 1)])
        got, want = i.get(img.DATA + 0x140, 1), int(release <= 32)
        lock = i.get(img.DATA + 0x40, 2)
        if got != want or lock != (img.PROCESS_ID | 2 if want else 0x1235) or p.waits != 300 * min(release, 32):
            errors.append(f"LOCK_OBJ, release after {release}: result {got}, lock {lock:04x}, {p.waits} clocks")
    return errors


def main():
    asm = uasm.Assembler()
    errors = check_table(asm)
    with open(SOURCE) as f:
        rom, entries, listing, _ = asm.assemble(f.read())
    errors += check_round_trip(asm, rom, listing)
    lib = C.CDLL(os.path.abspath(sys.argv[1])) if len(sys.argv) > 1 else None
    errors += check_operators(asm, rom, entries, lib, 400) + check_lock(asm, rom, entries)
    for e in errors[:25]:
        print("ERROR", e)
    print(f"{len(asm.ops)} microinstructions, {len(rom)} ROM words, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
