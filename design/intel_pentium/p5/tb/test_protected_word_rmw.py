"""Pentium word ADD/SUB fixtures for tb_protected_word_rmw.

Intel 241430-004 chapter 11 specifies segment bounds and chapter 25
specifies ADD, SUB and Jcc. Compare the resulting transactions and flags
against Unicorn and a separate integer model.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE, UC_MODE_16, Uc
from unicorn import x86_const as x

from test_protected_memory_push import REGS, descriptor

CS, SS, DS = 0x18, 0x10, 0x08
CODE_BASE, SS_BASE, DS_BASE = 0x1A2C0, 0x16000, 0x15F30
ENTRY, GDT, DS_LIMIT = 0x0200, 0x0600, 0x1200
FIRST_ADD = 0x1DD98
FLAGS = 0x08D5


def word_arithmetic(left, right, subtract):
    """Return the low word and defined flags from Intel's ADD/SUB rules."""
    def signed(word):
        return word - 0x10000 if word >= 0x8000 else word

    full = left - right if subtract else left + right
    signed_full = (signed(left) - signed(right) if subtract
                   else signed(left) + signed(right))
    nibble = (left & 15) - (right & 15) if subtract else (left & 15) + (right & 15)
    result = full & 0xFFFF
    flags = int(not 0 <= full <= 0xFFFF)
    flags |= 0x10 if not 0 <= nibble <= 15 else 0
    flags |= 0x800 if not -0x8000 <= signed_full <= 0x7FFF else 0
    flags |= 0x80 if result >= 0x8000 else 0
    flags |= 0x40 if result == 0 else 0
    flags |= 4 if (result & 0xFF).bit_count() % 2 == 0 else 0
    return result, flags


