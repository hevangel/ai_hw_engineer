"""Unicorn and Intel 241430-004 reference for 16-bit PUSHA and POPA.

Chapter 25 defines the PUSHA store order (AX first at SP-2, DI last at
SP-16) and the POPA load order, which discards the saved SP word.
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf

The protected cases use the DOS/16M INT 21h handler location from the disk
replay: selector 0070h code at 0C9Eh, physical 22C6Eh, where SUB SP,6 is
followed by PUSHA at 22C71h. Register and stack values are synthetic.
"""
from pathlib import Path
from struct import pack

from unicorn import UC_ARCH_X86, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE, UC_MODE_16, Uc
from unicorn import x86_const as x

from test_protected_memory_push import REGS, descriptor

CODE_BASE, SS_BASE, DS_BASE = 0x21FD0, 0x15F30, 0x18000
ENTRY, GDT, HANDLER = 0x0200, 0x0600, 0x0C9E
SCENARIOS = ("handler", "push_wrap", "pop_wrap", "real")


def pusha_frame(regs, ss_base):
    """Intel order: AX, CX, DX, BX, original SP, BP, SI, DI."""
    sp = regs[4] & 0xFFFF
    return [(ss_base + ((sp - 2 * (i + 1)) & 0xFFFF), regs[i] & 0xFFFF, 1) for i in range(8)]


def popa_reads(regs, ss_base):
    """RTL order: DI, SI, BP, then BX, DX, CX, AX. The saved SP slot is skipped."""
    sp = regs[4] & 0xFFFF
    return [(ss_base + ((sp + 2 * i) & 0xFFFF), None, 0) for i in (0, 1, 2, 4, 5, 6, 7)]


