#!/usr/bin/env python3
"""A 32-bit program that maps pages itself and uses them at once, for lockstep.cpp.

usage: gen_pte.py SEED OUTPUT
The tables start with linear 0 to 400000h mapped to itself, but for the pages
from 100000h on, which are not present. The program stores an entry and, in the
next instruction, loads from the page, stores to it or jumps into it. A walk
that had been done ahead of the store would report a fault that the emulator
does not have. Image as in gen_page.py.
"""
import random
import struct
import sys

import keystone

seed, out = int(sys.argv[1]), sys.argv[2]
rng = random.Random(seed)
ks = keystone.Ks(keystone.KS_ARCH_X86, keystone.KS_MODE_32)
PD, PT, ORG = 0x200000, 0x201000, 0x10000
PAGES = 64                                        # mapped by the program
mem = bytearray(8 << 20)
struct.pack_into("<I", mem, PD, PT | 7)
for n in range(1024):
    struct.pack_into("<I", mem, PT + 4 * n, 0 if 0x100 <= n < 0x100 + PAGES else n << 12 | 7)

lines = ["mov esp, 0x70000", "xor eax, eax", "xor ebx, ebx", "xor ecx, ecx", "xor edx, edx", "xor esi, esi", "xor edi, edi", "xor ebp, ebp"]
frames = rng.sample(range(0x100, 0x100 + PAGES), PAGES)
mapped = False                                    # this page's entry has been stored already
for i, frame in enumerate(frames):
    page, pte = 0x100 + i, PT + 4 * (0x100 + i)
    lin, value = page << 12, rng.getrandbits(32)
    off = rng.randrange(0, 4000) & ~3
    kind = rng.choice(["load", "store", "rmw", "jump", "cross"])
    struct.pack_into("<I", mem, (frame << 12) + off, value)
    # A slow instruction before the store keeps it from retiring for a while
    if rng.random() < 0.5:
        lines += [f"mov eax, {rng.getrandbits(16)}", "mov ecx, 7", "xor edx, edx", "div ecx", "add ebx, edx"]
    if kind == "jump":
        code = bytes(ks.asm(f"add edi, {value & 0x7f}; ret")[0])
        mem[(frame << 12) + off:(frame << 12) + off + len(code)] = code
    if kind == "cross" and i + 1 < PAGES:
        lines.append(f"mov dword ptr [{pte + 4}], {(frames[i + 1] << 12) | 7}")
    # An entry is stored once: with a translation cached and no INVLPG either behaviour is right
    if not mapped:
        lines.append(f"mov dword ptr [{pte}], {(frame << 12) | 7}")
    mapped = kind == "cross" and i + 1 < PAGES
    if kind == "load":
        lines.append(f"add esi, dword ptr [{lin + off}]")
    elif kind == "store":
        lines += [f"mov dword ptr [{lin + off}], {value ^ 0x5a5a5a5a}", f"add esi, dword ptr [{lin + off}]"]
    elif kind == "rmw":
        lines.append(f"add dword ptr [{lin + off}], {value & 0xffff}")
    elif kind == "jump":
        lines += [f"mov ebp, {lin + off}", "call ebp"]
    else:
        # across the end of the page, into one that is mapped just before or not yet
        lines.append(f"mov dword ptr [{lin + 4094}], {value}" if i + 1 < PAGES else f"add esi, dword ptr [{lin + off}]")
lines.append("hlt")
code = bytes(ks.asm("\n".join(lines), ORG)[0])
assert len(code) < 0x4000
mem[ORG:ORG + len(code)] = code
mem[0xffe0:0xfffc] = struct.pack("<IIIIIII", ORG, 32, PD, 1 | 2, PD, PD + 0x2000, 0)
open(out, "wb").write(mem)
