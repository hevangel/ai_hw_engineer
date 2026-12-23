"""Randomized system fixture: paging, ring 3, exceptions and privilege checks.

The ROM enters 32-bit protected mode, builds 4 KiB page tables and one
4 MiB page (CR4.PSE), loads a 32-bit TSS, and IRETs to ring 3. The ring 3
code runs seeded random instructions that touch a test region with pages
that start not present, supervisor-only or read-only, cross page
boundaries, call a routine on a not-present code page, and execute
privileged, I/O, segment-load and divide instructions that fault. Ring 0
handlers fix the page (#PF) or skip the instruction (#GP, #DE, #BR),
count INTO traps, clear CR0.TS on #NM, and IRET. The user code also runs
CMPXCHG/XADD/CMPXCHG8B (with LOCK), BOUND, INTO, ARPL, RDTSC, SALC
and x87 instructions.
Unicorn, through tb/oracle.py, supplies every retirement row and memory
transfer; tb_replay.sv checks p5_core against it.

Intel 241430-004 chapters 11 (paging and protection), 12 and 14
(privilege, interrupts and exceptions) and 25 define the behavior.

    python3 tb/test_core_sys.py [count] [seed]   # writes work/coresys/
"""
import random
import sys
from pathlib import Path
from struct import pack

from keystone import Ks, KS_ARCH_X86, KS_MODE_16, KS_MODE_32

sys.path.insert(0, str(Path(__file__).parent))
import oracle  # noqa: E402

KS32 = Ks(KS_ARCH_X86, KS_MODE_32)
KS16 = Ks(KS_ARCH_X86, KS_MODE_16)

ROM = 0xf0000
INIT = 0xf0200           # ring 0 initialisation
HANDLERS = 0xf1000
GDT = 0xf2000
IDT = 0xf2400
TSS = 0xf2c00
PD = 0xf3000
PT0 = 0xf4000            # linear 0-4 MiB, identity
PT1 = 0xf5000            # linear 4-8 MiB: test region
STACK0 = 0xf7000         # ring 0 stack top (page F6000)
USER_CODE = 0xf7000
USER_DATA = 0xf9000      # F9000-FAFFF user stack and variables
RESUME = 0xf9f00
COUNTER = 0xf9f04
USER_STACK = 0xfaf00
REGION = 0x400000        # linear test region, 8 pages
REGION_PHYS = 0xc0000    # backed by the vga.hex image at C0000
PAGES = 8
CODE_PAGE = 5            # region page holding a routine
BIG = 0x800000           # 4 MiB page mapped to physical 0
SELECTORS = dict(code0=0x08, data0=0x10, code3=0x1b, data3=0x23, tss=0x28, small3=0x33)
ALLOWED_PORT = 0x80


def asm(text, address, mode=32):
    encoding, _ = (KS32 if mode == 32 else KS16).asm(text, address)
    return bytes(encoding)


def descriptor(base, limit, access, flags):
    return pack("<HHBBBB", limit & 0xffff, base & 0xffff, (base >> 16) & 0xff, access,
                flags | ((limit >> 16) & 0xf), base >> 24)


def gate(selector, offset, kind, dpl):
    access = 0x80 | dpl << 5 | kind
    return pack("<HHBBH", offset & 0xffff, selector, 0, access, offset >> 16)


class Program:
    """Ring 3 code with a known address for every instruction."""

    def __init__(self, base):
        self.base = base
        self.code = bytearray()

    @property
    def here(self):
        return self.base + len(self.code)

    def emit(self, text):
        self.code += asm(text, self.here)

    def risky(self, text):
        """An instruction that may fault: record where the handler resumes."""
        size = len(asm(text, self.here + 11))
        # mov dword ptr ss:[RESUME], imm32 is 11 bytes. SS stays flat while
        # the tested instruction may have loaded DS with another segment.
        self.emit(f"mov dword ptr ss:[{RESUME:#x}], {self.here + 11 + size:#x}")
        before = self.here
        self.emit(text)
        assert self.here - before == size


def region_address(rng, size):
    page = rng.choice([p for p in range(PAGES) if p != CODE_PAGE])
    if rng.random() < 0.25 and page not in (PAGES - 1, CODE_PAGE - 1):
        offset = 0x1000 - rng.randrange(1, size + 1)   # may cross into the next page
    else:
        offset = rng.randrange(0, 0x1000 - size)
    return REGION + page * 0x1000 + offset


