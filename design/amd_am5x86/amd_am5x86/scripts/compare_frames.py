#!/usr/bin/env python3
"""Compare frames of the RTL with reference pictures of the same demo.

    compare_frames.py RTL_DIRECTORY REFERENCE_DIRECTORY...

Reference runs sample the screen, so one run can miss a frame that another
run has: give several directories if needed. Every pixel is compared at the
6-bit depth of the VGA DAC. A frame without an identical reference is listed
with its closest one, and makes the exit status nonzero.
"""
import sys
from operator import ne
from pathlib import Path


def picture(path):
    magic, width, height, depth, data = header(path.read_bytes())
    assert magic == b"P6" and depth == 255
    x, y = width // 320, height // 200
    if not x or not y or width % 320 or height % 200:
        return None
    rows = []
    for row in range(200):
        line = data[row * y * width * 3:(row * y + 1) * width * 3]
        for channel in range(3):
            rows.append(line[channel::3 * x])
    return b"".join(rows).translate(SIX_BITS)


SIX_BITS = bytes(value >> 2 for value in range(256))


def header(data):
    magic, size, depth, pixels = data.split(b"\n", 3)
    width, height = map(int, size.split())
    return magic, width, height, int(depth), pixels


def differing(a, b):
    count = 0
    for row in range(200):
        parts = [(a[(3 * row + c) * 320:][:320], b[(3 * row + c) * 320:][:320]) for c in range(3)]
        if any(x != y for x, y in parts):
            count += sum(any(x[i] != y[i] for x, y in parts) for i in range(320))
    return count


def main(rtl, *directories):
    references = {}
    for path in (p for d in directories for p in sorted(Path(d).glob("*.ppm"))):
        image = picture(path)
        if image is not None:
            references.setdefault(image, f"{path.parent.name}/{path.name}")
    exact, others = 0, []
    for path in sorted(Path(rtl).glob("frame-*.ppm")):
        image = picture(path)
        if image in references:
            exact += 1
            print(f"{path.name} = {references[image]}")
        else:
            others.append((path.name, image))
    for name, image in others:
        # A sample of the pixels finds the closest reference quickly.
        sample = image[::101]
        closest = min(references, key=lambda other: sum(map(ne, sample, other[::101])))
        count, match = differing(image, closest), references[closest]
        print(f"{name}: {count} of 64000 pixels differ from the closest reference, {match}")
    print(f"{exact} of {exact + len(others)} frames are identical to a reference picture")
    return bool(others) or not exact


if __name__ == "__main__":
    if len(sys.argv) < 3:
        raise SystemExit(__doc__)
    sys.exit(main(*sys.argv[1:]))
