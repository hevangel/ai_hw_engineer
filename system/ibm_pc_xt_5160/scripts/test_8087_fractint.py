#!/usr/bin/env python3
"""Step 4b: Run Fractint 20.0 in forced 8087 floating-point CGA batch mode on 640 KiB XT 5160."""
import argparse
import json
import os
import struct
from pathlib import Path

from create_disk_dos330 import main as build_dos330_hd
from inject_fat12 import Fat12Image, clone_and_inject
from xt_console import ROOT, Console


def at_prompt(t: str) -> bool:
    s = t.rstrip()
    return s.endswith("C>") or s.endswith("C:\\>")


def decode_gif_pixels(gif_bytes: bytes) -> tuple[int, int, list[int]]:
    """Minimal pure-Python GIF87a/89a LZW decoder returning (width, height, indices)."""
    assert gif_bytes[:6] in (b"GIF87a", b"GIF89a"), f"Not a GIF: {gif_bytes[:6]!r}"
    w, h, packed = struct.unpack_from("<HHB", gif_bytes, 6)
    pos = 13
    if packed & 0x80:
        gct_size = 3 * (1 << ((packed & 7) + 1))
        pos += gct_size
    while pos < len(gif_bytes):
        blk = gif_bytes[pos]
        pos += 1
        if blk == 0x21:  # extension
            pos += 1  # label
            while True:
                n = gif_bytes[pos]
                pos += 1
                if n == 0:
                    break
                pos += n
        elif blk == 0x2C:  # image descriptor
            _ix, _iy, iw, ih, ipacked = struct.unpack_from("<HHHHB", gif_bytes, pos)
            pos += 9
            if ipacked & 0x80:
                pos += 3 * (1 << ((ipacked & 7) + 1))
            min_code_size = gif_bytes[pos]
            pos += 1
            raw = bytearray()
            while True:
                n = gif_bytes[pos]
                pos += 1
                if n == 0:
                    break
                raw.extend(gif_bytes[pos : pos + n])
                pos += n

            clear_code = 1 << min_code_size
            eoi_code = clear_code + 1
            code_size = min_code_size + 1
            next_code = eoi_code + 1
            table = {i: [i] for i in range(clear_code)}

            bit_buf = 0
            bit_cnt = 0
            byte_idx = 0

            def next_sym() -> int:
                nonlocal bit_buf, bit_cnt, byte_idx
                while bit_cnt < code_size:
                    bit_buf |= raw[byte_idx] << bit_cnt
                    byte_idx += 1
                    bit_cnt += 8
                val = bit_buf & ((1 << code_size) - 1)
                bit_buf >>= code_size
                bit_cnt -= code_size
                return val

            pixels: list[int] = []
            prev: list[int] | None = None
            while True:
                code = next_sym()
                if code == clear_code:
                    code_size = min_code_size + 1
                    next_code = eoi_code + 1
                    table = {i: [i] for i in range(clear_code)}
                    prev = None
                    continue
                if code == eoi_code:
                    break
                if code in table:
                    entry = table[code]
                elif code == next_code and prev is not None:
                    entry = prev + [prev[0]]
                else:
                    raise ValueError(f"Invalid LZW code {code}")
                pixels.extend(entry)
                if prev is not None and next_code < 4096:
                    table[next_code] = prev + [entry[0]]
                    next_code += 1
                    if next_code == (1 << code_size) and code_size < 12:
                        code_size += 1
                prev = entry
            return iw, ih, pixels
        elif blk == 0x3B:
            break
        else:
            raise ValueError(f"Unknown GIF block {blk:#x}")
    raise ValueError("No image block found in GIF")


def fractint_mandel_color(cx: float, cy: float, maxiter: int = 16) -> int:
    """Reference CGA 4-color Fractint mapping (inside=1, iter<=2 -> 1, iter>=3 -> (iter-1)%4)."""
    zx, zy = cx, cy
    for it in range(1, maxiter):
        if zx * zx + zy * zy > 4.0:
            return 1 if it <= 2 else (it - 1) % 4
        zx, zy = zx * zx - zy * zy + cx, 2.0 * zx * zy + cy
    return 1


