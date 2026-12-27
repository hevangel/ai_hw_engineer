#!/usr/bin/env python3
"""Convert a MAINDEC-CQKC style octal transcription into loadable files.

Input syntax (the format of jks-prv/MAINDEC-CQKC, CQKC_D_34_40_45.txt):
    = ADDR                 set the load origin
    W [W [W]]              one to three 16-bit octal words
    b NNN                  one byte
    : ADDR                 check: the previous word was at ADDR
    :: ADDR                check: the next word goes to ADDR
    // ...                 comment
    #define X, #ifdef X, #if 0, #if 1, #else, #endif   (nestable)

Outputs, chosen by the extension of each output path:
    .abs   DEC absolute-loader paper tape format (blocks of 001 000, byte
           count, load address, data, checksum; a final block with an odd
           address and no data ends the tape without starting the program)
    .lst   one line per word: load address and source line
    .img   this system's image format: "addr word" octal pairs and
           "start ADDR" (see tb/sim_main.cpp)

Usage: txt2abs.py IN.txt OUT [OUT...] [--def NAME]... [--start ADDR]
"""
import re
import sys


def parse(path, defs, listing=None):
    defs = set(defs)
    mem = {}                      # byte address -> byte
    blocks = []                   # (origin, [bytes]) in tape order
    cur = None
    org = pc = 0
    stack = []                    # one entry per #if level: True = active

    def active():
        return all(stack)

    def flush():
        nonlocal cur
        if cur and cur[1]:
            blocks.append(cur)
        cur = None

    def put(b):
        nonlocal cur, pc
        if cur is None:
            cur = (pc, [])
        cur[1].append(b)
        mem[pc] = b
        pc = (pc + 1) & 0o177777

    for n, raw in enumerate(open(path, encoding="latin-1"), 1):
        line = raw.strip()
        if not line or line.startswith("//"):
            continue
        if line == "#else":
            stack[-1] = not stack[-1]
            continue
        if line == "#endif":
            stack.pop()
            continue
        if line in ("#if 0", "#if 1"):
            stack.append(line == "#if 1")
            continue
        m = re.match(r"#ifdef\s+(\S+)", line)
        if m:
            stack.append(m.group(1) in defs)
            continue
        if not active():
            continue
        m = re.match(r"#define\s+(\S+)", line)
        if m:
            defs.add(m.group(1))
            continue
        if line.startswith("#error"):
            raise SystemExit(f"{path}:{n}: {line}")
        if line.startswith("#warning"):
            continue
        m = re.match(r"=\s*([0-7]+)", line)
        if m:
            flush()
            pc = org = int(m.group(1), 8)
            continue
        m = re.match(r"::\s*([0-7]+)", line)
        if m:
            if pc != int(m.group(1), 8):
                raise SystemExit(f"{path}:{n}: pc {pc:06o} != {m.group(1)}")
            flush()
            continue
        m = re.match(r":\s*([0-7]+)", line)
        if m:
            if pc - 2 != int(m.group(1), 8):
                raise SystemExit(f"{path}:{n}: pc-2 {pc - 2:06o} != {m.group(1)}")
            flush()
            continue
        m = re.match(r"b\s+([0-7]+)", line)
        if m:
            put(int(m.group(1), 8) & 0o377)
            continue
        words = re.match(r"([0-7]+)(?:\s+([0-7]+))?(?:\s+([0-7]+))?", line)
        if not words:
            raise SystemExit(f"{path}:{n}: syntax: {line}")
        if pc & 1:
            raise SystemExit(f"{path}:{n}: odd pc {pc:06o}")
        if listing is not None:
            listing.append(f"{pc:06o}  {line}")
        for w in words.groups():
            if w is None:
                continue
            v = int(w, 8)
            if v > 0o177777:
                raise SystemExit(f"{path}:{n}: range {w}")
            put(v & 0o377)
            put(v >> 8)
    flush()
    return mem, blocks


def abs_tape(blocks):
    out = bytearray()
    for org, data in blocks + [(1, [])]:
        n = len(data) + 6
        hdr = [1, 0, n & 0o377, n >> 8, org & 0o377, org >> 8]
        body = hdr + data
        out += bytes(body + [(-sum(body)) & 0o377])
    return bytes(out)


def main(argv):
    defs = []
    outs = []
    start = None
    args = iter(argv[1:])
    src = next(args)
    for a in args:
        if a == "--def":
            defs.append(next(args))
        elif a == "--start":
            start = int(next(args), 8)
        else:
            outs.append(a)
    listing = [] if any(o.endswith(".lst") for o in outs) else None
    mem, blocks = parse(src, defs, listing)
    for out in outs:
        if out.endswith(".lst"):
            open(out, "w").write("\n".join(listing) + "\n")
        elif out.endswith(".abs"):
            open(out, "wb").write(abs_tape(blocks))
        else:
            with open(out, "w") as f:
                for a in sorted({a & ~1 for a in mem}):
                    f.write(f"{a:06o} {mem.get(a, 0) | (mem.get(a + 1, 0) << 8):06o}\n")
                if start is not None:
                    f.write(f"start {start:06o}\n")
    lo = min(mem) if mem else 0
    hi = max(mem) if mem else 0
    print(f"{src}: {len(mem)} bytes in {len(blocks)} blocks, {lo:06o}-{hi:06o}")


if __name__ == "__main__":
    main(sys.argv)
