#!/usr/bin/env python3
"""Minimal big-endian ELF32 SPARC V8 static linker.

Links crt0.o + workload.o into a flat 256 KiB big-endian hex image (workload.hex)
and emits workload_meta.json containing entry/halt symbol addresses.
Supports .vectors, .text, .rodata, .data, .bss and SPARC relocations:
  R_SPARC_32 (3), R_SPARC_WDISP30 (7), R_SPARC_WDISP22 (8),
  R_SPARC_HI22 (9), R_SPARC_13 (11), R_SPARC_LO10 (12).
"""

import json
import struct
import sys


SHT_PROGBITS = 1
SHT_SYMTAB = 2
SHT_STRTAB = 3
SHT_RELA = 4
SHT_NOBITS = 8
SHF_ALLOC = 0x2


def read_cstr(blob: bytes, off: int) -> str:
    end = blob.index(b"\x00", off)
    return blob[off:end].decode("ascii", errors="replace")


def parse_elf32_be(path: str):
    data = open(path, "rb").read()
    if data[:6] != b"\x7fELF\x01\x02":
        raise ValueError(f"{path}: not ELF32 big-endian")
    _, e_machine, _, _, _, e_shoff, _, _, _, _, e_shentsize, e_shnum, e_shstrndx = struct.unpack(
        ">HHIIIIIHHHHHH", data[16:52]
    )
    if e_machine != 2:  # EM_SPARC
        raise ValueError(f"{path}: not EM_SPARC (got {e_machine})")

    shdrs = []
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        shdrs.append(struct.unpack(">IIIIIIIIII", data[off:off + 40]))

    shstr_off = shdrs[e_shstrndx][4]
    shstr_sz = shdrs[e_shstrndx][5]
    shstr = data[shstr_off:shstr_off + shstr_sz]

    sections = []
    for i, s in enumerate(shdrs):
        name = read_cstr(shstr, s[0])
        s_type, s_flags, _, s_off, s_size, s_link, s_info, s_align, s_entsize = s[1:]
        raw = b"" if s_type == SHT_NOBITS else data[s_off:s_off + s_size]
        sections.append({
            "idx": i, "name": name, "type": s_type, "flags": s_flags,
            "size": s_size, "link": s_link, "info": s_info,
            "align": max(s_align, 1), "entsize": s_entsize, "raw": bytearray(raw),
        })

    syms = []
    sym_sec = next((s for s in sections if s["type"] == SHT_SYMTAB), None)
    if sym_sec:
        str_sec = sections[sym_sec["link"]]["raw"]
        for off in range(0, len(sym_sec["raw"]), 16):
            st_name, st_val, st_size, st_info, st_other, st_shndx = struct.unpack(">IIIBBH", sym_sec["raw"][off:off + 16])
            syms.append({
                "name": read_cstr(bytes(str_sec), st_name),
                "value": st_val,
                "size": st_size,
                "bind": st_info >> 4,
                "type": st_info & 0xF,
                "shndx": st_shndx,
            })

    relas = []
    for s in sections:
        if s["type"] == SHT_RELA:
            entries = []
            for off in range(0, len(s["raw"]), 12):
                r_offset, r_info, r_addend = struct.unpack(">IIi", s["raw"][off:off + 12])
                entries.append({
                    "offset": r_offset,
                    "sym": r_info >> 8,
                    "type": r_info & 0xFF,
                    "addend": r_addend,
                })
            relas.append({"target": s["info"], "entries": entries})

    return {"path": path, "sections": sections, "syms": syms, "relas": relas}


def align_up(val: int, align: int) -> int:
    return (val + align - 1) & ~(align - 1)


