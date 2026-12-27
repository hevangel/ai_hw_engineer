#!/usr/bin/env python3
"""Convert a DEC PDP-8 BIN-format (or RIM-format) paper tape to a hex image.

Usage: bin2hex.py TAPE OUT.hex [--rim] [--all] [--patch OCTADDR=OCTVAL ...]
The BIN format is a stream of 6-bit frames, two per 12-bit word; a word with
bit 0 of its high frame set (value > 0o7777) is an origin; frames 0o300-0o377
select the memory field (ignored: this machine has 4K); the tape ends with a
12-bit checksum word followed by frame 0o200. The result is one $readmemh line
per address (only the first section is loaded unless --all, as SIMH LOAD does; xxx for words the tape does not load), the format tb_top reads.
Field-0 words only are kept; the loaded address range is printed.
"""
import sys


def load_bin(data: bytes, all_sections: bool = False):
    mem = {}
    pos = [0]
    n = len(data)
    sections = 0
    state = {"newf": 0}

    def getc():
        """Next frame; field-setting frames (0o300-0o377) are absorbed."""
        while pos[0] < n:
            b = data[pos[0]]
            pos[0] += 1
            if b >= 0o300:
                state["newf"] = (b >> 3) & 7
                continue
            return b
        return None

    while True:
        hi = getc()
        while hi is not None and (hi == 0 or hi >= 0o200):
            hi = getc()
        if hi is None:
            return mem, sections
        origin = csum = field = 0
        state["newf"] = 0
        while True:
            lo = getc()
            if lo is None:
                return mem, sections
            wd = (hi << 6) | lo
            t = hi
            hi = getc()
            if hi is None:
                return mem, sections
            if hi == 0o200:               # wd is the checksum word
                if (csum - wd) & 0o7777:
                    raise SystemExit("checksum error in section %d" % sections)
                sections += 1
                if not all_sections:
                    return mem, sections
                break
            csum += t + lo
            if wd > 0o7777:
                origin = wd & 0o7777
            else:
                if field == 0:
                    mem[origin] = wd
                origin = (origin + 1) & 0o7777
            field = state["newf"]


def load_rim(data: bytes):
    mem = {}
    i = 0
    while i < len(data) and (data[i] == 0 or data[i] >= 0o200):
        i += 1
    origin = 0o200
    while i + 1 < len(data) and data[i] < 0o200:
        wd = (data[i] << 6) | data[i + 1]
        if wd > 0o7777:
            origin = wd & 0o7777
        else:
            mem[origin & 0o7777] = wd
            origin += 1
        i += 2
    return mem, 1


def main() -> int:
    argv = sys.argv[1:]
    patches = []
    while "--patch" in argv:
        k = argv.index("--patch")
        a, v = argv[k + 1].split("=")
        patches.append((int(a, 8), int(v, 8)))
        del argv[k:k + 2]
    args = [a for a in argv if not a.startswith("--")]
    data = open(args[0], "rb").read()
    mem, sections = (load_rim(data) if "--rim" in argv else load_bin(data, "--all" in argv))
    for a, v in patches:
        mem[a] = v
    with open(args[1], "w") as out:
        for a in range(4096):
            out.write(("%03x\n" % mem[a]) if a in mem else "xxx\n")
    lo, hi = min(mem), max(mem)
    print(f"{len(mem)} words, {oct(lo)}..{oct(hi)}, {sections} section(s)")
    return 0


if __name__ == "__main__":
    sys.exit(main())
