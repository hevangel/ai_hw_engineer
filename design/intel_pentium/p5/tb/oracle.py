"""Generate independent 16-bit retirement traces, including the next opcode."""
import hashlib
from pathlib import Path
import sys

from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INSN, UC_HOOK_MEM_READ, UC_HOOK_MEM_WRITE, UC_MEM_WRITE
from unicorn import x86_const as x

ROM_HASH = "ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62"
REGS = [x.UC_X86_REG_EAX, x.UC_X86_REG_ECX, x.UC_X86_REG_EDX, x.UC_X86_REG_EBX,
        x.UC_X86_REG_ESP, x.UC_X86_REG_EBP, x.UC_X86_REG_ESI, x.UC_X86_REG_EDI]


def generate(rom, name, response, stop, vga=None):
    cpu = Uc(UC_ARCH_X86, UC_MODE_16)
    cpu.mem_map(0, 1 << 20)
    cpu.mem_write(0xf0000, rom)
    if vga:
        cpu.mem_write(0xc0000, vga)
    cpu.reg_write(x.UC_X86_REG_CS, 0xf000)
    cpu.reg_write(x.UC_X86_REG_DX, 0x517)
    # The port model supplies a deterministic RTC and an empty keyboard
    # until a controller or keyboard command queues its response.
    events = []
    pending = []
    cmos = 0

    def port_in(uc, port, size, user):
        if port == 0xcfc:
            value = 0xffff
        elif port == 0x64:
            value = int(bool(pending))
        elif port == 0x60:
            value = pending.pop(0)
        elif port == 0x71:
            value = {15: response, 4: 0x12, 2: 0x34, 0: 0x56}.get(cmos, 0)
        else:
            value = 0
        events.append((1, port, value, size))
        return value

    def port_out(uc, port, size, value, user):
        nonlocal cmos
        if port == 0x70:
            cmos = value & 127
        if port in (0x60, 0x64):
            pending.extend({
                (0x64, 0xaa): [0x55], (0x64, 0xab): [0],
                (0x60, 0xff): [0xfa, 0xaa], (0x60, 0xf5): [0xfa],
                (0x60, 0xf4): [0xfa],
            }.get((port, value), []))
        events.append((2, port, value, size))

    cpu.hook_add(UC_HOOK_INSN, port_in, None, 1, 0, x.UC_X86_INS_IN)
    transactions = []

    def memory(uc, access, address, size, value, user):
        write = access == UC_MEM_WRITE
        if not write:
            value = int.from_bytes(uc.mem_read(address, size), "little")
        transactions.append((len(rows), int(write), address, size, value))

    cpu.hook_add(UC_HOOK_MEM_READ | UC_HOOK_MEM_WRITE, memory)
    cpu.hook_add(UC_HOOK_INSN, port_out, None, 1, 0, x.UC_X86_INS_OUT)
    pc = 0xffff0  # Unicorn real mode lacks the hidden high reset CS base.
    read = cpu.reg_read
    rows = []
    mask = 0xffff
    for n in range(500000):
        if pc == stop:
            break
        opcode = cpu.mem_read(pc, 1)[0]
        events.clear()
        # Unicorn single-steps REP iterations. Group them into one retirement.
        for _ in range(65537):
            cpu.emu_start(pc, 0, count=1)
            if opcode != 0xf3 or read(x.UC_X86_REG_IP) != (pc & 0xffff):
                break
        else:
            raise RuntimeError("REP did not complete")
        cs = read(x.UC_X86_REG_CS)
        ip = read(x.UC_X86_REG_IP)
        after = (cs << 4) + ip
        regs = sum((read(reg) & 0xffff) << (16*i) for i, reg in enumerate(REGS))
        high = sum((read(reg) >> 16) << (16*i) for i, reg in enumerate(REGS))
        if opcode in (0x08, 0x09, 0x24, 0x25, 0x30, 0x31, 0x84, 0x85) or (
                opcode == 0x80 and cpu.mem_read(pc+1, 1)[0] >> 3 & 7 == 4):
            mask = 0xffef
        elif opcode in (0xc0, 0xc1, 0x66):
            sub, _, count = cpu.mem_read(pc+1, 3)
            if opcode != 0x66:
                count = cpu.mem_read(pc+2, 1)[0]
                sub = opcode
            if sub == 0x31:
                mask = 0xffef
            elif sub == 0x01:
                mask = 0xffff
            elif sub in (0xf7, 0x6b):
                mask = 0xff2b
            elif sub in (0xc0, 0xc1) and count & 31:
                mask = 0xffef if count & 31 == 1 else 0xf7ef
                if count & 31 >= {0xc0: 8, 0xc1: 16, 0x66: 32}[opcode]:
                    mask &= ~1
        elif opcode == 0xf6:
            mask = 0xff2b
        elif opcode in (0, 0x3b, 0x3c, 0x3d, 0x80, 0x81, 0x83):
            mask = 0xffff
        elif 0x40 <= opcode <= 0x4f:
            mask |= 0x8d4
        event, port, value, size = events[0] if events else (0, 0, 0, 0)
        rows.append((pc if n else 0xfffffff0, opcode, after, cs, ip, regs,
                     read(x.UC_X86_REG_EFLAGS), event, port, value,
                     read(x.UC_X86_REG_DS), read(x.UC_X86_REG_ES), read(x.UC_X86_REG_SS),
                     len(transactions), high, mask, size))
        pc = after
    else:
        raise RuntimeError("oracle did not reach expected stop")
    Path(f"work/{name}.mem").write_text(
        "".join(" ".join(f"{v:x}" for v in row) + "\n" for row in transactions))
    Path(f"work/{name}.hex").write_text("".join(f"{b:02x}\n" for b in rom))
    Path(f"work/{name}.trace").write_text(
        f"{len(rows)} {stop:x} {cpu.mem_read(stop, 1)[0]:x}\n" +
        "".join(" ".join(f"{v:x}" for v in row) + "\n" for row in rows))


