#!/usr/bin/env python3
"""Compare the exact floating-point model (gdp_float.py) with the AdaPX emulator.

check_float_adapx.py PATH/libadapx.so [cases per operator and process]

One instruction at a time, with operands in memory. Compared: the result or fault code, the
exceptional result in the First Fault Data Item, the partial remainder, unnormal operands,
and that the destination does not change after a fault. See check_adapx.py for AdaPX.
"""
import collections
import ctypes as C
import multiprocessing
import os
import random
import sys

import check_programs as cp                            # noqa: I001  (sets the path of the 43202)
import check_float as cf
import gdp_core as core
import gdp_encoder as enc
import gdp_float
import gdp_image as img
import gdp_model as model

U32 = C.c_uint32
ROWS = {r["mnemonic"]: r for r in enc.load()}


def run(job):
    library, seed, count = job
    lib, rng = C.CDLL(library), random.Random(seed)
    lib.adapx_create.restype = C.c_void_p
    lib.adapx_destroy.argtypes = [C.c_void_p]
    lib.adapx_machine_step.argtypes = [C.c_void_p, C.c_void_p, U32, U32, U32, U32, C.POINTER(U32), C.POINTER(U32)]
    base, kinds, errors = img.Image(), collections.Counter(), []
    empty, places = bytes(base.ram), [0, 32, 64]
    for name in cf.NAMES:
        row = ROWS[name]
        sizes = row["bytes"]
        refs = [enc.scalar(img.DATA_SELECTOR, places[k]) for k in range(row["order"])]
        code, length = enc.encode(row, {2: "00", 3: "0000"}[row["order"]], refs)
        for _ in range(count):
            vals, trap = cf.operands(rng, name), rng.random() < 0.25
            status = rng.choice([0, 1, 2]) << 12 | rng.getrandbits(2) << 14
            base.ram = bytearray(empty)
            base.put(img.CONTEXT, status, 2)
            base.inexact_fault(trap)
            base.put(img.CODE + 8, code, 64)
            old, to = rng.getrandbits(80), img.DATA + places[row["order"] - 1]
            base.put(to, old, 10)
            for k, v in enumerate(vals):
                base.put(img.DATA + places[k], v, sizes[k])
            base.put(img.FAULT_AREA + 18, 0xEEEE, 2)   # until AdaPX writes a fault code there
            fault = special = inexact = None
            try:
                want = model.execute(name, vals, gdp_float.Exact(status, trap))
                want |= old >> 8 * sizes[-1] << 8 * sizes[-1]
            except model.Fault as f:
                fault, special, want = core.DATA_FAULT[str(f)], getattr(f, "result", None), old
                inexact = getattr(f, "inexact", False)
            other = cp.AdaPX(lib, base, 64)
            _, ip = other.step()
            got = other.get(img.FAULT_AREA + 18, 2)
            got = None if got == 0xEEEE else got
            result, item = other.get(to, 10), other.get(img.FAULT_AREA + 38, 10)
            lib.adapx_destroy(other.state)
            kinds["result" if fault is None else str(fault)] += 1
            good = got == fault and result == want and (fault is not None or ip == 64 + length)
            if special is not None:
                kinds["exceptional result"] += 1
                good &= item == special
                same = other.get(img.FAULT_AREA + 10, 2) >> 1 & 1 == inexact
                if not same and inexact and name in ("CVT_TR_O", "CVT_TR_I") and vals[0] >> 64 & 0x7FFF >= 16383 + 32:
                    kinds["a number beyond 2**32: not inexact in AdaPX"] += 1        # B42
                else:
                    good &= same
            if not good:
                errors.append((name, [hex(v) for v in vals], hex(status), trap, "model", fault, hex(want),
                               special and hex(special), "AdaPX", got, hex(result), hex(item)))
    return kinds, errors


def main():
    library, count = os.path.abspath(sys.argv[1]), int(sys.argv[2]) if len(sys.argv) > 2 else 400
    with multiprocessing.Pool(4) as pool:
        results = pool.map(run, [(library, 432 + s, count) for s in range(4)])
    kinds, errors = sum((r[0] for r in results), collections.Counter()), [e for r in results for e in r[1]]
    for e in errors[:12]:
        print("ERROR", *e)
    print(f"  {dict(kinds)}; operators with errors: {dict(collections.Counter(e[0] for e in errors))}")
    print(f"{4 * count * len(cf.NAMES)} instructions of {len(cf.NAMES)} operators, {len(errors)} errors")
    return bool(errors)


if __name__ == "__main__":
    sys.exit(main())
