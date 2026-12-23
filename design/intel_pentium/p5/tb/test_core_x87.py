"""Randomized x87 fixture for p5_core with p5_fpu, checked by tb_replay.

A 64 KiB ROM enters flat 32-bit protected mode (as tb/test_core32.py
does), seeds a data window with random dwords, then runs seeded random
x87 instructions: loads and stores in every memory format (m16/m32/m64
integer, m32/m64/m80 real, packed BCD), arithmetic in memory and register
forms, compares, FXCH/FLD ST(i)/FSTP ST(i)/FFREE, FINCSTP/FDECSTP,
constants, FCHS/FABS/FTST/FXAM/FSQRT/FRNDINT/FSCALE/FXTRACT, the
transcendentals and FPREM/FPREM1, FLDCW with
random precision and rounding control, FNSTSW AX/m16, FNSTCW, FNCLEX,
FNSTENV/FLDENV and FNSAVE/FRSTOR in 16- and 32-bit operand size, and WAIT.
Unaligned operands are allowed. Unicorn, through tb/oracle.py, supplies
every retirement row, memory transfer and (disk.fpu) the x87 state after
each x87 instruction. Intel 241430-004 chapters 6, 7 and 25 define the forms.

    python3 tb/test_core_x87.py [count] [seed]   # writes work/core_x87/
"""
import random
import sys
from pathlib import Path
from struct import pack

sys.path.insert(0, str(Path(__file__).parent))
import oracle  # noqa: E402
from test_core32 import descriptor  # noqa: E402

CODE = 0x0200
DATA = 0x20000           # EBX
SAVE = 0x24000           # EBP: FNSAVE/FNSTENV area


def mem(rng, reg, span=8):
    """[EBX + disp] inside the 4 KiB data window, possibly unaligned."""
    disp = rng.randrange(0, 0x1000 - span)
    if disp < 0x80 and rng.random() < 0.5:
        return bytes((0x43 | reg << 3, disp))
    return bytes((0x83 | reg << 3,)) + pack("<I", disp)


def cw_value(rng):
    pc = rng.choice((0, 2, 3, 3))
    rc = rng.randrange(4)
    return 0x0040 | 0x3f | (pc << 8) | (rc << 10)


