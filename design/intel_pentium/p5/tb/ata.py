"""Read-only task file for the 615-cylinder DOS fixture in the CPU oracle."""


class Drive:
    def __init__(self, image):
        self.image = image
        self.reg = [0, 0, 1, 1, 0, 0, 0, 0]
        self.data = b""
        self.busy = False

    def write(self, port, value):
        if port == 0x3f6:
            self.busy = bool(value & 4)
            if self.busy:
                self.reg[2:6] = [1, 1, 0, 0]
                self.data = b""
        elif port == 0x1f7:
            assert not self.data and not self.busy and not self.reg[6] & 16
            if value == 0xec:
                words = {0: 64, 1: 615, 3: 4, 5: 512, 6: 17, 49: 512, 60: 41820, 80: 8}
                self.data = b"".join(words.get(i, 0).to_bytes(2, "little") for i in range(256))
                # ATA model text is byte-swapped within each word.
                self.data = self.data[:54] + b"5P" + b" " * 38 + self.data[94:]
            elif value == 0x20:
                count, sector, low, high, device = self.reg[2:7]
                assert count > 0 and not device & 64
                cylinder, head = high * 256 + low, device & 15
                assert cylinder < 615 and head < 4 and 1 <= sector <= 17
                lba = (cylinder * 4 + head) * 17 + sector - 1
                assert lba + count <= 41820
                self.data = self.image[lba*512:(lba+count)*512]
                assert len(self.data) == 512 * count
            else:
                raise ValueError(f"Unsupported ATA command {value:#x}")
        elif 0x1f0 <= port < 0x1f7:
            self.reg[port-0x1f0] = value

    def read(self, port):
        if self.reg[6] & 16:
            return 255 if port in (0x1f2, 0x1f3) else 0
        if port in (0x3f6, 0x1f7):
            return 0x80 if self.busy else 0x58 if self.data else 0x50
        if port == 0x1f0:
            assert self.data
            value = int.from_bytes(self.data[:2], "little")
            self.data = self.data[2:]
            return value
        return self.reg[port-0x1f0]
