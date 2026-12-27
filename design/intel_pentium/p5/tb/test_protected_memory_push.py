"""Independent fixtures for the protected PUSH and near helper sequence.

Intel 241430-004 chapters 11 and 25 define segment ranges, operand order,
stack arithmetic, and the PUSH, CALL, MOV, ADD, RCR, SHR and RET flag rules.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE, UC_MODE_16, Uc
from unicorn import x86_const as x

CODE_BASE = 0x4000
ENTRY = 0x200
SS_BASE = 0x8000
DS_BASE = 0x5000
GDT = 0x600
REGS = (x.UC_X86_REG_EAX, x.UC_X86_REG_ECX, x.UC_X86_REG_EDX, x.UC_X86_REG_EBX,
        x.UC_X86_REG_ESP, x.UC_X86_REG_EBP, x.UC_X86_REG_ESI, x.UC_X86_REG_EDI)
HELPER = bytes.fromhex("89 e3 36 8b 47 02 05 10 00 d1 d8 b1 03 d3 e8 c3")


def descriptor(base, limit, access, config=0):
    return pack("<HHBBBB", limit, base & 0xFFFF, (base >> 16) & 0xFF,
                access, config, base >> 24)


def generate(name):
    cases = {
        "helper": (0x0202, 0x0040, "26 ff 37"),
        "wrap": (0, 0xFFFF, "26 ff 37"),
        "es_limit": (0x0202, 0x0041, "26 ff 37"),
        "stack_limit": (1, 0x0040, "26 ff 37"),
        "load_limit": (0x0202, 0xFFFF, "36 8b 07"),
        "call_limit": (1, 0x0040, "e8 00 00"),
        "ret_limit": (0xFFFF, 0x0040, "c3"),
        "unsupported": (0x0202, 0x0040, "36 ff 37"),
    }
    sp, bx, instruction = cases[name]
    flat = name == "wrap"
    es_base = 0x18004 if flat else 0x10000
    value = 0xFFFF if flat else 0x006F
    gdt = (bytes(8) + descriptor(CODE_BASE, 0xFFFF, 0x9B)
           + descriptor(SS_BASE, 0xFFFF, 0x93) + descriptor(DS_BASE, 0x000F, 0x93)
           + descriptor(es_base, 0xFFFF if flat else 0x0041, 0x93, 0x8F if flat else 0))
    real = bytes.fromhex("""
        66 b8 00 00 5a a5 66 bc 00 00 34 12 66 b9 99 55 78 56 fd
        66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea 00 02 08 00
    """)
    setup = bytes.fromhex("b8 10 00 8e d0 b8 18 00 8e d8 b8 20 00 8e c0")
    start = CODE_BASE + ENTRY + len(setup)
    code = b"\xbc" + pack("<H", sp) + b"\xbb" + pack("<H", bx) + b"\xfb\xf9"
    push_pc = start + len(code)
    call_pc, return_pc, helper_pc = push_pc + 3, push_pc + 6, push_pc + 8
    success = name in ("helper", "wrap")
    suffix = bytes.fromhex(instruction)
    if success:
        suffix += bytes.fromhex("e8 02 00 eb 10") + HELPER + b"\xcc"
    stop = push_pc + len(suffix) - 1 if success else push_pc
    source = es_base + (bx if flat else 0x0040)
    regions = {
        0x500: pack("<HI", len(gdt) - 1, GDT),
        GDT: gdt,
        0x1000: real,
        CODE_BASE + ENTRY: setup + code + suffix,
        DS_BASE + 0x0040: pack("<H", 0xDEAD),
        SS_BASE + 0x0040: pack("<H", 0xBEEF),
        source: pack("<H", value),
    }

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, 0x40000)
    for address, data in regions.items():
        uc.mem_write(address, data)
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)
    uc.emu_start(0x1000, start, count=32)
    assert tuple(uc.reg_read(reg) for reg in (x.UC_X86_REG_CS, x.UC_X86_REG_IP, x.UC_X86_REG_SS,
                                             x.UC_X86_REG_DS, x.UC_X86_REG_ES)) == (
        8, start - CODE_BASE, 0x10, 0x18, 0x20)

    accesses = []

    def memory_access(cpu, kind, address, size, data, _):
        assert size == 2
        write = kind == UC_MEM_WRITE
        if not write:
            data = int.from_bytes(cpu.mem_read(address, size), "little")
        accesses.append((int(write), address, data))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, memory_access)
    program = code + suffix
    pc, mask = start, 0xFFFF
    rows = []
    steps = 0
    new_sp = (sp - 2) & 0xFFFF
    call_sp = (sp - 4) & 0xFFFF
    stack_word = SS_BASE + new_sp
    return_word = SS_BASE + call_sp
    expected_transfers = {
        push_pc: [(0, source, value), (1, stack_word, value)],
        call_pc: [(1, return_word, return_pc - CODE_BASE)],
        helper_pc + 2: [(0, stack_word, value)],
        helper_pc + len(HELPER) - 1: [(0, return_word, return_pc - CODE_BASE)],
    }
    while pc != stop:
        opcode = program[pc - start]
        accesses.clear()
        before_flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        # UC_MODE_16 emu_start takes an address biased by the selector value.
        uc.emu_start((8 << 4) + pc - CODE_BASE, 0, count=1)
        regs = [uc.reg_read(reg) for reg in REGS]
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        next_pc = CODE_BASE + uc.reg_read(x.UC_X86_REG_IP)
        assert accesses == expected_transfers.get(pc, []), (hex(pc), accesses)
        if pc == push_pc:
            assert regs[4] == (0x12340000 | new_sp) and flags == before_flags
        if pc == call_pc:
            assert regs[4] == (0x12340000 | call_sp) and next_pc == helper_pc
        if opcode == 0xD3:
            assert flags & 0x00C5 == (5 if flat else 1)
            mask &= ~0x0810  # SHR count greater than one leaves OF and AF undefined.
        if opcode == 0xC3:
            assert next_pc == return_pc and regs[4] == (0x12340000 | new_sp)
            assert regs[0] == (0xA55A1000 if flat else 0xA55A0007)
        low = sum((reg & 0xFFFF) << (16 * i) for i, reg in enumerate(regs))
        high = sum((reg >> 16) << (16 * i) for i, reg in enumerate(regs))
        rows.append(f"{pc:x} {next_pc:x} {opcode:x} {flags:x} {mask:x} {low:x} {high:x} {len(accesses)}")
        rows.extend(f"{write:x} {address:x} {data:x}" for write, address, data in accesses)
        pc = next_pc
        steps += 1

    output = Path("work") / f"protected_push_{name}"
    stop_op = program[stop - start]
    output.with_suffix(".trace").write_text(f"{steps} {start:x} {stop:x} {stop_op:x}\n" + "\n".join(rows) + "\n")
    with output.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    for scenario in ("helper", "wrap", "es_limit", "stack_limit", "load_limit",
                     "call_limit", "ret_limit", "unsupported"):
        generate(scenario)
