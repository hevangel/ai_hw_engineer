#!/usr/bin/env python3
"""Puts a program of gen_p6.py (32 bits) behind page tables, for lockstep.cpp.

usage: gen_page.py SEED IMAGE OUTPUT [4k|4m|pae|pae2m] [fault]
4k and pae scatter the pages of the program over physical memory, so that
neighbours are apart. 4m and pae2m map linear address 0 to another large page.
`fault` takes one page that the program may use out of the map, or makes it
read-only with CR0.WP on or off.
Image additions: CR3 at FFE8h, the controls at FFECh, the physical range of
the tables at FFF0h and FFF4h.
"""
import random
import struct
import sys

seed, src, out, kind = int(sys.argv[1]), sys.argv[2], sys.argv[3], sys.argv[4]
rng = random.Random(seed)
image = open(src, "rb").read()
assert struct.unpack_from("<I", image, 0xffe4)[0] == 32
MEM = 8 << 20
mem = bytearray(MEM)
PAGES = len(image) // 4096                   # linear 0 .. 90000h
TABLES = 0x200000                            # physical, beside everything the program sees
pae, large = kind.startswith("pae"), kind in ("4m", "pae2m")
size = (2 << 20 if pae else 4 << 20) if large else 4096

if large:
    base = 0x400000
    mem[base:base + len(image)] = image
    phys = {n: (base >> 12) + n for n in range(PAGES)}
else:
    frames = rng.sample(range(0x100, 0x200), PAGES)
    phys = dict(zip(range(PAGES), frames))
    for n, f in phys.items():
        mem[f << 12:(f << 12) + 4096] = image[n << 12:(n + 1) << 12]

# Which page is to fault: a code page, a data window or the stack
missing = readonly = None
# Unicorn stays at privilege level 0, so user mode is left to tb_mmu
ctl = 1 | (4 if kind == "4m" else 0) | (8 if pae else 0)
wp = rng.random() < .7
if "fault" in sys.argv:
    assert not large
    used = [n for n in range(PAGES) if n != 0xf and any(image[n << 12:(n + 1) << 12])] + [0x6f, 0x70]
    page = rng.choice(used)
    if rng.random() < .5:
        missing = page
    else:
        readonly = page
ctl |= 2 if wp else 0


def bits(n):
    """present, writable, user; accessed, dirty and global at random"""
    v = 3 | rng.choice([0, 4]) | rng.choice([0, 0, 0, 0x20]) | rng.choice([0, 0x100])
    if v & 0x20 and rng.random() < .3:
        v |= 0x40
    if n == readonly:
        v &= ~(2 | 0x40)
    if n == missing:
        v &= ~1
    return v


if pae:
    cr3, pdpt, pd, pt = TABLES + 0x20, TABLES + 0x20, TABLES + 0x1000, TABLES + 0x2000
    struct.pack_into("<Q", mem, pdpt, pd | 1)
    if large:
        struct.pack_into("<Q", mem, pd, 0x400000 | 0x87)
    else:
        struct.pack_into("<Q", mem, pd, pt | 7)
        for n in range(512):
            struct.pack_into("<Q", mem, pt + 8 * n, (phys[n] << 12 | bits(n)) if n in phys else 0)
else:
    cr3, pd, pt = TABLES, TABLES, TABLES + 0x1000
    if large:
        struct.pack_into("<I", mem, pd, 0x400000 | 0x87)
    else:
        struct.pack_into("<I", mem, pd, pt | 7)
        for n in range(1024):
            struct.pack_into("<I", mem, pt + 4 * n, (phys[n] << 12 | bits(n)) if n in phys else 0)
# What the bench reads by physical address
mem[0xffe0:0xfff8] = image[0xffe0:0xffe8] + struct.pack("<IIII", cr3, ctl, TABLES, TABLES + 0x3000)
# A missing page of the program. Unicorn reads ahead into the next page when it
# steps, and then does nothing: it steps with the page present, and only the
# emulator that confirms the fault sees it missing
hidden = 0
if missing is not None and 0x10 <= missing < 0x60:
    hidden = pt + missing * (8 if pae else 4)
mem[0xfff8:0xfffc] = struct.pack("<I", hidden)
if not large:
    # ... but the program sees these bytes in its own page 0Fh, the same in both
    mem[(phys[0xf] << 12) + 0xfe0:(phys[0xf] << 12) + 0x1000] = image[0xffe0:0x10000]
open(out, "wb").write(mem)
