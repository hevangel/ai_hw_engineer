"""Build the Quake disk and read it back through the FAT16 structures.

Skipped when the ignored inputs work/PCDOS330-WIN310-VGA.json and
work/quake/quake106.zip are absent (see tb/prepare_quake_disk.py).
"""
import hashlib
import struct
import unittest
from pathlib import Path

import prepare_quake_disk as quake

WORK = Path(__file__).resolve().parents[1] / "work"
PCJS = WORK / "PCDOS330-WIN310-VGA.json"
ZIP = WORK / "quake" / "quake106.zip"


def read_bpb(disk):
    volume = struct.unpack_from("<I", disk, 0x1C6)[0] * 512
    sector, spc, reserved, fats, entries, _, _, fat_sectors = struct.unpack_from("<HBHBHHBH", disk, volume + 11)
    fat = volume + reserved * sector
    root = fat + fats * fat_sectors * sector
    return fat, fat_sectors * sector, fats, root, entries, root + entries * 32, spc * sector


def entries(raw):
    for offset in range(0, len(raw), 32):
        record = raw[offset:offset + 32]
        if record[0] == 0:
            return
        name, attribute = bytes(record[:11]), record[11]
        first, size = struct.unpack_from("<HI", record, 26)
        yield name, attribute, first, size


@unittest.skipUnless(PCJS.is_file() and ZIP.is_file(), "PC DOS or Quake inputs absent from work/")
class PrepareQuakeDiskTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        out = WORK / "prepare_quake_disk_test"
        out.mkdir(parents=True, exist_ok=True)
        image = out / "quake.img"
        quake.main(PCJS, ZIP, image)
        cls.disk = image.read_bytes()
        fat, fat_bytes, fats, root, count, data, cluster_bytes = read_bpb(cls.disk)
        cls.fat = cls.disk[fat:fat + fat_bytes]
        cls.fat_copies = [cls.disk[fat + i * fat_bytes:fat + (i + 1) * fat_bytes] for i in range(fats)]
        cls.root = cls.disk[root:root + count * 32]
        cls.data, cls.cluster_bytes = data, cluster_bytes

    def chain(self, first):
        clusters = [first]
        while True:
            link = struct.unpack_from("<H", self.fat, clusters[-1] * 2)[0]
            if link >= 0xFFF8:
                return clusters
            self.assertGreaterEqual(link, 2)
            self.assertNotIn(link, clusters)
            clusters.append(link)

    def read(self, first, size):
        body = b"".join(self.disk[self.data + (c - 2) * self.cluster_bytes:
                                  self.data + (c - 1) * self.cluster_bytes] for c in self.chain(first))
        self.assertEqual(len(body), -(-max(size, 1) // self.cluster_bytes) * self.cluster_bytes)
        return body[:size]

    def test_geometry_and_fats(self):
        self.assertEqual(len(self.disk), 615 * 4 * 17 * 512)
        self.assertEqual(len(set(self.fat_copies)), 1)

    def test_root_directory(self):
        listing = {name: (attribute, first, size) for name, attribute, first, size in entries(self.root)}
        self.assertEqual(list(listing), [b"IBMBIO  COM", b"IBMDOS  COM", b"COMMAND COM", b"CONFIG  SYS",
                                         b"AUTOEXECBAT", b"CWSDPMI EXE", b"QUAKE   EXE", b"ID1        "])
        self.assertEqual(self.read(*listing[b"CONFIG  SYS"][1:]), quake.CONFIG)
        autoexec = self.read(*listing[b"AUTOEXECBAT"][1:])
        self.assertEqual(autoexec, quake.AUTOEXEC)
        self.assertIn(b"QUAKE -mem 8 -nosound", autoexec)
        for name, path in ((b"CWSDPMI EXE", "CWSDPMI.EXE"), (b"QUAKE   EXE", "QUAKE.EXE")):
            self.assertEqual(hashlib.sha256(self.read(*listing[name][1:])).hexdigest(), quake.FILE_SHA256[path])
        self.assertEqual(listing[b"ID1        "][0], quake.ATTR_DIRECTORY)
        self.assertEqual(listing[b"ID1        "][2], 0)

    def test_id1_directory(self):
        id1 = next(first for name, _, first, _ in entries(self.root) if name == b"ID1        ")
        self.assertEqual(self.chain(id1), [id1])
        listing = list(entries(self.read(id1, self.cluster_bytes)))
        self.assertEqual(listing[0], (b".          ", quake.ATTR_DIRECTORY, id1, 0))
        self.assertEqual(listing[1], (b"..         ", quake.ATTR_DIRECTORY, 0, 0))
        name, attribute, first, size = listing[2]
        self.assertEqual((name, attribute, size), (b"PAK0    PAK", 0, 18689235))
        self.assertEqual(len(listing), 3)
        self.assertEqual(hashlib.sha256(self.read(first, size)).hexdigest(), quake.FILE_SHA256["ID1/PAK0.PAK"])

    def test_free_space_is_clear(self):
        used = max(c for name, _, first, size in entries(self.root) for c in self.chain(first) if first)
        pak = list(entries(self.read(next(f for n, _, f, _ in entries(self.root) if n == b"ID1        "),
                                     self.cluster_bytes)))[2]
        used = max(used, self.chain(pak[2])[-1])
        self.assertEqual(self.fat[(used + 1) * 2:], bytes(len(self.fat) - (used + 1) * 2))
        start = self.data + (used - 1) * self.cluster_bytes
        end = (17 + 41735) * 512  # partition start LBA plus its sector count
        self.assertEqual(self.disk[start:end].count(0), end - start)


if __name__ == "__main__":
    unittest.main()
