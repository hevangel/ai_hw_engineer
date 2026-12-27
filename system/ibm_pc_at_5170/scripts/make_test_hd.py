#!/usr/bin/env python3
"""Build a Type 2 (615/4/17, 20.4 MiB) AT fixed-disk test image (no copyrighted content)."""
import argparse
import struct
import subprocess
import tempfile
from pathlib import Path

CYLS, HEADS, SPT = 615, 4, 17
TOTAL_BYTES = CYLS * HEADS * SPT * 512


def assemble(source: Path) -> bytearray:
    with tempfile.TemporaryDirectory() as tmp:
        obj, out = Path(tmp) / 'boot_hd.o', Path(tmp) / 'boot_hd.bin'
        subprocess.run(['as', '--32', '-o', str(obj), str(source)], check=True)
        subprocess.run(['ld', '-m', 'elf_i386', '-Ttext=0x7c00', '--oformat', 'binary',
                        '-o', str(out), str(obj)], check=True)
        code = out.read_bytes()
    if len(code) > 1024 or code[510:512] != b'\x55\xaa':
        raise SystemExit(f'unexpected boot_hd.bin size/signature: {len(code)}')
    return bytearray(code.ljust(1024, b'\x00'))


def rot_sum(data: bytes) -> int:
    total = 0
    for (word,) in struct.iter_unpack('<H', data):
        total = (((total << 1) | (total >> 15)) & 0xffff)
        total = (total + word) & 0xffff
    return total


def main():
    p = argparse.ArgumentParser()
    p.add_argument('out_img')
    args = p.parse_args()
    sys_dir = Path(__file__).resolve().parents[1]
    boot = assemble(sys_dir / 'tb' / 'boot_hd.S')

    # Deterministic 4-sector payload across H0S16..H1S2 (LBAs 15..18)
    state = 0x13572468
    payload = bytearray(4 * 512)
    for i in range(len(payload)):
        state = (state * 1103515245 + 12345) & 0xffffffff
        payload[i] = (state >> 23) & 0xff
    struct.pack_into('<H', boot, 3, rot_sum(bytes(payload)))

    img = bytearray(TOTAL_BYTES)
    img[0:1024] = boot
    img[15 * 512 : 19 * 512] = payload
    out = Path(args.out_img)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_bytes(img)
    print(f'Wrote {out} ({len(img)} bytes, sum=0x{rot_sum(bytes(payload)):04x})')


if __name__ == '__main__':
    main()
