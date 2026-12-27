#!/usr/bin/env python3
"""Generate paper-tape images for the SIM8-01 bootstrap loader.

The monitor (A0860-A0862) reads data words in BNPF format: each byte is
preceded by a start character 'B' (0x42), each bit is sent as 'N'
(0x4E, zero) or 'P' (0x50, one), and the byte is terminated by a 'F'
(0x46). All characters are 7-bit ASCII sent at 110 baud; the parity bit
is stripped by the loader (NDI 127).

Usage: make_tape.py <in.hex> <out.tape> [--bank N]
The tape image is a raw byte stream of the ASCII characters, fed to the
ASR-33 paper tape reader.
"""
from pathlib import Path
import sys


def main() -> int:
    if len(sys.argv) < 3:
        print("usage: make_tape.py <in.hex> <out.tape>")
        return 2
    src = Path(sys.argv[1]).read_text().split()
    data = [int(v, 16) for v in src]
    out = bytearray()
    for b in data:
        out.append(0x42)  # B
        for bit in range(8):
            out.append(0x50 if (b >> bit) & 1 else 0x4E)
        out.append(0x46)  # F
    out.append(0x46)      # final F: end of block
    Path(sys.argv[2]).write_bytes(bytes(out))
    print(f"tape {sys.argv[2]}: {len(data)} bytes -> {len(out)} chars")
    return 0


if __name__ == "__main__":
    sys.exit(main())
