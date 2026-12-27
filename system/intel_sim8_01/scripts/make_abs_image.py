#!/usr/bin/env python3
"""Convert a flat byte-list hex image to an address-tagged $readmemh
file (Verilog @hexaddr lines)."""
import sys
from pathlib import Path

def main() -> int:
    src, dst, base = Path(sys.argv[1]), Path(sys.argv[2]), int(sys.argv[3], 0)
    data = [int(v, 16) for v in src.read_text().split()]
    lines = []
    for i in range(0, len(data), 16):
        chunk = data[i:i + 16]
        addr = base + i
        lines.append(f"@{addr:04x} " + " ".join("%02x" % b for b in chunk))
    dst.write_text("\n".join(lines) + "\n")
    print(f"wrote {dst} ({len(data)} bytes at 0x{base:04x})")
    return 0

if __name__ == "__main__":
    sys.exit(main())
