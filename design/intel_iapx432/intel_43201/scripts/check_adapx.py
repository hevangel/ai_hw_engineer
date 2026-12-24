#!/usr/bin/env python3
"""Compare this project's GDP tables and data-operator model with the AdaPX emulator.

AdaPX (Apache-2.0, https://github.com/syunnPC/adapx) is an independent program written
from the same Intel manual. Build only its processor core, which needs GNAT but no
network:  gprbuild -p -P bridge/adapx.gpr
Then:     check_adapx.py bridge/lib/libadapx.so [count per operator]
"""
import collections
import copy
import ctypes as C
import multiprocessing
import os
import random
import sys
import tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path[:0] = [HERE, os.path.join(HERE, "..", "..", "intel_43202", "scripts")]
import gdp_encoder as enc                              # noqa: E402
import gdp_image as img                                # noqa: E402
import gdp_model as model                              # noqa: E402

A1 = {"SEND", "RECEIVE", "DELAY_PRCS", "SEND_PRCS", "SET_PRCS_MODE"}
FAULT = {4: "Overflow", 6: "Overflow", 7: "Domain Error", 8: "Overflow", 9: "Domain Error",
         11: "Underflow", 12: "Overflow", 13: "Underflow", 14: "Inexact"}
U32 = C.c_uint32


class Machine:
    def __init__(self, lib):
        self.lib = lib
        lib.adapx_create.restype = C.c_void_p
        lib.adapx_destroy.argtypes = [C.c_void_p]
        lib.adapx_inspect.argtypes = [C.c_char_p, U32, U32, C.POINTER(U32), C.c_char_p, U32]
        lib.adapx_machine_step.argtypes = [C.c_void_p, C.c_void_p, U32, U32, U32, U32, C.POINTER(U32),
                                           C.POINTER(U32)]

    def inspect(self, data, ip):
        after, name = U32(), C.create_string_buffer(64)
        status = self.lib.adapx_inspect(data, len(data), ip, C.byref(after), name, 64)
        return status, after.value, name.value.decode()

    def run(self, image, steps, start=64):
        """Run some instructions; returns (status, detail, ip) of the last one."""
        ram = (C.c_uint8 * len(image.ram)).from_buffer(image.ram)
        state, ip, detail, status = self.lib.adapx_create(start), U32(), U32(), 0
        for _ in range(steps):
            status = self.lib.adapx_machine_step(state, ram, len(image.ram), 1, image.code, image.context,
                                                 C.byref(ip), C.byref(detail))
            if status:
                break
        self.lib.adapx_destroy(state)
        return status, detail.value, ip.value


def check_start(m):
    """The image alone must take the processor from a START message to its first instruction."""
    start = m.lib.adapx_start_processor
    start.argtypes = [C.c_void_p, C.c_void_p, U32, U32, C.POINTER(U32), C.POINTER(U32), C.POINTER(U32), U32]
    results = []
    for processor_id in (1, 2, 1, 1):
        image = img.Image(processor_id)
        if len(results) == 2:
            image.put(img.OBJECT["PCO"][1] + 6, 0, 2)  # no message waiting: must not start
        if len(results) == 3:
            image.slot(img.CONTEXT, 3, 0)              # no domain: must not start
        ram = (C.c_uint8 * len(image.ram)).from_buffer(image.ram)
        state, code, context, ip = m.lib.adapx_create(0), U32(), U32(), U32()
        status = start(state, ram, len(image.ram), processor_id, C.byref(code), C.byref(context), C.byref(ip), 0)
        m.lib.adapx_destroy(state)
        results.append(status == 0 and (code.value, context.value, ip.value) == (image.code, image.context, 64))
    print(f"start from the image: {results[:2]}, with a missing field: {results[2:]}")
    return results == [True, True, False, False]


def check_decoding(m, rows, rng):
    count, different, names = 0, collections.Counter(), collections.defaultdict(set)
    for row in rows:                                   # several operators can share one encoding
        names[row["class"], row["opcode"]].add(row["mnemonic"])
    for row in rows:
        for fmt, operands in enc.FORMATS[row["order"]].items():
            for k in range(64):
                refs = [enc.random_reference(rng) for _ in range(enc.references(operands))]
                br = enc.branch_reference(rng.getrandbits(1), rng.getrandbits(16)) if row["branch_ref"] else None
                value, length = enc.encode(row, fmt, refs, br)
                start = 64 + k % 32
                data = ((value | rng.getrandbits(64) << length) << start).to_bytes(64, "little")
                status, after, name = m.inspect(data, start)
                count += 1
                if status or after != start + length or name not in names[row["class"], row["opcode"]]:
                    different[row["mnemonic"]] += 1
    print(f"decoding: {count} instructions; length, operator or status differs for {dict(different)}")
    return set(different) <= A1


