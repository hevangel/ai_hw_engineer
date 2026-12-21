#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4"]
# ///
"""Run an ATI DOS utility on an 8086 (unicorn) and record a bus trace.

usage: run_dos.py PROGRAM.COM OUT.trace [options]

The program's own instructions produce every I/O write to 3B0h-3BFh and
3D0h-3DFh and every memory write to A0000h-BFFFFh. They are recorded in the
trace format of tb/gs_tb.cpp. The harness supplies only a minimal PC: a PSP,
a BIOS data area, DOS console/exit services and a few BIOS services. It
never touches the card except where noted:

* `--boot color|mono` adds a prologue standing in for the system BIOS
  power-on mode set (IBM BIOS VIDEO_PARMS for mode 3 or mode 7).
* Status reads (3DAh/3BAh) and INT 1Ah come from a virtual clock. The
  vertical rate is `--refresh-hz`: the rate the real monitor runs at, which
  ATI's GSDEMO1 measures to tell emulation (50 Hz) from colour (60 Hz).
* `--key-dump N=NAME` records `FRAMES 2` and `DUMP NAME` when the program
  waits for its Nth key press. `--exit-dump NAME` dumps after exit.
"""
import argparse
import sys

from unicorn import (UC_ARCH_X86, UC_MODE_16, UC_HOOK_INTR, UC_HOOK_INSN,
                     UC_HOOK_MEM_WRITE, Uc, UcError)
from unicorn.x86_const import (UC_X86_INS_IN, UC_X86_INS_OUT, UC_X86_REG_AH,
                               UC_X86_REG_AL, UC_X86_REG_AX, UC_X86_REG_BX,
                               UC_X86_REG_CS, UC_X86_REG_CX, UC_X86_REG_DS,
                               UC_X86_REG_DX, UC_X86_REG_ES, UC_X86_REG_FLAGS,
                               UC_X86_REG_IP, UC_X86_REG_SP, UC_X86_REG_SS)

PSP_SEG = 0x1000
BIOS_80 = [0x71, 0x50, 0x5A, 0x0A, 0x1F, 0x06, 0x19, 0x1C, 0x02, 0x07, 0x06, 0x07, 0, 0, 0, 0]
BIOS_GFX = [0x38, 0x28, 0x2D, 0x0A, 0x7F, 0x06, 0x64, 0x70, 0x02, 0x01, 0x06, 0x07, 0, 0, 0, 0]
BIOS_MONO = [0x61, 0x50, 0x52, 0x0F, 0x19, 0x06, 0x19, 0x19, 0x02, 0x0D, 0x0B, 0x0C, 0, 0, 0, 0]


class Stop(Exception):
    pass


