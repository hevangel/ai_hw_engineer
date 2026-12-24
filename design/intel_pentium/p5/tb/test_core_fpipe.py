"""Randomized fixture for the pipelined x87 instructions of p5_core.

Routines of random x87 and integer instructions run in loops with the caches
on, so that the loads hit and one x87 instruction can start per clock. The
mix favours what the FPU pipeline takes (Intel 241428-003 sec. 3.6): FLD,
FILD, FST and arithmetic with m32real and m64real, register arithmetic,
compares with FNSTSW AX, and FXCH behind instructions it pairs with. FDIV and
FSQRT run with integer code behind them. Zeros, infinities, NaNs and
denormals in the data, FLDCW, empty and full register stacks and operands
that cross cache lines send some instructions through the microcode.
Unicorn supplies the expected state (tb/oracle.py).

    python3 tb/test_core_fpipe.py [loops] [seed] [output directory]
"""
import random
import struct
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
import oracle  # noqa: E402
from test_core32 import descriptor  # noqa: E402
from test_core_pipe import DATA, RAM_CODE, ROM, STACK, asm  # noqa: E402


class Routine:
    def __init__(self, rng, address, name):
        self.rng, self.address, self.name, self.lines, self.depth = rng, address, name, [], 0

    def at(self, size):
        rng = self.rng
        disp = 8 * rng.randrange(60) + (rng.choice((0, 0, 4)) if size == 4 else 0)
        if rng.random() < .04:
            disp += rng.randrange(8)
        return f"{ {2: 'word', 4: 'dword', 8: 'qword'}[size]} ptr [{'edi' if size == 8 else 'esi'} + {disp}]"

    def fp(self):
        """One x87 instruction, usually without a stack fault."""
        rng, d = self.rng, self.depth
        if rng.random() < .01:
            d = rng.randrange(8)                       # stack underflow or overflow
        size = rng.choice((4, 8))
        i = rng.randrange(max(d, 1))
        if d < 2 or (d < 7 and rng.random() < .28):
            self.depth = min(self.depth + 1, 8)
            return rng.choice((f"fld {self.at(4)}", f"fld {self.at(8)}", f"fld {self.at(8)}", f"fld {self.at(4)}",
                               f"fild {self.at(4)}", f"fild {self.at(rng.choice((2, 8)))}",
                               f"fld st({i})" if d else "fld1", rng.choice(("fldz", "fld1"))))
        k = rng.randrange(20)
        op = rng.choice(("fadd", "fmul", "fsub", "fsubr", "fadd", "fmul", "fsub", "fmul"))
        if rng.random() < .03:
            op = rng.choice(("fdiv", "fdivr"))
        if k < 5:
            return f"{op} {self.at(size)}"
        if k < 8:
            return f"{op} st(0), st({i})"
        if k < 10:
            return f"{op} st({i}), st(0)"
        if k < 14 or d == 7:
            self.depth -= 1
            i = rng.randrange(1, d)
            return rng.choice((f"{op}p st({i}), st(0)", f"{op}p st({i}), st(0)", f"fstp {self.at(size)}",
                               f"fstp st({i})", f"fstp {self.at(size)}"))
        if k == 14:
            return f"fst {self.at(size)}"
        if k == 15:
            return rng.choice(("fchs", "fabs"))
        if k == 16:
            return rng.choice((f"fcom st({i})", f"fcom {self.at(size)}", f"fucom st({i})", "ftst")) + \
                rng.choice(("", "\nfnstsw ax", "\nfnstsw ax\nsahf"))
        if k == 17:
            if d > 2 and rng.random() < .3:
                self.depth -= 2
                return rng.choice(("fcompp", "fucompp"))
            self.depth -= 1
            return rng.choice((f"fcomp st({i})", f"fcomp {self.at(size)}", f"fucomp st({i})"))
        if k == 18 and rng.random() < .25:
            return "fabs\nfsqrt"
        if k == 18 and rng.random() < .2:
            return f"fldcw word ptr [ebp + {2 * rng.randrange(8)}]"
        if k == 19 and rng.random() < .15:
            return rng.choice(("frndint", "fxam", "fnop", "fnclex", f"fist {self.at(4)}", f"fnstsw {self.at(2)}", "wait"))
        return f"fxch st({i})"

    def integer(self):
        rng = self.rng
        a, b = rng.choice(("eax", "ecx", "edx")), rng.choice(("eax", "ecx", "edx", "ebx"))
        return rng.choice((f"add {a}, {b}", f"mov {a}, {b}", f"lea {a}, [{b} + 4]", f"inc {a}", f"and {a}, 0xff",
                           f"mov {a}, {self.at(4)}", f"mov {self.at(4)}, {a}\nmov {self.at(4)}, 0x3f800000", "nop",
                           f"add ebx, {a}", f"test {a}, {b}", f"xor {a}, {b}"))

    def build(self, length, loops):
        rng = self.rng
        self.lines = [f"push {loops}", f"{self.name}_top:"]
        for i in range(length):
            if rng.random() < .22:
                self.lines += self.integer().split("\n")
                if rng.random() < .1:
                    self.lines += [f"jnz {self.name}_{i}", f"add ecx, {i}", f"{self.name}_{i}:"]
                continue
            self.lines += self.fp().split("\n")
            if rng.random() < .3 and self.depth > 1:
                self.lines.append(f"fxch st({rng.randrange(1, self.depth)})")
        self.lines += ["fstp st(0)"] * (self.depth if rng.random() < .95 else max(self.depth - 1, 0))
        if rng.random() < .3:
            self.lines += ["fninit"]
        self.lines += ["dec dword ptr [esp]", f"jne {self.name}_top", "pop edx", "ret"]
        return asm("; ".join(self.lines).replace(":;", ":"), self.address)


