#!/usr/bin/env python3
"""Randomized x87 vectors for tb_fpu.sv, with Unicorn 2.1.4 as the oracle.

Each vector loads a random FPU state with FRSTOR, executes one x87
instruction and saves the result with FNSAVE. Operands mix special values
(zeros, infinities, quiet and signaling NaNs, denormals, unnormals,
integers, values near rounding boundaries) with random ones, and the
control word varies precision and rounding control. The bench loads the
same state into p5_fpu and compares FCW, FSW, the tag word, ST(0..7) and
the stored value.

Usage: test_fpu_unit.py COUNT SEED OUT [trans]
("trans" draws only the transcendental and FPREM/FPREM1 forms.)
"""
import random
import sys
from pathlib import Path

from unicorn import Uc, UC_ARCH_X86, UC_MODE_32
from unicorn import x86_const as x

sys.path.insert(0, str(Path(__file__).parent))
import x87_model  # noqa: E402
from x87_forms import MEM, TRANSCENDENTAL, env_image, rand_mem, rand_x80, reg_forms  # noqa: E402

CODE = 0x1000
OPND = 0x8000          # memory operand
ENV_IN = 0x9000        # FRSTOR image
ENV_OUT = 0xa000       # FNSAVE image

def rand_cw(rng):
    pc = rng.choice([0, 2, 3, 3, 1])
    rc = rng.randrange(4)
    masks = 0x3f if rng.randrange(8) else rng.getrandbits(6)
    return 0x0040 | masks | (pc << 8) | (rc << 10)


def run_one(rng, forms, trans_only=False):
    if trans_only or rng.randrange(3):
        op, rm = rng.choice(forms)
        mem = False
        modrm = 0xc0 | ((op & 7) << 3) | rm
    else:
        op = rng.choice(sorted(MEM))
        rm = 5
        mem = True
        modrm = ((op & 7) << 3) | 5
    esc = 0xd8 | (op >> 3)
    cw = rand_cw(rng)
    top = rng.randrange(8)
    sw = (rng.getrandbits(16) & 0x47ff & ~0x0080) | (top << 11)
    if rng.randrange(4) == 0:
        sw |= 0x0080 | 0x8000
    tag = 0
    for i in range(8):
        tag |= (3 if rng.randrange(5) == 0 else rng.randrange(3)) << (2 * i)
    regs = [rand_x80(rng) for _ in range(8)]
    load, store = MEM.get(op, (0, 0)) if mem else (0, 0)
    mval = rand_mem(rng, load) if load else 0

    code = bytes([0xdd, 0x25]) + ENV_IN.to_bytes(4, "little")                     # frstor [ENV_IN]
    code += bytes([esc, modrm]) + (OPND.to_bytes(4, "little") if mem else b"")
    code += bytes([0xdd, 0x35]) + ENV_OUT.to_bytes(4, "little")                    # fnsave [ENV_OUT]
    uc = Uc(UC_ARCH_X86, UC_MODE_32)
    uc.mem_map(0, 0x20000)
    uc.mem_write(CODE, code)
    uc.mem_write(ENV_IN, env_image(cw, sw, tag, regs))
    uc.mem_write(OPND, (mval if load else rng.getrandbits(80)).to_bytes(10, "little"))
    before = bytes(uc.mem_read(OPND, 10))
    uc.reg_write(x.UC_X86_REG_ESP, 0x7000)
    uc.emu_start(CODE, CODE + len(code))
    out = bytes(uc.mem_read(ENV_OUT, 108))
    ocw, osw, otag = (int.from_bytes(out[i:i + 2], "little") for i in (0, 4, 8))
    oregs = [int.from_bytes(out[28 + 10 * i:38 + 10 * i], "little") for i in range(8)]
    after = bytes(uc.mem_read(OPND, 10))
    sval = int.from_bytes(after[:store], "little") if store else 0
    if not mem and (op, rm) in TRANSCENDENTAL:
        for index, value in x87_model.model(0xc0 | ((op & 7) << 3) | rm, cw, regs[0], regs[1]).items():
            oregs[index] = value
    assert after[store:] == before[store:]
    # The bench gets the input state in physical order through ST(i).
    opc = ((op >> 3) << 8) | modrm
    fields = [opc, int(mem), mval, cw, sw, tag] + regs + [ocw, osw, otag] + oregs + [store, sval]
    return " ".join(f"{v:x}" for v in fields)


def main(count, seed, out, trans_only=False):
    rng = random.Random(seed)
    forms = reg_forms()
    if trans_only:
        forms = sorted(TRANSCENDENTAL | {(0x0e, 5), (0x0f, 0)})
    with open(out, "w") as f:
        f.write(f"{count}\n")
        for _ in range(count):
            f.write(run_one(rng, forms, trans_only) + "\n")


if __name__ == "__main__":
    main(int(sys.argv[1]), int(sys.argv[2]), sys.argv[3], sys.argv[4:5] == ["trans"])