def verify_mandel_gif(gif_bytes: bytes) -> dict:
    """Decode and verify Mandelbrot GIF against full-grid CGA 4-color reference."""
    w, h, pixels = decode_gif_pixels(gif_bytes)
    assert (w, h) == (160, 100), f"Unexpected GIF dimensions {w}x{h}"
    assert len(pixels) == w * h, f"Unexpected pixel count {len(pixels)}"
    unique_colors = set(pixels)
    assert unique_colors == {0, 1, 2, 3}, f"Unexpected palette indices: {sorted(unique_colors)}"

    grid = [
        [fractint_mandel_color(-2.5 + 4.0 * x / (w - 1), 1.5 - 3.0 * y / (h - 1), 16) for x in range(w)]
        for y in range(h)
    ]
    all_matches = sum(1 for y in range(h) for x in range(w) if pixels[y * w + x] == grid[y][x])
    all_acc = all_matches / (w * h)

    stable_matches = 0
    stable_total = 0
    for y in range(1, h - 1):
        for x in range(1, w - 1):
            c0 = grid[y][x]
            if all(grid[y + dy][x + dx] == c0 for dy in (-1, 0, 1) for dx in (-1, 0, 1)):
                stable_total += 1
                if pixels[y * w + x] == c0:
                    stable_matches += 1
    stable_acc = stable_matches / stable_total

    assert all_acc >= 0.99, f"Full-grid match too low: {all_matches}/{w*h} ({all_acc:.2%})"
    assert stable_acc == 1.0, f"Region-interior match expected 100%: {stable_matches}/{stable_total} ({stable_acc:.2%})"

    return {
        "gif_bytes": len(gif_bytes),
        "dimensions": [w, h],
        "unique_colors": sorted(unique_colors),
        "all_pixel_match": f"{all_matches}/{w * h} ({all_acc:.2%})",
        "interior_region_match": f"{stable_matches}/{stable_total} ({stable_acc:.2%})",
    }


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--verify-gif", type=Path, help="Verify an existing MANDEL.GIF without re-running XT simulation")
    args = p.parse_args()
    if args.verify_gif is not None:
        info = verify_mandel_gif(args.verify_gif.read_bytes())
        print(
            f"PASS MANDEL.GIF verify: {info['dimensions'][0]}x{info['dimensions'][1]} ({info['gif_bytes']} B), "
            f"all={info['all_pixel_match']}, region_interior={info['interior_region_match']}"
        )
        return
    ckpt = ROOT / "work/pre_hd_640k.save"
    if not ckpt.exists():
        raise FileNotFoundError(f"Missing {ckpt}; run boot_640k_checkpoint.py first")

    src_dir = ROOT / "work/downloads/fractint/extracted"
    files_map = {}
    for fname in ("fractint.exe", "fractint.cfg", "default.map"):
        files_map[f"FRACTINT/{fname.upper()}"] = (src_dir / fname).read_bytes()

    dos330_hd = ROOT / "work/harddisk-dos330.img"
    if not dos330_hd.exists():
        build_dos330_hd()

    private = ROOT / "work/test-fractint-hd.img"
    clone_and_inject(dos330_hd, private, files_map)

    os.environ["IBM_XT_640K"] = "1"
    os.environ["IBM_XT_DISK"] = str(private)
    os.environ["IBM_XT_RESUME"] = str(ckpt)

    c = Console("fractint_trace.log")
    try:
        c.wait(lambda s, t, h: "Enter new date" in t, 100_000_000, "XT 640K resume to PC DOS 3.30")
        c.type("10-16-83\r")
        c.wait(lambda s, t, h: "Enter new time" in t, label="DOS date")
        c.type("\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="DOS C prompt")

        c.type("cd \\fractint\r")
        c.wait(lambda s, t, h: s["keysQueued"] == 0 and at_prompt(t), label="CD FRACTINT")

        before_fpu = c.state["fpuCommands"]
        before_cycles = c.state["cycles"]
        c.type(
            "fractint video=F5 viewwindows=2 float=yes maxiter=16 "
            "sound=off exitnoask=yes batch=yes savename=c:\\mandel.gif\r"
        )
        text = c.wait(
            lambda s, t, h: s["keysQueued"] == 0 and s["cycles"] > before_cycles + 5_000_000 and at_prompt(t),
            280_000_000,
            "Fractint 8087 Mandelbrot batch",
        )
        saved_hd = ROOT / "work/verified-fractint-hd.img"
        c.cmd(f"HDSAVE {saved_hd}")

        fat = Fat12Image(bytearray(saved_hd.read_bytes()))
        gif_bytes = fat.read_file("MANDEL.GIF")
        (ROOT / "work/MANDEL.GIF").write_bytes(gif_bytes)

        results = verify_mandel_gif(gif_bytes)

        delta_fpu = c.state["fpuCommands"] - before_fpu
        delta_cycles = c.state["cycles"] - before_cycles
        assert delta_fpu >= 10_000, f"Expected heavy 8087 usage, got {delta_fpu}"

        results["fractint_cycles"] = delta_cycles
        results["fractint_fpu_commands"] = delta_fpu
        (ROOT / "work/fractint_results.json").write_text(json.dumps(results, indent=2))
        print(
            f"PASS Step 4b Fractint: {results['dimensions'][0]}x{results['dimensions'][1]} GIF "
            f"({results['gif_bytes']} B), all={results['all_pixel_match']}, "
            f"region_interior={results['interior_region_match']}, {delta_fpu} FPU cmds in {delta_cycles} cycles"
        )
    finally:
        c.close()


if __name__ == "__main__":
    main()
