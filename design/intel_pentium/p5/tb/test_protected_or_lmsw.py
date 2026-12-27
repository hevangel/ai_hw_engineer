"""Intel 241430-004 §11 and chapter 25 OR, LMSW, CALL, PUSH and RET fixture.

https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE, UC_MODE_16, Uc
from unicorn import x86_const as x

from test_protected_memory_push import CODE_BASE, ENTRY, GDT, REGS, SS_BASE, descriptor

INIT_CR0 = 0x60000010
ARITH_FLAGS = 0x08D5
OR_FLAGS = ARITH_FLAGS & ~0x10
OR_SUBROUTINE = CODE_BASE + 0x300
PUSH_SUBROUTINE = CODE_BASE + 0x340
HELPER = CODE_BASE + 0x380
SCENARIOS = ("chain", "push_limit", "memory_lmsw", "privilege")


def fixture(scenario):
    # Use the standalone stack bench's RESET, LGDT and four descriptor pairs.
    gdt = (bytes(8) + descriptor(CODE_BASE, 0xFFFF, 0x9B)
           + descriptor(SS_BASE, 0xFFFF, 0x93) + descriptor(0x5000, 0xFFFF, 0x93)
           + descriptor(0x10000, 0xFFFF, 0x93) + descriptor(CODE_BASE, 0xFFFF, 0xFB))
    real = bytes.fromhex("""
        66 b8 00 00 5a a5 66 bc 00 00 34 12 fd
        66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea 00 02 08 00
    """)
    setup = bytes.fromhex("b8 10 00 8e d0 b8 18 00 8e d8 b8 20 00 8e c0")
    start = CODE_BASE + ENTRY + len(setup)
    code = bytearray(bytes.fromhex("bc 08 02 fb"))  # SP=0208h and IF=1, with DF=1.
    extras = {}
    transfers = {}

    if scenario == "chain":
        for initial, immediate in ((0xAB00, 0), (0xCD00, 0x80), (0xEF80, 1)):
            # Seed both OF and CF before each OR.
            code += bytes.fromhex("b8 ff 7f 05 01 00 f9 b8") + pack("<H", initial)
            code += bytes((0x0C, immediate))
        # Define AF, CF and OF before checking that LMSW preserves FLAGS.
        code += bytes.fromhex("b8 ff 7f 05 01 00 f9")
        for source in (0xFFFE, 0xFFF2, 0xFFF4, 0xFFF8, 0xFFF0):
            code += b"\xbb" + pack("<H", source) + bytes.fromhex("0f 01 f3")  # LMSW BX.
        code += bytes.fromhex("b8 10 00")
        first_call = start + len(code)
        first_return = first_call + 3
        second_return = first_return + 3
        code += b"\xe8" + pack("<h", OR_SUBROUTINE - first_return)
        code += b"\xe8" + pack("<h", PUSH_SUBROUTINE - second_return)
        code += b"\xcc"
        extras[OR_SUBROUTINE] = bytes.fromhex("0c 01 0f 01 f0 c3")
        extras[PUSH_SUBROUTINE] = b"\x0e\xe8" + pack("<h", HELPER - (PUSH_SUBROUTINE + 4))
        extras[HELPER] = bytes.fromhex("ba 42 68 cc")
        stop = HELPER + 3
        transfers = {
            first_call: [(1, SS_BASE + 0x206, first_return - CODE_BASE)],
            OR_SUBROUTINE + 5: [(0, SS_BASE + 0x206, first_return - CODE_BASE)],
            first_return: [(1, SS_BASE + 0x206, second_return - CODE_BASE)],
            PUSH_SUBROUTINE: [(1, SS_BASE + 0x204, 8)],
            PUSH_SUBROUTINE + 1: [(1, SS_BASE + 0x202, PUSH_SUBROUTINE + 4 - CODE_BASE)],
        }
    else:
        if scenario == "push_limit":
            code += bytes.fromhex("bc 01 00")
        stop = start + len(code)
        code += bytes.fromhex({
            "push_limit": "0e",                   # SS:FFFFh would cross the stack limit.
            "memory_lmsw": "0f 01 36 00 05",      # Model supports only register LMSW.
            "privilege": "ea 80 03 2b 00",        # Entering a CPL3 code selector is unsupported.
        }[scenario])

    regions = {0x500: pack("<HI", len(gdt) - 1, GDT), GDT: gdt, 0x1000: real,
               CODE_BASE + ENTRY: setup + code, **extras}
    return start, stop, regions, transfers


def generate(scenario):
    start, stop, regions, expected_transfers = fixture(scenario)
    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, 0x20000)
    for address, data in regions.items():
        uc.mem_write(address, data)
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)
    uc.reg_write(x.UC_X86_REG_CR0, INIT_CR0)
    uc.emu_start(0x1000, start, count=32)
    assert tuple(uc.reg_read(reg) for reg in (x.UC_X86_REG_CS, x.UC_X86_REG_IP, x.UC_X86_REG_SS,
                                             x.UC_X86_REG_DS, x.UC_X86_REG_ES)) == (
        8, start - CODE_BASE, 0x10, 0x18, 0x20)

    accesses = []

    def memory_access(cpu, kind, address, size, value, _):
        assert size == 2
        write = kind == UC_MEM_WRITE
        if not write:
            value = int.from_bytes(cpu.mem_read(address, size), "little")
        accesses.append((int(write), address, value))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, memory_access)
    pc, mask = start, 0xFFFF
    trace_rows, cr0_rows = [], []
    for _ in range(64):
        if pc == stop:
            break
        instruction = uc.mem_read(pc, 3)
        opcode = instruction[0]
        before_ax = uc.reg_read(x.UC_X86_REG_EAX)
        before_flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        before_cr0 = uc.reg_read(x.UC_X86_REG_CR0)
        before_sp = uc.reg_read(x.UC_X86_REG_ESP)
        accesses.clear()
        uc.emu_start((8 << 4) + pc - CODE_BASE, 0, count=1)
        regs = [uc.reg_read(reg) for reg in REGS]
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        cr0 = uc.reg_read(x.UC_X86_REG_CR0)
        next_pc = CODE_BASE + uc.reg_read(x.UC_X86_REG_IP)
        assert accesses == expected_transfers.get(pc, []), (hex(pc), accesses)

        want_cr0 = before_cr0
        if instruction[:2] == bytes.fromhex("0f 01"):
            source = before_ax if instruction[2] == 0xF0 else regs[3]
            # Intel LMSW writes MP, EM and TS and can set PE.
            want_cr0 = (before_cr0 & ~0xE) | (source & 0xF)
            assert flags == before_flags and next_pc == pc + 3
        assert cr0 == want_cr0

        if opcode == 0x0C:
            value = (before_ax & 0xFF) | instruction[1]
            expected = (value & 0x80) | (0x40 if value == 0 else 0)
            expected |= 4 if value.bit_count() % 2 == 0 else 0
            assert flags & OR_FLAGS == expected
            assert (flags ^ before_flags) & ~ARITH_FLAGS == 0
            assert regs[0] == (before_ax & ~0xFF) | value
            mask = 0xFFEF
        if opcode == 0x05:
            mask = 0xFFFF
        if opcode in (0x0E, 0xE8, 0xC3):
            delta = 2 if opcode == 0xC3 else -2
            assert regs[4] == (before_sp & 0xFFFF0000) | ((before_sp + delta) & 0xFFFF)
            assert flags == before_flags
        if opcode == 0xC3:
            assert next_pc == CODE_BASE + accesses[0][2] and regs[0] == 0xA55A0011
        if pc == HELPER:
            assert regs[2] == 0x6842 and regs[4] == 0x12340202
        low = sum((reg & 0xFFFF) << (16 * i) for i, reg in enumerate(regs))
        high = sum((reg >> 16) << (16 * i) for i, reg in enumerate(regs))
        trace_rows.append(f"{pc:x} {next_pc:x} {opcode:x} {flags:x} {mask:x} {low:x} {high:x} {len(accesses)}")
        trace_rows.extend(f"{write:x} {address:x} {data:x}" for write, address, data in accesses)
        cr0_rows.append(f"{pc:x} {cr0:x}")
        pc = next_pc
    else:
        raise AssertionError("reference failed to reach its expected stop")

    # Input format shared with tb_protected_memory_push.
    path = Path("work") / f"protected_push_or_lmsw_{scenario}"
    stop_op = uc.mem_read(stop, 1)[0]
    path.with_suffix(".trace").write_text(
        f"{len(cr0_rows)} {start:x} {stop:x} {stop_op:x}\n" + "\n".join(trace_rows) + "\n")
    path.with_suffix(".cr0").write_text(f"{start:x}\n" + "\n".join(cr0_rows) + "\n")
    with path.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    for case in SCENARIOS:
        generate(case)
