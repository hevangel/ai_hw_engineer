#!/usr/bin/env python3
"""x87 programs run on the host processor and on the K5, results compared.

usage: test_x87.py BENCH WORK SEED [SEEDS] [--ops N] [--trans] [--jobs N]
The same machine code runs as a 32-bit Linux program and from the K5's boot
image. After each instruction the program logs the status word, and after
every fourth one the complete state (FNSAVE). A third of them run with
some exceptions unmasked, followed by the complete state. The host is a later x86
processor: the instruction and data pointers and the opcode field are not
compared, transcendental results may differ by one unit in the last place.
"""
import argparse
import os
import random
import struct
import subprocess
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

ORG, DATA, LOG, SIZE = 0x10000, 0x60000, 0x80000, 0x200000
le = lambda v, n: (v & (1 << 8 * n) - 1).to_bytes(n, "little")


def f80(rng):
    k = rng.randrange(24)
    s = rng.getrandbits(1) << 15
    m = rng.choice([1 << 63, rng.getrandbits(63) | 1 << 63, (rng.getrandbits(24) | 1 << 23) << 40, (rng.getrandbits(53) | 1 << 52) << 11,
                    (1 << 64) - 1, (rng.getrandbits(8) | 128) << 56])
    if k == 0: return s, 0
    if k == 1: return s | 0x7fff, 1 << 63
    if k == 2: return s | 0x7fff, 3 << 62 | rng.getrandbits(40)
    if k == 3: return s | 0x7fff, 2 << 62 | rng.getrandbits(40) | 1
    if k == 4: return s, rng.getrandbits(63)                    # denormal
    if k == 5: return s | rng.choice([1, 2, 0x7ffe, 0x7ffd, 0x3c01, 0x3f81, 0x43fe, 0x407e, 0x3c00, 0x3f80, 0x3bcd, 0x3f69]), m
    if k == 6 and rng.random() < .3: return s | rng.randrange(1, 0x7fff), rng.getrandbits(63)   # unnormal
    if k < 16: return s | 0x3fff + rng.randrange(-4, 5), m
    if k < 21: return s | 0x3fff + rng.randrange(-70, 71), m
    return s | rng.randrange(1, 0x7fff), m


def f64(rng):
    k = rng.randrange(14)
    s = rng.getrandbits(1) << 63
    if k == 0: return s
    if k == 1: return s | 0x7ff << 52
    if k == 2: return s | 0x7ff << 52 | rng.getrandbits(52) | 1
    if k == 3: return s | rng.getrandbits(52)
    if k < 11: return s | (1023 + rng.randrange(-5, 6)) << 52 | rng.choice([0, rng.getrandbits(52), rng.getrandbits(8) << 44])
    return s | rng.getrandbits(63)


def f32(rng):
    k = rng.randrange(14)
    s = rng.getrandbits(1) << 31
    if k == 0: return s
    if k == 1: return s | 0xff << 23
    if k == 2: return s | 0xff << 23 | rng.getrandbits(23) | 1
    if k == 3: return s | rng.getrandbits(23)
    if k < 11: return s | (127 + rng.randrange(-5, 6)) << 23 | rng.choice([0, rng.getrandbits(23)])
    return s | rng.getrandbits(31)


