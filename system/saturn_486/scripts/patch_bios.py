#!/usr/bin/env python3
"""Put the boot stub into the pinned Bochs BIOS: patch_bios.py BIOS STUB OUT."""
import hashlib
import sys
from pathlib import Path

BIOS_SHA256 = "ea664bfc414327ee0eff5b62484804774ccf95ddebf87c1e982d3d63aceeef62"
AT = 0xA400                                     # as in fw/stub.s
RESET = 0xFFF0
ORIGINAL_RESET = bytes.fromhex("ea5be000f0")    # ljmp F000:E05B


def main(bios_path, stub_path, out_path):
    bios = bytearray(Path(bios_path).read_bytes())
    stub = Path(stub_path).read_bytes()
    if hashlib.sha256(bios).hexdigest() != BIOS_SHA256:
        raise SystemExit("BIOS_ROM is not the pinned Bochs BIOS")
    if not stub or any(bios[AT:AT + len(stub)]):
        raise SystemExit("the stub does not fit in unused BIOS space")
    assert bios[RESET:RESET + 5] == ORIGINAL_RESET
    bios[AT:AT + len(stub)] = stub
    bios[RESET:RESET + 5] = b"\xea" + AT.to_bytes(2, "little") + b"\x00\xf0"
    Path(out_path).write_bytes(bios)


if __name__ == "__main__":
    main(*sys.argv[1:])
