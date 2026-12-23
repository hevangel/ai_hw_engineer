#!/usr/bin/env python3
"""Assemble the directed VDP/input diagnostic cartridge (project-written).

It steps through every TMS9918A mode, the sprite sizes and flags, a VRAM
read-back and then records the joypads and PAUSE. It states no expected
values: scripts/test_software.py compares the RTL with MAME running the
same image.

Work RAM: C000 page number, C001 frame counter, C002 last status byte,
C003 status flags seen on this page (OR), C004 NMI count, C005/C006 joypads,
C010..C01F VRAM read-back.
"""
import sys
from pathlib import Path


class Asm:
    def __init__(self):
        self.code = bytearray()
        self.labels = {}
        self.fixups = []

    def org(self, address):
        assert address >= len(self.code), hex(address)
        self.code.extend(bytes(address - len(self.code)))

    def label(self, name):
        self.labels[name] = len(self.code)

    def db(self, *values):
        self.code.extend(values)

    def word(self, value):
        if isinstance(value, str):
            self.fixups.append((len(self.code), value))
            value = 0
        self.db(value & 0xFF, value >> 8)

    def op16(self, opcode, value):
        self.db(opcode)
        self.word(value)

    def jr(self, opcode, name):
        self.db(opcode, (self.labels[name] - len(self.code) - 2) & 0xFF)

    def image(self):
        for offset, name in self.fixups:
            address = self.labels[name]
            self.code[offset:offset + 2] = address.to_bytes(2, "little")
        return bytes(self.code)