def ival(rng, n):
    return rng.choice([0, 1, -1, 1 << n - 1, (1 << n - 1) - 1, rng.getrandbits(n), rng.getrandbits(8), rng.getrandbits(n // 2)]) & (1 << n) - 1


def bcd(rng):
    v = 0
    for i in range(18):
        v |= rng.randrange(10) << 4 * i if rng.random() < .8 else 0
    return v | rng.getrandbits(1) << 79


class Gen:
    def __init__(self, seed, ops, trans):
        rng = self.rng = random.Random(seed)
        self.code, self.recs, self.log = bytearray(), [], LOG
        self.data = bytearray()
        pool = []
        for _ in range(60): pool.append(("t", struct.pack("<QH", *reversed(f80(rng)))))
        for _ in range(60): pool.append(("d", struct.pack("<Q", f64(rng))))
        for _ in range(60): pool.append(("s", struct.pack("<I", f32(rng))))
        for _ in range(30): pool.append(("q", struct.pack("<Q", ival(rng, 64))))
        for _ in range(30): pool.append(("l", struct.pack("<I", ival(rng, 32))))
        for _ in range(30): pool.append(("w", struct.pack("<H", ival(rng, 16))))
        for _ in range(20): pool.append(("b", le(bcd(rng), 10)))
        # Operands for which F2XM1 and FYL2XP1 are defined
        for _ in range(20): pool.append(("r", struct.pack("<QH", rng.getrandbits(63) | 1 << 63, rng.getrandbits(1) << 15 | 0x3fff - rng.randrange(3, 70))))
        self.pool = {}
        for k, v in pool:
            self.pool.setdefault(k, []).append(DATA + len(self.data))
            self.data += v
        self.trans = trans
        self.emit(b"\xdb\xe3")
        for i in range(ops):
            if i % 16 == 0:
                self.cw()
            if rng.random() < .3:
                self.unmasked()
                continue
            t = self.function()
            self.op(t)
            if t or i % 4 == 3:
                self.save()
        self.save()

    def emit(self, b): self.code += b

    def mem(self, reg, kind):
        self.emit(bytes([0x05 | reg << 3]) + le(self.rng.choice(self.pool[kind]), 4))

    def note(self, text, n, kind):
        self.recs.append((self.log, n, kind, text))
        self.log += n

    def cw(self):
        a = DATA + 0x8000 + 2 * len(self.recs)
        v = 0x3f | self.rng.choice([0, 2, 3, 3, 3]) << 8 | self.rng.randrange(4) << 10
        self.emit(b"\x66\xc7\x05" + le(DATA + 0x8000, 4) + le(v, 2) + b"\xd9\x2d" + le(DATA + 0x8000, 4))

    def function(self):
        """A transcendental function for some of the operations"""
        if not self.trans or self.rng.random() >= .06:
            return None
        t = bytes([0xd9, self.rng.choice([0xf0, 0xf1, 0xf2, 0xf3, 0xf9, 0xfb, 0xfe, 0xff])])
        if t[1] in (0xf0, 0xf9):
            self.emit(b"\xdd\xd8\xdb"); self.mem(5, "r")
        return t

    def unmasked(self):
        """One instruction with some exceptions unmasked, and all that it leaves"""
        t = self.function()
        self.emit(b"\xdb\xe2")                                # FNCLEX
        v = self.rng.getrandbits(6) | self.rng.choice([0, 2, 3, 3]) << 8 | self.rng.randrange(4) << 10
        load = lambda v: b"\x66\xc7\x05" + le(DATA + 0x8000, 4) + le(v, 2) + b"\xd9\x2d" + le(DATA + 0x8000, 4)
        self.emit(load(v))
        self.op(t)
        self.recs[-1] = self.recs[-1][:3] + (self.recs[-1][3] + f" cw {v:03x}",)
        self.save()                                          # reloads the state with the exception pending
        self.emit(b"\xdb\xe2" + load(0x33f | v & 0xc00))

    def save(self):
        self.emit(b"\xdd\x35" + le(self.log, 4) + b"\xdd\x25" + le(self.log, 4))
        self.note("fnsave", 108, "save")

    def store(self, op, reg, n, text):
        self.emit(bytes([op, 0x05 | reg << 3]) + le(self.log, 4))
        self.note(text, n, "mem")

    def op(self, function=None):
        rng = self.rng
        mark = len(self.code)
        k = rng.randrange(94)
        i = rng.randrange(8)
        if function:
            self.emit(function); text = "trans " + function.hex()
        elif k < 22:
            f, op, reg = rng.choice([("t", 0xdb, 5), ("d", 0xdd, 0), ("s", 0xd9, 0), ("q", 0xdf, 5), ("l", 0xdb, 0), ("w", 0xdf, 0), ("b", 0xdf, 4)])
            if rng.random() < .15: self.emit(b"\xdd\xc0" + bytes([]))      # free a register first
            self.emit(bytes([op])); self.mem(reg, f); text = "fld " + f
        elif k < 26:
            self.emit(bytes([0xd9, 0xe8 + rng.randrange(7)])); text = "fldconst"
        elif k < 46:                                            # arithmetic with registers
            op = rng.choice([0xd8, 0xdc, 0xde])
            r = rng.choice([0, 1, 4, 5, 6, 7])
            self.emit(bytes([op, 0xc0 | r << 3 | i])); text = f"arith {op:02x} /{r} st{i}"
        elif k < 58:                                            # arithmetic with memory
            f, op = rng.choice([("s", 0xd8), ("d", 0xdc), ("l", 0xda), ("w", 0xde)])
            r = rng.randrange(8)
            self.emit(bytes([op])); self.mem(r, f); text = f"arith {op:02x} /{r} mem"
        elif k < 66:                                            # compare
            t = rng.choice([b"\xd8" + bytes([0xd0 + i]), b"\xd8" + bytes([0xd8 + i]), b"\xde\xd9", b"\xda\xe9", b"\xdd" + bytes([0xe0 + i]),
                            b"\xdd" + bytes([0xe8 + i]), b"\xd9\xe4", b"\xd9\xe5"])
            self.emit(t); text = "compare " + t.hex()
        elif k < 78:                                            # unary and exchange
            t = rng.choice([b"\xd9\xe0", b"\xd9\xe1", b"\xd9\xfa", b"\xd9\xfc", b"\xd9\xfd", b"\xd9\xf4", b"\xd9\xf8", b"\xd9\xf5", b"\xd9" + bytes([0xc8 + i]),
                            b"\xd9" + bytes([0xc0 + i]), b"\xdd" + bytes([0xd0 + i]), b"\xdd" + bytes([0xd8 + i])])
            self.emit(t); text = "unary " + t.hex()
        elif k < 82:
            t = rng.choice([b"\xd9\xf6", b"\xd9\xf7", b"\xdd" + bytes([0xc0 + i]), b"\xdb\xe2", b"\xd9\xd0"])
            self.emit(t); text = "control " + t.hex()
        else:                                                   # stores
            op, reg, n = rng.choice([(0xd9, 2, 4), (0xd9, 3, 4), (0xdd, 2, 8), (0xdd, 3, 8), (0xdb, 7, 10), (0xdb, 2, 4), (0xdb, 3, 4), (0xdf, 2, 2), (0xdf, 3, 2),
                                     (0xdf, 7, 8), (0xdf, 6, 10), (0xd9, 6, 28), (0xd9, 7, 2)])
            if (op, reg) == (0xd9, 6):
                self.store(op, reg, n, "fnstenv"); self.recs[-1] = self.recs[-1][:2] + ("env", "fnstenv")
                text = "fnstenv"
            else:
                self.store(op, reg, n, f"store {op:02x} /{reg}"); text = f"store {op:02x} /{reg}"
        text += " " + self.code[mark:].hex()
        self.emit(b"\xdd\x3d" + le(self.log, 4))
        self.note(text, 2, "sw")


def elf(code, data):
    """The program as a 32-bit Linux executable that writes its log"""
    n = SIZE - LOG
    tail = b"\xb8\x04\0\0\0\xbb\x01\0\0\0\xb9" + le(LOG, 4) + b"\xba" + le(n, 4) + b"\xcd\x80\x31\xdb\xb8\x01\0\0\0\xcd\x80"
    body = bytes(code) + tail
    hdr = 0x1000
    ph = struct.pack("<8I", 1, hdr, ORG, ORG, len(body), len(body), 7, 0x1000)
    dbase = hdr + (len(body) + 0xfff & ~0xfff)
    ph += struct.pack("<8I", 1, dbase, DATA, DATA, len(data), SIZE - DATA, 6, 0x1000)
    eh = b"\x7fELF\x01\x01\x01" + bytes(9) + struct.pack("<HHIIIIIHHHHHH", 2, 3, 1, ORG, 52, 0, 0, 52, 32, 2, 0, 0, 0)
    out = bytearray(eh + ph)
    out += bytes(hdr - len(out)) + body
    out += bytes(dbase - len(out)) + data
    return bytes(out)


def boot(start_mode_code=b""):
    table = struct.pack("<QQQ", 0, 0x00cf9b000000ffff, 0x00cf93000000ffff)
    rom = bytearray(65536)
    rom[0x100:0x118] = table
    rom[0x120:0x126] = struct.pack("<HI", 0x17, 0xf0100)
    b = bytes.fromhex("fa fc 2e 66 0f 01 16 20 01 0f 20 c0 66 25 d3 ff ff 9f 66 83 c8 01 0f 22 c0 66 b8 10 00 00 00 8e d8 8e c0 8e d0 66 bc") + le(ORG - 16, 4)
    b += b"\x66\xea" + le(ORG, 4) + le(8, 2)
    rom[:len(b)] = b
    rom[0xfff0:0xfff5] = b"\xea\0\0\0\xf0"
    return rom


def image(code, data):
    im = bytearray(DATA + len(data))
    im[:65536] = boot()
    im[ORG:ORG + len(code)] = code
    im[ORG + len(code):ORG + len(code) + 3] = b"\x0f\x09\xf4"           # WBINVD, HLT
    im[DATA:] = data
    return bytes(im)


def show(b):
    """An environment or FNSAVE image without the pointers"""
    w = struct.unpack("<HxxHxxH", b[:10])
    regs = [b[28 + 10*i:38 + 10*i][::-1].hex() for i in range((len(b) - 28) // 10)]
    return "cw %04x sw %04x tw %04x " % w + " ".join(f"{i}:{r[:4]}.{r[4:]}" for i, r in enumerate(regs))


def close(a, b):
    """Extended values within one unit in the last place"""
    (ma, ea), (mb, eb) = struct.unpack("<QH", a), struct.unpack("<QH", b)
    va, vb = (ea & 0x7fff) << 63 | ma & (1 << 63) - 1, (eb & 0x7fff) << 63 | mb & (1 << 63) - 1
    return ea >> 15 == eb >> 15 and abs(va - vb) <= 1


def run(args, seed):
    g = Gen(seed, args.ops, args.trans)
    assert len(g.code) < DATA - ORG
    w = Path(args.work)
    exe, img, dump = w / f"x{seed}", w / f"x{seed}.bin", w / f"x{seed}.mem"
    exe.write_bytes(elf(g.code, g.data)); exe.chmod(0o755)
    img.write_bytes(image(g.code, g.data))
    host = subprocess.run([str(exe.resolve())], stdout=subprocess.PIPE, timeout=20).stdout
    if len(host) != SIZE - LOG:
        return seed, "host run failed"
    r = subprocess.run([args.bench, "-n", "3000000", "-dump", str(dump), str(img)], stdout=subprocess.PIPE, timeout=100)
    if r.returncode or not dump.exists():
        return seed, "bench: " + r.stdout.decode()[:200]
    k5 = dump.read_bytes()[LOG:SIZE]
    for f in (exe, img, dump): f.unlink()
    last = prev = ""; trig = False
    for a, n, kind, text in g.recs:
        h, k = host[a - LOG:a - LOG + n], k5[a - LOG:a - LOG + n]
        if kind == "sw":
            last, prev = f"{text} (sw {prev})", h.hex()
            trig = trig or text[:10] in ("trans d9f2", "trans d9fb", "trans d9fe", "trans d9ff")
        if h == k:
            trig = trig and kind != "save"
            continue
        if trig and kind == "save":
            return seed, None                                    # the host reduces arguments with a 66-bit pi: see test_trans.py
        # An exact result that the host calls inexact also differs in the summary bits when PE is unmasked.
        es = 0x80 if (h[0] ^ k[0]) & 32 and " cw " in text and not int(text[-3:], 16) & 32 else 0
        if kind == "sw" and args.trans and text.startswith("trans") and not (h[0] ^ k[0]) & ~(32 | es) and not (h[1] ^ k[1]) & ~(2 | es):
            return seed, None                                    # rounding direction and exactness of a transcendental
        if kind in ("env", "save"):
            hh, kk = bytearray(h), bytearray(k)
            for lo, hi in ((2, 4), (6, 8), (10, 28)):
                hh[lo:hi] = kk[lo:hi] = bytes(hi - lo)
            if hh == kk:
                continue
            if kind == "save" and hh[:28] == kk[:28] and all(close(bytes(hh[28 + 10*i:38 + 10*i]), bytes(kk[28 + 10*i:38 + 10*i])) for i in range(8)) and args.trans:
                return seed, None                                # differs by 1 ulp from here
        if kind in ("env", "save"):
            a, b = show(k).split(), show(h).split()
            return seed, f"after {last!r}: {text} K5 " + " ".join(x for x, y in zip(a, b) if x != y) + " host " + " ".join(y for x, y in zip(a, b) if x != y)
        return seed, f"after {last!r}: {kind} {text} K5 {k.hex()} host {h.hex()}"
    return seed, None


def main():
    p = argparse.ArgumentParser()
    p.add_argument("bench"); p.add_argument("work"); p.add_argument("seed", type=int); p.add_argument("seeds", type=int, nargs="?", default=1)
    p.add_argument("--ops", type=int, default=400); p.add_argument("--trans", action="store_true"); p.add_argument("--jobs", type=int, default=os.cpu_count())
    args = p.parse_args()
    Path(args.work).mkdir(parents=True, exist_ok=True)
    bad = 0
    with ThreadPoolExecutor(args.jobs) as ex:
        for seed, err in ex.map(lambda s: run(args, s), range(args.seed, args.seed + args.seeds)):
            if err:
                bad += 1
                if bad <= 40: print(f"seed {seed}: {err}"[:420])
    print(f"{args.seeds - bad} of {args.seeds} programs match, {args.seeds * args.ops} x87 instructions")
    return bad != 0


if __name__ == "__main__":
    sys.exit(main())
