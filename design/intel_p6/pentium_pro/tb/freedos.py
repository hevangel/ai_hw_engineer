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
entry = next(root[i:i+32] for i in range(0, len(root), 32) if root[i:i+11] == b"KERNEL  SYS")
cluster, size = struct.unpack_from("<HI", entry, 26)
kernel = bytearray()
seen = set()
while cluster < 0xff8:
    if not 2 <= cluster < 1536 - 31 or cluster in seen:
        raise SystemExit("Unexpected boot floppy cluster chain")
    seen.add(cluster)
    pos = (cluster + 31) * 512
    kernel.extend(disk[pos:pos+512])
    pair = struct.unpack_from("<H", disk, 512 + cluster * 3 // 2)[0]
    cluster = (pair >> (4 if cluster & 1 else 0)) & 0xfff
assert size == 46485 and len(kernel) >= size
mem = bytearray(1 << 20)
mem[0x7c00:0x7e00] = disk[:512]
struct.pack_into("<II", mem, 0xffe0, 0x10000, 16)
mem[0x10000:0x10005] = bytes.fromhex("ea 00 00 00 30")
bios = Path("work/freedos_bios.bin").read_bytes()
assert len(bios) <= 4096
mem[0x30000:0x30000+len(bios)] = bios
mem[0x31000:0x31000+size] = kernel[:size]
mem[0x40000:] = disk[:1536*512]
Path("work/freedos.bin").write_bytes(mem)
