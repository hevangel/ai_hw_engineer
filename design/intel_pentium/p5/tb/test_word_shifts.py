"""Independent word shift trace for tb_word_shifts.sv.

Intel Pentium Family User's Manual 241430-004, chapter 25, entries
RCL/RCR/ROL/ROR, SAL/SAR/SHL/SHR and LOOP/LOOPcc:
https://www.ardent-tool.com/CPU/docs/Intel/Pentium/241430-004.pdf
"""
from pathlib import Path
from struct import pack

from unicorn import Uc, UC_ARCH_X86, UC_MODE_16
from unicorn import x86_const as x

CF, PF, AF, ZF, SF, OF = (1 << bit for bit in (0, 2, 4, 6, 7, 11))
REGS = (x.UC_X86_REG_EAX, x.UC_X86_REG_ECX, x.UC_X86_REG_EDX, x.UC_X86_REG_EBX,
        x.UC_X86_REG_ESP, x.UC_X86_REG_EBP, x.UC_X86_REG_ESI, x.UC_X86_REG_EDI)
SEGMENT = 0x182B
ENTRY = 0x2790
START = (SEGMENT << 4) + ENTRY


def shift_reference(group, value, count, flags):
    """Apply Intel's single-bit operations repeatedly and mask undefined flags."""
    count &= 31
    steps = count % 17 if group in (2, 3) else count
    if not steps:
        return value, flags, 0xFFFF

    original = value
    carry = bool(flags & CF)
    for _ in range(steps):
        if group in (0, 2, 4):
            incoming = (value >> 15) if group == 0 else carry if group == 2 else 0
            carry = value >> 15
            value = ((value << 1) | incoming) & 0xFFFF
        else:
            incoming = (value & 1) if group == 1 else carry if group == 3 else (
                (value >> 15) if group == 7 else 0)
            carry = value & 1
            value = (value >> 1) | (incoming << 15)

    flags = (flags & ~CF) | carry
    mask = 0xFFFF if count == 1 else 0xFFFF & ~OF
    if group >= 4:
        mask &= ~AF
        if group != 7 and count >= 16:
            mask &= ~CF
        flags &= ~(SF | ZF | PF)
        flags |= (SF if value & 0x8000 else 0) | (ZF if value == 0 else 0)
        flags |= PF if (value & 0xFF).bit_count() % 2 == 0 else 0
    if count == 1:
        if group in (0, 2, 4):
            overflow = (value >> 15) ^ carry
        elif group in (1, 3):
            overflow = (value >> 15) ^ ((value >> 14) & 1)
        else:
            overflow = (original >> 15) if group == 5 else 0
        flags = (flags & ~OF) | (OF if overflow else 0)
    return value, flags, mask


def fixtures():
    code = bytearray()
    shifts = {}
    loops = {}

    def mov(reg, value, wide=False):
        code.extend((b"\x66" if wide else b"") + bytes([0xB8 + reg])
                    + pack("<I" if wide else "<H", value))

    def shift(opcode, group, reg, count=1):
        shifts[START + len(code)] = (group, reg, count if opcode != 0xD3 else None)
        code.extend((opcode, 0xC0 | (group << 3) | reg))
        if opcode == 0xC1:
            code.append(count)

    # Match the first loop's physical address and exact instruction bytes.
    for ax, dx, iterations in ((0x0001, 0x8001, 1), (0xAAAA, 0x0003, 3),
                               (0x0000, 0xFFFF, 17), (0x0000, 0x0000, 2),
                               (0x8000, 0x7FFE, 16), (0x1234, 0x8000, 31)):
        mov(0, 0xA5A50000 | ax, wide=True)
        mov(1, 0x12340000 | iterations, wide=True)
        mov(2, 0xCAFE0000 | dx, wide=True)
        code.extend(bytes.fromhex("f9 fd"))  # STC, STD
        loop = START + len(code)
        shift(0xD1, 7, 2)  # SAR DX,1
        shift(0xD1, 3, 0)  # RCR AX,1
        loops[START + len(code)] = loop
        code.extend(bytes.fromhex("e2 fa"))
    assert loops[0x1AA58] == 0x1AA54
    assert code[20:26] == bytes.fromhex("d1 fa d1 d8 e2 fa")

    for group in (0, 1, 2, 3, 4, 5, 7):
        for op, counts in ((0xD1, (1,)), (0xC1, (0, 1, 2, 15, 16, 17, 18, 31, 32, 33, 255)),
                           (0xD3, (0, 1, 2, 15, 16, 17, 18, 31, 32, 33, 255))):
            for count in counts:
                for value, ah in ((0x0000, 0xD4), (0x0001, 0x01),
                                  (0x8001, 0x95), (0x7FFE, 0x40)):
                    code.extend(bytes.fromhex("b0 7f 04 01 b4") + bytes([ah]) + b"\x9e")
                    reg = 1 if op == 0xD3 and value in (0x0000, 0x8001) else 3
                    mov(3, 0xDEAD0000 | value, wide=True)
                    # CL alias exercises sampling the count before writing CX.
                    mov(1, 0xBEEF0000 | (value & 0xFF00) | count, wide=True)
                    shift(op, group, reg, count)
    code.append(0xF4)
    return code, shifts, loops