bios = Path(sys.argv[1]).read_bytes()
if hashlib.sha256(bios).hexdigest() != ROM_HASH:
    sys.exit("Expected pinned BIOS-bochs-legacy, see README.md")
vga = Path(sys.argv[2]).read_bytes() if len(sys.argv) > 2 else None
if vga is not None and hashlib.sha256(vga).hexdigest() != (
        "157ee2e631c429114e48a8051c029ee79f1dc5adae59dd18178a6c6673c7cf37"):
    sys.exit("Expected pinned VGA BIOS, see README.md")
if vga:
    Path("work/vga.hex").write_text("".join(f"{b:02x}\n" for b in vga))
for name, response in (("cold", 0), ("warm", 13)):
    generate(bios, name, response, 0xfa0e5 if vga else 0xfe209, vga)
# Cross a quadword boundary, exercise AH/CH, negative rel8, signed overflow,
# a skipped unsupported byte, and stop at an invalid MOV to CS.
fixture = bytearray(65536)
fixture[0xfff0:0xfff5] = bytes.fromhex("ea 07 01 00 f0")
code = bytes.fromhex("b8 80 12 b5 56 88 ec 3c 01 75 01 f4 90 eb 03 e9 05 00 eb fb cc cc cc 8e c8")
fixture[0x107:0x107+len(code)] = code
generate(bytes(fixture), "directed", 0, 0xf0107 + len(code) - 2)

# Distinct DS/SS/ES, unaligned words, negative BP displacement, high bytes,
# SP corner cases, reverse and empty REP, then a near call and return.
code = bytes.fromhex("""
    b8 00 10 8e d8 b8 00 20 8e d0 b8 00 30 8e c0
    bc 00 01 bd 11 00 bb 09 00 be 02 00 bf 07 00
    b8 21 43 89 46 fe 8b 56 fe 89 00 8b 0e 0b 00
    88 27 8a 37 89 83 01 00 8b 5b 01
    54 5a 52 5c 50 5b b9 02 00 fd f3 ab f3 ab fc
    e8 02 00 eb 04 51 5a 90 c3 f4
""")
fixture[0x107:0x107+len(code)] = code
generate(bytes(fixture), "stack", 0, 0xf0107 + len(code) - 1)

# Store and read AX using every 16-bit ModR/M memory addressing form.
code = bytearray.fromhex("""
    b8 00 10 8e d8 b8 00 20 8e d0 bb f0 ff bd 10 00 be 20 00 bf 30 00
    b8 ff 7f 83 c0 01 83 c0 ff 8c 1e 21 00 8e 06 21 00
""")
for mod in range(3):
    for rm in range(8):
        disp = (b"\x21\x43" if rm == 6 else b"", b"\x80", b"\xfe\xff")[mod]
        for opcode in (0x89, 0x8b):
            code.extend(bytes([opcode, mod << 6 | rm]) + disp)
code.append(0xf4)
fixture[0x107:0x107+len(code)] = code
generate(bytes(fixture), "address", 0, 0xf0107 + len(code) - 1)

# Both outcomes of each condition across complementary arithmetic cases.
# All branch targets land on a supported instruction, including fall-through.
code = bytearray()
for al, immediate in ((0, 0), (0, 1), (0x80, 1), (0x7f, 0xff), (4, 1)):
    code.extend((0xb0, al, 0x3c, immediate))
    for cc in range(16):
        code.extend((0x70 + cc, 1, 0x90, 0x0f, 0x80 + cc, 1, 0, 0x90))
code.extend(bytes.fromhex("b8 ff 7f 40 48 b8 ff ff 40 48 66 c1 e0 01 66 c1 e0 20 f4"))
fixture[0x107:0x107+len(code)] = code
generate(bytes(fixture), "conditions", 0, 0xf0107 + len(code) - 1)

# DX-port input with a nonzero high byte. Exercise signed truncation,
# full EDX:EAX products, addition flags and shifts.
code = bytes.fromhex("""
    ba 64 12 b8 ff ff ec b0 ff b3 02 f6 e3 00 d8
    b8 01 80 c1 e0 01 c1 e0 20 b0 81 c0 e8 01 c0 e8 08
    66 b8 ff ff ff 7f 66 6b c8 fe 66 6b d1 ff
    66 b8 ff ff ff ff 66 bb ff ff ff ff 66 f7 e3
    66 01 d0 66 89 c1 66 89 0e 80 04 a0 81 04 a1 82 04 f4
""")
fixture[0x107:0x107+len(code)] = code
generate(bytes(fixture), "arithmetic", 0, 0xf0107 + len(code) - 1)
