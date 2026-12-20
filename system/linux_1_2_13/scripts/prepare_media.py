#!/usr/bin/env python3
"""Extract the Linux kernel and prepare an archived Minix root image."""
import gzip
import hashlib
import struct
import sys
import zlib
from pathlib import Path

BLOCK = 1024


class MinixImage:
    def __init__(self, image):
        self.image = image
        _, _, inode_maps, zone_maps, _, zone_shift, _, magic = struct.unpack_from(
            "<6HIH", image, BLOCK
        )
        if magic != 0x137F or zone_shift:
            raise ValueError("expected Minix v1 with 1 KiB zones and 14-byte names")
        self.inode_table = (2 + inode_maps + zone_maps) * BLOCK

    def inode(self, number):
        return self.inode_table + (number - 1) * 32

    def file_blocks(self, inode):
        zones = struct.unpack_from("<9H", self.image, inode + 14)
        blocks = list(zones[:7])
        if zones[7]:
            blocks.extend(struct.unpack_from("<512H", self.image, BLOCK * zones[7]))
        return blocks

    def read_file(self, inode):
        size = struct.unpack_from("<I", self.image, inode + 4)[0]
        blocks = self.file_blocks(inode)[: (size + BLOCK - 1) // BLOCK]
        return b"".join(self.image[block * BLOCK : (block + 1) * BLOCK] for block in blocks)[:size]

    def lookup(self, path):
        inode = self.inode(1)
        for part in path.split("/"):
            directory = self.read_file(inode)
            for number, name in struct.iter_unpack("<H14s", directory):
                if number and name.rstrip(b"\0") == part.encode():
                    inode = self.inode(number)
                    break
            else:
                raise FileNotFoundError(path)
        return inode

    def replace(self, path, contents):
        inode = self.lookup(path)
        old_size = struct.unpack_from("<I", self.image, inode + 4)[0]
        mode = struct.unpack_from("<H", self.image, inode)[0]
        if mode & 0xF000 != 0x8000 or len(contents) > old_size:
            raise ValueError(f"insufficient regular file allocation for {path}")
        for offset, block in zip(range(0, len(contents), BLOCK), self.file_blocks(inode)):
            if not block:
                raise ValueError(f"unexpected sparse file at {path}")
            chunk = contents[offset : offset + BLOCK]
            self.image[block * BLOCK : block * BLOCK + len(chunk)] = chunk
        struct.pack_into("<I", self.image, inode + 4, len(contents))


def pinned(path, expected):
    contents = path.read_bytes()
    if hashlib.sha256(contents).hexdigest() != expected:
        raise ValueError(f"unexpected archive hash for {path}")
    return contents


def prepare(boot_path, root_path, init_path, output):
    boot = MinixImage(pinned(boot_path, "2d312e400efd2c91fe1bb7c4aaf90272f57e93795ea982c89c387608858de6bc"))
    vmlinuz = boot.read_file(boot.lookup("vmlinuz"))
    gzip_offset = vmlinuz.index(b"\x1f\x8b\x08", 5 * 512)
    kernel = zlib.decompress(vmlinuz[gzip_offset:], wbits=31)
    if b"Linux version 1.2.13" not in kernel:
        raise ValueError("unexpected kernel version")
    (output / "kernel.bin").write_bytes(kernel)

    root = MinixImage(bytearray(gzip.decompress(pinned(root_path, "87834d807529ec1d133ccd1be4d756570cb09ef703ea64acbe5a3f819451e065"))))
    root.replace("etc/init", init_path.read_bytes())
    # Match the primary ATA fixture's 16-head, 63-sector geometry.
    disk = bytearray(32 * 1024 * 1024)
    partition_start = 63
    partition_size = len(root.image) // 512
    partition_end = partition_start + partition_size - 1

    def chs(lba):
        cylinder, track_offset = divmod(lba, 16 * 63)
        head, sector_offset = divmod(track_offset, 63)
        return bytes((head, (sector_offset + 1) | ((cylinder >> 2) & 0xc0), cylinder & 0xff))

    struct.pack_into("<B3sB3sII", disk, 446, 0x80, chs(partition_start), 0x81,
                     chs(partition_end), partition_start, partition_size)
    disk[510:512] = b"\x55\xaa"
    offset = partition_start * 512
    disk[offset : offset + len(root.image)] = root.image
    (output / "root.img").write_bytes(disk)

    params = bytearray(4096)
    struct.pack_into("<H", params, 2, 7 * 1024)  # Extended RAM above 1 MiB.
    params[6:8] = bytes([3, 80])
    params[14] = 25
    struct.pack_into("<HH", params, 0x20, 0xA33F, 0x800)
    struct.pack_into("<H", params, 0x1F2, 1)    # Mount read-only.
    struct.pack_into("<H", params, 0x1FC, 0x301)  # /dev/hda1.
    # Skip the software delays for parallel ports absent from the fixture.
    command = b"root=/dev/hda1 ro no387 no-hlt reserve=0x3bc,3,0x378,3,0x278,3\0"
    params[0x800 : 0x800 + len(command)] = command
    (output / "params.bin").write_bytes(params)


if __name__ == "__main__":
    prepare(*(Path(arg) for arg in sys.argv[1:]))
