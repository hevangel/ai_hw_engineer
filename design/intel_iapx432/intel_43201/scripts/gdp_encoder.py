"""Encode iAPX 432 Release 3.2 instructions from the tables in spec/.

A field is (value, width); fields go into the stream least-significant bit first.
"""
import os

SPEC = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "spec")

# Format field (spec 3.2): order -> {bits as printed: (op1, op2, op3)}. A number is
# the data reference that the operand uses, "s" the stack.
FORMATS = {
    0: {"": ()},
    1: {"0": (1,), "1": ("s",)},
    2: {"00": (1, 2), "10": (1, 1), "01": (1, "s"), "011": ("s", 1), "111": ("s", "s")},
    3: {"0000": (1, 2, 3), "1000": (1, 2, 2), "0100": (1, 2, 1), "1100": (1, 2, "s"),
        "0010": (1, "s", 2), "1110": ("s", 1, 2), "1010": (1, "s", 1), "0001": ("s", 1, 1),
        "0110": (1, "s", "s"), "1001": ("s", 1, "s"), "0111": ("s1", "s2", 1),
        "0101": ("s2", "s1", 1), "1011": ("s1", "s2", "s"), "1101": ("s2", "s1", "s"),
        "0011": (2, 1, 3), "1111": (2, 1, "s")},
}
LENGTHS = {"b": 1, "db": 2, "w": 4, "dw": 8, "ew": 10}


def bits(text):
    return (int(text, 2), len(text)) if text else (0, 0)


def load():
    """All operator rows as dicts, with the operand lengths in bytes."""
    rows, head = [], None
    with open(os.path.join(SPEC, "gdp_r32_opcodes.tsv")) as f:
        for line in f:
            if line.startswith("#"):
                continue
            cells = line.rstrip("\n").split("\t")
            if head is None:
                head = cells
                continue
            row = dict(zip(head, cells))
            row["order"] = int(row["order"])
            row["bytes"] = [] if row["operand_lengths"] == "none" else [
                LENGTHS[x] for x in row["operand_lengths"].split(",")]
            row["branch_ref"] = row["mnemonic"] in ("BR", "BR_T", "BR_F")
            rows.append(row)
    return rows


def references(fmt):
    return max([x for x in fmt if isinstance(x, int)], default=0)


def disp(rng, long, value=None):
    width = 16 if long else 7
    return (rng.getrandbits(width) if value is None else value, width)


def general(rng):
    """AS length control, displacement length control, selector, displacement."""
    a, d = rng.getrandbits(1), rng.getrandbits(1)
    return [(a, 1), (d, 1), (rng.getrandbits(8 if a else 4), 8 if a else 4), disp(rng, d)]


def indirect(rng):
    k = rng.randrange(3)
    if k == 0:
        return [(1, 1)]
    if k == 1:
        long = rng.getrandbits(1)
        return [(2, 2), (long, 1), disp(rng, long)]
    return [(0, 2)] + general(rng)


def random_reference(rng):
    """One data reference of any form (spec 3.3)."""
    mode, sel, long = rng.randrange(4), rng.randrange(4), rng.getrandbits(1)
    field = {0: lambda: [(rng.getrandbits(4), 4)], 2: lambda: [(rng.getrandbits(8), 8)],
             1: lambda: [], 3: lambda: general(rng)}[sel]()
    out = [(mode, 2), (sel, 2)]
    if mode == 0:
        return out + [(long, 1)] + field + [disp(rng, long)]
    if mode == 1:
        return out + [(long, 1)] + field + [disp(rng, long)] + indirect(rng)
    if mode == 2:
        return out + [(long, 1)] + field + ([disp(rng, 1)] if long else []) + indirect(rng)
    return out + field + indirect(rng) + indirect(rng)


def scalar(selector, offset):
    """Scalar reference with a long direct selector and a 16-bit displacement."""
    return [(0, 2), (2, 2), (1, 1), (selector, 8), (offset, 16)]


def branch_reference(absolute, value):
    return [(absolute, 1), (value & (0xFFFF if absolute else 0x3FF), 16 if absolute else 10)]


def encode(row, fmt, refs, branch=None):
    """The instruction as (value, length in bits). refs: one field list per data reference."""
    fields = [bits(row["class"]), bits(fmt)]
    for r in refs:
        fields += r
    if branch:
        fields += branch
    if row["opcode"] != "none":
        fields.append(bits(row["opcode"]))
    value = length = 0
    for v, w in fields:
        value |= v << length
        length += w
    return value, length
