"""Randomized Unicorn fixtures for protected-mode ModR/M forms.

Each fixture enters 16-bit ring-zero protected mode with a short DS
limit, a medium ES limit and a 64 KiB SS, seeds all registers and FLAGS,
then executes one instruction under test. The bench either retires it
with the reference transfers and state, or stops before any access.
Intel 241430-004 chapters 11 and 25 define the limit checks, segment
overrides, null selectors and the operations.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
import random
import sys
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE, UC_MODE_16, Uc, UcError
from unicorn import x86_const as x

from test_protected_memory_push import REGS, descriptor

CODE_BASE, DS_BASE, ES_BASE, SS_BASE = 0x4000, 0x10000, 0x20000, 0x30000
DS_LIMIT, ES_LIMIT = 0x0FFF, 0x7FFF
GDT, ENTRY = 0x600, 0x0200
MEMORY = 0x40000
SEL_DS, SEL_SS, SEL_CS, SEL_ES, SEL_CODE_DATA = 0x08, 0x10, 0x18, 0x20, 0x28
ARITH, LOGIC = 0x08D5, 0x08C4  # OF SF ZF AF PF CF / OF SF ZF PF CF


def pattern(address):
    """Background memory shared with tb_protected_modrm.sv."""
    return (address * 37 ^ address >> 8) & 0xFF


def small(rng):
    """Mostly in-limit 16-bit values, with some anywhere in the segment."""
    return rng.randrange(0x400) if rng.random() < 0.8 else rng.randrange(0x10000)


def modrm_bytes(rng, mode, rm):
    if mode == 0 and rm == 6:
        return pack("<H", small(rng))
    if mode == 1:
        return pack("<b", rng.randrange(-128, 128))
    if mode == 2:
        return pack("<H", small(rng))
    return b""


def flag_mask(code, reg, count):
    """Defined flags after the instruction, Intel 241430-004 ch. 25."""
    if code < 0x40:
        group = code >> 3
        return LOGIC if group in (1, 4, 6) else ARITH
    if code in (0x80, 0x81, 0x82, 0x83):
        return LOGIC if reg in (1, 4, 6) else ARITH
    if code in (0x84, 0x85):
        return LOGIC
    if code in (0xFE, 0xFF):
        return ARITH
    if 0xD0 <= code <= 0xD3 or code in (0xC0, 0xC1):
        if count == 0:
            return 0xFFFF
        if count == 1:
            return 0x08C5 if reg >= 4 else 0x0801  # rotates define only CF and OF
        return 0x00C4 if reg >= 4 else 0  # lenient for multi-bit counts
    if code in (0xF6, 0xF7):
        return {0: LOGIC, 1: LOGIC, 2: 0xFFFF, 3: ARITH, 4: 0x0801, 5: 0x0801}.get(reg, 0)
    return 0xFFFF


def build(rng, form):
    """Return (setup, test bytes, segment loads, description)."""
    prefix = rng.choice((b"", b"", b"\x26", b"\x36", b"\x3e"))
    code = rng.choice([c for c in range(0x40) if not c & 4] +
                      [0x80, 0x81, 0x83, 0x84, 0x85, 0x86, 0x87, 0x88, 0x89, 0x8A, 0x8B,
                       0xC6, 0xC7, 0xD0, 0xD1, 0xD2, 0xD3, 0xC0, 0xC1, 0xF6, 0xF7, 0xFE, 0xFF])
    reg = rng.randrange(8)
    if code in (0xFE, 0xFF):
        reg = rng.randrange(2)
    if code in (0xC6, 0xC7):
        reg = 0
    if code in (0xF6, 0xF7) and reg >= 6:
        reg = rng.randrange(4)  # avoid divide faults
    mode = 3 if form == "register" else rng.randrange(3)
    rm = rng.randrange(8)
    body = bytes((code, mode << 6 | reg << 3 | rm)) + modrm_bytes(rng, mode, rm)
    if code in (0x80, 0x83, 0xC6, 0xC0, 0xC1) or (code == 0xF6 and reg < 2):
        body += bytes((rng.randrange(256),))
    elif code in (0x81, 0xC7) or (code == 0xF7 and reg < 2):
        body += pack("<H", rng.randrange(0x10000))
    if mode == 3:
        prefix = b""
    return prefix + body, code, reg, mode


def generate(index, rng, scenario):
    regions = {}
    gdt = (bytes(8) + descriptor(DS_BASE, DS_LIMIT, 0x93) + descriptor(SS_BASE, 0xFFFF, 0x93)
           + descriptor(CODE_BASE, 0xFFFF, 0x9B) + descriptor(ES_BASE, ES_LIMIT, 0x93)
           + descriptor(DS_BASE, DS_LIMIT, 0x9B))
    regions[0x500] = pack("<HI", len(gdt) - 1, GDT)
    regions[GDT] = gdt
    # Real-mode seeds, then LGDT, PE and a far jump.
    seed = b"".join(bytes((0x66, 0xB8 + r)) + pack("<I", rng.randrange(1 << 16) << 16 |
                                                (small(rng) if r in (3, 5, 6, 7) else rng.randrange(1 << 16)))
                    for r in range(8) if r != 4)
    seed += bytes((0x66, 0xBC)) + pack("<I", rng.randrange(0x100, 0xFF00) | rng.randrange(1 << 16) << 16)
    boot = bytes.fromhex("66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea") + pack("<HH", ENTRY, SEL_CS)
    regions[0x1000] = seed + boot
    # Protected setup preserves the seeded registers through the stack.
    ds_sel = SEL_DS
    es_sel = SEL_ES
    if scenario == "null_ds":
        ds_sel = 0
    if scenario == "code_ds":
        ds_sel = SEL_CODE_DATA
    flags = rng.randrange(0x10000) & 0x0CD5 | 0x0002
    setup = bytearray(bytes.fromhex("b8") + pack("<H", SEL_SS) + bytes.fromhex("8e d0"))
    setup += bytes.fromhex("b8") + pack("<H", es_sel) + bytes.fromhex("8e c0")
    setup += bytes.fromhex("b8") + pack("<H", ds_sel) + bytes.fromhex("8e d8")
    setup += bytes.fromhex("68") + pack("<H", flags) + bytes.fromhex("9d")
    form = "register" if scenario == "register" else "memory"
    test, code, reg, mode = build(rng, form)
    if scenario in ("null_ds", "code_ds"):
        # A DS-relative memory form after the selector load.
        test = bytes((0x3E,)) + test[1:] if test[:1] in (b"\x26", b"\x36", b"\x3e") else test
    start = CODE_BASE + ENTRY
    regions[start] = bytes(setup) + test + b"\xcc"
    test_pc = start + len(setup)

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, MEMORY)
    uc.mem_write(0, bytes(pattern(a) for a in range(MEMORY)))
    for address, data in regions.items():
        uc.mem_write(address, bytes(data))
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)
    try:
        uc.emu_start(0x1000, test_pc, count=200)
    except UcError:
        return None
    if uc.reg_read(x.UC_X86_REG_IP) != test_pc - CODE_BASE:
        return None
    before = [uc.reg_read(r) for r in REGS]
    transfers = []

    def hook(_cpu, kind, address, size, value, _):
        transfers.append((address, value if kind == UC_MEM_WRITE else 0, size, int(kind == UC_MEM_WRITE)))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, hook)

    # Effective address and limit under the documented 16-bit rules.
    must_stop = 0
    if mode != 3:
        body = test[1:] if test[0] in (0x26, 0x36, 0x3E) else test
        modrm = body[1]
        rm = modrm & 7
        md = modrm >> 6
        sources = ((3, 6), (3, 7), (5, 6), (5, 7), (6,), (7,), (5,), (3,))
        disp = 0
        if md == 0 and rm == 6:
            disp = int.from_bytes(body[2:4], "little")
            origin = 0
        else:
            origin = sum(before[i] & 0xFFFF for i in sources[rm])
            if md == 1:
                disp = int.from_bytes(body[2:3], "little", signed=True)
            elif md == 2:
                disp = int.from_bytes(body[2:4], "little")
        offset = (origin + disp) & 0xFFFF
        stack = rm in (2, 3) or (rm == 6 and md != 0)
        seg = {0x26: "es", 0x36: "ss", 0x3E: "ds"}.get(test[0], "ss" if stack else "ds")
        width = 1 + (body[0] & 1)
        limit = {"es": ES_LIMIT, "ss": 0xFFFF, "ds": DS_LIMIT}[seg]
        if offset + width - 1 > limit:
            must_stop = 1
        if scenario == "null_ds" and seg == "ds":
            must_stop = 1
        writes = not (body[0] in (0x38, 0x39, 0x3A, 0x3B, 0x84, 0x85, 0x8A, 0x8B) or
                      (body[0] < 0x40 and body[0] & 2) or
                      (body[0] in (0x80, 0x81, 0x83) and (modrm >> 3) & 7 == 7) or
                      (body[0] in (0xF6, 0xF7) and (modrm >> 3) & 7 not in (2, 3)))
        if scenario == "code_ds" and seg == "ds" and writes:
            must_stop = 1
    try:
        # Unicorn derives IP from begin - (CS << 4).
        uc.emu_start((SEL_CS << 4) + test_pc - CODE_BASE, 0, count=1)
    except UcError:
        return None
    after = [uc.reg_read(r) for r in REGS]
    flags_after = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
    next_pc = CODE_BASE + uc.reg_read(x.UC_X86_REG_IP)
    body = test[1:] if test[0] in (0x26, 0x36, 0x3E) else test
    count = (body[1] >> 3) & 7
    if body[0] in (0xD2, 0xD3):
        count = before[1] & 0x1F
    elif body[0] in (0xC0, 0xC1):
        count = body[-1] & 0x1F
    elif body[0] in (0xD0, 0xD1):
        count = 1
    mask = flag_mask(body[0], (body[1] >> 3) & 7, count)
    if body[0] in (0xFE, 0xFF):
        mask = ARITH
    low = sum((r & 0xFFFF) << (16 * i) for i, r in enumerate(after))
    high = sum((r >> 16) << (16 * i) for i, r in enumerate(after))
    if len(transfers) > 8:
        return None
    name = Path("work/protected_modrm") / f"case{index:04d}"
    lines = [f"{test_pc:x} {must_stop} {next_pc:x} {flags_after:x} {mask:x} {low:032x} {high:032x} {len(transfers):x}"]
    for address, value, size, write in transfers:
        value &= (1 << (8 * size)) - 1
        lines.append(f"{address:x} {value:x} {size - 1:x} {write:x}")
    name.with_suffix(".trace").write_text("\n".join(lines) + "\n")
    with name.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{b:02x}" for b in data) + "\n")
    return name, test.hex(), must_stop


def main(count):
    rng = random.Random(0x5E5)
    Path("work/protected_modrm").mkdir(parents=True, exist_ok=True)
    manifest = []
    scenarios = ("register", "memory", "memory", "memory", "null_ds", "code_ds")
    index = 0
    while len(manifest) < count:
        result = generate(index, rng, scenarios[index % len(scenarios)])
        index += 1
        if result:
            manifest.append(result)
    Path("work/protected_modrm/manifest.txt").write_text(
        "".join(f"{name} {hexbytes} {stop}\n" for name, hexbytes, stop in manifest))


if __name__ == "__main__":
    main(int(sys.argv[1]) if len(sys.argv) > 1 else 300)