def user_instructions(rng, prog, count):
    regs = ("eax", "ebx", "ecx", "edx", "esi", "edi", "ebp")
    for _ in range(count):
        kind = rng.randrange(23)
        r = rng.choice(regs)
        if kind <= 4:
            size, name = rng.choice(((4, "dword"), (2, "word"), (1, "byte")))
            reg = {4: r, 2: r[1:] if r != "ebp" else "bp", 1: "al" if r == "eax" else "cl"}[size]
            address = region_address(rng, size)
            op = rng.choice(("mov {m}, {r}", "mov {r}, {m}", "add {m}, {r}", "xor {r}, {m}", "inc {m}"))
            prog.risky(op.format(m=f"{name} ptr [{address:#x}]", r=reg))
        elif kind == 5:
            # The 4 MiB alias of the region; the routine's page is left alone.
            offset = rng.randrange(0, 0x7ffc)
            if offset >> 12 == CODE_PAGE:
                offset -= 0x1000
            address = BIG + REGION_PHYS + offset
            prog.risky(f"mov dword ptr [{address:#x}], {r}" if rng.random() < 0.5 else f"mov {r}, dword ptr [{address:#x}]")
        elif kind == 6:
            prog.emit(f"mov {r}, {rng.randrange(1 << 32):#x}")
        elif kind == 7:
            prog.emit(f"push {r}")
            prog.emit(f"pop {rng.choice(regs)}")
        elif kind == 8:
            prog.risky(rng.choice(("cli", "sti", "hlt", "in al, dx", "out dx, al", "mov eax, cr0",
                                   "lgdt [0xf9f80]", "clts", "mov cr3, eax", "int 0x81", "invlpg [0xf9f80]")))
            prog.emit("mov edx, 0x80")
        elif kind == 9:
            prog.risky(rng.choice(("in al, dx", "out dx, al", "in al, 0x80", "out 0x81, al")))
        elif kind == 10:
            prog.emit("int 0x80")
        elif kind == 11:
            prog.emit(f"mov ecx, {rng.choice((0, 0, 3, 7)):#x}")
            prog.emit("xor edx, edx")
            prog.risky("div ecx")
            prog.emit("mov edx, 0x80")
        elif kind == 12:
            sel = rng.choice((SELECTORS["data0"], 0, SELECTORS["data3"], SELECTORS["small3"], 0x47))
            prog.emit(f"mov eax, {sel:#x}")
            prog.risky(rng.choice(("mov ds, ax", "mov es, ax", "mov fs, ax")))
            # Measured: Unicorn 2.1.4 (QEMU TCG) checks neither segment limits
            # nor null selectors on data accesses, so accesses through the
            # loaded segment are not compared; only the load's own checks are.
            prog.emit(f"mov eax, {SELECTORS['data3']:#x}")
            prog.emit("mov ds, ax")
            prog.emit("mov es, ax")
        elif kind == 13:
            # Keystone mis-encodes absolute CALL targets; encode rel32 directly.
            target = REGION + CODE_PAGE * 0x1000
            prog.code += b"\xe8" + pack("<i", target - (prog.here + 5))
        elif kind == 14:
            prog.risky(f"mov dword ptr [{USER_CODE + 0x10:#x}], eax" if rng.random() < 0.3
                       else f"mov eax, dword ptr [{PT0:#x}]")
        elif kind == 16:
            m = f"dword ptr [{region_address(rng, 4):#x}]"
            prog.risky(rng.choice((f"cmpxchg {m}, {r}", f"xadd {m}, {r}", f"lock xadd {m}, {r}",
                                   f"lock cmpxchg {m}, {r}", f"lock add {m}, {r}", f"lock inc {m}")))
            prog.emit(rng.choice(("cmpxchg ecx, edx", "xadd eax, ebx", "cmpxchg eax, esi", "xadd ecx, ecx",
                                  "cmpxchg bl, dh", "xadd dx, si")))
        elif kind == 17:
            prog.risky(f"cmpxchg8b qword ptr [{region_address(rng, 8):#x}]")
        elif kind == 18:
            prog.risky(rng.choice((f"bound {r}, qword ptr [{region_address(rng, 8):#x}]",
                                   f"bound {'ax' if r == 'eax' else 'cx'}, dword ptr [{region_address(rng, 4):#x}]")))
            prog.emit("mov edx, 0x80")
        elif kind == 19:
            prog.emit("mov eax, 0x7fffffff")
            prog.emit(f"add eax, {rng.randrange(2)}")
            prog.code += b"\xce"                              # INTO
        elif kind == 20:
            # Measured: Unicorn 2.1.4 stops with UC_ERR_INSN_INVALID instead of
            # delivering #UD, so UD2 and other #UD cases are not compared.
            prog.risky(rng.choice((f"arpl word ptr [{region_address(rng, 2):#x}], cx", "arpl ax, cx",
                                   "arpl dx, ax")))
        elif kind == 21:
            prog.emit("rdtsc")
            prog.code += b"\xd6"                              # SALC
        elif kind == 22:
            m = f"dword ptr [{region_address(rng, 4):#x}]"
            prog.risky(rng.choice(("fld1", f"fild {m}", f"fstp {m}", f"fld {m}", "fsin", "fninit", "fldpi",
                                   f"fadd {m}", "fsqrt", "fxch st(1)")))
            prog.emit("fnstsw ax")
        else:
            prog.emit("pushfd")
            prog.emit("popfd")


