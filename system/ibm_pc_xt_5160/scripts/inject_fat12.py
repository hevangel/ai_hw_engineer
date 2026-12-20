#!/usr/bin/env python3
"""Inject and extract files/directories in the XT 5160 10 MB FAT12 image."""
import argparse
import shutil
import struct
from pathlib import Path

PART_BASE = 17 * 512


class Fat12Image:
    def __init__(self, data: bytearray):
        self.data = data
        b = PART_BASE
        self.bps, self.spc, self.reserved, self.nf, self.root_entries = struct.unpack_from(
            "<HBHBH", data, b + 11
        )
        total_sectors = struct.unpack_from("<H", data, b + 19)[0]
        self.fat_sectors = struct.unpack_from("<H", data, b + 22)[0]
        if self.bps != 512 or self.nf != 2:
            raise ValueError("Unsupported FAT12 geometry")
        self.cluster_size = self.bps * self.spc
        self.fat0_off = b + self.reserved * self.bps
        self.fat1_off = self.fat0_off + self.fat_sectors * self.bps
        self.root_off = self.fat0_off + self.nf * self.fat_sectors * self.bps
        self.root_size = self.root_entries * 32
        self.data_off = self.root_off + self.root_size
        data_sectors = total_sectors - (self.reserved + self.nf * self.fat_sectors + self.root_size // self.bps)
        self.max_cluster = 2 + (data_sectors // self.spc) - 1

    def get_fat(self, cluster: int) -> int:
        off = self.fat0_off + cluster + (cluster // 2)
        pair = int.from_bytes(self.data[off : off + 2], "little")
        return (pair >> 4) if (cluster & 1) else (pair & 0xFFF)

    def set_fat(self, cluster: int, value: int) -> None:
        for base in (self.fat0_off, self.fat1_off):
            off = base + cluster + (cluster // 2)
            pair = int.from_bytes(self.data[off : off + 2], "little")
            if cluster & 1:
                pair = (pair & 0x000F) | ((value & 0xFFF) << 4)
            else:
                pair = (pair & 0xF000) | (value & 0xFFF)
            self.data[off : off + 2] = pair.to_bytes(2, "little")

    def alloc_cluster(self) -> int:
        for c in range(2, self.max_cluster + 1):
            if self.get_fat(c) == 0:
                self.set_fat(c, 0xFFF)
                off = self.cluster_offset(c)
                self.data[off : off + self.cluster_size] = b"\x00" * self.cluster_size
                return c
        raise RuntimeError("FAT12 image out of free clusters")

    def free_chain(self, start_cluster: int) -> None:
        c = start_cluster
        seen = set()
        while 2 <= c < 0xFF0 and c not in seen:
            seen.add(c)
            nxt = self.get_fat(c)
            self.set_fat(c, 0)
            c = nxt

    def cluster_offset(self, cluster: int) -> int:
        return self.data_off + (cluster - 2) * self.cluster_size

    def _dir_clusters(self, start_cluster: int) -> list[int]:
        clusters = []
        c = start_cluster
        seen = set()
        while 2 <= c < 0xFF0 and c not in seen:
            seen.add(c)
            clusters.append(c)
            c = self.get_fat(c)
        return clusters

    def _iter_dir_slots(self, dir_cluster: int):
        if dir_cluster == 0:
            for i in range(self.root_entries):
                yield self.root_off + i * 32
        else:
            for c in self._dir_clusters(dir_cluster):
                base = self.cluster_offset(c)
                for i in range(self.cluster_size // 32):
                    yield base + i * 32

    @staticmethod
    def encode_83(name: str) -> bytes:
        upper = name.strip().upper()
        if not upper or upper in (".", ".."):
            raise ValueError(f"Invalid 8.3 name: {name!r}")
        if "." in upper:
            stem, ext = upper.split(".", 1)
            if "." in ext:
                raise ValueError(f"Multiple dots in 8.3 name: {name!r}")
        else:
            stem, ext = upper, ""
        if not (1 <= len(stem) <= 8) or len(ext) > 3:
            raise ValueError(f"Name exceeds 8.3 limit: {name!r}")
        invalid = set(' "/\\[]:|<>+=;,?*')
        if any(ch in invalid for ch in stem + ext):
            raise ValueError(f"Invalid characters in 8.3 name: {name!r}")
        return stem.ljust(8).encode("ascii") + ext.ljust(3).encode("ascii")

    @staticmethod
    def decode_83(raw: bytes) -> str:
        stem = raw[:8].decode("ascii", errors="replace").rstrip()
        ext = raw[8:11].decode("ascii", errors="replace").rstrip()
        return f"{stem}.{ext}" if ext else stem

    def _find_entry(self, dir_cluster: int, name83: bytes):
        for off in self._iter_dir_slots(dir_cluster):
            entry = self.data[off : off + 32]
            if entry[0] == 0x00:
                break
            if entry[0] == 0xE5 or (entry[11] & 0x08):
                continue
            if entry[:11] == name83:
                return off
        return None

    def _alloc_dir_slot(self, dir_cluster: int) -> int:
        for off in self._iter_dir_slots(dir_cluster):
            first = self.data[off]
            if first in (0x00, 0xE5):
                return off
        if dir_cluster == 0:
            raise RuntimeError("Root directory is full")
        clusters = self._dir_clusters(dir_cluster)
        new_c = self.alloc_cluster()
        self.set_fat(clusters[-1], new_c)
        return self.cluster_offset(new_c)

    def ensure_dir(self, path: str) -> int:
        parts = [p for p in path.replace("\\", "/").split("/") if p]
        cur = 0
        for part in parts:
            name83 = self.encode_83(part)
            off = self._find_entry(cur, name83)
            if off is not None:
                attr = self.data[off + 11]
                if not (attr & 0x10):
                    raise ValueError(f"Path component {part!r} exists as a file")
                cur = struct.unpack_from("<H", self.data, off + 26)[0]
                continue
            new_c = self.alloc_cluster()
            slot = self._alloc_dir_slot(cur)
            dos_time, dos_date = 0x0000, ((1983 - 1980) << 9) | (10 << 5) | 16
            entry = bytearray(32)
            entry[:11] = name83
            entry[11] = 0x10
            struct.pack_into("<HHHI", entry, 22, dos_time, dos_date, new_c, 0)
            self.data[slot : slot + 32] = entry

            dir_base = self.cluster_offset(new_c)
            dot = bytearray(32)
            dot[:11] = b".          "
            dot[11] = 0x10
            struct.pack_into("<HHHI", dot, 22, dos_time, dos_date, new_c, 0)
            dotdot = bytearray(32)
            dotdot[:11] = b"..         "
            dotdot[11] = 0x10
            struct.pack_into("<HHHI", dotdot, 22, dos_time, dos_date, cur, 0)
            self.data[dir_base : dir_base + 32] = dot
            self.data[dir_base + 32 : dir_base + 64] = dotdot
            cur = new_c
        return cur

    def write_file(self, dos_path: str, payload: bytes) -> None:
        parts = [p for p in dos_path.replace("\\", "/").split("/") if p]
        if not parts:
            raise ValueError("Empty DOS path")
        dir_cluster = self.ensure_dir("/".join(parts[:-1]))
        name83 = self.encode_83(parts[-1])
        existing = self._find_entry(dir_cluster, name83)
        if existing is not None:
            if self.data[existing + 11] & 0x10:
                raise ValueError(f"Cannot overwrite directory {dos_path}")
            old_cluster = struct.unpack_from("<H", self.data, existing + 26)[0]
            if old_cluster >= 2:
                self.free_chain(old_cluster)
            slot = existing
        else:
            slot = self._alloc_dir_slot(dir_cluster)

        n_clusters = (len(payload) + self.cluster_size - 1) // self.cluster_size
        clusters = [self.alloc_cluster() for _ in range(n_clusters)]
        for i, c in enumerate(clusters):
            if i + 1 < len(clusters):
                self.set_fat(c, clusters[i + 1])
            chunk = payload[i * self.cluster_size : (i + 1) * self.cluster_size]
            off = self.cluster_offset(c)
            self.data[off : off + len(chunk)] = chunk

        dos_time, dos_date = 0x0000, ((1983 - 1980) << 9) | (10 << 5) | 16
        entry = bytearray(32)
        entry[:11] = name83
        entry[11] = 0x20
        struct.pack_into("<HHHI", entry, 22, dos_time, dos_date, clusters[0] if clusters else 0, len(payload))
        self.data[slot : slot + 32] = entry

    def read_file(self, dos_path: str) -> bytes:
        parts = [p for p in dos_path.replace("\\", "/").split("/") if p]
        if not parts:
            raise ValueError("Empty DOS path")
        cur = 0
        for part in parts[:-1]:
            off = self._find_entry(cur, self.encode_83(part))
            if off is None or not (self.data[off + 11] & 0x10):
                raise FileNotFoundError(dos_path)
            cur = struct.unpack_from("<H", self.data, off + 26)[0]
        off = self._find_entry(cur, self.encode_83(parts[-1]))
        if off is None or (self.data[off + 11] & 0x10):
            raise FileNotFoundError(dos_path)
        start_c, size = struct.unpack_from("<HI", self.data, off + 26)
        out = bytearray()
        c = start_c
        seen = set()
        while len(out) < size:
            if c < 2 or c >= 0xFF0 or c in seen:
                raise ValueError(f"Corrupt FAT12 chain for {dos_path}")
            seen.add(c)
            base = self.cluster_offset(c)
            out.extend(self.data[base : base + self.cluster_size])
            c = self.get_fat(c)
        return bytes(out[:size])

    def list_dir(self, dos_dir: str = "") -> list[tuple[str, int, int]]:
        parts = [p for p in dos_dir.replace("\\", "/").split("/") if p]
        cur = 0
        for part in parts:
            off = self._find_entry(cur, self.encode_83(part))
            if off is None or not (self.data[off + 11] & 0x10):
                raise FileNotFoundError(dos_dir)
            cur = struct.unpack_from("<H", self.data, off + 26)[0]
        items = []
        for off in self._iter_dir_slots(cur):
            entry = self.data[off : off + 32]
            if entry[0] == 0x00:
                break
            if entry[0] == 0xE5 or (entry[11] & 0x08):
                continue
            name = self.decode_83(entry[:11])
            attr = entry[11]
            size = struct.unpack_from("<I", entry, 28)[0]
            items.append((name, attr, size))
        return items


def clone_and_inject(src_img: Path, dst_img: Path, files_map: dict[str, bytes]) -> None:
    if src_img.resolve() != dst_img.resolve():
        shutil.copyfile(src_img, dst_img)
    fat = Fat12Image(bytearray(dst_img.read_bytes()))
    for dos_path, payload in files_map.items():
        fat.write_file(dos_path, payload)
    dst_img.write_bytes(fat.data)


def build_floppy_180k(boot_sector_src: Path, files_map: dict[str, bytes]) -> bytes:
    """Create a 184,320-byte FAT12 floppy image (512B/cluster) from boot sector + files."""
    image = bytearray(184320)
    image[:512] = boot_sector_src.read_bytes()[:512]
    fat = bytearray(1024)
    fat[:3] = b"\xfc\xff\xff"
    root_off = 2560
    data_off = 4608
    cluster = 2
    slot = 0

    def set_fat(c: int, val: int) -> None:
        off = c + c // 2
        pair = int.from_bytes(fat[off : off + 2], "little")
        pair = (pair & 0x000F) | ((val & 0xFFF) << 4) if (c & 1) else (pair & 0xF000) | (val & 0xFFF)
        fat[off : off + 2] = pair.to_bytes(2, "little")

    for name, payload in files_map.items():
        name83 = Fat12Image.encode_83(name)
        count = (len(payload) + 511) // 512
        if cluster + count - 2 > 351:
            raise RuntimeError("180K floppy image capacity exceeded")
        entry = bytearray(32)
        entry[:11] = name83
        entry[11] = 0x20
        struct.pack_into("<HI", entry, 26, cluster if count else 0, len(payload))
        image[root_off + slot * 32 : root_off + (slot + 1) * 32] = entry
        slot += 1
        for i in range(count):
            c = cluster + i
            set_fat(c, 0xFFF if i + 1 == count else c + 1)
            chunk = payload[i * 512 : (i + 1) * 512]
            off = data_off + (c - 2) * 512
            image[off : off + len(chunk)] = chunk
        cluster += count

    image[512:1536] = fat
    image[1536:2560] = fat
    return bytes(image)


def main():
    p = argparse.ArgumentParser(description="Inject or extract files in XT FAT12 harddisk image")
    p.add_argument("image", type=Path)
    p.add_argument("--out", type=Path, help="Output image path (default: modify image in place)")
    p.add_argument("--put", nargs=2, action="append", metavar=("LOCAL", "DOS_PATH"), default=[])
    p.add_argument("--get", nargs=2, action="append", metavar=("DOS_PATH", "LOCAL"), default=[])
    p.add_argument("--ls", nargs="?", const="", help="List directory in image")
    args = p.parse_args()

    target = args.out or args.image
    if args.out:
        shutil.copyfile(args.image, target)
    fat = Fat12Image(bytearray(target.read_bytes()))
    for local_path, dos_path in args.put:
        fat.write_file(dos_path, Path(local_path).read_bytes())
    if args.put:
        target.write_bytes(fat.data)
    for dos_path, local_path in args.get:
        Path(local_path).write_bytes(fat.read_file(dos_path))
    if args.ls is not None:
        for name, attr, size in fat.list_dir(args.ls):
            tag = "<DIR>" if (attr & 0x10) else f"{size:8d}"
            print(f"{name:13s} {tag}")


if __name__ == "__main__":
    main()
