#!/usr/bin/env python3
"""Compiles tb/bench/bench.c into images for the lockstep benches and the Pentium bench.

usage: images.py DIRECTORY [gcc options]
NAME.bin: for this core and the K5 (layout of gen_int.py).
NAME.p5/: for tb_arch of the Pentium, the clocks at 30000h and the checksum at 30004h.
"""
import struct
import subprocess
import sys
from pathlib import Path

import keystone
import unicorn
from unicorn import x86_const as X

here = Path(__file__).parent
out = Path(sys.argv[1]); out.mkdir(parents=True, exist_ok=True)
names = [l.split("(B_")[1].split(")")[0] for l in (here / "bench.c").read_text().splitlines() if "(B_" in l]
ks = {m: keystone.Ks(keystone.KS_ARCH_X86, m) for m in (keystone.KS_MODE_16, keystone.KS_MODE_32)}
asm = lambda t, a, m=keystone.KS_MODE_32: bytes(ks[m].asm(t, a)[0])
GDT = struct.pack("<QQQ", 0, 0x00cf9b000000ffff, 0x00cf93000000ffff)
ORG = 0x10000


def compile_(name, *opt):
    elf, raw = out / f"{name}.elf", out / f"{name}.raw"
    subprocess.run(["gcc", "-m32", "-march=pentium", "-mtune=generic", "-O2", "-ffreestanding", "-fno-pic", "-no-pie", "-fno-stack-protector", "-fcf-protection=none",
                    "-fno-asynchronous-unwind-tables", "-fno-tree-loop-distribute-patterns", "-fno-toplevel-reorder", "-mno-sse", "-nostdlib", "-static", "-Wl,--build-id=none,--no-warn-rwx-segments", "-T", here / "link.ld",
                    f"-DB_{name}", *opt, *sys.argv[2:], here / "bench.c", "-o", elf], check=True)
    subprocess.run(["objcopy", "-O", "binary", "-j", ".text", "-j", ".data", elf, raw], check=True)
    sym = {l.split()[2]: int(l.split()[0], 16) for l in subprocess.run(["nm", elf], capture_output=True, text=True, check=True).stdout.splitlines()}
    return raw.read_bytes(), sym["entry"], sym["_end"]


for n in names:
    code, entry, _ = compile_(n)
    setup = asm("mov ax, 0x10; mov ds, ax; mov es, ax; mov ss, ax; mov fs, ax; mov gs, ax; mov esp, 0x7f000; xor eax, eax; xor ebx, ebx; xor ecx, ecx; xor edx, edx;"
                "xor esi, esi; xor edi, edi; mov eax, cr0; mov cr0, eax", 0x80000)
    # The comparison starts behind the segment loads, with ESP set by the program
    go = asm("mov eax, 0; mov esp, 0x7f000", 0x80000 + len(setup))
    go += asm(f"jmp {entry}", 0x80000 + len(setup) + len(go))
    boot = bytes.fromhex("fa fc 2e 0f 01 16 20 01 b8 c0 0f 8e c0 31 ff be 00 01 b9 0c 00 f3 2e a5 0f 20 c0 66 25 fe ff ff 9f 66 83 c8 01 0f 22 c0 66 ea") + struct.pack("<IH", 0x80000, 8)
    im = bytearray(0x90000)
    im[0:len(boot)] = boot
    im[0x100:0x118] = GDT; im[0x120:0x126] = struct.pack("<HI", 0x3ff, 0xfc00)
    im[0xfff0:0xfff5] = b"\xea\x00\x00\x00\xf0"
    im[0xffe0:0xffe8] = struct.pack("<II", 0x80000 + len(setup), 32)
    im[ORG:ORG + len(code)] = code
    im[0x80000:0x80000 + len(setup + go)] = setup + go
    (out / f"{n}.bin").write_bytes(im)
    # The checksum
    uc = unicorn.Uc(unicorn.UC_ARCH_X86, unicorn.UC_MODE_32)
    uc.mem_map(0, 0x100000); uc.mem_write(ORG, code); uc.reg_write(X.UC_X86_REG_ESP, 0x7f000)
    uc.hook_add(unicorn.UC_HOOK_CODE, lambda u, a, s, d: u.emu_stop() if u.mem_read(a, 1) == b"\xf4" else None)
    uc.emu_start(entry, 0xfffff)
    check = uc.reg_read(X.UC_X86_REG_EAX)

    code, entry, end = compile_(n, "-DTSC")
    rom = bytearray(0x10000)
    rom[0x200:0x218] = GDT; rom[0x220:0x226] = struct.pack("<HI", 0x17, 0xf0200)
    b16 = asm("cli; cld; lgdt cs:[0x220]; mov eax, cr0; and eax, 0x9fffffff; or al, 1; mov cr0, eax", 0, keystone.KS_MODE_16) + b"\x66\xea" + struct.pack("<IH", 0xf0300, 8)
    # Clear the linked image, including BSS, before copying initialized
    # bytes. Clearing a fixed 64 KiB consumed most of tb_arch's timeout
    # for small programs and missed the end of WALK. Start timing cold.
    words = (end - ORG + 3) // 4
    b32 = asm(f"mov ax, 0x10; mov ds, ax; mov es, ax; mov ss, ax; mov esp, 0x7f000; mov edi, 0x10000; mov ecx, {words}; xor eax, eax", 0xf0300) + b"\xf3\xab"
    b32 += asm(f"mov esi, 0xf0400; mov edi, 0x10000; mov ecx, {len(code) + 3 >> 2}", 0xf0300) + b"\xf3\xa5"
    b32 += asm(f"wbinvd; jmp {entry}", 0xf0300 + len(b32))
    rom[0:len(b16)] = b16; rom[0x300:0x300 + len(b32)] = b32; rom[0x400:0x400 + len(code)] = code
    rom[0xfff0:0xfff5] = b"\xea\x00\x00\x00\xf0"
    d = out / f"{n}.p5"; d.mkdir(exist_ok=True)
    (d / "disk.hex").write_text("".join(f"{x:02x}\n" for x in rom))
    (d / "expected.txt").write_text(f"30000 0 clocks\n30004 {check:08x} checksum\n")
print(*names)