def build(count, seed):
    rng = random.Random(seed)
    rom = bytearray(65536)
    region = bytearray(rng.randrange(256) for _ in range(PAGES * 0x1000))

    # GDT: ring 0 and ring 3 flat segments, the TSS and a small ring 3 segment.
    gdt = (bytes(8) + descriptor(0, 0xfffff, 0x9b, 0xc0) + descriptor(0, 0xfffff, 0x93, 0xc0)
           + descriptor(0, 0xfffff, 0xfb, 0xc0) + descriptor(0, 0xfffff, 0xf3, 0xc0)
           + descriptor(TSS, 0xe8, 0x89, 0x00) + descriptor(USER_DATA, 0x0ff, 0xf3, 0x40))
    rom[GDT - ROM:GDT - ROM + len(gdt)] = gdt
    rom[0x80:0x86] = pack("<HI", len(gdt) - 1, GDT)
    rom[0x88:0x8e] = pack("<HI", 256 * 8 - 1, IDT)

    # TSS: ring 0 stack and an I/O bitmap that allows port 80h only.
    tss = bytearray(0xe9)
    tss[4:8] = pack("<I", STACK0)
    tss[8:10] = pack("<H", SELECTORS["data0"])
    tss[0x66:0x68] = pack("<H", 0x68)
    bitmap = bytearray(b"\xff" * 128)
    bitmap[ALLOWED_PORT >> 3] &= ~(1 << (ALLOWED_PORT & 7))
    tss[0x68:0x68 + 128] = bitmap
    tss[0xe8] = 0xff
    rom[TSS - ROM:TSS - ROM + len(tss)] = tss

    # Page tables. Linear 0-4 MiB is identity mapped; user pages are the
    # ring 3 code, data and stack. The test region starts with mixed rights.
    def pte(frame, flags):
        return pack("<I", frame | flags)
    for page in range(0x110):
        flags = 0x7 if USER_CODE <= page << 12 < USER_DATA + 0x2000 else 0x3
        rom[PT0 - ROM + page * 4:PT0 - ROM + page * 4 + 4] = pte(page << 12, flags)
    for page in range(PAGES):
        flags = rng.choice((0x7, 0x7, 0x6, 0x5, 0x3)) if page != CODE_PAGE else 0x6
        rom[PT1 - ROM + page * 4:PT1 - ROM + page * 4 + 4] = pte(REGION_PHYS + page * 0x1000, flags)
    rom[PD - ROM:PD - ROM + 4] = pte(PT0, 0x7)
    rom[PD - ROM + 4:PD - ROM + 8] = pte(PT1, 0x7)
    rom[PD - ROM + 8:PD - ROM + 12] = pte(0, 0x87)       # 4 MiB page at 8 MiB

    # IDT: #DE, #GP, #PF to ring 0 interrupt gates; INT 80h trap gate open
    # to ring 3; INT 81h gate restricted to ring 0; INT 82h ends the test.
    vectors = {0: "de", 4: "into", 5: "de", 6: "de", 7: "nm", 13: "gp", 14: "pf",
               0x80: "sys", 0x81: "sys", 0x82: "exit"}
    labels = {}
    # Handlers address memory through SS: ring 3 may leave any DS loaded.
    handlers = Program(HANDLERS)
    labels["de"] = handlers.here
    handlers.emit("push eax")
    handlers.emit(f"mov eax, dword ptr ss:[{RESUME:#x}]")
    handlers.emit("mov dword ptr [esp + 4], eax")
    handlers.emit("pop eax")
    handlers.emit("iretd")
    labels["gp"] = handlers.here
    handlers.emit("add esp, 4")
    handlers.emit("push eax")
    handlers.emit(f"mov eax, dword ptr ss:[{RESUME:#x}]")
    handlers.emit("mov dword ptr [esp + 4], eax")
    handlers.emit("pop eax")
    handlers.emit(f"inc dword ptr ss:[{COUNTER:#x}]")
    handlers.emit("iretd")
    labels["pf"] = handlers.here
    handlers.emit("push eax")
    handlers.emit("push ebx")
    handlers.emit("mov eax, cr2")
    handlers.emit(f"lea ebx, [eax - {REGION:#x}]")
    handlers.emit(f"cmp ebx, {PAGES * 0x1000:#x}")
    skip = handlers.here
    handlers.emit("jb 0x0")                       # patched below
    handlers.emit(f"mov eax, dword ptr ss:[{RESUME:#x}]")
    handlers.emit("mov dword ptr [esp + 12], eax")
    handlers.emit("pop ebx")
    handlers.emit("pop eax")
    handlers.emit("add esp, 4")
    handlers.emit("iretd")
    fix = handlers.here
    handlers.code[skip - HANDLERS:skip - HANDLERS + 6] = asm(f"jb {fix:#x}", skip).ljust(6, b"\x90")
    handlers.emit("mov ebx, eax")
    handlers.emit("shr ebx, 12")
    handlers.emit("and ebx, 0x3ff")
    handlers.emit(f"or dword ptr ss:[{PT1:#x} + ebx*4], 7")
    handlers.emit("invlpg [eax]")
    handlers.emit("pop ebx")
    handlers.emit("pop eax")
    handlers.emit("add esp, 4")
    handlers.emit("iretd")
    labels["into"] = handlers.here
    handlers.emit(f"inc dword ptr ss:[{COUNTER:#x}]")
    handlers.emit("iretd")
    labels["nm"] = handlers.here
    handlers.emit("clts")
    handlers.emit("iretd")
    labels["sys"] = handlers.here
    handlers.emit(f"add dword ptr ss:[{COUNTER:#x}], 3")
    handlers.emit("xor eax, 0x5a5a5a5a")
    handlers.emit("iretd")
    labels["exit"] = handlers.here
    stop = handlers.here
    handlers.emit("hlt")
    rom[HANDLERS - ROM:HANDLERS - ROM + len(handlers.code)] = handlers.code
    for vector, name in vectors.items():
        dpl = 3 if vector in (0x80, 0x82, 4) else 0
        kind = 0x0f if vector == 0x80 else 0x0e
        entry = gate(SELECTORS["code0"], labels[name], kind, dpl)
        rom[IDT - ROM + vector * 8:IDT - ROM + vector * 8 + 8] = entry

    # Real-mode boot: load the GDT, set PE and jump to 32-bit ring 0.
    boot = asm("lgdt cs:[0x80]; mov eax, cr0; or al, 1; mov cr0, eax", ROM + 0x100, 16)
    boot += bytes.fromhex("66 ea") + pack("<IH", INIT, SELECTORS["code0"])
    rom[0x100:0x100 + len(boot)] = boot
    rom[0xfff0:0xfff5] = bytes.fromhex("ea 00 01 00 f0")

    init = Program(INIT)
    for line in ("mov eax, 0x10", "mov ds, ax", "mov es, ax", "mov ss, ax", "mov fs, ax", "mov gs, ax",
                 f"mov esp, {STACK0:#x}", f"lidt [{ROM + 0x88:#x}]", f"mov eax, {PD:#x}", "mov cr3, eax",
                 "mov eax, cr4", "or eax, 0x10", "mov cr4, eax", "mov eax, cr0",
                 f"or eax, {0x80000000 | (0x10000 if rng.random() < 0.5 else 0) | (8 if rng.random() < 0.5 else 0):#x}",
                 "mov cr0, eax",
                 "mov ax, 0x28", "ltr ax", "push 0x23", f"push {USER_STACK:#x}",
                 f"push {0x202 | (rng.choice((0, 0, 1, 3)) << 12):#x}", "push 0x1b", f"push {USER_CODE:#x}"):
        init.emit(line)
    init.emit("iretd")
    rom[INIT - ROM:INIT - ROM + len(init.code)] = init.code

    user = Program(USER_CODE)
    for line in ("mov eax, 0x23", "mov ds, ax", "mov es, ax", "mov edx, 0x80"):
        user.emit(line)
    user_instructions(rng, user, count)
    user.emit("int 0x82")
    assert len(user.code) < 0x2000, len(user.code)
    rom[USER_CODE - ROM:USER_CODE - ROM + len(user.code)] = user.code

    routine = asm("add eax, 1; ret", REGION + CODE_PAGE * 0x1000)
    region[CODE_PAGE * 0x1000:CODE_PAGE * 0x1000 + len(routine)] = routine
    return bytes(rom), bytes(region), stop


def main(count=200, seed=1, out="work/coresys"):
    out = Path(out)
    out.mkdir(parents=True, exist_ok=True)
    rom, region, stop = build(count, seed)
    summary = oracle.generate(rom, "disk", 0, stop, vga=region, instruction_budget=count * 40 + 2000,
                              output_dir=out)
    (out / "vga.hex").write_text("".join(f"{b:02x}\n" for b in region))
    return summary


if __name__ == "__main__":
    main(*(int(a, 0) for a in sys.argv[1:]))