def number(rng, t):
    """An operand image with many corner cases."""
    n = 8 * model.SIZE[t]
    if t in model.FLOAT:
        f, e = {"SR": (23, 8), "R": (52, 11), "TR": (63, 15)}[t]
        bias, sign = (1 << e - 1) - 1, rng.getrandbits(1)
        k = rng.randrange(12)
        exp = (rng.randrange(1 << e) if k == 0 else rng.choice([0, 1, 2, (1 << e) - 2, (1 << e) - 1]) if k == 1
               else bias + rng.randint(-40, 40) if k < 6 else bias + rng.randint(-2, 2))
        if t == "TR" and k == 6:
            exp = bias + rng.choice([-1023, -1022, 1023, 1024, -127, -126, 127, 128, 31, 32])
        frac = rng.choice([0, (1 << f) - 1, 1, 1 << f - 1, rng.getrandbits(f), rng.getrandbits(f),
                           rng.getrandbits(f) & ~((1 << f * 2 // 3) - 1)])
        if exp == 0 and rng.getrandbits(1):
            frac = 0
        if t == "TR":
            whole = int(exp != 0) if rng.randrange(12) else rng.getrandbits(1)
            return sign << 79 | exp << 64 | whole << 63 | frac
        return sign << (n - 1) | exp << f | frac
    k = rng.randrange(6)
    if k == 0:
        return rng.randrange(4)
    if k == 1:
        return (1 << n) - 1 - rng.randrange(3)
    if k == 2:
        return ((1 << n - 1) + rng.randint(-2, 1)) & (1 << n) - 1
    return rng.getrandbits(rng.randint(1, n))


def check_formats(m, rows, rng, x87):
    """Every operand format, with operators whose operands cannot be exchanged."""
    names = ("ONE_O", "ZRO_TR", "NOT_SO", "CVT_O_TR", "CVT_SR_TR", "SUB_O", "SUB_SI", "EXT_O", "DIV_TR_SR", "SUB_R_TR")
    image, count, different = img.Image(domain=False), 0, collections.Counter()
    empty, stack = bytes(image.ram), img.CONTEXT + 16
    for row in (r for r in rows if r["mnemonic"] in names):
        name, sizes = row["mnemonic"], row["bytes"]
        op, src, t = model.types_of(name)
        for fmt, operands in enc.FORMATS[row["order"]].items():
            for _ in range(20):
                image.ram = bytearray(empty)
                where = lambda x: img.DATA + 32 * x    # noqa: E731
                vals = [rng.randrange(1, 100) if (src or [t])[0] not in model.FLOAT else
                        number(rng, (src * 2)[i]) for i in range(len(sizes) - 1)]
                if op in ("SUB", "EXT") and t not in model.FLOAT:
                    vals[1] += 200
                popped = []
                for o, v, n in zip(operands, vals, sizes):
                    if isinstance(o, int):
                        image.put(where(o), v, n)
                    else:
                        popped.append((o, v, n))
                depth = 32                             # bytes that must stay on the stack
                image.put(stack, (1 << 256) - 1, 32)
                for _, v, n in sorted(popped, reverse=True):       # s1 is the top
                    image.put(stack + depth, v, n)
                    depth += n
                image.put(img.CONTEXT + 2, 16 + depth, 2)
                refs = [enc.scalar(img.DATA_SELECTOR, 32 * (i + 1)) for i in range(enc.references(operands))]
                value, length = enc.encode(row, fmt, refs)
                image.put(img.CODE + 8, value, 64)
                try:
                    want = model.execute(name, vals, model.Float(x87))
                except (model.Fault, model.Unsupported):
                    continue
                status, _, ip = m.run(image, 1)
                to_stack = not isinstance(operands[-1], int)
                got = image.get(stack + 32 if to_stack else where(operands[-1]), sizes[-1])
                top = 16 + 32 + (sizes[-1] if to_stack else 0)
                count += 1
                if status or got != want or ip != 64 + length or image.get(img.CONTEXT + 2, 2) != top \
                        or image.get(stack, 32) != (1 << 256) - 1:
                    different[row["order"], fmt] += 1
    print(f"operand formats: {count} instructions; result or stack differs for {dict(different)}")
    return not different


def run_operators(job):
    """Compare some operators; one process of several."""
    library, seed, x87_dir, rows, mode_row, per_operator = job
    m, x87, rng = Machine(C.CDLL(library)), C.CDLL(x87_dir + "/x87_ref.so"), random.Random(seed)
    empty = img.Image(domain=False)
    seen, different, skipped, faults = 0, {}, collections.Counter(), collections.Counter()
    at = [0, 32, 64, 96]
    for row in rows:
        name = row["mnemonic"]
        if row["group"] == "OBJECT" or name[:3] == "SAV":
            continue
        op, src, t = model.types_of(name)
        sizes = row["bytes"]
        types = src or [t] * (len(sizes) if op in ("EQL", "NEQ", "LSS", "LEQ", "INS") else max(len(sizes) - 1, 0))
        for _ in range(per_operator):
            status_word = rng.choice([0, 1, 2]) << 12 | rng.getrandbits(2) << 14
            trap = rng.randrange(4) == 0
            image = copy.copy(empty)
            image.ram = bytearray(empty.ram)
            image.inexact_fault(trap)
            old = rng.getrandbits(80)
            image.put(img.DATA + at[3], status_word, 2)
            vals = [number(rng, x) for x in types]
            if op in ("EXT", "INS"):
                vals[0] = rng.getrandbits(16)
            if op == "IDX":
                vals[0] = rng.getrandbits(32)
            if op == "MIR":
                vals[0] = number(rng, t) | number(rng, t) << 8 * sizes[1]
            if len(vals) == 2 and types[0] == types[1] and sizes[0] == sizes[1] and op != "IDX" and rng.randrange(8) == 0:
                vals[1] = vals[0]
            dest = len(sizes) - 1
            image.put(img.DATA + at[dest], old, 10)
            sources = vals[:len(sizes)] if op == "INS" else vals[:dest]
            for i, v in enumerate(sources):
                image.put(img.DATA + at[i], v, sizes[i])
            if op == "INS":
                old = old >> 8 * sizes[2] << 8 * sizes[2] | vals[2]
                image.put(img.DATA + at[dest], old, 10)

            place, code = 0, 0
            for r, slots in ((mode_row, [3]), (row, range(len(sizes)))):
                fmt = {1: "0", 2: "00", 3: "0000"}[r["order"]]
                v, length = enc.encode(r, fmt, [enc.scalar(img.DATA_SELECTOR, at[i]) for i in slots])
                code |= v << place
                place += length
            image.put(img.CODE + 8, code, 64)
            before = bytes(image.ram)
            try:
                want = model.execute(name, sources, model.Float(x87, status_word, trap))
                fault = None
            except model.Fault as f:
                want, fault = None, str(f)
            except model.Unsupported as u:
                skipped[str(u)] += 1
                status, _, _ = m.run(image, 2)
                got = image.get(img.DATA + at[dest], sizes[dest])
                if op == "REM" and (status or not model.is_partial(*map(model.normalize, sources), got)):
                    different.setdefault(name + " (partial)", []).append(
                        ([hex(v) for v in sources], "status", status, hex(got)))
                continue
            status, detail, ip = m.run(image, 2)
            seen += 1
            got_fault = FAULT.get(detail, f"detail {detail}") if status == 4 else f"status {status}" if status else None
            faults[got_fault] += 1
            got = image.get(img.DATA + at[dest], sizes[dest])
            rest = image.get(img.DATA + at[dest], 10) >> 8 * sizes[dest] == old >> 8 * sizes[dest]
            if fault:
                good = got_fault == fault and image.get(img.DATA + at[dest], 10) == old
            else:
                good = got_fault is None and got == want and rest and ip == 64 + place
            for i in range(len(sources) if op != "INS" else 2):
                good &= image.get(img.DATA + at[i], sizes[i]) == int.from_bytes(
                    before[img.DATA + at[i]:img.DATA + at[i] + sizes[i]], "little")
            if not good:
                different.setdefault(name, []).append(
                    ([hex(v) for v in sources], hex(status_word), "trap" if trap else "", "model", fault or hex(want), "AdaPX", got_fault or hex(got)))
    return seen, faults, skipped, different


def check_operators(library, rows, per_operator, x87_dir):
    mode_row = next(r for r in rows if r["mnemonic"] == "SET_CTXT_MODE")
    parts = 4
    with multiprocessing.Pool(parts) as pool:
        results = pool.map(run_operators, [(library, 432 + i, x87_dir, rows[i::parts], mode_row, per_operator)
                                           for i in range(parts)])
    seen, different = sum(r[0] for r in results), {}
    faults, skipped = (sum((r[k] for r in results), collections.Counter()) for k in (1, 2))
    for r in results:
        different.update(r[3])
    print(f"operators: {seen} instructions, results {dict(faults)}; checked by rule or skipped {dict(skipped)}")
    for name, cases in different.items():
        print(f"  {name}: {len(cases)} of {per_operator} differ, for example")
        for c in cases[:3]:
            print("    ", *c)
    return not different


def main():
    library = os.path.abspath(sys.argv[1])
    per_operator = int(sys.argv[2]) if len(sys.argv) > 2 else 500
    rows = enc.load()
    m, rng = Machine(C.CDLL(library)), random.Random(432)
    ok = check_start(m) & check_decoding(m, rows, rng)
    with tempfile.TemporaryDirectory() as d:
        ok &= check_formats(m, rows, rng, model.load_x87(d))
        ok &= check_operators(library, rows, per_operator, d)
    print("PASS" if ok else "DIFFERENCES")
    return not ok


if __name__ == "__main__":
    sys.exit(main())