def build():
    a = Asm()
    a.db(0xF3, 0x31)                      # DI ; LD SP,C3F0
    a.word(0xC3F0)
    a.db(0xED, 0x56)                      # IM 1
    a.op16(0xC3, "main")

    a.org(0x38)                           # frame interrupt
    a.db(0xF5, 0xE5)                      # PUSH AF ; PUSH HL
    a.db(0xDB, 0xBF)                      # IN A,(BF)
    a.op16(0x32, 0xC002)
    a.db(0x21); a.word(0xC003); a.db(0xB6, 0x77)     # OR (HL) ; LD (HL),A
    a.db(0x21); a.word(0xC001); a.db(0x34)           # INC (HL)
    a.db(0xDB, 0xDC); a.op16(0x32, 0xC005)
    a.db(0xDB, 0xDD); a.op16(0x32, 0xC006)
    a.db(0xE1, 0xF1, 0xFB, 0xED, 0x4D)    # POP HL ; POP AF ; EI ; RETI

    a.org(0x66)                           # PAUSE
    a.db(0xF5)
    a.op16(0x3A, 0xC004); a.db(0x3C); a.op16(0x32, 0xC004)
    a.db(0xF1, 0xED, 0x45)                # POP AF ; RETN

    # HL = register table (8 bytes).
    a.label("setregs")
    a.db(0x06, 0x80)                      # LD B,80
    a.label("sr_loop")
    a.db(0x7E, 0xD3, 0xBF)                # LD A,(HL) ; OUT (BF),A
    a.db(0x78, 0xD3, 0xBF)                # LD A,B ; OUT (BF),A
    a.db(0x23, 0x04, 0x78, 0xFE, 0x88)    # INC HL ; INC B ; LD A,B ; CP 88
    a.jr(0x20, "sr_loop")
    a.db(0xC9)

    # HL = VRAM address for writing.
    a.label("setwrite")
    a.db(0x7D, 0xD3, 0xBF, 0x7C, 0xF6, 0x40, 0xD3, 0xBF, 0xC9)

    # Fill BC bytes from HL with a varied value: L + 3*H + D.
    a.label("ramp")
    a.op16(0xCD, "setwrite")
    a.label("ramp_loop")
    a.db(0x7C, 0x87, 0x84, 0x85, 0x82)    # LD A,H; ADD A,A; ADD A,H; ADD L; ADD D
    a.db(0xD3, 0xBE, 0x23, 0x0B, 0x78, 0xB1)
    a.jr(0x20, "ramp_loop")
    a.db(0xC9)

    # Copy BC bytes from ROM at DE to VRAM at HL.
    a.label("copy")
    a.op16(0xCD, "setwrite")
    a.label("copy_loop")
    a.db(0x1A, 0xD3, 0xBE, 0x13, 0x0B, 0x78, 0xB1)
    a.jr(0x20, "copy_loop")
    a.db(0xC9)

    # Wait A frames.
    a.label("wait")
    a.db(0x47)                            # LD B,A
    a.label("wait_loop")
    a.db(0x76, 0x10, 0xFD)                # HALT ; DJNZ wait_loop
    a.db(0xC9)

    def ramp(address, count, salt):
        a.db(0x16, salt)                  # LD D,salt
        a.op16(0x21, address)
        a.op16(0x01, count)
        a.op16(0xCD, "ramp")

    def copy(address, table, count):
        a.op16(0x21, address)
        a.op16(0x11, table)
        a.op16(0x01, count)
        a.op16(0xCD, "copy")

    def page(number, regs):
        a.db(0x3E, number); a.op16(0x32, 0xC000)
        a.db(0xAF); a.op16(0x32, 0xC003)  # clear the flag accumulator
        a.op16(0x21, regs)
        a.op16(0xCD, "setregs")

    def hold():
        a.db(0xFB)                        # EI
        a.db(0x3E, 40)
        a.op16(0xCD, "wait")
        a.db(0xF3)                        # DI

    a.label("main")
    # Graphics I with the display off while the tables are written.
    a.op16(0x21, "r_off"); a.op16(0xCD, "setregs")
    ramp(0x0000, 0x0800, 0)               # patterns
    ramp(0x1800, 0x0300, 7)               # name table
    copy(0x2000, "colors", 32)
    ramp(0x3800, 0x0800, 0x55)            # sprite patterns
    copy(0x1B00, "sprites", SPRITE_BYTES)
    for number, regs in [(1, "r_g1"), (2, "r_g1_16"), (3, "r_g1_16m"), (4, "r_g1_8m")]:
        page(number, regs)
        hold()
    # Graphics II with three different table masks.
    a.op16(0x21, "r_off"); a.op16(0xCD, "setregs")
    ramp(0x0000, 0x1800, 1)
    ramp(0x2000, 0x1800, 0x31)
    ramp(0x3800, 0x0300, 3)               # name table
    for number, regs in [(5, "r_g2"), (6, "r_g2_cmask"), (7, "r_g2_pmask")]:
        page(number, regs)
        hold()
    page(8, "r_multi"); hold()
    page(9, "r_text"); hold()
    page(10, "r_blank"); hold()
    # VRAM read-back through the read-ahead buffer.
    a.db(0x3E, 0x34, 0xD3, 0xBF, 0x3E, 0x12, 0xD3, 0xBF)    # read from 1234
    a.db(0x21); a.word(0xC010)
    a.db(0x06, 16)
    a.label("read_loop")
    a.db(0xDB, 0xBE, 0x77, 0x23)          # IN A,(BE) ; LD (HL),A ; INC HL
    a.jr(0x10, "read_loop")
    # Some PSG writes, then idle on page 11 while joypads are sampled.
    for value in (0x8E, 0x0F, 0x90, 0xAC, 0x08, 0xB4, 0xE5, 0xF8):
        a.db(0x3E, value, 0xD3, 0x7F)
    page(11, "r_g1")
    a.db(0xFB)
    a.label("idle")
    a.db(0x76)
    a.jr(0x18, "idle")

    for name, regs in [
            ("r_off", (0x00, 0x80, 0x06, 0x80, 0x00, 0x36, 0x07, 0x04)),
            ("r_g1", (0x00, 0xE0, 0x06, 0x80, 0x00, 0x36, 0x07, 0x04)),
            ("r_g1_16", (0x00, 0xE2, 0x06, 0x80, 0x00, 0x36, 0x07, 0x05)),
            ("r_g1_16m", (0x00, 0xE3, 0x06, 0x80, 0x00, 0x36, 0x07, 0x00)),
            ("r_g1_8m", (0x00, 0xE1, 0x06, 0x80, 0x00, 0x36, 0x07, 0x0C)),
            ("r_g2", (0x02, 0xE0, 0x0E, 0xFF, 0x03, 0x36, 0x07, 0x01)),
            ("r_g2_cmask", (0x02, 0xE0, 0x0E, 0x9F, 0x03, 0x36, 0x07, 0x01)),
            ("r_g2_pmask", (0x02, 0xE0, 0x0E, 0xFF, 0x00, 0x36, 0x07, 0x01)),
            ("r_multi", (0x00, 0xE8, 0x0E, 0x80, 0x00, 0x36, 0x07, 0x06)),
            ("r_text", (0x00, 0xF0, 0x0E, 0x80, 0x00, 0x36, 0x07, 0xF4)),
            ("r_blank", (0x00, 0xA0, 0x06, 0x80, 0x00, 0x36, 0x07, 0x0D))]:
        a.label(name)
        a.db(*regs)

    a.label("colors")
    a.db(*[((i & 15) << 4) | ((15 - i) & 15) for i in range(32)])
    a.label("sprites")
    a.db(*[v for sprite in SPRITES for v in sprite])
    return a.image()


# (Y, X, name, early-clock/color)
SPRITES = [
    (20, 10, 1, 0x0F), (20, 40, 2, 0x08), (20, 70, 3, 0x02),
    (20, 100, 4, 0x0A), (20, 130, 5, 0x0D), (20, 160, 6, 0x0E),  # 5th and 6th
    (60, 80, 8, 0x00), (62, 84, 9, 0x09), (64, 88, 10, 0x0B),    # overlaps
    (90, 40, 12, 0x8F),          # early clock
    (0xF8, 120, 16, 0x0C),       # enters from the top
    (185, 200, 20, 0x07),        # leaves at the bottom
    (110, 250, 24, 0x03),        # leaves at the right
    (0xD0, 0, 0, 0x0F),          # end of list
    (140, 100, 28, 0x0F),        # must not appear
]
SPRITE_BYTES = 4 * len(SPRITES)


def main():
    out = Path(sys.argv[1] if len(sys.argv) > 1 else
               Path(__file__).resolve().parents[1] / "work/roms/diagnostic.sg")
    out.parent.mkdir(parents=True, exist_ok=True)
    image = build()
    out.write_bytes(image + b"\xff" * (32768 - len(image)))
    print(f"diagnostic cartridge: {len(image)} bytes -> {out}")


if __name__ == "__main__":
    main()
