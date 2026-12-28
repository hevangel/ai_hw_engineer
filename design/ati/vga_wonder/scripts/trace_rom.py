#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Run the VGA Wonder V3-1.02 BIOS on an 8086 and record ATI register use per mode.

usage: trace_rom.py ROM.bin [--mem 256|512] [--fill HHHH] [--word A=V] [--monitor colour|mono|none] MODE_HEX ...

Each mode runs on a fresh machine: option-ROM init, then INT 10h AH=00.
The card is a register shadow, not a model: indexed registers read back what
was written; 3DA/3BA retrace bits toggle; the configuration EEPROM is a
93C46 read model (--fill, --word); index BBh bit 5 returns the memory size. 3C2h bit 4 is a model of the DAC sense
comparator for the analog --monitor (ASSUMPTION, taken from design/ibm_vga V21).
Output per mode: status, the last value written to each 1CEh index, and the
standard registers that set the geometry.
"""
import argparse

from unicorn import UC_ARCH_X86, UC_MODE_16, UC_HOOK_INSN, UC_HOOK_INTR, Uc, UcError
from unicorn.x86_const import (UC_X86_INS_IN, UC_X86_INS_OUT, UC_X86_REG_AX, UC_X86_REG_CS,
                               UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_FLAGS,
                               UC_X86_REG_IP, UC_X86_REG_SP, UC_X86_REG_SS)

INDEXED = (0x1CE, 0x3C4, 0x3CE, 0x3D4, 0x3B4)


class Eeprom:
    """93C46, 64 x 16, on 1CEh index B3h (CS bit 3, SK bit 1, DI bit 0);
    DO is index B7h bit 3. Pin mapping per 86Box vid_ati18800.c. READ only;
    write and erase commands are accepted and ignored."""

    def __init__(self, words):
        self.words, self.sk, self.shift, self.out, self.do, self.reads = words, 0, [], [], 1, []

    def write(self, v):
        cs, sk, di = v >> 3 & 1, v >> 1 & 1, v & 1
        if not cs:
            self.shift, self.out, self.do = [], [], 1
        elif sk and not self.sk:
            if self.out:
                self.do = self.out.pop(0)
            elif self.shift or di:                       # wait for the start bit
                self.shift.append(di)
                if len(self.shift) == 9:                 # 1, opcode 2, address 6
                    op = self.shift[1] << 1 | self.shift[2]
                    addr = int("".join(map(str, self.shift[3:])), 2)
                    if op == 0b10:
                        self.reads.append(addr)
                        self.out = [(self.words[addr] >> k) & 1 for k in range(15, -1, -1)]
                        self.do = 0                      # dummy bit
                    self.shift = []
        self.sk = sk


class Card:
    def __init__(self, rom, args):
        self.a, self.idx, self.reg, self.port = args, {}, {}, {}
        self.ati, self.ff, self.t = {}, 0, 0
        words = [args.fill] * 64
        for kv in args.word:
            k, v = kv.split("=")
            words[int(k, 16)] = int(v, 16)
        self.eeprom = Eeprom(words)
        self.dac, self.dac_i = [[0, 0, 0] for _ in range(256)], 0
        mu = self.mu = Uc(UC_ARCH_X86, UC_MODE_16)
        mu.mem_map(0, 0x100000)
        mu.mem_write(0xC0000, rom)
        mu.mem_write(0xF0000, b"\xcf" * 0xFFF0)       # motherboard BIOS stub: IRET
        mu.mem_write(0xFFFFE, b"\xfc")
        mu.mem_write(0x7E00, b"\xcf")
        mu.mem_write(0, (0x7E00).to_bytes(4, "little") * 256)
        for off, val in ((0x10, 0x20), (0x49, 3), (0x4A, 80), (0x63, 0x3D4), (0x87, 0x60)):
            mu.mem_write(0x400 + off, val.to_bytes(2, "little"))
        mu.hook_add(UC_HOOK_INSN, self.inp, None, 1, 0, UC_X86_INS_IN)
        mu.hook_add(UC_HOOK_INSN, self.out, None, 1, 0, UC_X86_INS_OUT)
        mu.hook_add(UC_HOOK_INTR, self.intr)

    def out(self, mu, port, size, value, _):
        for i in range(size):
            p, v = port + i, (value >> (8 * i)) & 0xFF
            if self.absent(p):
                continue
            if p in INDEXED:
                self.idx[p] = v
            elif p - 1 in INDEXED:
                self.reg[(p - 1, self.idx.get(p - 1, 0))] = v
                if p == 0x1CF:
                    self.ati[self.idx.get(0x1CE, 0)] = v
                    if self.idx.get(0x1CE, 0) == 0xB3:
                        self.eeprom.write(v)
            elif p == 0x3C0:
                if self.ff:
                    self.reg[(0x3C0, self.idx.get(0x3C0, 0) & 0x1F)] = v
                else:
                    self.idx[0x3C0] = v
                self.ff ^= 1
            elif p == 0x3C8:
                self.dac_i = v * 3
            elif p == 0x3C9:
                self.dac[self.dac_i // 3 % 256][self.dac_i % 3] = v & 0x3F
                self.dac_i += 1
            else:
                self.port[p] = v

    def absent(self, p):
        """VGA decodes 3Bx or 3Dx by Misc Output bit 0; the other range is free.
        The ROM moves itself away to probe for a second adapter."""
        colour = self.port.get(0x3C2, 0) & 1
        return (0x3B0 <= p <= 0x3BF and colour) or (0x3D0 <= p <= 0x3DF and not colour)

    def inp(self, mu, port, size, _):
        self.t += 1
        if self.absent(port):
            return 0xFF
        if port in (0x3DA, 0x3BA):
            self.ff = 0
            return (0x09 if self.t % 64 < 8 else 0) | (0x01 if self.t % 64 < 16 else 0)
        if port == 0x3C2:
            return (0x80 if self.t % 64 < 8 else 0) | 0x60 | (self.sense() << 4)
        if port == 0x3CC:
            return self.port.get(0x3C2, 0)
        if port == 0x1CF:
            i = self.idx.get(0x1CE, 0)
            v = self.reg.get((0x1CE, i), 0)
            if i == 0xB7:
                v = (v & ~0x08) | (0x08 if self.eeprom.do else 0)
            if i == 0xBB:
                v = (v & ~0x20) | (0x20 if self.a.mem == 512 else 0)
            return v
        if port - 1 in INDEXED:
            return self.reg.get((port - 1, self.idx.get(port - 1, 0)), 0)
        if port == 0x3C1:
            return self.reg.get((0x3C0, self.idx.get(0x3C0, 0) & 0x1F), 0)
        return self.port.get(port, 0)

    def sense(self):
        """1 when every DAC output of entry 0 is below the reference (ibm_vga
        spec V21: code 26 with a loaded output; an open output doubles it)."""
        load = {"colour": (1, 1, 1), "mono": (0, 1, 0), "none": (0, 0, 0)}[self.a.monitor]
        return int(all(c * (1 if on else 2) < 26 for c, on in zip(self.dac[0], load)))

    def intr(self, mu, n, _):
        if n == 0x11:
            mu.reg_write(UC_X86_REG_AX, 0x0021)
            return
        ip, cs = mu.reg_read(UC_X86_REG_IP), mu.reg_read(UC_X86_REG_CS)
        fl = mu.reg_read(UC_X86_REG_FLAGS)
        sp = (mu.reg_read(UC_X86_REG_SP) - 6) & 0xFFFF
        ss = mu.reg_read(UC_X86_REG_SS)
        mu.mem_write((ss << 4) + sp, ip.to_bytes(2, "little") + cs.to_bytes(2, "little")
                     + fl.to_bytes(2, "little"))
        mu.reg_write(UC_X86_REG_SP, sp)
        vec = int.from_bytes(mu.mem_read(n * 4, 4), "little")
        mu.reg_write(UC_X86_REG_CS, vec >> 16)
        mu.reg_write(UC_X86_REG_IP, vec & 0xFFFF)

    def call(self, code, seg=0, off=0x7D00):
        mu = self.mu
        mu.mem_write((seg << 4) + off, code + b"\xf4")
        for r, v in ((UC_X86_REG_CS, seg), (UC_X86_REG_SS, 0), (UC_X86_REG_SP, 0x7000),
                     (UC_X86_REG_DS, 0x40), (UC_X86_REG_ES, 0)):
            mu.reg_write(r, v)
        start = (seg << 4) + off
        end = start + len(code)
        try:
            mu.emu_start(start, end, count=20_000_000)
        except UcError as e:
            return f"cpu error {e}"
        at = (mu.reg_read(UC_X86_REG_CS) << 4) + mu.reg_read(UC_X86_REG_IP)
        return "ok" if at == end else "instruction limit"


def run_mode(rom, mode, **kw):
    """Init + mode set on a fresh card; returns (status, Card)."""
    args = argparse.Namespace(**dict(dict(fill=0, word=[], monitor="colour", mem=512), **kw))
    card = Card(rom, args)
    why = card.call(bytes([0x9A, 0x03, 0x00, 0x00, 0xC0]))
    if why == "ok":
        why = card.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
    return why, card


def vertical(card):
    """CRTC vertical display end + 1 (9-10 bits, overflow register 07h)."""
    r = card.reg
    lo, ov = r.get((0x3D4, 0x12), 0), r.get((0x3D4, 0x07), 0)
    return (lo | (ov >> 1 & 1) << 8 | (ov >> 6 & 1) << 9) + 1


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("rom")
    ap.add_argument("modes", nargs="+")
    ap.add_argument("--mem", type=int, choices=(256, 512), default=512)
    ap.add_argument("--fill", type=lambda x: int(x, 16), default=0xFFFF, help="EEPROM fill word")
    ap.add_argument("--word", action="append", default=[], help="EEPROM ADDR=VALUE, hex")
    ap.add_argument("--monitor", choices=("colour", "mono", "none"), default="colour",
                    help="analog monitor load seen by the sense comparator")
    args = ap.parse_args()
    rom = open(args.rom, "rb").read()
    for m in args.modes:
        card = Card(rom, args)
        why = card.call(bytes([0x9A, 0x03, 0x00, 0x00, 0xC0]))
        if why == "ok":
            why = card.call(bytes([0xB8, int(m, 16), 0x00, 0xCD, 0x10]))
        r = card.reg
        bios = card.mu.mem_read(0x449, 1)[0]
        print(f"mode {m:>2}: {why}; BDA mode {bios:02X}; misc {card.port.get(0x3C2, 0):02X} "
              f"hde {r.get((0x3D4, 1), 0):02X} vde {r.get((0x3D4, 0x12), 0):02X} "
              f"ofs {r.get((0x3D4, 0x13), 0):02X} seq1 {r.get((0x3C4, 1), 0):02X} "
              f"gc5 {r.get((0x3CE, 5), 0):02X} | ATI "
              + " ".join(f"{k:02X}={v:02X}" for k, v in sorted(card.ati.items()))
              + " | EEPROM reads " + ",".join(f"{a:02X}" for a in sorted(set(card.eeprom.reads))))


if __name__ == "__main__":
    main()