def instruction(rng):
    k = rng.randrange(40)
    p16 = b"\x66" if rng.random() < 0.3 else b""
    if k < 4:
        # seed memory: MOV dword [EBX+disp], imm32 (random or a float/double piece)
        return b"\xc7" + mem(rng, 0, 4) + pack("<I", rng.getrandbits(32))
    if k < 8:
        # loads: FLD m32/m64/m80, FILD m16/m32/m64, FBLD
        op, reg, span = rng.choice(((0xd9, 0, 4), (0xdd, 0, 8), (0xdb, 5, 10), (0xdf, 0, 2),
                                    (0xdb, 0, 4), (0xdf, 5, 8), (0xdf, 4, 10)))
        return bytes((op,)) + mem(rng, reg, span)
    if k < 14:
        # memory arithmetic: D8 m32real, DA m32int, DC m64real, DE m16int
        op = rng.choice((0xd8, 0xda, 0xdc, 0xde))
        return bytes((op,)) + mem(rng, rng.randrange(8), 8)
    if k < 20:
        # register arithmetic: D8 ST,ST(i); DC ST(i),ST; DE ...P
        op = rng.choice((0xd8, 0xdc, 0xde))
        r = rng.randrange(8)
        if op == 0xde and r in (2, 3):
            r = 0
        if op == 0xdc and r in (2, 3):
            r = 1
        return bytes((op, 0xc0 | r << 3 | rng.randrange(8)))
    if k < 24:
        # stores: FST/FSTP m32/m64, FSTP m80, FIST/FISTP m16/m32, FISTP m64, FBSTP, FISTTP
        op, reg, span = rng.choice(((0xd9, 2, 4), (0xd9, 3, 4), (0xdd, 2, 8), (0xdd, 3, 8),
                                    (0xdb, 7, 10), (0xdf, 2, 2), (0xdf, 3, 2), (0xdb, 2, 4),
                                    (0xdb, 3, 4), (0xdf, 7, 8), (0xdf, 6, 10), (0xdb, 1, 4),
                                    (0xdd, 1, 8), (0xdf, 1, 2)))
        return bytes((op,)) + mem(rng, reg, span)
    if k < 27:
        # stack moves
        r = rng.randrange(8)
        return rng.choice((bytes((0xd9, 0xc8 | r)), bytes((0xd9, 0xc0 | r)), bytes((0xdd, 0xd8 | r)),
                           bytes((0xdd, 0xd0 | r)), bytes((0xdd, 0xc0 | r)), b"\xd9\xf6", b"\xd9\xf7",
                           bytes((0xdf, 0xc0 | r))))
    if k < 30:
        # compares
        r = rng.randrange(8)
        return rng.choice((bytes((0xd8, 0xd0 | r)), bytes((0xd8, 0xd8 | r)), bytes((0xdd, 0xe0 | r)),
                           bytes((0xdd, 0xe8 | r)), b"\xde\xd9", b"\xda\xe9", b"\xd9\xe4", b"\xd9\xe5",
                           b"\xdf\xe0", b"\xdd" + mem(rng, 7, 2)))
    if k < 33:
        # constants and unary operations
        return rng.choice((b"\xd9\xe8", b"\xd9\xe9", b"\xd9\xea", b"\xd9\xeb", b"\xd9\xec", b"\xd9\xed",
                           b"\xd9\xee", b"\xd9\xe0", b"\xd9\xe1", b"\xd9\xfa", b"\xd9\xfc", b"\xd9\xfd",
                           b"\xd9\xf4", b"\xd9\xd0", b"\x9b", b"\xd9\xfe", b"\xd9\xff", b"\xd9\xfb",
                           b"\xd9\xf2", b"\xd9\xf3", b"\xd9\xf0", b"\xd9\xf1", b"\xd9\xf9", b"\xd9\xf8",
                           b"\xd9\xf5"))
    if k < 35:
        # control word: MOV word [EBX+disp], cw; FLDCW; or FNSTCW / FNCLEX
        if rng.random() < 0.7:
            m = mem(rng, 0, 2)
            return b"\x66\xc7" + m + pack("<H", cw_value(rng)) + b"\xd9" + bytes((m[0] | 0x28,)) + m[1:]
        return rng.choice((b"\xd9" + mem(rng, 7, 2), b"\xdb\xe2"))
    if k < 37:
        # FNSTENV then FLDENV of the same image, 16 or 32-bit
        return p16 + b"\xd9\x75\x00" + p16 + b"\xd9\x65\x00"
    if k < 39:
        # FNSAVE then FRSTOR
        return p16 + b"\xdd\x75\x00" + p16 + b"\xdd\x65\x00"
    return b"\xdb\xe3"                                   # FNINIT


def build(count, seed):
    rng = random.Random(seed)
    rom = bytearray(65536)
    gdt = bytes(8) + descriptor(0, 0xfffff, 0x9b, 0xc0) + descriptor(0, 0xfffff, 0x93, 0xc0)
    rom[0x80:0x80 + len(gdt)] = gdt
    rom[0x70:0x76] = pack("<HI", len(gdt) - 1, 0xf0080)
    boot = bytes.fromhex("2e 0f 01 16 70 00 0f 20 c0 0c 01 0f 22 c0 66 ea") + pack("<IH", 0xf0000 + CODE, 8)
    rom[0x100:0x100 + len(boot)] = boot
    rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")
    code = bytearray(bytes.fromhex("b8 10 00 00 00 8e d8 8e c0 8e d0 bc 00 f0 07 00 fc"))
    code += b"\xbb" + pack("<I", DATA) + b"\xbd" + pack("<I", SAVE)
    code += b"\xdb\xe3"                                  # FNINIT
    # Seed the data window: random dwords, some floats/doubles near 1.
    for off in range(0, 0x1000, 4):
        v = rng.getrandbits(32)
        if rng.random() < 0.3:
            v = (v & 0x807fffff) | (rng.randrange(0x70, 0x90) << 23)
        code += b"\xc7\x83" + pack("<I", off) + pack("<I", v)
    for _ in range(count):
        code += instruction(rng)
    stop = 0xf0000 + CODE + len(code)
    code += b"\xf4"
    assert CODE + len(code) < 0xfff0, len(code)
    rom[CODE:CODE + len(code)] = code
    return bytes(rom), stop


def main(count=1500, seed=0x87, out="work/core_x87"):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    rom, stop = build(count, seed)
    summary = oracle.generate(rom, "disk", 0, stop, instruction_budget=count * 20 + 4000,
                              output_dir=out)
    (out / "vga.hex").write_text("00\n" * 32768)
    return summary


if __name__ == "__main__":
    args = sys.argv[1:]
    main(*(int(a, 0) for a in args[:2]), *args[2:3])
