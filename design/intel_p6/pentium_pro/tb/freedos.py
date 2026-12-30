"""Build a 16-bit lockstep fixture from the official FreeDOS 1.3 boot floppy."""
import hashlib
import struct
import sys
import zipfile
from pathlib import Path

archive = Path(sys.argv[1])
if hashlib.sha256(archive.read_bytes()).hexdigest() != "75a4e11a7fce6f124e20927b3022b4b715a2a3f7324c5f5bfea42d90d80eb072":
    raise SystemExit("Expected the official FreeDOS 1.3 Floppy Edition archive")
with zipfile.ZipFile(archive) as bundle:
    disk = bundle.read("144m/x86BOOT.img")

# Independently follow the FAT12 chain. The guest reads the original
# sectors via INT 13h and must produce these exact bytes at 0060:0000.
root = disk[19*512:33*512]


def extract(directory, name):
    entry = next(i for i in range(0, len(directory), 32)
                 if directory[i:i+11] == name and directory[i+11] != 0x0f)
    cluster, size = struct.unpack_from("<HI", directory, entry + 26)
    data = bytearray()
    seen = set()
    while cluster < 0xff8:
        if not 2 <= cluster < 2880 - 31 or cluster in seen:
            raise SystemExit("Unexpected boot floppy cluster chain")
        seen.add(cluster)
        pos = (cluster + 31) * 512
        data.extend(disk[pos:pos+512])
        pair = struct.unpack_from("<H", disk, 512 + cluster * 3 // 2)[0]
        cluster = (pair >> (4 if cluster & 1 else 0)) & 0xfff
    if directory[entry + 11] & 0x10:
        return data
    assert len(data) >= size
    return data[:size]


def shell_disk(files):
    # Keep the original boot sector and geometry. Allocate the files
    # contiguously in the first 640 sectors, backed by A0000h..EFFFFh.
    image = bytearray(640 * 512)
    image[:512] = disk[:512]
    fat = bytearray(9 * 512)
    fat[:3] = bytes.fromhex("f0ffff")
    first = 2
    for i, (name, data) in enumerate(files):
        end = first + (len(data) + 511) // 512
        assert end + 31 <= 640
        struct.pack_into("<11sB14xHI", image, 19*512 + i*32, name, 0x20, first, len(data))
        pos = (first + 31) * 512
        image[pos:pos+len(data)] = data
        for cluster in range(first, end):
            link = cluster + 1 if cluster + 1 < end else 0xfff
            pos = cluster * 3 // 2
            pair = struct.unpack_from("<H", fat, pos)[0]
            struct.pack_into("<H", fat, pos, pair | link << (4 if cluster & 1 else 0))
        first = end
    image[512:19*512] = fat + fat
    return image


kernel = extract(root, b"KERNEL  SYS")
assert len(kernel) == 46485
mode = sys.argv[2] if len(sys.argv) > 2 else "loader"
shell = mode in ("shell", "package")
if shell:
    freedos = extract(root, b"FREEDOS    ")
    command = extract(extract(freedos, b"BIN        "), b"COMMAND COM")
    assert len(command) == 85480
    disk = shell_disk([(b"KERNEL  SYS", kernel), (b"COMMAND COM", command),
                       (b"CONFIG  SYS", b"SHELL=COMMAND.COM /P\r\n"),
                       (b"AUTOEXECBAT", b"@ECHO OFF\r\n")])
mem = bytearray(1 << 20)
base = 0xf0000 if shell else 0x30000
if mode == "package":
    # The only entry point is the power-on reset alias.
    struct.pack_into("<BHH", mem, 0xffff0, 0xea, 0, base >> 4)
else:
    mem[0x7c00:0x7e00] = disk[:512]
    struct.pack_into("<II", mem, 0xffe0, 0x10000, 16)
    struct.pack_into("<BHH", mem, 0x10000, 0xea, 0, base >> 4)
bios = Path(sys.argv[3] if len(sys.argv) > 3 else "work/freedos_bios.bin").read_bytes()
assert len(bios) <= 4096
mem[base:base+len(bios)] = bios
mem[base+4096:base+4096+len(kernel)] = kernel
if shell:
    mem[0xa0000:0xf0000] = disk
else:
    mem[0x40000:] = disk[:1536*512]
Path("work/dos_reset.bin" if mode == "package" else "work/freedos.bin").write_bytes(mem)
