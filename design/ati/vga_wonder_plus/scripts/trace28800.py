#!/usr/bin/env python3
"""The 18800 trace stub with the 28800 registers the BIOS reads back.

B0h bits 3-4 report the memory size (vgadoc; 86Box vid_ati28800.c), AAh the
chip revision, B7h bit 3 the EEPROM data. ROM paging is not modelled.
"""
import argparse
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "..", "vga_wonder", "scripts"))
import trace_rom as t  # noqa: E402

SIZE_BITS = {256: 0x00, 512: 0x10, 1024: 0x08}


class Card(t.Card):
    def inp(self, mu, port, size, u):
        v = super().inp(mu, port, size, u)
        if port == 0x1CF:
            i = self.idx.get(0x1CE, 0)
            if i == 0xB0:
                v = (v & ~0x18) | SIZE_BITS[self.a.mem]
            if i == 0xAA:
                v = 5
        return v


def run_mode(rom, mode, mem=1024, word=("4=1600", "8=5000")):
    args = argparse.Namespace(fill=0, word=list(word), monitor="colour", mem=mem)
    card = Card(rom, args)
    why = card.call(bytes([0x9A, 0x03, 0x00, 0x00, 0xC0]))
    if why == "ok":
        why = card.call(bytes([0xB8, mode, 0x00, 0xCD, 0x10]))
    return why, card
