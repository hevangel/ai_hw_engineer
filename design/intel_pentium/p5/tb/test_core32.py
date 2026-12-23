"""Randomized 32-bit flat-mode fixture for p5_core, checked by tb_replay.

A 64 KiB ROM enters protected mode with flat 4 GiB code and data segments
(D=1, B=1), then runs seeded random instructions: ALU, group 1, shifts and
rotates by immediate and CL, SHLD/SHRD, MUL/IMUL/DIV, BT family, BSF/BSR,
MOVZX/MOVSX, SETcc, LEA with SIB, XCHG, PUSH/POP, string moves with REP,
CDQ/CWDE, BSWAP and 16-bit operand-size forms. Unicorn, through the same
oracle used for the Doom archive, supplies every retirement row and memory
transfer. Intel 241430-004 chapters 17 and 25 define the forms.

    python3 tb/test_core32.py [count] [seed] [output directory]
"""
import random
import sys
from pathlib import Path
from struct import pack

sys.path.insert(0, str(Path(__file__).parent))
import oracle  # noqa: E402

CODE = 0x0200            # ROM offset of the 32-bit code, linear F0200h
DATA = 0x20000           # flat data window used by memory operands
POINTERS = {3: DATA, 6: DATA + 0x4000, 7: DATA + 0x8000, 5: DATA + 0xc000}  # EBX ESI EDI EBP


def descriptor(base, limit, access, flags):
    return pack("<HHBBBB", limit & 0xffff, base & 0xffff, (base >> 16) & 0xff, access,
                flags | ((limit >> 16) & 0xf), base >> 24)


def modrm_mem(rng, reg):
    """A memory operand through one of the fixed pointer registers."""
    base = rng.choice(list(POINTERS))
    form = rng.randrange(3)
    if form == 0:
        return bytes((0x40 | reg << 3 | base,)) + pack("<b", rng.randrange(-64, 64)) if base != 4 else b""
    if form == 1:
        return bytes((0x80 | reg << 3 | base,)) + pack("<i", rng.randrange(-256, 256))
    # SIB: base + pointer*1 is too large, so use base + EBP-relative index 0 via ESP-free scale.
    index = rng.choice([r for r in POINTERS if r != base])
    scale = 0
    disp = rng.randrange(-0x20000, 0x1000) - POINTERS[index]
    return bytes((0x84 | reg << 3, scale << 6 | index << 3 | base)) + pack("<i", disp)


