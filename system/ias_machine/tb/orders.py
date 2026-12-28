"""Directed integer, sequencing and self-modification tests for the IAS study."""

import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT.parent / "_shared/early"))
from panel import Panel

MASK = (1 << 40) - 1


def pair(left, right):
    return (left << 20) | right


def check(p, image, path, acc, mq=0, writes=None, fault=False):
    lines = ["RESET"] + [f"PUT {a} {v & MASK:x}" for a, v in image.items()]
    s = p.runner.act(lines + ["RUN 16"])
    assert [r[0] for r in s["history"]] == path, s["history"]
    assert (
        s["pc"] == path[-1]
        and s["halted"] == int(not fault)
        and s["fault"] == int(fault)
    )
    result = int(s["acc"], 16)
    assert result & MASK == acc & MASK and result >> 40 == mq & MASK, s
    for a, v in (writes or {}).items():
        assert int(s["memory"][a], 16) == v & MASK


def main():
    p = Panel(ROOT)
    try:
        # All load variants, both ordinary and absolute sums and differences.
        for op, expected in [(1, -7), (2, 7), (3, 7), (4, -7)]:
            check(p, {0: pair(op << 12 | 10, 0), 10: -7}, [0, 1], expected)
        for op, expected in [(5, 4), (6, 18), (7, 18), (8, 4)]:
            check(
                p,
                {0: pair(0x0100A, op << 12 | 11), 10: 11, 11: -7},
                [0, 1, 2],
                expected,
            )
        check(
            p,
            {0: pair(0x0100A, 0x15000), 1: pair(0x14000, 0), 10: -9},
            [0, 1, 2, 3],
            -10,
        )
        for x, y in [(17, 5), (-17, 5), (17, -5), (-17, -5), (1 << 32, 1 << 18)]:
            check(
                p,
                {0: pair(0x0900A, 0x0B00B), 10: x, 11: y},
                [0, 1, 2],
                x * y >> 40,
                x * y,
            )
            q = abs(x) // abs(y) * (-1 if x * y < 0 else 1)
            check(p, {0: pair(0x0100A, 0x0C00B), 10: x, 11: y}, [0, 1, 2], x - q * y, q)
        for x, y in [(1, 0), (-(1 << 39), -1)]:
            check(p, {0: pair(0x0100A, 0x0C00B), 10: x, 11: y}, [0, 1], x, fault=True)
        # A left jump skips the stale buffered order. A right jump fills it afresh.
        check(
            p,
            {
                0: pair(0x0D003, 0xFF000),
                3: pair(0x0E005, 0xFF000),
                5: pair(0xFF000, 0x0900A),
                6: pair(0x0A000, 0x2100B),
                10: 91,
            },
            [0, 6, 11, 12, 13, 14],
            91,
            91,
            {11: 91},
        )
        for op in (15, 16):
            for x in (-1, 0, 1):
                target = 6 if op == 15 else 7
                check(
                    p,
                    {0: pair(0x0100A, op << 12 | 3), 10: x},
                    [0, 1, target if x >= 0 else 2],
                    x,
                )
        # Change both address fields in a future pair without disturbing opcodes.
        check(
            p,
            {
                0: pair(0x0100A, 0x12002),
                1: pair(0x13002, 0x0D002),
                2: pair(0x01000, 0x05000),
                10: 11,
                11: 9,
            },
            list(range(7)),
            18,
            writes={2: pair(0x0100B, 0x0500B)},
        )
        # The right half of the current word was already fetched.
        check(
            p,
            {
                0: pair(0x0100A, 0x0D001),
                1: pair(0x13001, 0x0100C),
                10: 11,
                11: 9,
                12: 4,
            },
            list(range(5)),
            4,
            writes={1: pair(0x13001, 0x0100B)},
        )
        check(p, {0: pair(0xFF000, 0)}, [0], 0, fault=True)
        print("IAS integer, branch, fault and address-field checks passed")
    finally:
        p.runner.close()
        p.sim.close()


if __name__ == "__main__":
    main()
