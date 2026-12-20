"""Unicorn and Intel 241430-004 reference for protected immediate TEST.

Chapter 11 describes the cached segment base and inclusive bounds.
Chapter 25 defines TEST and Jcc. AF is undefined after TEST.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_READ, UC_MODE_16, Uc
from unicorn import x86_const as x

from test_protected_memory_push import REGS, descriptor

CS, SS, DS = 0x18, 0x10, 0x20
CODE_BASE, SS_BASE, DS_BASE = 0x1A2C0, 0x16000, 0x15F30
ENTRY, GDT, DS_LIMIT = 0x0200, 0x0600, 0x1200
BYTE_TEST, WORD_TEST = 0x1D8B4, 0x1D8EF
AF, ZF, ARITH_FLAGS = 0x10, 0x40, 0x08D5


def generate(scenario):
    gdt = (bytes(16) + descriptor(SS_BASE, 0xFFFF, 0x93)
           + descriptor(CODE_BASE, 0xFFFF, 0x9B) + descriptor(DS_BASE, DS_LIMIT, 0x93))
    real = bytes.fromhex("""
        66 b8 00 00 5a a5 66 be 00 00 78 56 fd
        66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea 00 02 18 00
    """)
    setup = bytes.fromhex("b8 10 00 8e d0 b8 20 00 8e d8")
    start = CODE_BASE + ENTRY + len(setup)
    target = WORD_TEST if scenario == "word" else BYTE_TEST
    # Seed OF, AF and CF, plus unrelated IF and DF. SI=5E3Fh for the F7 case.
    prelude = bytes.fromhex("b8 ff 7f 05 01 00 f9 fb be 3f 5e bd 16 14")
    prelude += b"\xe9" + pack("<h", target - (start + len(prelude) + 3))
    regions = {0x500: pack("<HI", len(gdt) - 1, GDT), GDT: gdt, 0x1000: real,
               CODE_BASE + ENTRY: setup + prelude}
    code = bytearray()
    tests, branches = {}, {}

    def mov(reg, value):
        code.extend(bytes((0xB8 + reg,)) + pack("<H", value))

    def test(encoding, value, address=None):
        instruction = bytes.fromhex(encoding)
        tests[target + len(code)] = (instruction, address, value)
        if address is not None:
            regions[address] = bytes((value,))
        code.extend(instruction)

    def jz(encoding, taken, displacement):
        instruction = bytes.fromhex(encoding)
        here = target + len(code)
        branches[here] = (here + len(instruction) + (displacement if taken else 0), taken)
        code.extend(instruction)

    if scenario == "byte":
        test("f6 06 eb 11 40", 5, 0x1711B)
        jz("74 10", True, 0x10)
        code.extend(b"\xcc" * 0x10)
        assert target + len(code) == 0x1D8CB
        mov(3, 0x20)
        test("f6 47 fe 80", 0x80, DS_BASE + 0x1E)  # DS:[BX-2]
        test("f6 46 fe 81", 0x81, SS_BASE + 0x1414)  # SS:[BP-2]
        test("f6 86 e0 ff 01", 1, SS_BASE + 0x13F6)  # SS:[BP-32], disp16
        test("f6 06 00 12 01", 0x7F, DS_BASE + DS_LIMIT)
        mov(5, 0xFFFF)
        test("f6 46 00 ff", 0x03, SS_BASE + 0xFFFF)
        test("f6 46 01 01", 0, SS_BASE)  # Wrap at 16 bits.
        mov(0, 0x8101)
        test("f6 c4 80", 0x81)  # AH
        test("f6 c0 01", 0x01)  # AL
        terminal = "cc"
    elif scenario == "word":
        test("f7 c6 0f 00", 0x5E3F)
        jz("74 01", False, 1)
        assert target + len(code) == 0x1D8F5
        code.append(0xF9)  # Fall-through instruction is checked separately.
        mov(7, 0x8000)
        test("f7 c7 00 80", 0x8000)
        mov(3, 0x007F)
        test("f7 c3 00 ff", 0x007F)
        jz("0f 84 01 00", True, 1)
        code.append(0xCC)
        mov(0, 0x7F03)
        test("f7 c0 ff 00", 0x7F03)
        terminal = "cc"
    else:
        terminal = {
            "ds_limit": "f6 06 01 12 01",
            "word_memory": "f7 1e eb 11",  # NEG m16 stays outside the subset
            "byte_not": "f6 f8",  # IDIV r8 stays outside the subset
            "reserved_group": "f7 ce ff ff",
        }[scenario]

    stop = target + len(code)
    regions[target] = code + bytes.fromhex(terminal)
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

    def mem_access(cpu, kind, address, size, _data, _):
        assert kind == UC_MEM_READ and size == 1
        accesses.append((address, cpu.mem_read(address, 1)[0]))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, mem_access)
    pc, mask, rows = start, 0xFFFF, []
    for _ in range(64):
        if pc == stop:
            break
        opcode = uc.mem_read(pc, 1)[0]
        before = [uc.reg_read(reg) for reg in REGS]
        old_flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        accesses.clear()
        uc.emu_start((CS << 4) + pc - CODE_BASE, 0, count=1)
        regs = [uc.reg_read(reg) for reg in REGS]
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        next_pc = CODE_BASE + uc.reg_read(x.UC_X86_REG_IP)
        address, data = 0, 0
        if pc in tests:
            encoding, test_address, value = tests[pc]
            width = 1 if opcode == 0xF6 else 2
            if test_address is not None:
                address, data = test_address, value
                assert accesses == [(address, data)], (hex(pc), accesses)
            else:
                index = encoding[1] & 7
                reg = before[index & 3] >> (8 * (index >> 2)) if width == 1 else before[index]
                assert reg & ((1 << (8 * width)) - 1) == value
                assert not accesses
            result = value & int.from_bytes(encoding[-width:], "little")
            expected = 0x80 if result & (1 << (8 * width - 1)) else 0
            expected |= ZF if result == 0 else 0
            expected |= 4 if (result & 0xFF).bit_count() % 2 == 0 else 0
            assert flags & (ARITH_FLAGS & ~AF) == expected
            assert (flags ^ old_flags) & ~ARITH_FLAGS == 0
            assert regs == before and next_pc == pc + len(encoding)
            mask = 0xFFFF & ~AF
        else:
            assert not accesses
        if pc in branches:
            expected_pc, taken = branches[pc]
            assert bool(flags & ZF) == taken and flags == old_flags and next_pc == expected_pc
        low = sum((reg & 0xFFFF) << (16 * i) for i, reg in enumerate(regs))
        high = sum((reg >> 16) << (16 * i) for i, reg in enumerate(regs))
        rows.append(f"{pc:x} {next_pc:x} {opcode:x} {flags:x} {mask:x} {low:x} {high:x} {address:x} {data:x}")
        pc = next_pc
    else:
        raise AssertionError("reference failed to reach its expected stop")

    path = Path("work") / f"protected_test_imm_{scenario}"
    stop_op = uc.mem_read(stop, 1)[0]
    path.with_suffix(".trace").write_text(f"{len(rows):x} {start:x} {stop:x} {stop_op:x}\n" + "\n".join(rows) + "\n")
    with path.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    for case in ("byte", "word", "ds_limit", "word_memory", "byte_not", "reserved_group"):
        generate(case)
