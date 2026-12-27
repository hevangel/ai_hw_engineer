"""Unicorn and Intel 241430-004 reference for LEA and word PUSH.

Table 25-2 defines 16-bit ModR/M addressing. Chapter 25 defines LEA and PUSH.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE, UC_MODE_16, Uc
from unicorn import x86_const as x

from test_protected_memory_push import REGS, descriptor

CODE_BASE, SS_BASE, DS_BASE = 0x1A2C0, 0x15F30, 0x18000
ENTRY, GDT, FIRST_LEA = 0x0200, 0x0600, 0x1BD57


def effective_offset(modrm, displacement, regs):
    """Use the documented ModR/M register combinations and truncate the sum."""
    mode, rm = modrm >> 6, modrm & 7
    if mode == 0 and rm == 6:
        return displacement
    sources = ((3, 6), (3, 7), (5, 6), (5, 7), (6,), (7,), (5,), (3,))
    return (sum(regs[index] for index in sources[rm]) + displacement) & 0xFFFF


def generate(scenario):
    protected = scenario != "real"
    base, selector = (CODE_BASE, 0x18) if protected else (0, 0)
    seed = b"".join(bytes((0x66, 0xB8 + reg)) + pack("<I", (0xA500 + reg) << 16)
                    for reg in range(8))
    seed += bytes.fromhex("fd")
    if protected:
        gdt = (bytes(8) + descriptor(DS_BASE, 0x000F, 0x93)
               + descriptor(SS_BASE, 0xFFFF, 0x93) + descriptor(CODE_BASE, 0xFFFF, 0x9B))
        boot = bytes.fromhex("66 0f 01 16 00 05 b8 01 00 0f 01 f0 ea 00 02 18 00")
        setup = bytes.fromhex("b8 10 00 8e d0 b8 08 00 8e d8")
        start = CODE_BASE + ENTRY + len(setup)
        regions = {0x500: pack("<HI", len(gdt) - 1, GDT), GDT: gdt, 0x1000: seed + boot}
    else:
        setup, regions, start = b"", {}, 0x1000

    # Seed OF, AF, CF, IF and DF. LEA and PUSH must preserve these flags.
    code = bytearray(bytes.fromhex("b8 ff 7f 05 01 00 f9 fb"))
    if not protected:
        code[:0] = seed
    leas = {}

    def mov(reg, value):
        code.extend(bytes((0xB8 + reg,)) + pack("<H", value))

    def lea(mode, reg, rm, displacement=0):
        modrm = mode << 6 | reg << 3 | rm
        tail = b""
        if mode == 1:
            tail = pack("<b", displacement)
        elif mode == 2 or rm == 6:
            tail = pack("<H", displacement & 0xFFFF)
        leas[start + len(code)] = (modrm, displacement, 2 + len(tail))
        code.extend(bytes((0x8D, modrm)) + tail)

    pushes = {}
    if scenario == "arguments":
        mov(5, 0x14EA)
        mov(4, 0x14D2)
        code.extend(b"\xe9" + pack("<h", FIRST_LEA - (start + len(code) + 3)))
        regions[CODE_BASE + ENTRY] = setup + code
        lea_bytes = bytes.fromhex("8d 46 ea 50 8d 46 f2 50 50")
        leas = {FIRST_LEA: (0x46, -22, 3), FIRST_LEA + 4: (0x46, -14, 3)}
        pushes = {
            FIRST_LEA + 3: (0x17400, 0x14D4),
            FIRST_LEA + 7: (0x173FE, 0x14DC),
            FIRST_LEA + 8: (0x173FC, 0x14DC),
        }
        stop = FIRST_LEA + len(lea_bytes)
        assert stop == 0x1BD60
        regions[FIRST_LEA] = lea_bytes + bytes.fromhex("e8 00 00")
    else:
        if scenario != "invalid":
            mov(3, 0xFFF0)
            mov(5, 0x0040)
            mov(6, 0x0030)
            mov(7, 0xFEC0)
            for mode in range(3):
                for rm in range(8):
                    displacement = (-0x40 if mode == 1 else -0x203 if mode == 2
                                    else 0xFFFF if rm == 6 else 0)
                    lea(mode, (0, 1, 2, 4)[rm % 4], rm, displacement)
            # Destinations that are also address inputs must use the old value.
            lea(1, 3, 0, -5)  # BX from BX+SI-5
            lea(2, 6, 2, -3)  # SI from BP+SI-3
            lea(0, 7, 5)  # DI from DI
            mov(5, 0xFFFE)
            lea(1, 5, 6, 1)  # BP=FFFFh
            lea(1, 5, 6, 1)  # BP wraps from FFFFh to zero
        stop = start + len(code)
        code.extend(bytes.fromhex("8d c0" if scenario == "invalid" else "cc"))
        regions[start - len(setup)] = setup + code

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, 0x40000)
    for address, data in regions.items():
        uc.mem_write(address, bytes(data))
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)
    if protected:
        uc.emu_start(0x1000, start, count=64)
        assert tuple(uc.reg_read(reg) for reg in (x.UC_X86_REG_CS, x.UC_X86_REG_IP, x.UC_X86_REG_SS,
                                                 x.UC_X86_REG_DS)) == (0x18, start - base, 0x10, 8)
    transfers = []

    def mem_access(_cpu, kind, address, size, data, _):
        assert kind == UC_MEM_WRITE and size == 2
        transfers.append((address, data))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, mem_access)
    pc, rows = start, []
    for _ in range(96):
        if pc == stop:
            break
        opcode = uc.mem_read(pc, 1)[0]
        before = [uc.reg_read(reg) for reg in REGS]
        old_flags = uc.reg_read(x.UC_X86_REG_EFLAGS)
        transfers.clear()
        uc.emu_start((selector << 4) + pc - base, 0, count=1)
        regs = [uc.reg_read(reg) for reg in REGS]
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        next_pc = base + uc.reg_read(x.UC_X86_REG_IP)
        address, data = 0, 0
        if pc in leas:
            modrm, displacement, length = leas[pc]
            dest = (modrm >> 3) & 7
            expected = before.copy()
            expected[dest] = (before[dest] & 0xFFFF0000) | effective_offset(modrm, displacement, before)
            assert regs == expected and flags == old_flags and next_pc == pc + length
        if pc in pushes:
            address, data = pushes[pc]
            expected = before.copy()
            expected[4] = (before[4] & 0xFFFF0000) | ((before[4] - 2) & 0xFFFF)
            assert regs == expected and flags == old_flags and next_pc == pc + 1
            assert transfers == [(address, data)]
        else:
            assert not transfers
        low = sum((reg & 0xFFFF) << (16 * i) for i, reg in enumerate(regs))
        high = sum((reg >> 16) << (16 * i) for i, reg in enumerate(regs))
        rows.append(f"{pc:x} {next_pc:x} {opcode:x} {flags:x} {low:032x} {high:032x} {address:x} {data:x}")
        pc = next_pc
    else:
        raise AssertionError("reference failed to reach its expected stop")
    if scenario == "arguments":
        assert uc.reg_read(x.UC_X86_REG_SP) == 0x14CC

    path = Path("work") / f"protected_lea_{scenario}"
    stop_op = uc.mem_read(stop, 1)[0]
    path.with_suffix(".trace").write_text(f"{len(rows):x} {start:x} {stop:x} {stop_op:x}\n" + "\n".join(rows) + "\n")
    with path.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    for case in ("arguments", "addressing", "invalid", "real"):
        generate(case)