class Dos:
    def __init__(self, args):
        self.args = args
        self.trace = [f"# run_dos {args.program} {' '.join(args.cmdline)}"]
        self.console = []
        self.keys = 0
        self.key_dump = dict((int(k), v) for k, v in (s.split("=", 1) for s in args.key_dump))
        self.time_us = 0.0
        self.mu = Uc(UC_ARCH_X86, UC_MODE_16)
        self.mu.mem_map(0, 0x100000)
        self.mono = args.boot == "mono"

    # -- trace ------------------------------------------------------------
    def emit(self, *words):
        self.trace.append(" ".join(words))

    def card_port(self, port):
        return 0x3B0 <= port <= 0x3BF or 0x3D0 <= port <= 0x3DF

    def boot(self):
        a = self.args
        self.emit("RESET", "1" if self.mono else "0", "1" if a.mono_monitor else "0")
        base = 0x3B4 if self.mono else 0x3D4
        table = BIOS_MONO if self.mono else BIOS_80
        self.emit("IOW", f"{base + 4:03x}", "01" if self.mono else "29")
        for i, v in enumerate(table):
            self.emit("IOW", f"{base:03x}", f"{i:02x}")
            self.emit("IOW", f"{base + 1:03x}", f"{v:02x}")
        if not self.mono:
            self.emit("IOW", "3d9", "30")
        self.emit("IOW", f"{base + 4:03x}", "29" if self.mono else "2d")
        bda = 0x400
        mu = self.mu
        mu.mem_write(bda + 0x10, (0x30 if self.mono else 0x20).to_bytes(2, "little"))
        mu.mem_write(bda + 0x49, bytes([7 if self.mono else 3]))
        mu.mem_write(bda + 0x4A, (80).to_bytes(2, "little"))
        mu.mem_write(bda + 0x63, (base).to_bytes(2, "little"))
        mu.mem_write(bda + 0x65, bytes([0x29 if self.mono else 0x2D]))
        mu.mem_write(bda + 0x84, bytes([24]))
        mu.mem_write(bda + 0x4C, (0x1000).to_bytes(2, "little"))
        mu.mem_write(bda + 0x60, (0x0B0C if self.mono else 0x0607).to_bytes(2, "little"))
        mu.mem_write(0xFFFFE, bytes([0xFF]))       # PC model byte

    # -- virtual clock ----------------------------------------------------
    def status(self, port):
        period = 1e6 / self.args.refresh_hz
        phase = self.time_us % period
        vsync = phase < period * 16 / 262
        hblank = (self.time_us % 63.5) < 12
        self.time_us += self.args.io_us
        if port == 0x3DA:
            return 0xF4 | (0x08 if vsync else 0) | (0x01 if (vsync or hblank) else 0)
        return (0x00 if vsync else 0x80) | (0x01 if hblank else 0)

    def ticks(self):
        return int(self.time_us * 18.2065 / 1e6)

    # -- hooks --------------------------------------------------------------
    def on_out(self, mu, port, size, value, _):
        for i in range(size):
            p, v = port + i, (value >> (8 * i)) & 0xFF
            if self.card_port(p):
                self.emit("IOW", f"{p:03x}", f"{v:02x}")

    def on_in(self, mu, port, size, _):
        if port in (0x3DA, 0x3BA):
            return self.status(port)
        return 0xFF if size == 1 else 0xFFFF

    def on_write(self, mu, access, addr, size, value, _):
        for i in range(size):
            a = addr + i
            if 0xA0000 <= a <= 0xBFFFF:
                self.emit("MW", f"{a:05x}", f"{(value >> (8 * i)) & 0xFF:02x}")

    def key(self):
        self.keys += 1
        name = self.key_dump.get(self.keys)
        if name:
            self.emit("FRAMES", "2")
            self.emit("DUMP", name)
        if self.keys > self.args.max_keys:
            raise Stop("too many key reads")
        return 0x0D

    def reg(self, r, v=None):
        if v is None:
            return self.mu.reg_read(r)
        self.mu.reg_write(r, v & 0xFFFF)

    def set_al(self, v):
        self.reg(UC_X86_REG_AX, (self.reg(UC_X86_REG_AX) & 0xFF00) | (v & 0xFF))

    def carry(self, on):
        f = self.reg(UC_X86_REG_FLAGS)
        self.reg(UC_X86_REG_FLAGS, (f | 1) if on else (f & ~1))

    def on_int(self, mu, intno, _):
        ah = self.reg(UC_X86_REG_AH)
        if intno == 0x20:
            raise Stop("int 20h")
        if intno == 0x21:
            if ah in (0x02, 0x06) and not (ah == 0x06 and self.reg(UC_X86_REG_DX) & 0xFF == 0xFF):
                self.console.append(chr(self.reg(UC_X86_REG_DX) & 0xFF))
            elif ah == 0x06:
                self.set_al(self.key())
            elif ah in (0x01, 0x07, 0x08):
                self.set_al(self.key())
            elif ah == 0x09:
                addr = (self.reg(UC_X86_REG_DS) << 4) + self.reg(UC_X86_REG_DX)
                s = bytes(mu.mem_read(addr, 512)).split(b"$")[0]
                self.console.append(s.decode("latin-1"))
            elif ah == 0x0B:
                self.set_al(0x00)
            elif ah == 0x30:
                self.reg(UC_X86_REG_AX, 0x0303)
            elif ah == 0x35:
                n = self.reg(UC_X86_REG_AL) & 0xFF
                vec = bytes(mu.mem_read(n * 4, 4))
                self.reg(UC_X86_REG_BX, int.from_bytes(vec[:2], "little"))
                self.reg(UC_X86_REG_ES, int.from_bytes(vec[2:], "little"))
            elif ah == 0x25:
                n = self.reg(UC_X86_REG_AL) & 0xFF
                mu.mem_write(n * 4, self.reg(UC_X86_REG_DX).to_bytes(2, "little")
                             + self.reg(UC_X86_REG_DS).to_bytes(2, "little"))
            elif ah == 0x0F:
                self.set_al(0xFF)        # FCB open: no file (c132.1 / C132.TRP)
            elif ah in (0x10, 0x1A):
                self.set_al(0x00)
            elif ah == 0x4A:
                self.carry(False)
            elif ah == 0x40:
                addr = (self.reg(UC_X86_REG_DS) << 4) + self.reg(UC_X86_REG_DX)
                n = self.reg(UC_X86_REG_CX)
                self.console.append(bytes(mu.mem_read(addr, n)).decode("latin-1"))
                self.reg(UC_X86_REG_AX, n)
                self.carry(False)
            elif ah in (0x4C, 0x31, 0x00):
                raise Stop(f"int 21h AH={ah:02X}")
            else:
                raise Stop(f"unsupported int 21h AH={ah:02X}")
        elif intno == 0x16:
            if ah in (0x00, 0x10):
                self.reg(UC_X86_REG_AX, self.key())
            elif ah in (0x01, 0x11):
                f = self.reg(UC_X86_REG_FLAGS)
                self.reg(UC_X86_REG_FLAGS, f | 0x40)    # ZF: no key waiting
            else:
                raise Stop(f"unsupported int 16h AH={ah:02X}")
        elif intno == 0x10:
            self.int10(ah)
        elif intno == 0x1A and ah == 0x00:
            t = self.ticks()
            self.reg(UC_X86_REG_CX, t >> 16)
            self.reg(UC_X86_REG_DX, t & 0xFFFF)
            self.set_al(0)
            self.time_us += 50
        else:
            raise Stop(f"unsupported int {intno:02X}h AH={ah:02X}")

    # -- system BIOS INT 10h stand-in ------------------------------------
    # Not ATI code: the minimum of the IBM PC BIOS video services that the
    # ATI utilities call, doing the port and memory writes the IBM BIOS
    # listing does. Mode set supports BIOS modes 3, 4, 6 and 7.
    MODE_REG = {3: 0x29, 4: 0x2A, 6: 0x1E, 7: 0x29}

    def bda(self, off, size=1, value=None):
        if value is None:
            return int.from_bytes(self.mu.mem_read(0x400 + off, size), "little")
        self.mu.mem_write(0x400 + off, (value & ((1 << (8 * size)) - 1)).to_bytes(size, "little"))

    def crtc_write(self, reg, val):
        port = self.bda(0x63, 2)
        self.emit("IOW", f"{port:03x}", f"{reg:02x}")
        self.emit("IOW", f"{port + 1:03x}", f"{val & 0xFF:02x}")

    def vmem_write(self, addr, val):
        self.mu.mem_write(addr, bytes([val & 0xFF]))
        self.emit("MW", f"{addr:05x}", f"{val & 0xFF:02x}")

    def regen(self):
        return 0xB0000 if self.bda(0x63, 2) == 0x3B4 else 0xB8000

    def cursor_offset(self, page):
        pos = self.bda(0x50 + 2 * page, 2)
        cols = self.bda(0x4A, 2)
        return page * self.bda(0x4C, 2) + 2 * ((pos >> 8) * cols + (pos & 0xFF))

    def int10(self, ah):
        al = self.reg(UC_X86_REG_AL) & 0xFF
        bh = self.reg(UC_X86_REG_BX) >> 8
        cx, dx = self.reg(UC_X86_REG_CX), self.reg(UC_X86_REG_DX)
        if ah == 0x00:
            mode = al & 0x7F
            if mode not in self.MODE_REG:
                raise Stop(f"unsupported BIOS mode {mode}")
            mono = mode == 7
            base = 0x3B4 if mono else 0x3D4
            table = {3: BIOS_80, 7: BIOS_MONO}.get(mode, BIOS_GFX)
            self.bda(0x63, 2, base)
            self.emit("IOW", f"{base + 4:03x}", f"{self.MODE_REG[mode] & 0xF7:02x}")
            for i, v in enumerate(table):
                self.crtc_write(i, v)
            mem = 0xB0000 if mono else 0xB8000
            fill = (0x20, 0x07) if mode in (3, 7) else (0, 0)
            size = 0x1000 if mono else 0x4000
            for i in range(0, size, 2):
                self.vmem_write(mem + i, fill[0])
                self.vmem_write(mem + i + 1, fill[1])
            self.emit("IOW", f"{base + 4:03x}", f"{self.MODE_REG[mode]:02x}")
            pal = 0x3F if mode == 6 else 0x30
            if not mono:
                self.emit("IOW", "3d9", f"{pal:02x}")
            self.bda(0x49, 1, mode)
            self.bda(0x4A, 2, 40 if mode == 4 else 80)
            self.bda(0x4C, 2, 0x1000 if mode in (3, 7) else 0x4000)
            self.bda(0x4E, 2, 0)
            for pg in range(8):
                self.bda(0x50 + 2 * pg, 2, 0)
            self.bda(0x60, 2, 0x0B0C if mono else 0x0607)
            self.bda(0x62, 1, 0)
            self.bda(0x65, 1, self.MODE_REG[mode])
            self.bda(0x66, 1, pal)
        elif ah == 0x01:
            self.bda(0x60, 2, cx)
            self.crtc_write(10, cx >> 8)
            self.crtc_write(11, cx & 0xFF)
        elif ah == 0x02:
            self.bda(0x50 + 2 * (bh & 7), 2, dx)
            if (bh & 7) == self.bda(0x62):
                addr = self.cursor_offset(bh & 7) // 2
                self.crtc_write(14, addr >> 8)
                self.crtc_write(15, addr)
        elif ah == 0x03:
            self.reg(UC_X86_REG_DX, self.bda(0x50 + 2 * (bh & 7), 2))
            self.reg(UC_X86_REG_CX, self.bda(0x60, 2))
        elif ah == 0x05:
            self.bda(0x62, 1, al & 7)
            start = (al & 7) * self.bda(0x4C, 2)
            self.bda(0x4E, 2, start)
            self.crtc_write(12, (start // 2) >> 8)
            self.crtc_write(13, start // 2)
            addr = self.cursor_offset(al & 7) // 2
            self.crtc_write(14, addr >> 8)
            self.crtc_write(15, addr)
        elif ah in (0x06, 0x07):
            if al != 0:
                raise Stop("BIOS scroll by lines is not needed by the ATI utilities")
            cols = self.bda(0x4A, 2)
            mem = self.regen() + self.bda(0x4E, 2)
            for row in range(cx >> 8, (dx >> 8) + 1):
                for col in range(cx & 0xFF, (dx & 0xFF) + 1):
                    off = 2 * (row * cols + col)
                    self.vmem_write(mem + off, 0x20)
                    self.vmem_write(mem + off + 1, bh)
        elif ah == 0x0F:
            self.reg(UC_X86_REG_AX, (self.bda(0x4A, 2) << 8) | self.bda(0x49))
            self.reg(UC_X86_REG_BX, (self.bda(0x62) << 8) | (self.reg(UC_X86_REG_BX) & 0xFF))
        elif ah in (0x12, 0x1A):
            pass        # no EGA/VGA BIOS: registers unchanged
        else:
            raise Stop(f"unsupported int 10h AH={ah:02X}")

    def run(self):
        mu = self.mu
        self.boot()
        prog = open(self.args.program, "rb").read()
        base = PSP_SEG << 4
        mu.mem_write(base, b"\xCD\x20")                       # PSP:0000 int 20h
        tail = (" " + " ".join(self.args.cmdline)).encode() if self.args.cmdline else b""
        mu.mem_write(base + 0x80, bytes([len(tail)]) + tail + b"\r")
        mu.mem_write(base + 2, (0xA000).to_bytes(2, "little"))  # top of memory
        mu.mem_write(base + 0x100, prog)
        for r in (UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS):
            mu.reg_write(r, PSP_SEG)
        mu.reg_write(UC_X86_REG_SP, 0xFFFE)
        mu.mem_write(base + 0xFFFE, b"\x00\x00")               # RET -> PSP:0000
        mu.hook_add(UC_HOOK_INSN, self.on_out, None, 1, 0, UC_X86_INS_OUT)
        mu.hook_add(UC_HOOK_INSN, self.on_in, None, 1, 0, UC_X86_INS_IN)
        mu.hook_add(UC_HOOK_MEM_WRITE, self.on_write, None, 0xA0000, 0xBFFFF)
        mu.hook_add(UC_HOOK_INTR, self.on_int)
        reason = "instruction limit"
        try:
            mu.emu_start(base + 0x100, 0xFFFFF, count=self.args.max_insns)
        except Stop as e:
            reason = str(e)
        except UcError as e:
            cs, ip = self.reg(UC_X86_REG_CS), self.reg(UC_X86_REG_IP)
            reason = f"cpu error {e} at {cs:04X}:{ip:04X}"
        if self.args.exit_dump:
            self.emit("FRAMES", "2")
            self.emit("DUMP", self.args.exit_dump)
        return reason


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("program")
    ap.add_argument("out")
    ap.add_argument("cmdline", nargs="*")
    ap.add_argument("--boot", choices=("color", "mono"), default="color")
    ap.add_argument("--mono-monitor", action="store_true")
    ap.add_argument("--refresh-hz", type=float, default=60.0)
    ap.add_argument("--io-us", type=float, default=10.0)
    ap.add_argument("--key-dump", action="append", default=[])
    ap.add_argument("--exit-dump")
    ap.add_argument("--max-keys", type=int, default=8)
    ap.add_argument("--max-insns", type=int, default=200_000_000)
    ap.add_argument("--expect-exit", default="int 20h|int 21h AH=4C|int 21h AH=00")
    args = ap.parse_args()
    dos = Dos(args)
    reason = dos.run()
    with open(args.out, "w") as f:
        f.write("\n".join(dos.trace) + "\n")
    text = "".join(dos.console).replace("\r", "")
    print(f"{args.program}: stopped by {reason}; {len(dos.trace)} trace lines; {dos.keys} key reads")
    print("console: " + text.strip().replace("\n", " | ")[:300])
    if reason not in args.expect_exit.split("|"):
        sys.exit(f"FAIL: unexpected stop: {reason}")


if __name__ == "__main__":
    main()