def instruction(rng):
    data = rng.choice((0, 1, 2))          # destinations are EAX, ECX or EDX
    src = rng.choice((0, 1, 2))
    kind = rng.randrange(21)
    mem = rng.random() < 0.5
    size16 = rng.random() < 0.15
    p = b"\x66" if size16 else b""
    rmr = modrm_mem(rng, data) if mem else bytes((0xc0 | data << 3 | src,))
    rmw = modrm_mem(rng, src) if mem else bytes((0xc0 | src << 3 | data,))
    if kind <= 3:
        op = rng.randrange(8) << 3 | rng.choice((0, 1, 3))
        return p + bytes((op,)) + (rmr if op & 2 else rmw)
    if kind == 4:
        op = rng.choice((0x81, 0x83))
        rm = modrm_mem(rng, rng.randrange(8)) if mem else bytes((0xc0 | rng.randrange(8) << 3 | data,))
        imm = pack("<b", rng.randrange(-128, 128)) if op == 0x83 else (
            pack("<h", rng.randrange(-32768, 32768)) if size16 else pack("<i", rng.randrange(-2**31, 2**31)))
        return p + bytes((op,)) + rm + imm
    if kind == 5:
        group = rng.choice((0, 1, 2, 3, 4, 5, 7))
        rm = modrm_mem(rng, group) if mem else bytes((0xc0 | group << 3 | data,))
        form = rng.randrange(3)
        if form == 0:
            return p + b"\xc1" + rm + bytes((rng.randrange(40),))
        if form == 1:
            return p + b"\xd1" + rm
        return p + b"\xd3" + rm
    if kind == 6:
        op = rng.choice((0xa4, 0xa5, 0xac, 0xad))
        rm = modrm_mem(rng, src) if mem else bytes((0xc0 | src << 3 | data,))
        return p + b"\x0f" + bytes((op,)) + rm + (bytes((rng.randrange(32),)) if op in (0xa4, 0xac) else b"")
    if kind == 7:
        group = rng.choice((2, 3, 4, 5))          # NOT NEG MUL IMUL
        rm = modrm_mem(rng, group) if mem else bytes((0xc0 | group << 3 | src,))
        return p + rng.choice((b"\xf7", b"\xf6")) + rm
    if kind == 8:
        # Unsigned division by a nonzero byte after clearing the high half.
        return bytes.fromhex("31d2 b9") + pack("<I", rng.randrange(1, 255)) + b"\xf7\xf1"
    if kind == 9:
        op = rng.choice((0xa3, 0xab, 0xb3, 0xbb))
        if mem:
            # A signed register bit index of up to +-256 bytes around the pointer.
            base = rng.choice(list(POINTERS))
            return (bytes((0xb8 | src,)) + pack("<i", rng.randrange(-2048, 2048)) + p + b"\x0f" +
                    bytes((op, 0x40 | src << 3 | base, 0)))
        return p + b"\x0f" + bytes((op, 0xc0 | src << 3 | data))
    if kind == 10:
        group = rng.choice((4, 5, 6, 7))
        rm = modrm_mem(rng, group) if mem else bytes((0xc0 | group << 3 | data,))
        return p + b"\x0f\xba" + rm + bytes((rng.randrange(64),))
    if kind == 11:
        return p + b"\x0f" + bytes((rng.choice((0xbc, 0xbd)),)) + rmr
    if kind == 12:
        op = rng.choice((0xb6, 0xb7, 0xbe, 0xbf))
        return b"\x0f" + bytes((op,)) + rmr
    if kind == 13:
        rm = modrm_mem(rng, 0) if mem else bytes((0xc0 | data,))
        return b"\x0f" + bytes((0x90 | rng.randrange(16),)) + rm
    if kind == 14:
        return b"\x8d" + modrm_mem(rng, data)        # LEA
    if kind == 15:
        return p + b"\x87" + rmr                      # XCHG
    if kind == 16:
        return rng.choice((b"\x50", b"\x51", b"\x52", b"\xff\x73\x10", b"\x6a\x7f",
                           b"\x68\x78\x56\x34\x12", b"\x9c")) + rng.choice((b"\x58", b"\x59", b"\x5a"))
    if kind == 17:
        count = rng.randrange(0, 6)
        return b"\xb9" + pack("<I", count) + rng.choice((b"\xf3\xa5", b"\xf3\xa4", b"\xf3\xab",
                                                           b"\xa5", b"\xad", b"\xf3\xa6", b"\xf2\xae"))
    if kind == 18:
        return rng.choice((b"\x99", b"\x98", b"\x66\x98", b"\x0f\xc8", b"\x0f\xc9", b"\xf5", b"\xf9", b"\xf8"))
    if kind == 19:
        # Decimal adjust after an addition or subtraction that leaves AF and CF varied.
        return (bytes((0x66, 0xb8)) + pack("<H", rng.randrange(1 << 16)) +
                bytes((rng.choice((0x04, 0x2c, 0x14)), rng.randrange(256), rng.choice((0x27, 0x2f, 0x37, 0x3f)))) +
                b"\x05\x00\x00\x00\x00")            # OF (and SF, ZF, PF for AAA/AAS) are undefined
    op = rng.choice((0x69, 0x6b))
    imm = pack("<b", rng.randrange(-128, 128)) if op == 0x6b else (
        pack("<h", rng.randrange(-32768, 32768)) if size16 else pack("<i", rng.randrange(-2**31, 2**31)))
    return p + bytes((op,)) + rmr + imm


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
    for reg, value in POINTERS.items():
        code += bytes((0xb8 + reg,)) + pack("<I", value)
    for reg in (0, 1, 2):
        code += bytes((0xb8 + reg,)) + pack("<I", rng.randrange(2**32))
    for _ in range(count):
        insn = instruction(rng)
        code += insn
        # BT, BSF and BSR leave flags undefined in a way that depends on
        # QEMU's lazy flag state; ADD EAX,0 redefines all of them.
        if b"\x0f\xa3" in insn or b"\x0f\xab" in insn or b"\x0f\xb3" in insn or \
                b"\x0f\xbb" in insn or b"\x0f\xba" in insn or b"\x0f\xbc" in insn or b"\x0f\xbd" in insn:
            code += b"\x05\x00\x00\x00\x00"
        # Restore the pointer registers that string forms advance.
        if code[-1] in (0xa4, 0xa5, 0xa6, 0xab, 0xad, 0xae):
            for reg in (6, 7):
                code += bytes((0xb8 + reg,)) + pack("<I", POINTERS[reg])
    stop = 0xf0000 + CODE + len(code)
    code += b"\xf4"
    assert CODE + len(code) < 0xfff0
    rom[CODE:CODE + len(code)] = code
    return bytes(rom), stop


def main(count=600, seed=0x5ec0de, out="work/core32"):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    rom, stop = build(count, seed)
    # Seed the data window with a deterministic pattern in the reference memory.
    oracle_rom = rom
    summary = oracle.generate(oracle_rom, "disk", 0, stop, instruction_budget=count * 20,
                              output_dir=out)
    (out / "vga.hex").write_text("00\n" * 32768)
    return summary


if __name__ == "__main__":
    main(*(int(a, 0) for a in sys.argv[1:3]), *sys.argv[3:4])
