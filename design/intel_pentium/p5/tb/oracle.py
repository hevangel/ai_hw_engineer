"""Generate independent 16-bit retirement traces, including the next opcode."""
import hashlib
from pathlib import Path
import sys

from unicorn import Uc, UC_ARCH_X86, UC_MODE_16, UC_HOOK_INSN
from unicorn import x86_const as x

ROM_HASH = "ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62"
REGS = [x.UC_X86_REG_AX, x.UC_X86_REG_CX, x.UC_X86_REG_DX, x.UC_X86_REG_BX,
        x.UC_X86_REG_SP, x.UC_X86_REG_BP, x.UC_X86_REG_SI, x.UC_X86_REG_DI]


def generate(rom, name, response, stop):
    cpu = Uc(UC_ARCH_X86, UC_MODE_16)
    cpu.mem_map(0, 1 << 20)
    cpu.mem_write(0xf0000, rom)
    cpu.reg_write(x.UC_X86_REG_CS, 0xf000)
    cpu.reg_write(x.UC_X86_REG_DX, 0x517)
    cpu.hook_add(UC_HOOK_INSN, lambda *args: response, None, 1, 0, x.UC_X86_INS_IN)
    writes = []
    cpu.hook_add(UC_HOOK_INSN, lambda uc, port, size, val, user: writes.append((port, val)),
                 None, 1, 0, x.UC_X86_INS_OUT)
    pc = 0xffff0  # Unicorn real mode lacks the hidden high reset CS base.
    read = cpu.reg_read
    rows = []
    for n in range(100):
        if pc == stop:
            break
        opcode = cpu.mem_read(pc, 1)[0]
        writes.clear()
        cpu.emu_start(pc, 0, count=1)
        cs = read(x.UC_X86_REG_CS)
        ip = read(x.UC_X86_REG_IP)
        after = (cs << 4) + ip
        regs = sum(read(reg) << (16*i) for i, reg in enumerate(REGS))
        port, value = writes[0] if writes else (0, 0)
        rows.append((pc if n else 0xfffffff0, opcode, after, cs, ip, regs,
                     read(x.UC_X86_REG_EFLAGS), len(writes), port, value))
        pc = after
    else:
        raise RuntimeError("oracle did not reach expected stop")
    Path(f"work/{name}.hex").write_text("".join(f"{b:02x}\n" for b in rom))
    Path(f"work/{name}.trace").write_text(
        f"{len(rows)} {stop:x} {cpu.mem_read(stop, 1)[0]:x}\n" +
        "".join(" ".join(f"{v:x}" for v in row) + "\n" for row in rows))


bios = Path(sys.argv[1]).read_bytes()
if hashlib.sha256(bios).hexdigest() != ROM_HASH:
    sys.exit("Expected pinned BIOS-bochs-legacy, see README.md")
generate(bios, "cold", 0, 0xfe0ab)
generate(bios, "warm", 13, 0xfe0ab)
# Cross a quadword boundary, exercise AH/CH, negative rel8, signed overflow,
# a skipped unsupported byte, and stop at a memory MOV (ModR/M mod != 3).
fixture = bytearray(65536)
fixture[0xfff0:0xfff5] = bytes.fromhex("ea 07 01 00 f0")
code = bytes.fromhex("b8 80 12 b5 56 88 ec 3c 01 75 01 f4 90 eb 03 e9 05 00 eb fb cc cc cc 88 06")
fixture[0x107:0x107+len(code)] = code
generate(bytes(fixture), "directed", 0, 0xf0107 + len(code) - 2)