def generate_trace():
    code, shifts, loops = fixtures()
    cpu = Uc(UC_ARCH_X86, UC_MODE_16)
    cpu.ctl_set_cpu_model(x.UC_CPU_X86_PENTIUM)
    cpu.mem_map(START & ~0xFFF, 0x5000)
    cpu.mem_write(START, bytes(code))
    cpu.reg_write(x.UC_X86_REG_CS, SEGMENT)
    cpu.reg_write(x.UC_X86_REG_IP, ENTRY)
    cpu.reg_write(x.UC_X86_REG_EFLAGS, 2)
    cpu.reg_write(x.UC_X86_REG_EDX, 0x0517)
    mask = 0xFFFF
    pc = START
    with Path("work/word_shifts.trace").open("w") as trace:
        # The RTL fetches its far jump via the hidden reset CS base.
        trace.write(f"fffffff0 {START:08x} ea {SEGMENT:04x} {ENTRY:04x} 0002 ffff 051700000000 0\n")
        for _ in range(10000):
            opcode = code[pc - START]
            before = [cpu.reg_read(reg) for reg in REGS]
            flags = cpu.reg_read(x.UC_X86_REG_EFLAGS)
            cpu.emu_start(pc, 0, count=1)
            regs = [cpu.reg_read(reg) for reg in REGS]
            ip = cpu.reg_read(x.UC_X86_REG_IP)
            cs = cpu.reg_read(x.UC_X86_REG_CS)
            next_pc = (cs << 4) + ip
            actual = cpu.reg_read(x.UC_X86_REG_EFLAGS)
            if opcode == 0x04:  # ADD redefines all six arithmetic flags.
                mask = 0xFFFF
            if pc in shifts:
                group, reg, count = shifts[pc]
                value, expected, defined = shift_reference(
                    group, before[reg] & 0xFFFF, before[1] & 0xFF if count is None else count, flags)
                assert regs[reg] == ((before[reg] & 0xFFFF0000) | value), (hex(pc), group, count)
                assert (actual ^ expected) & defined == 0, (hex(pc), group, count, hex(actual), hex(expected))
                # Shifts overwrite SZP, rotates preserve them, and both may leave flags undefined.
                effective_count = (before[1] if count is None else count) & 31
                if effective_count and (group not in (2, 3) or effective_count != 17):
                    written = CF | OF
                    if group >= 4:
                        written |= SF | ZF | PF | AF
                    mask |= written
                mask &= defined
                assert next_pc == pc + (3 if opcode == 0xC1 else 2)
            if pc in loops:
                cx = (before[1] - 1) & 0xFFFF
                assert next_pc == (loops[pc] if cx else pc + 2)
                assert regs[1] == ((before[1] & 0xFFFF0000) | cx)
                assert actual == flags
            low = sum((value & 0xFFFF) << (16 * i) for i, value in enumerate(regs))
            high = sum((value >> 16) << (16 * i) for i, value in enumerate(regs))
            trace.write(f"{pc:08x} {next_pc:08x} {opcode:02x} {cs:04x} {ip:04x} "
                        f"{actual & 0xFFFF:04x} {mask:04x} {low:032x} {high:032x}\n")
            if opcode == 0xF4:
                assert next_pc == START + len(code)
                break
            pc = next_pc
        else:
            raise AssertionError("Unicorn failed to reach HLT")
    Path("work/word_shifts.hex").write_text("".join(f"{byte:02x}\n" for byte in code))


if __name__ == "__main__":
    generate_trace()
