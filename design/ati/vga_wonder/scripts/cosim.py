#!/usr/bin/env python3
"""The trace_rom stub machine with the video card replaced by the RTL.

I/O to 1CEh/1CFh, 3B0h-3DFh, 46E8h and 102h and memory A0000h-BFFFFh go to
the Verilated ati_vga_wonder (scripts/build_cosim.sh). The 93C46 is the
Python model, wired to the card's EEPROM pins. The stub's shadow of CPU
writes is kept: check_frames.py builds expected images from it.
"""
import argparse
import ctypes
import os

import trace_rom as t

HERE = os.path.dirname(os.path.abspath(__file__))


def load(path):
    lib = ctypes.CDLL(path)
    vp, ci = ctypes.c_void_p, ctypes.c_int
    lib.vgaw_new.restype = vp
    lib.vgaw_new.argtypes = [ci]
    for name, args, res in (("io_write", [ci, ci], None), ("io_read", [ci], ci),
                            ("mem_write", [ci, ci], None), ("mem_read", [ci], ci),
                            ("run", [ctypes.c_long], None), ("ee_pins", [], ci),
                            ("ee_do", [ci], None), ("polarity", [ci, ci], None),
                            ("frames", [], ctypes.c_longlong), ("frame_lines", [], ci),
                            ("frame_line", [ci, ctypes.POINTER(ctypes.c_uint32), ci], ci),
                            ("mouse", [ci] * 5, None), ("mouse_irqs", [ci], ci), ("clock", [], ci),
                            ("weave", [], None), ("field", [], ci)):
        fn = getattr(lib, "vgaw_" + name)
        fn.argtypes = [vp] + args
        fn.restype = res
    return lib


def routed(p):
    return (p in (0x1CE, 0x1CF, 0x46E8, 0x102) or 0x3B0 <= p <= 0x3DF
            or 0x238 <= p <= 0x23F)


class RtlCard(t.Card):
    def __init__(self, rom, args, lib_path):
        super().__init__(rom, args)
        self.lib = load(lib_path)
        self.h = self.lib.vgaw_new(self.mem_strap(args.mem))
        self.font = {}                 # plane-2 bytes the CPU wrote (char generator)
        self.mu.mem_unmap(0xA0000, 0x20000)
        self.mu.mmio_map(0xA0000, 0x20000, self.vram_read, None, self.vram_write, None)

    def vram_read(self, uc, off, size, _):
        return sum((self.lib.vgaw_mem_read(self.h, 0xA0000 + off + i) & 0xFF) << 8 * i
                   for i in range(size))

    def vram_write(self, uc, off, size, value, _):
        if self.reg.get((0x3C4, 2)) == 0x04:
            for i in range(size):
                self.font[off + i] = value >> 8 * i & 0xFF
        for i in range(size):
            self.lib.vgaw_mem_write(self.h, 0xA0000 + off + i, value >> 8 * i & 0xFF)

    def out(self, mu, port, size, value, u):
        for i in range(size):
            p, v = port + i, value >> 8 * i & 0xFF
            super().out(mu, p, 1, v, u)                  # shadow log
            if routed(p):
                self.lib.vgaw_io_write(self.h, p, v)
                if p == 0x1CF:
                    self.eeprom.write(self.lib.vgaw_ee_pins(self.h))
                    self.lib.vgaw_ee_do(self.h, self.eeprom.do)

    def inp(self, mu, port, size, u):
        if not routed(port):
            return super().inp(mu, port, size, u)
        if port in (0x3DA, 0x3BA):
            self.ff = 0                                  # keep the shadow flip-flop in step
        v = 0
        for i in range(size):
            r = self.lib.vgaw_io_read(self.h, port + i)
            v |= (0xFF if r < 0 else r) << 8 * i
        return v

    def mem_strap(self, kb):
        return int(kb == 512)

    def interlaced(self):
        return self.ati.get(0xB2, 0) & 1

    def frame(self):
        """Run five more vertical retraces (two settled fields); return the frame."""
        misc = self.port.get(0x3C2, 0)
        self.lib.vgaw_polarity(self.h, misc >> 6 & 1, misc >> 7 & 1)
        f0, budget = self.lib.vgaw_frames(self.h), 8_000_000
        while self.lib.vgaw_frames(self.h) < f0 + 5 and budget > 0:
            self.lib.vgaw_run(self.h, 50000)
            budget -= 50000
        if self.interlaced():                            # two fields
            self.lib.vgaw_weave(self.h)
        buf = (ctypes.c_uint32 * 2048)()
        out = []
        for i in range(self.lib.vgaw_frame_lines(self.h)):
            n = self.lib.vgaw_frame_line(self.h, i, buf, 2048)
            out.append(list(buf[:min(n, 2048)]))
        return out


def boot(rom, lib_path, word, mem=512):
    args = argparse.Namespace(fill=0, word=word, monitor="colour", mem=mem)
    card = RtlCard(rom, args, lib_path)
    return card.call(bytes([0x9A, 0x03, 0x00, 0x00, 0xC0])), card