def generate(scenario):
    protected = scenario != "real"
    base, selector = (CODE_BASE, 0x18) if protected else (0, 0)
    ss_base = SS_BASE if protected else 0
    # Distinct upper halves check that 16-bit forms preserve them.
    seed = b"".join(bytes((0x66, 0xB8 + reg)) + pack("<I", (0xC100 + reg) << 16 | (0x1110 * (reg + 1)))
                    for reg in range(8) if reg != 4)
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

    code = bytearray()
    if not protected:
        code += seed
    # Seed OF, AF, CF and IF. PUSHA and POPA must preserve FLAGS.
    code += bytes.fromhex("b8 ff 7f 05 01 00 f9 fb")
    code += bytes.fromhex("b8 34 12")  # AX is the first pushed word.

    def mov(reg, value):
        code.extend(bytes((0xB8 + reg,)) + pack("<H", value))

    if scenario == "push_wrap":
        mov(4, 0x000F)
        body = bytes.fromhex("60")
    elif scenario == "pop_wrap":
        mov(4, 0xFFF1)
        body = bytes.fromhex("61")
    else:
        mov(4, 0x14D2)
        body = bytearray(bytes.fromhex("83 ec 06 60"))  # Doom handler prologue
        for reg, value in ((0, 0xA0A0), (1, 0xA1A1), (2, 0xA2A2), (3, 0xA3A3),
                           (5, 0xA5A5), (6, 0xA6A6), (7, 0xA7A7)):
            body += bytes((0xB8 + reg,)) + pack("<H", value)
        body += bytes.fromhex("61")  # restores the handler entry registers
        # Odd SP and both frame edges that fit the 64 KiB stack limit.
        body += bytes.fromhex("bc 21 00 60 61 bc 10 00 60 61 bc f0 ff 61")
        body = bytes(body)
    handler = CODE_BASE + HANDLER if protected else 0x2000 + HANDLER
    code += b"\xe9" + pack("<h", handler - (start + len(code) + 3))
    stop = handler + len(body) - (1 if scenario.endswith("wrap") else 0)
    if not scenario.endswith("wrap"):
        body += b"\xcc"
    if protected:
        regions[CODE_BASE + ENTRY] = setup + bytes(code)
        regions[CODE_BASE + HANDLER] = body
        assert scenario != "handler" or CODE_BASE + HANDLER + 3 == 0x22C71
    else:
        regions[start] = bytes(code)
        regions[handler] = body

    uc = Uc(UC_ARCH_X86, UC_MODE_16)
    uc.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    uc.mem_map(0, 0x40000)
    for address, data in regions.items():
        uc.mem_write(address, bytes(data))
    uc.reg_write(x.UC_X86_REG_EDX, 0x0517)  # P5 reset signature
    if protected:
        uc.emu_start(0x1000, start, count=64)
        assert tuple(uc.reg_read(reg) for reg in (x.UC_X86_REG_CS, x.UC_X86_REG_IP, x.UC_X86_REG_SS,
                                                 x.UC_X86_REG_DS)) == (0x18, start - base, 0x10, 8)
    transfers = []

    def mem_access(_cpu, kind, address, size, data, _):
        assert size == 2
        transfers.append((address, data if kind == UC_MEM_WRITE else None, int(kind == UC_MEM_WRITE)))

    uc.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, mem_access)
    pc, rows, frames = start, [], 0
    for _ in range(96):
        if pc == stop:
            break
        opcode = uc.mem_read(pc, 1)[0]
        before = [uc.reg_read(reg) for reg in REGS]
        old_flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        transfers.clear()
        uc.emu_start((selector << 4) + pc - base, 0, count=1)
        regs = [uc.reg_read(reg) for reg in REGS]
        flags = uc.reg_read(x.UC_X86_REG_EFLAGS) & 0xFFFF
        next_pc = base + uc.reg_read(x.UC_X86_REG_IP)
        expected_transfers = []
        if opcode == 0x60:
            expected_transfers = pusha_frame(before, ss_base)
            # Unicorn stores low to high. Compare the documented pairs.
            assert sorted(transfers) == sorted(expected_transfers), (hex(pc), transfers)
            expected = before.copy()
            expected[4] = (before[4] & 0xFFFF0000) | ((before[4] - 16) & 0xFFFF)
            assert regs == expected and flags == old_flags
            frames += 1
        elif opcode == 0x61:
            expected_transfers = popa_reads(before, ss_base)
            got = sorted(t[0] for t in transfers)
            want = sorted(t[0] for t in expected_transfers)
            # Unicorn may read the discarded SP word. The RTL does not.
            assert got in (want, sorted(want + [ss_base + ((before[4] + 6) & 0xFFFF)])), (hex(pc), transfers)
            stack = [int.from_bytes(uc.mem_read(ss_base + ((before[4] + 2 * i) & 0xFFFF), 2), "little")
                     for i in range(8)]
            expected = [(before[i] & 0xFFFF0000) | stack[7 - i] for i in range(8)]
            expected[4] = (before[4] & 0xFFFF0000) | ((before[4] + 16) & 0xFFFF)
            assert regs == expected and flags == old_flags
            frames += 1
        else:
            assert not transfers, (hex(pc), transfers)
        fields = [f"{len(expected_transfers):x}"]
        for address, data, write in expected_transfers:
            fields.append(f"{address:x} {data or 0:x} {write:x}")
        low = sum((reg & 0xFFFF) << (16 * i) for i, reg in enumerate(regs))
        high = sum((reg >> 16) << (16 * i) for i, reg in enumerate(regs))
        rows.append(f"{pc:x} {next_pc:x} {opcode:x} {flags:x} {low:032x} {high:032x} " + " ".join(fields))
        pc = next_pc
    else:
        raise AssertionError("reference failed to reach its expected stop")
    if scenario in ("handler", "real"):
        assert frames == 7
        # The final POPA at SP=FFF0h reads the top of the stack and leaves SP at zero.
        assert uc.reg_read(x.UC_X86_REG_SP) == 0

    path = Path("work") / f"protected_pusha_{scenario}"
    stop_op = uc.mem_read(stop, 1)[0]
    path.with_suffix(".trace").write_text(f"{len(rows):x} {start:x} {stop:x} {stop_op:x}\n" + "\n".join(rows) + "\n")
    with path.with_suffix(".hex").open("w") as image:
        for address, data in sorted(regions.items()):
            image.write(f"@{address:x}\n" + " ".join(f"{byte:02x}" for byte in data) + "\n")


if __name__ == "__main__":
    Path("work").mkdir(exist_ok=True)
    for case in SCENARIOS:
        generate(case)