def generate(scenario):
    gdt = (bytes(8) + descriptor(DS_BASE, DS_LIMIT, 0x93)
           + descriptor(SS_BASE, 0xFFFF, 0x93) + descriptor(CODE_BASE, 0xFFFF, 0x9B))
    real = bytes.fromhex("""
        66 b8 00 00 5a a5 66 be 00 00 78 56 fd
        66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea 00 02 18 00
    """)
    setup = bytes.fromhex("b8 10 00 8e d0 b8 08 00 8e d8")
    start = CODE_BASE + ENTRY + len(setup)
    regions = {0x500: pack("<HI", len(gdt) - 1, GDT), GDT: gdt, 0x1000: real}
    code = bytearray()
    rmws = {}

    def mov(reg, value):
        code.extend(bytes((0xB8 + reg,)) + pack("<H", value))

    def rmw(encoding, address, initial, source, *, seed=True):
        instruction = bytes.fromhex(encoding)
        rmws[FIRST_ADD + len(code)] = (address, initial, source, len(instruction))
        if seed:
            assert address not in regions
            regions[address] = pack("<H", initial)
        code.extend(instruction)

    # Different selectors, cached bases and high register halves expose accidental
    # DS selection, selector-derived addresses and 32-bit writes.
    prelude = bytes.fromhex("bd 16 14 be 30 00 b8 10 00 fb f9")
    sequential = start + len(prelude) + 3
    prelude += b"\xe9" + pack("<h", FIRST_ADD - sequential)
    regions[CODE_BASE + ENTRY] = setup + prelude

    branch_pc = None
    if scenario == "arithmetic":
        rmw("01 76 06", 0x1741C, 0x0080, 0x0030)
        rmw("01 36 d0 11", 0x17100, 0x2380, 0x0030)
        rmw("29 76 08", 0x1741E, 0x0030, 0x0030)
        branch_pc = FIRST_ADD + len(code)
        code.extend(bytes.fromhex("75 04"))
        rmw("01 06 d0 11", 0x17100, 0x23B0, 0x0010, seed=False)

        mov(3, 0x0100)
        mov(2, 1)
        rmw("01 50 fe", DS_BASE + 0x012E, 0xFFFF, 1)  # [BX+SI-2], DX
        mov(7, 0x10)
        mov(1, 1)
        rmw("01 8b e0 ff", SS_BASE + 0x1406, 0x7FFF, 1)  # [BP+DI-32], CX
        mov(4, 1)
        rmw("29 21", DS_BASE + 0x0110, 0, 1)  # [BX+DI], SP
        mov(3, 1)
        rmw("29 5a e0", SS_BASE + 0x1426, 0x8000, 1)  # [BP+SI-32], BX
        rmw("29 06 ff 11", DS_BASE + DS_LIMIT - 1, 0x10, 0x10)  # last DS word
        mov(5, 0xFFFF)
        rmw("01 56 ff", SS_BASE + 0xFFFE, 0x12, 1)  # last SS word
        rmw("29 56 01", SS_BASE, 2, 1)  # BP+1 wraps to zero before adding SS
        terminal = "cc"
    else:
        if scenario.startswith("ss_"):
            mov(5, 0xFFFE)
        terminal = {
            "ds_add": "01 36 00 12",
            "ds_sub": "29 36 01 12",
            "ss_add": "01 76 01",
            "ss_sub": "29 76 01",
            "byte_sub": "18 76 06",  # SBB m8,r8 stays outside the subset
            "register_add": "0f 03 c6",  # LSL stays outside the subset
        }[scenario]
    stop = FIRST_ADD + len(code)
    regions[FIRST_ADD] = code + bytes.fromhex(terminal)

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, 0x40000)
    for address, data in regions.items():
        uc.mem_write(address, bytes(data))
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)
    uc.emu_start(0x1000, start, count=32)
    assert tuple(uc.reg_read(reg) for reg in (x.UC_X86_REG_CS, x.UC_X86_REG_IP, x.UC_X86_REG_SS,
                                             x.UC_X86_REG_DS)) == (CS, start - CODE_BASE, SS, DS)
    accesses = []

    def mem_access(cpu, kind, address, size, data, _):
        assert size == 2
        write = kind == UC_MEM_WRITE
        if not write:
            data = int.from_bytes(cpu.mem_read(address, size), "little")
        accesses.append((int(write), address, data))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, mem_access)
    pc, steps, rows = start, 0, []
    while pc != stop:
        assert steps < 64
        opcode, modrm = uc.mem_read(pc, 2)
        before = [uc.reg_read(reg) for reg in REGS]
        old_flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        accesses.clear()
        uc.emu_start((CS << 4) + pc - CODE_BASE, 0, count=1)
        regs = [uc.reg_read(reg) for reg in REGS]
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        next_pc = CODE_BASE + uc.reg_read(x.UC_X86_REG_IP)
        if pc in rmws:
            address, initial, source, length = rmws[pc]
            assert before[(modrm >> 3) & 7] & 0xFFFF == source
            result, expected_flags = word_arithmetic(initial, source, opcode == 0x29)
            assert accesses == [(0, address, initial), (1, address, result)], (hex(pc), accesses)
            assert regs == before and next_pc == pc + length
            assert flags == (old_flags & ~FLAGS) | expected_flags
        else:
            assert not accesses
        if pc == branch_pc:
            assert flags & 0x40 and flags == old_flags and next_pc == pc + 2
        low = sum((reg & 0xFFFF) << (16 * i) for i, reg in enumerate(regs))
        high = sum((reg >> 16) << (16 * i) for i, reg in enumerate(regs))
        rows.append(f"{pc:x} {next_pc:x} {opcode:x} {flags:x} {low:032x} {high:032x} {len(accesses)}")
        rows.extend(f"{write:x} {address:x} {data:x}" for write, address, data in accesses)
        pc, steps = next_pc, steps + 1

    path = Path("work") / f"protected_word_rmw_{scenario}"
    stop_op = uc.mem_read(stop, 1)[0]
    path.with_suffix(".trace").write_text(f"{steps:x} {start:x} {stop:x} {stop_op:x}\n" + "\n".join(rows) + "\n")
    with path.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    for case in ("arithmetic", "ds_add", "ds_sub", "ss_add", "ss_sub", "byte_sub", "register_add"):
        generate(case)
