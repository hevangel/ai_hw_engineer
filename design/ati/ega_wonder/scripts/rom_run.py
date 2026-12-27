#!/usr/bin/env python3
# /// script
# dependencies = ["unicorn==2.1.4", "capstone==5.0.6"]
# ///
"""Run the ATI EGA Wonder v4.03 video BIOS on an 8086 (unicorn) and log port writes.

usage: rom_run.py ROM.bin [--dips HEX] [--mode N ...] [--com PROG.COM [--arg A ...]]
                  [--then PROG.COM[,ARG...] ...]
                  [--trap] [--keys STR] [--ro IDX=VAL ...] [--verbose] [--max N]

The PC is a stub: no motherboard BIOS (F000 segment is all IRET), and DOS
services INT 20h/21h, keyboard INT 16h and timer INT 1Ah are answered in
Python. INT 10h and the NMI go through the interrupt table the ROM installs.

Card stub (not a card model):
* Indexed registers (3C4, 3CE, 3D4, 3B4, ATI 2C8h) read back what was written.
  3C0 uses the attribute flip-flop; a write to 3C1 is taken as a 3C0 write,
  because ROM v4.03 writes attribute index and data with one OUT 3C0h,AX
  (ASSUMPTION: 3C1h aliases 3C0h for writes). 3DA/3BA toggle retrace bits.
* 3C2h bit 4 returns the DIP switch selected by the last 3C2h write bits 2-3
  (IBM EGA convention); bit set = switch OFF. --dips 9 boots BIOS mode 3 on an
  enhanced colour display. 3DA/3BA retrace bits and INT 1Ah run on one
  virtual clock (--io-us per IN, --refresh-hz frame rate). --ro holds an ATI index at a fixed read value.
* The video ROM is mapped read-only: CPU writes to it are ignored, as on the
  bus (BIOS mode 6 clears B800:0000-FFFF, which reaches C0000h-C7FFFh).
* --sw8 sets 3C2h input bit 3 (ON = 0 = enhanced features, A15).
* --monitor sets 3C2h input bits 0-2, which the ROM copies to ATI 0Bh bits
  5-7 (5A4A) and which this bench takes to be DIP switches 5-7 (A10).
* --card full runs the whole card in RTL (src/ati_ega_wonder.sv: gate
  array, the IBM EGA model, the ATI ROM), built by scripts/build_cosim.sh.
  All I/O to 200h-3FFh and all memory accesses to A0000h-BFFFFh go to it;
  reads of those come from it (3DAh retrace from the real CRTC timing).
  Card time: one clock = one 16.257 MHz dot; every I/O access costs --io-us
  of card time and INT 1Ah counts card time. --frame-out writes a frame.
  The CPU still executes the ROM from its own copy; ROM reads through the
  card are not exercised.
* --card rtl replaces the Python ATI stub with the Verilated RTL
  (src/ati_egaw_gate.sv, built by scripts/build_cosim.sh). Every I/O byte is
  sent to it; it answers 2C8h/2C9h reads, decides which writes are trapped
  (ega_wr_block) and drives NMI, delivered on its rising edge. --trap and
  --trap-rule are then ignored: trapping is the RTL's own behaviour. The
  EGA registers stay in the Python shadow model.
* --trap adds a SoftSense trap stub. With --trap-rule cs (default) each byte
  that program code (CS != C000h) writes to 3B0h-3BFh or 3D0h-3DFh is trapped.
  With --trap-rule hw the decision uses card state only: trap while ATI 00h
  bit 3 is set and ATI 01h bit 2 is clear (ASSUMPTION A8); a trap taken while
  CS = C000h is also logged as SPURIOUS. A trapped byte is not passed to the
  shadow registers; it
  is stored as (value, port code) in the ATI FIFO at indices 20h+2n / 21h+2n,
  2Ch is set to entries-1, and an NMI is delivered after the instruction.
  Port code = 10h | port[3:0]. A write to a 6845 index port (code 10h-17h,
  even) also latches the value into index 08h. Writing ATI 01h with bit 0 = 0
  after bit 0 = 1 empties the FIFO (2Ch = 07h). Reading ATI 2Eh returns the
  last value written to 01h, and reading 0Ah returns 03h (ASSUMPTION A9). All of this is ASSUMPTION
  derived from how ROM v4.03 reads those indices (spec 5.8); it is not taken
  from an ATI or gate-array document.

Output: one line per event: PHASE KIND PORT VALUE CS:IP, where PHASE is init,
boot, mode N, prog (first program) or progN (later --then programs), and KIND is OUT, IDX, DAT, ATTR_IDX, ATTR, TRAP or NMI.
"""
import argparse
import ctypes
import os
import sys

