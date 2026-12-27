"""Independent FAT12 readers for verifying guest-created disk files."""
from __future__ import annotations


def _read_chain(
    image: bytes,
    *,
    fat_offset: int,
    data_offset: int,
    cluster_size: int,
    start_cluster: int,
    length: int,
) -> bytes:
    result = bytearray()
    visited: set[int] = set()
    cluster = start_cluster
    while len(result) < length:
        if not (2 <= cluster < 0xFF0) or cluster in visited:
            raise AssertionError(f"invalid FAT12 chain at cluster {cluster:#x}")
        visited.add(cluster)
        offset = data_offset + (cluster - 2) * cluster_size
        result.extend(image[offset : offset + cluster_size])
        entry_off = fat_offset + cluster + cluster // 2
        pair = int.from_bytes(image[entry_off : entry_off + 2], "little")
        cluster = pair >> 4 if (cluster & 1) else (pair & 0xFFF)
    return bytes(result[:length])


def read_fat12_pc160k_file(image: bytes, name: bytes) -> bytes:
    """Read an 8.3 entry from a PC DOS 1.00 160 KiB floppy image (no BPB).

    Geometry: sector 0 reserved, two 1-sector FATs, 64 root entries (sectors 3..6),
    data starts at sector 7, 512-byte clusters.
    """
    for position in range(3 * 512, 7 * 512, 32):
        entry = image[position : position + 32]
        if entry[:11] == name:
            cluster = int.from_bytes(entry[26:28], "little")
            size = int.from_bytes(entry[28:32], "little")
            return _read_chain(
                image,
                fat_offset=512,
                data_offset=7 * 512,
                cluster_size=512,
                start_cluster=cluster,
                length=size,
            )
    raise AssertionError(f"missing FAT12 file {name!r}")


def read_fat12_bpb_file(image: bytes, name: bytes) -> bytes:
    """Read an 8.3 entry from a BPB-bearing FAT12 volume image."""
    word = lambda offset: int.from_bytes(image[offset : offset + 2], "little")
    sector_size = word(11)
    cluster_sectors = image[13]
    reserved = word(14)
    fats = image[16]
    root_entries = word(17)
    fat_sectors = word(22)
    if sector_size != 512 or not cluster_sectors or fats != 2:
        raise AssertionError(
            f"unsupported FAT12 BPB: sector_size={sector_size}, cluster_sectors={cluster_sectors}, fats={fats}"
        )
    root = (reserved + fats * fat_sectors) * sector_size
    data = root + ((root_entries * 32 + sector_size - 1) // sector_size) * sector_size
    for position in range(root, root + root_entries * 32, 32):
        entry = image[position : position + 32]
        if entry[:11] != name:
            continue
        cluster = int.from_bytes(entry[26:28], "little")
        length = int.from_bytes(entry[28:32], "little")
        return _read_chain(
            image,
            fat_offset=reserved * sector_size,
            data_offset=data,
            cluster_size=cluster_sectors * sector_size,
            start_cluster=cluster,
            length=length,
        )
    raise AssertionError(f"missing FAT12 file {name!r}")
