"""The 18800 co-simulation card with the 28800 RTL (build_cosim.sh)."""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "vga_wonder", "scripts"))
import cosim  # noqa: E402

STRAP = {256: 0, 512: 1, 1024: 2}


class PlusCard(cosim.RtlCard):
    def mem_strap(self, kb):
        return STRAP[kb]

    def interlaced(self):
        return self.ati.get(0xBE, 0) >> 1 & 1


def boot(work, rom_name, mem=1024, word=("4=1600", "8=5000")):
    """Load `rom_name` (work/inputs) into the card's ROM, reset and run its init."""
    rom = open(os.path.join(work, "inputs", rom_name), "rb").read()
    with open(os.path.join(work, "cosim", "rom.hex"), "w") as f:
        f.write("".join(f"{b:02x}\n" for b in rom))
    args = argparse.Namespace(fill=0, word=list(word), monitor="colour", mem=mem)
    card = PlusCard(rom, args, os.path.join(work, "cosim", "libvgawp.so"))
    return card.call(bytes([0x9A, 0x03, 0x00, 0x00, 0xC0])), card


def mode_set(card, mode):
    why = card.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
    # the BIOS records the 132-column modes as mode 3 with 132 columns
    text132 = mode in (0x23, 0x33) and card.mu.mem_read(0x44A, 1)[0] == 132
    if why == "ok" and card.mu.mem_read(0x449, 1)[0] != mode and not text132:
        why = "mode not taken"
    return why
