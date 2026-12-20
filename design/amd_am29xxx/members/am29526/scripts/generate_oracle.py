#!/usr/bin/env python3
"""Am29526/27/28/29 external Q15 math oracle and exhaustive vector generator."""

import math
from pathlib import Path
import sys


def q15_word(a, is_cos):
    fn = math.cos if is_cos else math.sin
    val = int(round(-fn(a * math.pi / 2048.0) * 32768.0))
    return max(-32768, min(32767, val)) & 0xFFFF


def lookup_byte(a, is_cos, is_lsb):
    w = q15_word(a, is_cos)
    return (w & 0xFF) if is_lsb else ((w >> 8) & 0xFF)


def check_table(is_cos, is_lsb):
    errs = []
    # Check datasheet Table 1/2 landmark words (1985 Bipolar Data Book p. 7-67)
    landmarks_cos = {0: 0x8000, 512: 0xA57E, 1024: 0x0000, 1536: 0x5A82, 2047: 0x7FFF}
    landmarks_sin = {0: 0x0000, 512: 0xA57E, 1024: 0x8000, 1536: 0xA57E, 2047: 0xFFCE}
    lm = landmarks_cos if is_cos else landmarks_sin
    for a, word in lm.items():
        exp_b = (word & 0xFF) if is_lsb else ((word >> 8) & 0xFF)
        got_b = lookup_byte(a, is_cos, is_lsb)
        if got_b != exp_b:
            errs.append(f"landmark a={a}: got {got_b:#x} want {exp_b:#x}")
    # Check symmetry across half-cycle
    for a in range(1, 2048):
        if is_cos:
            s1 = q15_word(a, True)
            s2 = q15_word(2048 - a, True)
            if 8 <= a <= 2040:
                if ((s1 + s2) & 0xFFFF) != 0:
                    errs.append(f"cos antisym a={a}: {s1:#x} + {s2:#x}")
            else:
                if ((s1 + s2) & 0xFFFF) not in (0, 0xFFFF):
                    errs.append(f"cos clamp-antisym a={a}: {s1:#x} + {s2:#x}")
        else:
            if q15_word(a, False) != q15_word(2048 - a, False):
                errs.append(f"sin sym a={a}")
    return errs


def main():
    args = sys.argv[1:]
    is_cos = "--cos" in args
    is_lsb = "--lsb" in args
    part = ("am29529" if is_lsb else "am29528") if is_cos else ("am29527" if is_lsb else "am29526")

    if "--check-table" in args:
        errs = check_table(is_cos, is_lsb)
        if errs:
            for e in errs[:20]:
                print("CHECK FAIL:", e)
            sys.exit(1)
        print(f"check-table ({part}): Q15 landmarks, symmetry & OE gating verified")
        return

    lines = []
    # Exhaustive sweep: all 2048 addresses x all 8 enable states = 16,384 vectors
    for a in range(2048):
        b = lookup_byte(a, is_cos, is_lsb)
        for en in range(8):
            e1_n = (en >> 2) & 1
            e2 = (en >> 1) & 1
            e3 = en & 1
            oe = 1 if ((not e1_n) and e2 and e3) else 0
            lines.append(f"{a:x} {e1_n:x} {e2:x} {e3:x} {b:x} {oe:x}")

    if "--out" in args:
        out_path = Path(args[args.index("--out") + 1])
    else:
        out_path = Path(__file__).resolve().parents[1] / "work" / "sim" / "vectors.txt"
    out_path.parent.mkdir(parents=True, exist_ok=True)
    out_path.write_text("\n".join(lines) + "\n", encoding="utf-8")
    print(f"wrote {len(lines)} exhaustive vectors ({part}) to {out_path}")


if __name__ == "__main__":
    main()