from unicorn import (UC_ARCH_X86, UC_MODE_16, UC_HOOK_CODE, UC_HOOK_INSN,
                     UC_HOOK_INTR, UC_HOOK_MEM_WRITE_PROT, UC_PROT_EXEC,
                     UC_PROT_READ, Uc, UcError)
from unicorn.x86_const import (UC_X86_INS_IN, UC_X86_INS_OUT, UC_X86_REG_AX,
                               UC_X86_REG_BX, UC_X86_REG_CS, UC_X86_REG_CX,
                               UC_X86_REG_DS, UC_X86_REG_DX, UC_X86_REG_ES,
                               UC_X86_REG_FLAGS, UC_X86_REG_IP, UC_X86_REG_SP,
                               UC_X86_REG_SS)

ATI = 0x2C8
DOT_MHZ = 16.257    # full card: one clock = one dot of the 16 MHz EGA clock (48.771 / 3)
INDEXED = (0x3C4, 0x3CE, 0x3D4, 0x3B4, ATI)
PSP = 0x1000
IRET_STUB = 0x7E00


class Stop(Exception):
    pass


class Bench:
    def __init__(self, a):
        self.a = a
        mu = self.mu = Uc(UC_ARCH_X86, UC_MODE_16)
        rom = open(a.rom, "rb").read()
        self.rom_end = 0xC0000 + len(rom)
        self.sw58 = (int(a.monitor, 16) & 7) | (8 if a.sw8 == "off" else 0)
        self.card = None
        if a.card == "full":
            mu.mem_map(0, 0xA0000)
            self.open_card(a)
            mu.mmio_map(0xA0000, 0x20000, self.vram_read, None, self.vram_write, None)
        else:
            mu.mem_map(0, 0xC0000)
        mu.mem_map(0xC0000, len(rom), UC_PROT_READ | UC_PROT_EXEC)   # ROM: writes ignored
        mu.mem_map(self.rom_end, 0x100000 - self.rom_end)
        mu.mem_write(0xC0000, rom)
        self.rom_writes = 0
        mu.hook_add(UC_HOOK_MEM_WRITE_PROT, self.on_rom_write)
        mu.mem_write(0xF0000, b"\xcf" * 0xFFF0)          # motherboard BIOS: IRET
        mu.mem_write(0xFFFFE, b"\xfc")                     # PC/AT model byte
        mu.mem_write(IRET_STUB, b"\xcf")
        mu.mem_write(0, IRET_STUB.to_bytes(4, "little") * 256)
        for off, b in ((0x10, [0x20, 0]), (0x49, [3]), (0x4A, [80, 0]),
                       (0x63, [0xD4, 0x03]), (0x87, [0x60]),
                       (0x88, [int(a.dips, 16) & 0xF])):
            mu.mem_write(0x400 + off, bytes(b))
        self.log = []
        self.phase = "init"
        self.idx = {p: 0 for p in INDEXED}
        self.vals = {}
        self.ro = {int(k, 16): int(v, 16) for k, v in (x.split("=") for x in a.ro)}
        self.out_shadow = {}
        self.attr_ff = 0
        self.attr_idx = 0
        self.t = 0
        self.us = 0.0
        self.fifo = []
        self.vals[(ATI, 0x2C)] = 0x07
        self.nmi_pending = False
        self.last01 = 0
        self.rtl = None
        if a.card == "rtl":
            lib = ctypes.CDLL(a.rtl_lib)
            lib.egaw_new.restype = ctypes.c_void_p
            for f in ("egaw_write", "egaw_read", "egaw_nmi"):
                getattr(lib, f).argtypes = [ctypes.c_void_p] + [ctypes.c_int] * (
                    2 if f == "egaw_write" else 1 if f == "egaw_read" else 0)
            self.lib = lib
            self.rtl = lib.egaw_new(0)
            self.rtl_nmi = 0
        self.keys = list(a.keys.encode().decode("unicode_escape").encode("latin-1"))
        self.console = []
        mu.hook_add(UC_HOOK_INSN, self.on_in, None, 1, 0, UC_X86_INS_IN)
        mu.hook_add(UC_HOOK_INSN, self.on_out, None, 1, 0, UC_X86_INS_OUT)
        mu.hook_add(UC_HOOK_INTR, self.on_int)
        if a.verbose:
            from capstone import CS_ARCH_X86, CS_MODE_16, Cs
            self.md = Cs(CS_ARCH_X86, CS_MODE_16)
            mu.hook_add(UC_HOOK_CODE, self.on_code)

    # -- helpers ---------------------------------------------------------
    def R(self, r):
        return self.mu.reg_read(r)

    def W(self, r, v):
        self.mu.reg_write(r, v & 0xFFFF)

    def pc(self):
        return "%04x:%04x" % (self.R(UC_X86_REG_CS), self.R(UC_X86_REG_IP))

    def ev(self, kind, port, value):
        self.log.append((self.phase, kind, port, value, self.pc()))

    def on_code(self, mu, addr, size, _):
        if 0xC0000 <= addr < 0xD0000:
            b = bytes(mu.mem_read(addr, size))
            i = list(self.md.disasm(b, addr & 0xFFFF))
            txt = (i[0].mnemonic + " " + i[0].op_str) if i else "?"
            print("%04x %-14s %s" % (addr & 0xFFFF, b.hex(), txt), file=sys.stderr)

    def on_rom_write(self, mu, access, addr, size, value, _):
        self.rom_writes += 1          # a bus write to ROM changes nothing
        return True

    # -- full card (Verilated ati_ega_wonder) ------------------------------
    def open_card(self, a):
        lib = ctypes.CDLL(a.card_lib)
        vp, ci = ctypes.c_void_p, ctypes.c_int
        lib.egaw_card_new.restype = vp
        lib.egaw_card_new.argtypes = [ci, ci, ci]
        for f, args, res in (("io_write", [ci, ci], ci), ("io_read", [ci], ci),
                             ("mem_write", [ci, ci], None), ("mem_read", [ci], ci),
                             ("run", [ctypes.c_long], None), ("nmi", [], ci),
                             ("clocks", [], ctypes.c_longlong), ("polarity", [ci, ci], None),
                             ("frames", [], ctypes.c_longlong), ("frame_lines", [], ci),
                             ("frame_line", [ci, ctypes.c_char_p, ci], ci)):
            fn = getattr(lib, "egaw_card_" + f)
            fn.argtypes = [vp] + args
            fn.restype = res
        dips = int(a.dips, 16) & 0xF
        sw = sum(((dips >> k) & 1) << (3 - k) for k in range(4))   # IBM E31: select k reads SW(4-k)
        self.cl = lib
        self.card = lib.egaw_card_new(sw, self.sw58, 0)
        self.card_nmi = 0
        self.io_extra = max(0, int(a.io_us * DOT_MHZ) - 6)

    def card_us(self):
        return self.cl.egaw_card_clocks(self.card) / DOT_MHZ

    def vram_read(self, uc, off, size, _):
        v = 0
        for i in range(size):
            v |= (self.cl.egaw_card_mem_read(self.card, 0xA0000 + off + i) & 0xFF) << (8 * i)
        return v

    def vram_write(self, uc, off, size, value, _):
        for i in range(size):
            self.cl.egaw_card_mem_write(self.card, 0xA0000 + off + i, (value >> (8 * i)) & 0xFF)

    def card_out(self, p, v):
        """Byte write to the full card. True if trapped or an ATI port."""
        trapped = self.cl.egaw_card_io_write(self.card, p, v) & 1
        self.cl.egaw_card_run(self.card, self.io_extra)
        if p in (ATI, ATI + 1):
            if p == ATI:
                self.idx[ATI] = v
                self.ev("IDX", p, v)
            else:
                self.ev("DAT", ATI, (self.idx[ATI], v))
            handled = True
        else:
            if trapped:
                if self.R(UC_X86_REG_CS) == 0xC000:
                    self.ev("SPURIOUS", p, self.pc())
                self.ev("TRAP", p, (v, 0x10 | (p & 0x0F)))
            handled = bool(trapped)
        nmi = self.cl.egaw_card_nmi(self.card)
        if nmi and not self.card_nmi:
            self.nmi_pending = True
            self.mu.emu_stop()
        self.card_nmi = nmi
        return handled

    def grab_frame(self, n):
        """Run the card until n more frames complete; return the last one."""
        misc = self.out_shadow.get(0x3C2, 0)
        self.cl.egaw_card_polarity(self.card, (misc >> 6) & 1, (misc >> 7) & 1)
        f0 = self.cl.egaw_card_frames(self.card)
        budget = (n + 2) * 1_000_000                 # > 3 frames of the slowest mode
        while self.cl.egaw_card_frames(self.card) < f0 + n:
            if budget <= 0:
                print("frame: no vertical sync within the budget (monitor out of sync)",
                      file=sys.stderr)
                return []
            self.cl.egaw_card_run(self.card, 20000)
            budget -= 20000
        buf = ctypes.create_string_buffer(2048)
        out = []
        for i in range(self.cl.egaw_card_frame_lines(self.card)):
            k = self.cl.egaw_card_frame_line(self.card, i, buf, 2048)
            out.append(bytes(buf.raw[:min(k, 2048)]))
        return out

    # -- card stub ---------------------------------------------------------
    def trapped(self, port):
        if not self.a.trap or not (0x3B0 <= port <= 0x3BF or 0x3D0 <= port <= 0x3DF):
            return False
        if self.a.trap_rule == "cs":                     # oracle: who wrote it
            return self.R(UC_X86_REG_CS) != 0xC000
        # "hw": decide from card state only, as a gate array must
        # (ASSUMPTION A8: ATI 00h bit 3 = trap enable, 01h bit 2 = replay mask)
        armed = (self.vals.get((ATI, 0x00), 0) & 0x08) and not (self.last01 & 0x04)
        if armed and self.R(UC_X86_REG_CS) == 0xC000:
            self.ev("SPURIOUS", port, self.pc())
        return bool(armed)

    def on_out(self, mu, port, size, val, _):
        for i in range(size):
            p, v = port + i, (val >> (8 * i)) & 0xFF
            if self.card is not None and 0x200 <= p <= 0x3FF and self.card_out(p, v):
                continue                          # trapped, or an ATI port
            if self.rtl is not None and self.rtl_out(p, v):
                continue                          # trapped, or an ATI port
            if self.rtl is None and self.card is None and self.trapped(p):
                self.trap(p, v)
            elif p in INDEXED:
                self.idx[p] = v
                self.ev("IDX", p, v)
            elif p - 1 in INDEXED:
                b = p - 1
                self.vals[(b, self.idx[b])] = v
                self.ev("DAT", b, (self.idx[b], v))
                if b == ATI:
                    self.ati_write(self.idx[b], v)
            elif p in (0x3C0, 0x3C1):        # ROM writes attribute data as OUT 3C0h,AX
                if self.attr_ff == 0:
                    self.attr_idx = v & 0x3F
                    self.ev("ATTR_IDX", p, v)
                else:
                    self.vals[(0x3C0, self.attr_idx)] = v
                    self.ev("ATTR", p, (self.attr_idx, v))
                self.attr_ff ^= 1
            else:
                self.out_shadow[p] = v
                self.ev("OUT", p, v)

    def rtl_out(self, p, v):
        """Send one byte write to the RTL gate array. True if fully handled."""
        blocked = self.lib.egaw_write(self.rtl, p, v) & 1
        if p in (ATI, ATI + 1):                    # log like the stub does
            if p == ATI:
                self.idx[ATI] = v
                self.ev("IDX", p, v)
            else:
                self.ev("DAT", ATI, (self.idx[ATI], v))
            return True
        if blocked:
            if self.R(UC_X86_REG_CS) == 0xC000:
                self.ev("SPURIOUS", p, self.pc())
            self.ev("TRAP", p, (v, 0x10 | (p & 0x0F)))
        nmi = self.lib.egaw_nmi(self.rtl)
        if nmi and not self.rtl_nmi:              # NMI is edge-triggered on the PC
            self.nmi_pending = True
            self.mu.emu_stop()
        self.rtl_nmi = nmi
        return bool(blocked)

    def trap(self, p, v):
        code = 0x10 | (p & 0x0F)
        if len(self.fifo) < 6:
            n = len(self.fifo)
            self.fifo.append((v, code))
            self.vals[(ATI, 0x20 + 2 * n)] = v
            self.vals[(ATI, 0x21 + 2 * n)] = code
            self.vals[(ATI, 0x2C)] = n
        if code <= 0x17 and not code & 1:                # 6845 index write
            self.vals[(ATI, 0x08)] = v
        self.ev("TRAP", p, (v, code))
        self.nmi_pending = True
        self.mu.emu_stop()

    def ati_write(self, i, v):
        if i == 0x01:
            if self.last01 & 1 and not v & 1:            # re-arm pulse
                self.fifo = []
                self.vals[(ATI, 0x2C)] = 0x07
            self.last01 = v

    def on_in(self, mu, port, size, _):
        if self.card is not None and 0x200 <= port <= 0x3FF:
            r = self.cl.egaw_card_io_read(self.card, port)
            self.cl.egaw_card_run(self.card, self.io_extra)
            if port in (0x3DA, 0x3BA):
                self.attr_ff = 0                  # keep the shadow log's flip-flop in step
            return 0xFF if r < 0 else r
        if self.rtl is not None and port in (ATI, ATI + 1):
            r = self.lib.egaw_read(self.rtl, port)
            return 0xFF if r < 0 else r
        self.t += 1
        self.us += self.a.io_us
        if port in (0x3DA, 0x3BA):
            self.attr_ff = 0
            period = 1e6 / self.a.refresh_hz
            vsync = (self.us % period) < period * 16 / 262
            blank = vsync or (self.us % 63.5) < 12
            return (0x08 if vsync else 0) | (0x01 if blank else 0)
        if port == 0x3C2:
            sel = (self.out_shadow.get(0x3C2, 0) >> 2) & 3
            sw = (int(self.a.dips, 16) >> sel) & 1
            mon = self.sw58                               # switches 5-8 (A10, A15)
            return (0x80 if self.t % 64 < 8 else 0) | (0x10 if sw else 0) | 0x60 | mon
        if port == ATI + 1 and self.idx[ATI] in self.ro:
            return self.ro[self.idx[ATI]]
        if port == ATI + 1 and self.idx[ATI] == 0x2E:
            return self.last01                           # 2Eh reads back 01h
        if port == ATI + 1 and self.idx[ATI] == 0x0A:
            return self.vals.get((ATI, 0x03), 0)        # 0Ah reads back 03h (A9)

        for b in INDEXED:
            if port == b + 1:
                return self.vals.get((b, self.idx[b]), 0)
        if port == 0x3C1:
            return self.vals.get((0x3C0, self.attr_idx), 0)
        return self.out_shadow.get(port, 0)

    # -- interrupts ----------------------------------------------------------
    def push_int(self, vector):
        ip, cs, fl = self.R(UC_X86_REG_IP), self.R(UC_X86_REG_CS), self.R(UC_X86_REG_FLAGS)
        sp, ss = (self.R(UC_X86_REG_SP) - 6) & 0xFFFF, self.R(UC_X86_REG_SS)
        self.mu.mem_write((ss << 4) + sp, ip.to_bytes(2, "little") + cs.to_bytes(2, "little")
                          + fl.to_bytes(2, "little"))
        self.W(UC_X86_REG_SP, sp)
        self.W(UC_X86_REG_FLAGS, fl & ~0x300)               # clear IF and TF
        vec = int.from_bytes(self.mu.mem_read(vector * 4, 4), "little")
        self.W(UC_X86_REG_CS, vec >> 16)
        self.W(UC_X86_REG_IP, vec & 0xFFFF)

    def setal(self, v):
        self.W(UC_X86_REG_AX, (self.R(UC_X86_REG_AX) & 0xFF00) | (v & 0xFF))

    def key(self):
        return self.keys.pop(0) if self.keys else 0x1B

    def on_int(self, mu, n, _):
        ah = self.R(UC_X86_REG_AX) >> 8
        if n == 0x11:
            self.W(UC_X86_REG_AX, 0x0021)
        elif n == 0x12:
            self.W(UC_X86_REG_AX, 640)
        elif n in (0x13, 0x15):
            pass
        elif n == 0x16:
            if ah in (0x00, 0x10):
                k = self.key()
                self.W(UC_X86_REG_AX, 0x011B if k == 0x1B else k)
            else:
                self.W(UC_X86_REG_FLAGS, self.R(UC_X86_REG_FLAGS) & ~0x40
                       if self.keys else self.R(UC_X86_REG_FLAGS) | 0x40)
        elif n == 0x1A:
            us = self.card_us() if self.card is not None else self.us
            ticks = int(us * 18.2065 / 1e6)
            self.W(UC_X86_REG_CX, ticks >> 16)
            self.W(UC_X86_REG_DX, ticks)
            self.setal(0)
            self.us += 50
            if self.card is not None:                  # the call takes card time too
                self.cl.egaw_card_run(self.card, int(50 * DOT_MHZ))
        elif n == 0x20:
            raise Stop("int 20h")
        elif n == 0x21:
            self.dos(ah)
        else:
            self.push_int(n)

    def dos(self, ah):
        mu = self.mu
        dx = self.R(UC_X86_REG_DX)
        if ah == 0x02:
            self.console.append(chr(dx & 0xFF))
        elif ah == 0x06:
            if dx & 0xFF == 0xFF:
                self.setal(self.key() if self.keys else 0)
            else:
                self.console.append(chr(dx & 0xFF))
        elif ah in (0x01, 0x07, 0x08):
            self.setal(self.key())
        elif ah == 0x09:
            addr = (self.R(UC_X86_REG_DS) << 4) + dx
            self.console.append(bytes(mu.mem_read(addr, 600)).split(b"$")[0].decode("latin-1"))
        elif ah == 0x0B:
            self.setal(0xFF if self.keys else 0)
        elif ah == 0x30:
            self.W(UC_X86_REG_AX, 0x0303)
        elif ah == 0x35:
            v = bytes(mu.mem_read((self.R(UC_X86_REG_AX) & 0xFF) * 4, 4))
            self.W(UC_X86_REG_BX, int.from_bytes(v[:2], "little"))
            self.W(UC_X86_REG_ES, int.from_bytes(v[2:], "little"))
        elif ah == 0x25:
            mu.mem_write((self.R(UC_X86_REG_AX) & 0xFF) * 4,
                         dx.to_bytes(2, "little") + self.R(UC_X86_REG_DS).to_bytes(2, "little"))
        elif ah == 0x40:
            addr = (self.R(UC_X86_REG_DS) << 4) + dx
            c = self.R(UC_X86_REG_CX)
            self.console.append(bytes(mu.mem_read(addr, c)).decode("latin-1"))
            self.W(UC_X86_REG_AX, c)
        elif ah in (0x00, 0x31, 0x4C):
            raise Stop(f"int 21h AH={ah:02X}")
        elif ah == 0x4A:
            self.W(UC_X86_REG_FLAGS, self.R(UC_X86_REG_FLAGS) & ~1)
        else:
            self.ev("DOS?", 0x21, ah)

    # -- run -------------------------------------------------------------------
    def run(self, cs, ip, until, limit):
        """Execute from cs:ip until linear address `until`, delivering NMIs."""
        self.W(UC_X86_REG_CS, cs)
        self.W(UC_X86_REG_IP, ip)
        left = limit
        while True:
            start = (self.R(UC_X86_REG_CS) << 4) + self.R(UC_X86_REG_IP)
            try:
                self.mu.emu_start(start, until, count=left)
            except Stop as e:
                return str(e)
            except UcError as e:
                return f"cpu error {e} at {self.pc()}"
            if self.nmi_pending:
                self.nmi_pending = False
                self.ev("NMI", 2, len(self.fifo))
                self.push_int(2)
                left = max(1, left - 1)
                continue
            if (self.R(UC_X86_REG_CS) << 4) + self.R(UC_X86_REG_IP) == until:
                return "ok"
            return "instruction limit"

    def call_stub(self, code, limit):
        self.mu.mem_write(0x7D00, code + b"\xf4")
        self.W(UC_X86_REG_SS, 0)
        self.W(UC_X86_REG_SP, 0x7000)
        self.W(UC_X86_REG_DS, 0x40)
        self.W(UC_X86_REG_ES, 0)
        return self.run(0, 0x7D00, 0x7D00 + len(code), limit)

    def run_com(self, path, args, limit, seg=PSP):
        mu = self.mu
        base = seg << 4
        mu.mem_write(base, bytes(0x10000))           # fresh, zeroed program segment
        mu.mem_write(base, b"\xcd\x20")
        tail = (" " + " ".join(args)).encode() if args else b""
        mu.mem_write(base + 0x80, bytes([len(tail)]) + tail + b"\r")
        mu.mem_write(base + 2, (0xA000).to_bytes(2, "little"))
        mu.mem_write(base + 0x100, open(path, "rb").read())
        for r in (UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS):
            self.W(r, seg)
        self.W(UC_X86_REG_SP, 0xFFFE)
        mu.mem_write(base + 0xFFFE, b"\0\0")
        return self.run(seg, 0x100, 0xFFFFF, limit)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("rom")
    ap.add_argument("--dips", default="9")
    ap.add_argument("--sw8", choices=("on", "off"), default="on",
                    help="DIP switch 8, ATI enhanced features (3C2h input bit 3, A15)")
    ap.add_argument("--monitor", default="0",
                    help="3C2h input bits 0-2 (ATI DIP switches 5-7), hex")
    ap.add_argument("--mode", action="append", default=[])
    ap.add_argument("--com")
    ap.add_argument("--arg", action="append", default=[])
    ap.add_argument("--then", action="append", default=[],
                    help="run another .COM afterwards: PATH[,ARG...] (repeatable)")
    ap.add_argument("--keys", default="")
    ap.add_argument("--trap", action="store_true")
    ap.add_argument("--card", choices=("stub", "rtl", "full"), default=os.environ.get("EGAW_CARD", "stub"),
                    help="ATI gate array: Python stub, or the Verilated src/ati_egaw_gate.sv "
                         "(default from $EGAW_CARD)")
    ap.add_argument("--card-lib", default=os.environ.get("EGAW_CARD_LIB", os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "work", "cosim", "libegaw_card.so")))
    ap.add_argument("--frame-out", help="--card full: after the programs, write the last "
                    "complete frame here (one line of hex 6-bit dots per scan line)")
    ap.add_argument("--frames", type=int, default=3, help="frames to run before the capture")
    ap.add_argument("--rtl-lib", default=os.environ.get("EGAW_RTL_LIB", os.path.join(
        os.path.dirname(os.path.abspath(__file__)), "..", "work", "cosim", "libegaw.so")))
    ap.add_argument("--trap-rule", choices=("cs", "hw"), default="cs")
    ap.add_argument("--ro", action="append", default=[])
    ap.add_argument("--max", type=int, default=5_000_000)
    ap.add_argument("--refresh-hz", type=float, default=60.0)
    ap.add_argument("--io-us", type=float, default=10.0)
    ap.add_argument("--verbose", action="store_true")
    a = ap.parse_args()
    b = Bench(a)
    # BIOS option-ROM init: far call C000:0003
    why = b.call_stub(bytes([0x9A, 0x03, 0x00, 0x00, 0xC0]), a.max)
    print(f"init: {why}; {len(b.log)} events", file=sys.stderr)
    # System BIOS bootstrap: on a PC/AT the ROM hooks INT 19h during init and
    # installs its NMI (SoftSense) handler only when the bootstrap runs.
    b.phase = "boot"
    n0 = len(b.log)
    why = b.call_stub(bytes([0xCD, 0x19]), a.max)
    nmi = int.from_bytes(b.mu.mem_read(8, 4), "little")
    print(f"boot: {why}; {len(b.log) - n0} events; INT 2 -> {nmi >> 16:04X}:{nmi & 0xFFFF:04X}",
          file=sys.stderr)
    for m in a.mode:
        b.phase = f"mode {m}"
        n0 = len(b.log)
        why = b.call_stub(bytes([0xB8, int(m, 16), 0x00, 0xCD, 0x10]), a.max)
        print(f"mode {m}: {why}; {len(b.log) - n0} events", file=sys.stderr)
    progs = ([(a.com, a.arg)] if a.com else []) + [
        (t.split(",")[0], t.split(",")[1:]) for t in a.then]
    for n, (path, args) in enumerate(progs):
        b.phase = "prog" if n == 0 else f"prog{n}"
        n0 = len(b.log)
        b.console = []
        why = b.run_com(path, args, a.max, seg=PSP + 0x1000 * n)   # 1000h, 2000h, ...
        print(f"{b.phase}: {why}; {len(b.log) - n0} events; {b.rom_writes} ignored ROM writes so far",
              file=sys.stderr)
        print("console: " + "".join(b.console).replace("\r", "").strip()[:300], file=sys.stderr)
    if a.frame_out:
        if b.card is None:
            sys.exit("--frame-out needs --card full")
        fr = b.grab_frame(a.frames)
        with open(a.frame_out, "w") as f:
            for ln in fr:
                f.write(ln.hex() + "\n")
        if fr:
            print(f"frame: {len(fr)} lines x {sorted(set(len(l) for l in fr))} dots "
                  f"after {b.card_us() / 1000:.1f} ms of card time", file=sys.stderr)
    for e in b.log:
        print(*e)


if __name__ == "__main__":
    main()