def main():
    if len(sys.argv) < 4:
        print("Usage: link_sparc.py <out.hex> <out_meta.json> <obj1.o> [obj2.o ...]", file=sys.stderr)
        sys.exit(2)

    out_hex, out_meta = sys.argv[1], sys.argv[2]
    objs = [parse_elf32_be(p) for p in sys.argv[3:]]

    # Place sections: .vectors first at 0x0, then .text, .rodata, .data, .bss
    order = [".vectors", ".text", ".rodata", ".data", ".bss"]
    cur = 0
    sec_addr = {}

    def sec_bucket(s):
        n = s["name"]
        if n == ".vectors":
            return 0
        if n == ".text" or n.startswith(".text."):
            return 1
        if n == ".rodata" or n.startswith(".rodata."):
            return 2
        if n == ".data" or n.startswith(".data."):
            return 3
        if n == ".bss" or n.startswith(".bss."):
            return 4
        return 99

    placed = []
    for b in range(5):
        for oi, o in enumerate(objs):
            for s in o["sections"]:
                if (s["flags"] & SHF_ALLOC) and s["size"] > 0 and sec_bucket(s) == b:
                    cur = align_up(cur, max(s["align"], 4))
                    sec_addr[(oi, s["idx"])] = cur
                    placed.append((oi, s, cur))
                    cur += s["size"]

    # Build global symbol table
    global_syms = {}
    for oi, o in enumerate(objs):
        for sym in o["syms"]:
            if sym["bind"] in (1, 2) and sym["shndx"] not in (0, 0xFFF1, 0xFFF2) and sym["name"]:
                base = sec_addr.get((oi, sym["shndx"]), 0)
                global_syms[sym["name"]] = base + sym["value"]

    def resolve_sym(oi: int, si: int) -> int:
        sym = objs[oi]["syms"][si]
        if sym["shndx"] == 0:
            if sym["name"] not in global_syms:
                raise ValueError(f"Undefined symbol '{sym['name']}' in {objs[oi]['path']}")
            return global_syms[sym["name"]]
        if sym["shndx"] == 0xFFF1:  # SHN_ABS
            return sym["value"]
        return sec_addr[(oi, sym["shndx"])] + sym["value"]

    # Build image buffer
    img_size = align_up(max(cur, 4), 4)
    img = bytearray(img_size)
    for oi, s, addr in placed:
        if s["type"] != SHT_NOBITS:
            img[addr:addr + len(s["raw"])] = s["raw"]

    # Apply relocations
    for oi, o in enumerate(objs):
        for rel in o["relas"]:
            if (oi, rel["target"]) not in sec_addr:
                continue
            base = sec_addr[(oi, rel["target"])]
            for e in rel["entries"]:
                p = base + e["offset"]
                s_val = resolve_sym(oi, e["sym"])
                a = e["addend"]
                rtype = e["type"]
                word = struct.unpack(">I", img[p:p + 4])[0]
                if rtype == 3:  # R_SPARC_32
                    word = (s_val + a) & 0xFFFFFFFF
                elif rtype == 7:  # R_SPARC_WDISP30
                    disp = ((s_val + a) - p) >> 2
                    word = (word & 0xC0000000) | (disp & 0x3FFFFFFF)
                elif rtype == 8:  # R_SPARC_WDISP22
                    disp = ((s_val + a) - p) >> 2
                    word = (word & 0xFFC00000) | (disp & 0x003FFFFF)
                elif rtype == 9:  # R_SPARC_HI22
                    hi = ((s_val + a) >> 10) & 0x003FFFFF
                    word = (word & 0xFFC00000) | hi
                elif rtype == 11:  # R_SPARC_13
                    imm = (s_val + a) & 0x1FFF
                    word = (word & 0xFFFFE000) | imm
                elif rtype == 12:  # R_SPARC_LO10
                    lo = (s_val + a) & 0x3FF
                    word = (word & 0xFFFFFC00) | lo
                else:
                    raise ValueError(f"Unsupported relocation type {rtype} in {o['path']} at 0x{p:x}")
                img[p:p + 4] = struct.pack(">I", word)

    # Emit 256 KiB word-per-line hex file
    mem_words = 65536
    words = [0x01000000] * mem_words
    for addr in range(0, len(img), 4):
        words[addr // 4] = struct.unpack(">I", img[addr:addr + 4])[0]
    with open(out_hex, "w") as f:
        for w in words:
            f.write(f"{w:08x}\n")

    meta = {
        "entry": f"0x{global_syms['_start']:08x}",
        "halt_pc": f"0x{global_syms['halt_loop']:08x}",
        "workload_main": f"0x{global_syms['workload_main']:08x}",
        "image_bytes": img_size,
    }
    with open(out_meta, "w") as f:
        json.dump(meta, f, indent=2)
        f.write("\n")

    print(f"Linked {len(objs)} objects -> {out_hex} ({img_size} bytes, halt_pc={meta['halt_pc']})")


if __name__ == "__main__":
    main()
