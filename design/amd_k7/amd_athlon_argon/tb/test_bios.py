#!/usr/bin/env python3
"""Real software in real mode: a video BIOS sets itself up and serves INT 10h, instruction by instruction next to Unicorn.

usage: test_bios.py SIMULATOR IMAGE [LIMIT]     IMAGE: an option ROM, e.g. vgabios.bin of the Debian package vgabios (LGPL, compiled for the
8086) or vgabios-isavga.bin of seabios (LGPL, compiled for the 386 with 32-bit operands). Neither is part of this repository.

The ROM is at C000:0000. There is no video card: ports return the numbers of test_real.port_byte, the screen is memory.
"""
import sys

import test_real as tr
import test_l1 as tl

LOADER, STOP, ROM = 0x1000, 0x7FE, 0xC0000


def calls():
    """(name, AX, BX, CX, DX, BP)"""
    for mode in (3, 0x13, 3):
        yield "mode %x" % mode, mode, 0, 0, 0, 0
        yield "cursor", 0x0200, 0, 0, 0x0305, 0
        for c in b"K7\r\n\x08":
            yield "teletype", 0x0E00 | c, 0x0007, 0, 0, 0
        yield "write characters", 0x0941, 0x0002, 3, 0, 0
        yield "read a character", 0x0800, 0, 0, 0, 0
    yield "scroll up", 0x0601, 0x0700, 0x0000, 0x184F, 0
    yield "scroll down", 0x0702, 0x1700, 0x0203, 0x0A20, 0
    yield "last line", 0x0200, 0, 0, 0x184F, 0
    yield "teletype that scrolls", 0x0E5A, 7, 0, 0, 0
    yield "text", 0x1301, 0x0007, 9, 0x0102, 0x700
    yield "cursor shape", 0x0100, 0, 0x0607, 0, 0
    yield "read the cursor", 0x0300, 0, 0, 0, 0
    yield "page", 0x0501, 0, 0, 0, 0
    yield "state", 0x0F00, 0, 0, 0, 0
    yield "palette", 0x1000, 0x0302, 0, 0, 0
    yield "DAC", 0x1010, 0x0005, 0x2030, 0x1000, 0
    yield "font", 0x1130, 0x0600, 0, 0, 0
    yield "8 by 8 font", 0x1112, 0, 0, 0, 0
    yield "combination", 0x1A00, 0, 0, 0, 0
    yield "functions", 0x1B00, 0, 0, 0, 0x700
    yield "VESA information", 0x4F00, 0, 0, 0, 0
    yield "pixel", 0x0C05, 0, 17, 9, 0
    yield "unknown function", 0xEE00, 0, 0, 0, 0


def program(image, count):
    code = b"\xb8\x00\x20\x8e\xd0\xbc\xf0\xff\x9a\x03\x00\x00\xc0"               # SS:SP; CALL C000:3
    entries = list(calls())
    data = []
    for _, *regs in entries:
        data.append(b"".join(x.to_bytes(2, "little") for x in regs))
    # The calls come from a table at DS:0800h: POP the registers of each, INT 10h
    code += b"\x0e\x1f\x0e\x07\xbe\x00\x08"                                       # DS = ES = CS, SI = table
    loop = len(code)
    code += b"\x81\xfe" + (0x800 + 10 * len(entries)).to_bytes(2, "little") + b"\x74\x1a"
    body = b"\xfc\xad\x50\xad\x93\xad\x91\xad\x92\xad\x95\x58\x56\x1e\x06\x0e\x07\xcd\x10\x07\x1f\x5e"
    code += body
    code += b"\xeb" + (loop - len(code) - 2 & 255).to_bytes(1, "little") + b"\x90\x90"
    code = code[:loop + 5] + (len(code) - loop - 6 & 255).to_bytes(1, "little") + code[loop + 6:] + b"\xe9"
    code += (STOP - len(code) - 2).to_bytes(2, "little")
    p = tl.Program(tr.REAL | tl.CALM, 0, 1)
    p.sels = [0, LOADER, 0, 0, 0, 0]
    p.bases = [s << 4 for s in p.sels]
    p.stop = (LOADER << 4) + STOP
    p.zero = list(range(0x30)) + list(range(0xA0, 0xC0)) + list(range(ROM + len(image) >> 12, 0x100))
    p.memory = [(0, (b"\x00\x0f" + LOADER.to_bytes(2, "little")) * 256), ((LOADER << 4) + 0xF00, b"\xcf"),         # any other interrupt: IRET
                (0x410, b"\x20\x00"), (LOADER << 4, code), (p.stop, b"\xeb\xfe"), ((LOADER << 4) + 0x800, b"".join(data)),
                ((LOADER << 4) + 0x700, b"AMD Argon")]
    p.memory += [(ROM + a, image[a:a + 0x4000]) for a in range(0, len(image), 0x4000)]
    return p, entries


def main():
    image = open(sys.argv[2], "rb").read()
    limit = int(sys.argv[3]) if len(sys.argv) > 3 else 2000000
    assert image[:2] == b"\x55\xaa", "not an option ROM"
    p, entries = program(image, limit)
    o = tr.Oracle()
    states = o.run(p, limit)
    n = len(states) - 1
    where = "%04x:%04x" % (states[-1][3][1], states[-1][0])
    done = (states[-1][3][1] << 4) + states[-1][0] == p.stop
    calls_ = sum(name.startswith("int 0x10") and states[k][3][1] == LOADER for k, _, name in o.names)
    assert done or n == limit, "the model stopped at %s after %d instructions, %s" % (where, n, o.names[-1])
    p.count = n
    r = tr.simulate([p])[0]
    last, traps, parts = tr.compare(p, o, r)
    assert last >= n - 2 and not o.traps and (calls_ == len(entries) or not done)
    print("PASS: %s, %s%d calls of INT 10h, %d instructions, %d kinds, %d bytes to ports, %d writes, %.2f clocks per instruction" % (
        sys.argv[2].split("/")[-1], "" if done else "not to its end, ", calls_, n, len({x[2].split()[0] for x in o.names}), len(o.out), len(o.log), r.clocks / n))


if __name__ == "__main__":
    main()
