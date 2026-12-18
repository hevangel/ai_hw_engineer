"""Generate a protected-mode word CMP test using Unicorn and Intel 241430-004.

Chapter 11 defines the cached segment base and inclusive limit. Chapter 25
defines CMP, CLI, Jcc, STI, SHR and AND.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_READ, UC_MODE_16, Uc
from unicorn import x86_const as x

CODE_BASE = 0x4000
ENTRY = 0x200
SS_BASE = 0x8000
DS_BASE = 0x5000
GDT = 0x600
REGS = (x.UC_X86_REG_EAX, x.UC_X86_REG_ECX, x.UC_X86_REG_EDX, x.UC_X86_REG_EBX,
        x.UC_X86_REG_ESP, x.UC_X86_REG_EBP, x.UC_X86_REG_ESI, x.UC_X86_REG_EDI)
ARITH_FLAGS = 0x08D5
IF, ZF = 0x0200, 0x0040


def descriptor(base, limit, access):
    return pack("<HHBBBB", limit, base & 0xFFFF, (base >> 16) & 0xFF,
                access, 0, base >> 24)


def generate():
    # Seed EAX's high half, then LGDT, LMSW and far JMP. Load SS and DS at the target.
    real = bytes.fromhex("66 b8 00 00 5a a5 66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea 00 02 08 00")
    protected = bytes.fromhex("b8 10 00 8e d0 b8 18 00 8e d8")
    start = CODE_BASE + ENTRY + len(protected)
    gdt = bytes(8) + descriptor(CODE_BASE, 0xFFFF, 0x9B)
    gdt += descriptor(SS_BASE, 0xFFFF, 0x93) + descriptor(DS_BASE, 0x000F, 0x93)
    regions = {
        0x500: pack("<HI", len(gdt) - 1, GDT),
        GDT: gdt,
        0x1000: real,
        DS_BASE + 0x42: pack("<H", 0),  # Deliberately different from SS.
        SS_BASE + 0x42: pack("<HHHH", 1, 0xFFFF, 0x8000, 0x7FFF),
        SS_BASE + 0xFFFE: pack("<H", 0),
    }
    code = bytearray()
    comparisons = {}
    branches = {}

    def cmp(encoding, offset, value, flag_bits):
        instruction = bytes.fromhex(encoding)
        comparisons[start + len(code)] = (SS_BASE + offset, value, flag_bits, len(instruction))
        code.extend(instruction)

    def following_branch(taken):
        # CLI, JZ past STI/SHR/AND on equality, or fall through on inequality.
        branches[start + len(code) + 1] = taken
        code.extend(bytes.fromhex("fa 74 07 fb c1 e8 09 25 01 00"))

    code.extend(bytes.fromhex("fb b8 00 03 bb 40 00"))
    cmp("36 83 7f 02 00", 0x42, 1, 0)
    following_branch(False)
    code.extend(bytes.fromhex("bb 46 00"))
    cmp("36 83 7f fe ff", 0x44, 0xFFFF, ZF | 4)
    following_branch(True)
    cmp("36 83 3e 46 00 01", 0x46, 0x8000, 0x0814)
    cmp("36 83 bf 02 00 ff", 0x48, 0x7FFF, 0x0885)
    code.extend(bytes.fromhex("bb 42 00"))
    cmp("36 83 3f 01", 0x42, 1, ZF | 4)
    code.extend(bytes.fromhex("bb 00 00"))
    cmp("36 83 7f fe 01", 0xFFFE, 0, 0x0095)
    # AND independently covers a sign result and a zero result.
    code.extend(bytes.fromhex("b8 01 80 25 00 80 25 01 00"))
    stop = start + len(code)

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, 0x20000)
    for address, data in regions.items():
        uc.mem_write(address, data)
    uc.mem_write(CODE_BASE + ENTRY, protected + code)
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)
    uc.emu_start(0x1000, start, count=32)
    assert uc.reg_read(x.UC_X86_REG_IP) == start - CODE_BASE
    assert uc.reg_read(x.UC_X86_REG_CS) == 8
    assert uc.reg_read(x.UC_X86_REG_SS) == 0x10
    assert uc.reg_read(x.UC_X86_REG_DS) == 0x18

    accesses = []

    def data_access(_uc, kind, address, size, value, _):
        accesses.append((kind, address, size, value))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, data_access)
    pc = start
    mask = 0xFFFF
    rows = []
    while pc != stop:
        opcode = code[pc - start]
        before = tuple(uc.reg_read(reg) for reg in REGS)
        before_flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        accesses.clear()
        # Unicorn's 16-bit stepping biases the entry argument by CS << 4.
        uc.emu_start((8 << 4) + pc - CODE_BASE, 0, count=1)
        after = tuple(uc.reg_read(reg) for reg in REGS)
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        next_pc = CODE_BASE + uc.reg_read(x.UC_X86_REG_IP)
        address = 0
        word = 0
        if pc in comparisons:
            address, word, expected_flags, size = comparisons[pc]
            assert len(accesses) == 1 and accesses[0][1:3] == (address, 2), accesses
            assert accesses[0][0] == UC_MEM_READ
            assert after == before
            assert flags & ARITH_FLAGS == expected_flags, (hex(pc), hex(flags))
            assert (flags ^ before_flags) & ~ARITH_FLAGS == 0
            assert next_pc == pc + size
            mask = 0xFFFF
        else:
            assert not accesses, accesses
        if pc in branches:
            assert next_pc == pc + (9 if branches[pc] else 2)
            assert flags == before_flags
        if opcode in (0xFA, 0xFB):
            assert flags == ((before_flags & ~IF) | (IF if opcode == 0xFB else 0))
        if opcode == 0xC1:
            assert after[0] == 0xA55A0001 and flags & (ARITH_FLAGS & ~0x810) == 1
            mask &= ~0x810  # AF and OF are undefined for this count.
        if opcode == 0x25:
            result = (before[0] & 0xFFFF) & int.from_bytes(code[pc-start+1:pc-start+3], "little")
            assert after[0] == (before[0] & 0xFFFF0000) | result
            expected_flags = ((0x80 if result & 0x8000 else 0) | (ZF if result == 0 else 0)
                              | (4 if (result & 0xFF).bit_count() % 2 == 0 else 0))
            assert flags & (ARITH_FLAGS & ~0x10) == expected_flags
            mask = 0xFFEF  # AND defines OF again, while AF is undefined.
        low = sum((value & 0xFFFF) << (16 * i) for i, value in enumerate(after))
        high = sum((value >> 16) << (16 * i) for i, value in enumerate(after))
        rows.append(f"{pc:08x} {next_pc:08x} {opcode:02x} {flags:04x} {mask:04x} "
                    f"{low:032x} {high:032x} {address:08x} {word:04x}")
        pc = next_pc
    Path("work/ss_cmp.trace").write_text(f"{len(rows)} {start:x} {stop:x}\n" + "\n".join(rows) + "\n")

    # Intel specifies #SS for the first case. The scalar exposes the fault
    # as a stop, so the bench checks precise state and absence of any read.
    for name, suffix in (
        ("limit", "36 83 7f ff 00"),  # BX=0, final offset FFFFh
        ("unsupported", "36 80 7f 42 00"),  # decodes in real mode, outside protected subset
    ):
        regions[CODE_BASE + ENTRY] = protected + code + bytes.fromhex(suffix)
        with Path(f"work/ss_cmp_{name}.hex").open("w") as image:
            for address, data in sorted(regions.items()):
                image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    generate()
