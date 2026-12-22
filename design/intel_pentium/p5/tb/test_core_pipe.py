"""Randomized fixture for the U and V pipes, branch prediction and caches.

A 64 KiB ROM enters flat 32-bit protected mode with the caches on and calls
seeded random routines copied to RAM. The instruction mix is what the
pipes execute without microcode (Intel 241430-004 appendix F), chosen to
meet the pairing rules and break them: register dependences, address
generation interlocks, shared data cache banks, line crossings, partial
registers, PUSH/POP/CALL chains, flag producers before Jcc, ADC/SBB and
shifts. Loops repeat so that code, data and branch targets become hot.
Stores rewrite immediates of instructions just ahead (self-modifying code).

    python3 tb/test_core_pipe.py [loops] [seed] [output directory]
"""
import random
import sys
from pathlib import Path

from keystone import KS_ARCH_X86, KS_MODE_16, KS_MODE_32, Ks

sys.path.insert(0, str(Path(__file__).parent))
import oracle  # noqa: E402
from test_core32 import descriptor  # noqa: E402

KS = {16: Ks(KS_ARCH_X86, KS_MODE_16), 32: Ks(KS_ARCH_X86, KS_MODE_32)}
ROM, RAM_CODE, DATA, STACK = 0xf0000, 0x10000, 0x20000, 0x2f000
R32 = ("eax", "ecx", "edx", "ebx", "esi", "edi", "ebp")
R16 = ("ax", "cx", "dx", "bx", "si", "di", "bp")
R8 = ("al", "cl", "dl", "bl", "ah", "ch", "dh", "bh")
CC = ("o", "no", "b", "ae", "e", "ne", "be", "a", "s", "ns", "p", "np", "l", "ge", "le", "g")


def asm(text, address, mode=32):
    encoding, _ = KS[mode].asm(text, address)
    return bytes(encoding)


class Routine:
    """Random straight code with forward branches inside a counted loop."""

    def __init__(self, rng, address, name, callees):
        self.rng, self.address, self.name, self.callees = rng, address, name, callees
        self.lines, self.labels, self.depth, self.pending = [], 0, 0, []

    def operand(self, size):
        rng = self.rng
        # ESI and EDI hold data pointers; EBX is a small scaled index.
        base = rng.choice(("esi", "edi"))
        disp = rng.choice((0, 4, 8, 12, 16, 32, 36, rng.randrange(64)))
        index = rng.choice(("", "", " + ebx*4", " + ebx"))
        return f"{('byte', 'word', 'dword')[size]} ptr [{base}{index} + {disp}]"

    def reg(self, size, write=False):
        rng = self.rng
        if size == 0:
            return rng.choice(("al", "cl", "dl", "ah", "ch", "dh"))
        names = R16 if size == 1 else R32
        return names[rng.randrange(3)] if write else rng.choice(names)

    def one(self):
        rng = self.rng
        size = rng.choice((2, 2, 2, 2, 0, 0, 1))
        kind = rng.randrange(26)
        alu = rng.choice(("add", "sub", "and", "or", "xor", "cmp", "adc", "sbb", "add", "sub"))
        imm = rng.randrange(-128, 128) if rng.random() < .5 else rng.randrange(1 << (8 << size) - 1)
        if size == 0:
            imm &= 0x7f
        if kind < 5:
            return f"{alu} {self.reg(size, True)}, {self.reg(size)}"
        if kind < 7:
            return f"{alu} {self.reg(size, True)}, {imm}"
        if kind == 7:
            return f"{alu} {self.reg(size, True)}, {self.operand(size)}"
        if kind == 8:
            return f"{alu} {self.operand(size)}, {self.reg(size)}"
        if kind == 9:
            return f"{alu} {self.operand(size)}, {imm}"
        if kind < 12:
            return f"mov {self.reg(size, True)}, {self.operand(size)}"
        if kind < 14:
            return f"mov {self.operand(size)}, {self.reg(size)}"
        if kind == 14:
            return f"mov {self.reg(size, True)}, {rng.choice((self.reg(size), imm))}"
        if kind == 15:
            return f"{rng.choice(('inc', 'dec'))} {rng.choice((self.reg(size, True), self.operand(size)))}"
        if kind == 16:
            return f"lea {self.reg(2, True)}, [{rng.choice(R32)} + {rng.choice(R32)}*{rng.choice((1, 2, 4, 8))} + {rng.randrange(-200, 200)}]"
        if kind == 17:
            return f"{rng.choice(('shl', 'shr', 'sar', 'rol', 'ror', 'rcl', 'rcr'))} {rng.choice((self.reg(size, True), self.operand(size)))}, {rng.choice((1, 1, rng.randrange(1, 8 << size)))}\nadd eax, 0"
        if kind == 18:
            return f"test {self.reg(size, True)}, {rng.choice((self.reg(size), imm))}"
        if kind == 19:
            return f"set{rng.choice(CC)} {self.reg(0)}"
        if kind == 20:
            return f"{rng.choice(('movzx', 'movsx'))} {self.reg(2, True)}, {rng.choice((self.reg(0), self.operand(0), self.operand(1)))}"
        if kind == 21:
            return f"{rng.choice(('not', 'neg'))} {rng.choice((self.reg(size, True), self.operand(size)))}"
        if kind == 22:
            # Address registers move: AGI against the next access.
            return rng.choice(("add ebx, 1\nand ebx, 15", "mov ebx, eax\nand ebx, 15", "xor ebx, ebx",
                               "lea esi, [esi + 4]", "lea esi, [esi - 4]", "inc ebx\nand ebx, 7"))
        if kind == 23:
            self.depth += 1
            return rng.choice(("push eax", "push edx", f"push {rng.randrange(-100, 1000)}", "push esi", "push ebx"))
        if kind == 24 and self.depth:
            self.depth -= 1
            return f"pop {rng.choice(('eax', 'ecx', 'edx'))}"
        return "nop"

    def build(self, length, loops):
        rng = self.rng
        self.lines = [f"push {loops}"]
        self.lines.append(f"{self.name}_top:")
        since = 99
        for i in range(length):
            # A forward branch ends here only with the stack where it began.
            for label, at, depth in list(self.pending):
                if i >= at and depth == self.depth:
                    self.lines.append(f"{label}:")
                    self.pending.remove((label, at, depth))
            since += 1
            r = rng.random()
            if r < .10 and not self.pending:
                label = f"{self.name}_{self.labels}"
                self.labels += 1
                self.lines.append(f"{rng.choice(('j' + rng.choice(CC), 'j' + rng.choice(CC), 'jmp'))} {label}")
                self.pending.append((label, i + rng.randrange(1, 9), self.depth))
            elif r < .13 and self.callees:
                self.lines += [f"call {rng.choice(self.callees):#x}"]
            elif r < .15:
                # Rewrite the immediate of an instruction a few bytes ahead.
                label = f"{self.name}_{self.labels}"
                self.labels += 1
                # The jump ends the reference's translation block: Unicorn does not
                # advance past a store into the block it is executing.
                # Reading the line first puts it in the data cache, so the store
                # stays there, modified, and the code fetch must find it.
                if rng.random() < .7:
                    self.lines += [f"mov ecx, dword ptr [{label} + 1]"]
                if rng.random() < .6:
                    self.lines += [f"mov ebp, {rng.randrange(1 << 30)}"] * rng.randrange(1, 3)
                self.lines += [f"mov dword ptr [{label} + 1], {rng.choice(('eax', 'ecx', 'edx'))}",
                               f"jmp {label}a", f"{label}a:"]
                self.lines += [rng.choice(("nop", "inc ecx", "add edx, 5", "mov ecx, eax"))
                               for _ in range(rng.randrange(6))]
                self.lines += [f"{label}:", f"mov {rng.choice(('eax', 'ecx', 'edx'))}, 0x12345678"]
            else:
                before = self.depth
                text = self.one()
                # Inside a branch-over region the stack must stay level.
                if self.pending and self.depth != before:
                    self.depth = before
                    text = "add ecx, 3"
                self.lines += text.split("\n")
        for label, _, _ in self.pending:
            self.lines.append(f"{label}:")
        self.lines += ["pop edx"] * self.depth
        self.lines += ["dec dword ptr [esp]", f"jne {self.name}_top", "pop edx", "ret"]
        return asm("; ".join(self.lines).replace(":;", ":"), self.address)