def number(rng, size):
    """A real operand, mostly near 1, sometimes special."""
    v = rng.choice((1, -1)) * rng.choice((rng.uniform(.5, 2), rng.uniform(-100, 100), float(rng.randrange(1, 200))))
    if rng.random() < .06:
        v = 0.0
    if rng.random() < .015:
        exponent = 0x7f800000 if size == 4 else 0x7ff0000000000000
        return (rng.choice((0, exponent)) | rng.getrandbits(20) << rng.choice((0, 3))).to_bytes(size, "little")
    return struct.pack("<f" if size == 4 else "<d", v)


def main(loops=8, seed=1, output=None):
    rng = random.Random(seed)
    out = Path(output or "work/corefpipe")
    out.mkdir(parents=True, exist_ok=True)
    rom = bytearray(65536)
    image, entries = bytearray(), []
    for i in range(12):
        address = RAM_CODE + len(image)
        image += Routine(rng, address, f"r{i}").build(rng.randrange(15, 80), rng.randrange(3, loops))
        image += b"\x90" * rng.randrange(1, 20)
        entries.append(address)
    rom[0x4000:0x4000 + len(image)] = image
    data = b"".join(number(rng, 4) for _ in range(128)) + b"".join(number(rng, 8) for _ in range(64))
    data += b"".join((0x7f | rng.choice((3, 3, 2, 0)) << 8 | rng.randrange(4) << 10).to_bytes(2, "little") for _ in range(16))
    rom[0x3000:0x3000 + len(data)] = data
    gdt = bytes(8) + descriptor(0, 0xfffff, 0x9b, 0xc0) + descriptor(0, 0xfffff, 0x93, 0xc0)
    rom[0x80:0x86] = (len(gdt) - 1).to_bytes(2, "little") + (ROM + 0x90).to_bytes(4, "little")
    rom[0x90:0x90 + len(gdt)] = gdt
    boot = asm("cli; lgdt cs:[0x80]; mov eax, cr0; and eax, 0x9fffffff; or al, 1; mov cr0, eax", ROM + 0x100, 16)
    boot += b"\x66\xea" + (ROM + 0x200).to_bytes(4, "little") + b"\x08\x00"
    rom[0x100:0x100 + len(boot)] = boot
    rom[0xfff0:0xfff5] = b"\xea\x00\x01\x00\xf0"
    text = ["mov ax, 0x10", "mov ds, ax", "mov es, ax", "mov ss, ax", f"mov esp, {STACK:#x}", "cld", "fninit",
            f"mov esi, {ROM + 0x4000:#x}", f"mov edi, {RAM_CODE:#x}", f"mov ecx, {(len(image) + 3) // 4}", ".byte 0xf3, 0xa5"]
    for e in entries:
        # Fresh operands: products in the loops soon overflow.
        text += [f"mov esi, {ROM + 0x3000:#x}", f"mov edi, {DATA:#x}", f"mov ecx, {(len(data) + 3) // 4}", ".byte 0xf3, 0xa5",
                 f"mov esi, {DATA:#x}", f"mov edi, {DATA + 512:#x}", f"mov ebp, {DATA + 1024:#x}",
                 "xor eax, eax", "xor ebx, ebx", f"call {e:#x}"]
    text += ["wbinvd", "hlt"]
    code = asm("; ".join(text), ROM + 0x200)
    assert len(code) < 0x2e00
    rom[0x200:0x200 + len(code)] = code
    stop = ROM + 0x200 + len(code) - 1
    summary = oracle.generate(bytes(rom), "disk", 0, stop, instruction_budget=400000, output_dir=out)
    (out / "vga.hex").write_text("00\n" * 32768)
    return summary


if __name__ == "__main__":
    main(*(int(a, 0) for a in sys.argv[1:3]), *sys.argv[3:4])
