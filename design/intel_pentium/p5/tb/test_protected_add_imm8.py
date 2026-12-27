"""Independent ADD, SUB and DEC fixtures for 16-bit CPL0, with paging disabled.

Intel 241430-004 ch. 11 specifies segment limits. Chapter 25 specifies
the signed immediate, ADD/SUB/DEC/CMP flags and unsigned JA condition. The
explicit bus and PC vectors and the integer model are checked by Unicorn.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""

from dataclasses import dataclass
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE, UC_MODE_16, Uc
from unicorn import x86_const as x

from test_protected_memory_push import REGS, descriptor
from test_protected_word_rmw import FLAGS, word_arithmetic

CS, SS, DS = 0x18, 0x10, 0x08
CODE_BASE, SS_BASE, DS_BASE = 0x1A2C0, 0x15F30, 0x7000
START, GDT, DS_LIMIT = 0x1D957, 0x600, 0x1200
DATA = 0x17456
CASES = ("below", "equal", "above", "arithmetic", "register_sub", "decrement", "dec_ds_limit", "dec_ss_limit", "ds_limit", "ss_limit",
         "adc_memory", "imm16_memory")


@dataclass
class Step:
    pc: int
    next_pc: int
    opcode: int
    accesses: tuple = ()
    arithmetic_flags: int | None = None
    register: tuple | None = None


def packed_registers(values):
    low = sum((reg & 0xFFFF) << (16 * i) for i, reg in enumerate(values))
    high = sum((reg >> 16) << (16 * i) for i, reg in enumerate(values))
    return f"{low:032x} {high:032x}"


def generate(case):
    ax = {"equal": 0x88, "above": 0x87}.get(case, 0xA8)
    gdt = (bytes(8) + descriptor(DS_BASE, DS_LIMIT, 0x93)
           + descriptor(SS_BASE, 0xFFFF, 0x93) + descriptor(CODE_BASE, 0xFFFF, 0x9B))
    real = bytes.fromhex("""
        66 b8 00 00 5a a5 66 bd 00 00 34 12 66 be 00 00 78 56
        fd 66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea 00 02 18 00
    """)
    setup = bytes.fromhex("b8 10 00 8e d0 b8 08 00 8e d8 bd 3e 15 bb 00 01 be 30 00 fb f9")
    setup += b"\xb8" + pack("<H", ax)
    boot_pc = CODE_BASE + 0x200
    setup += b"\xe9" + pack("<h", START - (boot_pc + len(setup) + 3))
    regions = {0x500: pack("<HI", len(gdt) - 1, GDT), GDT: gdt, 0x1000: real, boot_pc: setup}
    steps = []
    pc = START

    def emit(encoding, *, target=None, accesses=(), flags=None, register=None):
        nonlocal pc
        instruction = bytes.fromhex(encoding)
        regions[pc] = instruction
        next_pc = pc + len(instruction) if target is None else target
        steps.append(Step(pc, next_pc, instruction[0], accesses, flags, register))
        pc = next_pc

    def add(encoding, address, initial, immediate):
        assert address not in regions
        regions[address] = pack("<H", initial)
        result, flags = word_arithmetic(initial, immediate & 0xFFFF, False)
        emit(encoding, accesses=((0, address, initial), (1, address, result)), flags=flags)

    if case in ("below", "equal", "above"):
        add("83 46 e8 08", DATA, 0x80, 8)
        _, cmp_flags = word_arithmetic(0x88, ax, True)
        emit("39 46 e8", accesses=((0, DATA, 0x88),), flags=cmp_flags)
        assert pc == 0x1D95E
        target = 0x1D963 if case == "above" else 0x1D960
        emit("77 03", target=target)
        if case == "above":
            regions[0x1D960] = bytes.fromhex("e9 a0 fd")
            emit("b9 22 22", register=(1, 0x2222))
        else:
            emit("e9 a0 fd", target=0x1D703)
            regions[0x1D963] = bytes.fromhex("b9 22 22 cc")
            emit("b9 11 11", register=(1, 0x1111))
        terminal = "cc"
    elif case == "decrement":
        # FF 4E E2 at 0018:374F decrements [BP-1Eh] from 0 to FFFFh.
        # Set CF independently of the subtraction borrow in both directions.
        for encoding, address, initial, carry in (
                ("ff 4e e2", SS_BASE + 0x1520, 0, 0),
                ("ff 0e ff 11", DS_BASE + DS_LIMIT - 1, 0x8000, 1),
                ("ff 0f", DS_BASE + 0x100, 1, 1)):
            regions[address] = pack("<H", initial)
            # CMP AX,AX or CMP AX,BX seeds a known carry and flags.
            rhs = 0x100 if carry else ax
            _, seed = word_arithmetic(ax, rhs, True)
            emit("39 d8" if carry else "39 c0", flags=seed)
            result, flags = word_arithmetic(initial, 1, True)
            emit(encoding, accesses=((0, address, initial), (1, address, result)),
                 flags=(flags & ~1) | carry)
        terminal = "cc"
    elif case == "register_sub":
        # DOS/16M at 0070:3F82 uses SUB CX,1 with CX=0070h.
        # The initial carry is set, so SBB would give a different result.
        for initial, imm in ((0x70, 1), (0, 1), (0x8000, 1), (0x7fff, -1), (0xff80, -128)):
            emit((b"\xb9" + pack("<H", initial)).hex(), register=(1, initial))
            result, flags = word_arithmetic(initial, imm & 0xffff, True)
            emit(f"83 e9 {imm & 0xff:02x}", flags=flags, register=(1, result))
        terminal = "cc"
    elif case == "arithmetic":
        add("83 06 30 00 7f", DS_BASE + 0x0030, 0x7F81, 127)  # Direct, signed overflow.
        add("83 40 fe 80", DS_BASE + 0x012E, 0x8000, -128)     # BX+SI-2, negative overflow.
        add("83 07 ff", DS_BASE + 0x0100, 1, -1)             # BX, zero and carry.
        add("83 82 e0 ff ff", SS_BASE + 0x154E, 0x27, -1)    # BP+SI-32.
        add("83 86 c2 ea 80", SS_BASE, 0x40, -128)            # BP+EAC2h wraps, negative result.
        add("83 06 ff 11 01", DS_BASE + DS_LIMIT - 1, 0xFF, 1)
        add("83 82 90 ea 01", SS_BASE + 0xFFFE, 0x12, 1)
        result, flags = word_arithmetic(0x100, 0xFFFF, False)
        emit("83 c3 ff", flags=flags, register=(3, result))
        terminal = "cc"
    else:
        terminal = {
            "dec_ds_limit": "ff 0e 00 12",
            "dec_ss_limit": "ff 8e c1 ea",
            "ds_limit": "83 06 00 12 ff",     # Word starts at the inclusive DS limit.
            "ss_limit": "83 82 91 ea 01",     # BP+SI+EA91h = FFFFh.
            "adc_memory": "83 5e e8 08",  # SBB m16,imm8 stays outside the subset
            "imm16_memory": "81 76 e8 08 00",  # XOR m16,imm16 stays outside
        }[case]

    stop = pc
    regions[stop] = bytes.fromhex(terminal)
    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, 0x40000)
    for address, data in regions.items():
        uc.mem_write(address, data)
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)
    uc.emu_start(0x1000, START, count=32)
    assert tuple(uc.reg_read(reg) for reg in (x.UC_X86_REG_CS, x.UC_X86_REG_IP,
                                             x.UC_X86_REG_SS, x.UC_X86_REG_DS)) == (
        CS, START - CODE_BASE, SS, DS)
    accesses = []

    def mem_access(cpu, kind, address, size, data, _):
        assert size == 2
        write = kind == UC_MEM_WRITE
        if not write:
            data = int.from_bytes(cpu.mem_read(address, size), "little")
        accesses.append((int(write), address, data))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, mem_access)
    start_flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
    start_regs = packed_registers([uc.reg_read(reg) for reg in REGS])
    rows = [f"{len(steps):x} {START:x} {stop:x} {regions[stop][0]:x} {start_flags:x} {start_regs}"]
    for step in steps:
        assert CODE_BASE + uc.reg_read(x.UC_X86_REG_IP) == step.pc
        old_flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        expected_regs = [uc.reg_read(reg) for reg in REGS]
        if step.register is not None:
            index, value = step.register
            expected_regs[index] = (expected_regs[index] & 0xFFFF0000) | value
        accesses.clear()
        # Unicorn UC_MODE_16 expects a selector-biased address when single-stepping.
        uc.emu_start((CS << 4) + step.pc - CODE_BASE, 0, count=1)
        expected_flags = old_flags if step.arithmetic_flags is None else (
            (old_flags & ~FLAGS) | step.arithmetic_flags)
        actual_flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        assert actual_flags == expected_flags, (case, hex(step.pc), hex(expected_flags), hex(actual_flags))
        assert [uc.reg_read(reg) for reg in REGS] == expected_regs
        assert CODE_BASE + uc.reg_read(x.UC_X86_REG_IP) == step.next_pc
        assert tuple(accesses) == step.accesses, (hex(step.pc), accesses)
        rows.append(f"{step.pc:x} {step.next_pc:x} {step.opcode:x} {expected_flags:x} "
                    f"{packed_registers(expected_regs)} {len(accesses)}")
        rows.extend(f"{write:x} {address:x} {data:x}" for write, address, data in accesses)
    assert CODE_BASE + uc.reg_read(x.UC_X86_REG_IP) == stop

    path = Path("work") / f"protected_add_imm8_{case}"
    path.with_suffix(".trace").write_text("\n".join(rows) + "\n")
    with path.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    for scenario in CASES:
        generate(scenario)