def main(loops=6, seed=1, output=None):
    rng = random.Random(seed)
    out = Path(output or "work/corepipe")
    out.mkdir(parents=True, exist_ok=True)
    rom = bytearray(65536)
    # Low-level routines first; later ones may call earlier ones.
    image, entries = bytearray(), []
    for i in range(10):
        address = RAM_CODE + len(image)
        code = Routine(rng, address, f"r{i}", entries[:3] if i >= 3 else []).build(
            rng.randrange(30, 90), 2 if i < 3 else rng.randrange(3, loops))
        image += code + b"\x90" * rng.randrange(1, 40)
        entries.append(address)
    rom[0x4000:0x4000 + len(image)] = image
    gdt = bytes(8) + descriptor(0, 0xfffff, 0x9b, 0xc0) + descriptor(0, 0xfffff, 0x93, 0xc0)
    rom[0x80:0x86] = (len(gdt) - 1).to_bytes(2, "little") + (ROM + 0x90).to_bytes(4, "little")
    rom[0x90:0x90 + len(gdt)] = gdt
    boot = asm("cli; lgdt cs:[0x80]; mov eax, cr0; and eax, 0x9fffffff; or al, 1; mov cr0, eax", ROM + 0x100, 16)
    boot += b"\x66\xea" + (ROM + 0x200).to_bytes(4, "little") + b"\x08\x00"
    rom[0x100:0x100 + len(boot)] = boot
    rom[0xfff0:0xfff5] = b"\xea\x00\x01\x00\xf0"
    text = ["mov ax, 0x10", "mov ds, ax", "mov es, ax", "mov ss, ax", f"mov esp, {STACK:#x}", "cld",
            f"mov esi, {ROM + 0x4000:#x}", f"mov edi, {RAM_CODE:#x}", f"mov ecx, {(len(image) + 3) // 4}", ".byte 0xf3, 0xa5",
            f"mov edi, {DATA:#x}", "mov ecx, 0x400", "mov eax, 0x9e3779b9",
            "fill:", "mov [edi], eax", "lea eax, [eax*4 + eax + 0x3c6ef35f]", "add edi, 4", "dec ecx", "jne fill",
            "xor ebx, ebx", f"mov edi, {DATA + 0x800:#x}", "xor ebp, ebp"]
    for _ in range(3):
        for e in entries:
            text += [f"mov esi, {DATA + 0x400 + rng.randrange(16):#x}", f"call {e:#x}"]
    text += ["wbinvd", "hlt"]
    code = asm("; ".join(text).replace(":;", ":"), ROM + 0x200)
    rom[0x200:0x200 + len(code)] = code
    stop = ROM + 0x200 + len(code) - 1
    summary = oracle.generate(bytes(rom), "disk", 0, stop, instruction_budget=400000, output_dir=out)
    (out / "vga.hex").write_text("00\n" * 32768)
    return summary


if __name__ == "__main__":
    main(*(int(a, 0) for a in sys.argv[1:3]), *sys.argv[3:4])
