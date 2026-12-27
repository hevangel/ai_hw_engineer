"""CHS range checks independent of the DOS image."""
import unittest

from ata import Drive


class RangeTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        # Two distinguishable sectors straddling a cylinder boundary.
        cls.image = bytearray(41820 * 512)
        cls.image[67*512:69*512] = b"A" * 512 + b"B" * 512
        cls.image[-512:] = b"Z" * 512

    def read_chs(self, cylinder, head, sector, count):
        drive = Drive(self.image)
        for index, value in enumerate((count, sector, cylinder & 255,
                                       cylinder >> 8, 0xa0 | head), 2):
            drive.write(0x1f0 + index, value)
        drive.write(0x1f7, 0x20)
        return drive

    def test_cylinder_transition(self):
        drive = self.read_chs(0, 3, 17, 2)
        for expected in (0x4141, 0x4242):
            for _ in range(256):
                self.assertEqual(drive.read(0x1f0), expected)
        self.assertEqual(drive.read(0x1f7), 0x50)

    def test_last_sector(self):
        drive = self.read_chs(614, 3, 17, 1)
        self.assertEqual(drive.data, b"Z" * 512)

    def test_invalid_ranges(self):
        for request in ((0, 0, 0, 1), (0, 0, 18, 1), (0, 4, 1, 1),
                        (615, 0, 1, 1), (614, 3, 17, 2)):
            with self.subTest(request=request), self.assertRaises(AssertionError):
                self.read_chs(*request)


if __name__ == "__main__":
    unittest.main()
