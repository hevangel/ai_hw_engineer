#!/usr/bin/env python3
"""Independent Am9512 reference model and test-vector generator.

The model is written from the 1980 AMD Am9500 guide chapter, not from the RTL.
It implements the same documented stack and format rules and is used to generate
vectors for the top-level testbench.  It is intentionally independent of the
SystemVerilog implementation.
"""
from __future__ import annotations

import argparse
import random
from fractions import Fraction
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "work" / "vectors.txt"

SINGLE = dict(mant=24, exp=8, bias=127)
DOUBLE = dict(mant=53, exp=11, bias=1023)


def mask(width: int) -> int:
    return (1 << width) - 1


def binary_scale(value: Fraction, exponent: int) -> Fraction:
    if exponent >= 0:
        return value * (1 << exponent)
    return value / (1 << -exponent)


def decode(word: int, fmt: dict) -> Fraction:
    fraction_bits = fmt["mant"] - 1
    exponent = (word >> fraction_bits) & mask(fmt["exp"])
    if exponent == 0:
        return Fraction(0)
    significand = (1 << fraction_bits) | (word & mask(fraction_bits))
    if word >> (fraction_bits + fmt["exp"]):
        significand = -significand
    return binary_scale(Fraction(significand), exponent - fmt["bias"] - fraction_bits)


def encode(value: Fraction, fmt: dict) -> tuple[int, int]:
    """Round the exact value once and return the packed word and status."""
    if not value:
        return 0, 0x20

    fraction_bits = fmt["mant"] - 1
    magnitude = abs(value)
    exponent = magnitude.numerator.bit_length() - magnitude.denominator.bit_length()
    if binary_scale(magnitude, -exponent) < 1:
        exponent -= 1

    scaled = binary_scale(magnitude, fraction_bits - exponent)
    mantissa, remainder = divmod(scaled.numerator, scaled.denominator)
    if 2 * remainder > scaled.denominator or (
        2 * remainder == scaled.denominator and mantissa % 2
    ):
        mantissa += 1
    if mantissa == 1 << fmt["mant"]:
        mantissa >>= 1
        exponent += 1

    coded_exp = exponent + fmt["bias"]
    if coded_exp < 1:
        return 0, 0x24

    max_field = mask(fmt["exp"])
    sign = int(value < 0)
    word = ((sign << fmt["exp"]) | (coded_exp & max_field)) << fraction_bits
    word |= mantissa & mask(fraction_bits)
    status = (sign << 6) | (0x02 if coded_exp >= max_field else 0)
    return word, status


def arithmetic(op: int, tos: int, nos: int, fmt: dict) -> tuple[int, int]:
    a, b = decode(tos, fmt), decode(nos, fmt)
    if op in (0x01, 0x29):
        value = b + a
    elif op in (0x02, 0x2A):
        value = b - a
    elif op in (0x03, 0x2B):
        value = b * a
    elif not a:
        # The guide leaves NOS as the result on a zero divisor.
        word, status = encode(b, fmt)
        return word, status | 0x08
    else:
        value = b / a
    return encode(value, fmt)


def to_bytes(word: int, width: int) -> bytes:
    return word.to_bytes(width, "big")


def from_bytes(data: bytes) -> int:
    return int.from_bytes(data, "big")


def stack_after(op: int, stack: bytes, fmt: dict) -> tuple[bytes, int]:
    """Return the documented final 16-byte stack and status byte."""
    if op in (0x01, 0x02, 0x03, 0x04, 0x29, 0x2A, 0x2B, 0x2C):
        width = (fmt["exp"] + fmt["mant"]) // 8
        tos = from_bytes(stack[:width])
        nos = from_bytes(stack[width:2 * width])
        result, status = arithmetic(op, tos, nos, fmt)
        return to_bytes(result, width) + stack[2 * width:] + bytes(width), status

    def status_of(word: bytes) -> int:
        value = from_bytes(word)
        exponent = (value >> (fmt["mant"] - 1)) & mask(fmt["exp"])
        return 0x20 if exponent == 0 else (word[0] & 0x80) >> 1

    if op == 0x00:
        return stack, 0
    if op == 0x05:
        tos = bytearray(stack[0:4])
        exp = (from_bytes(tos) >> 23) & 0xFF
        if exp == 0:
            tos = bytearray(4)
        else:
            tos[0] ^= 0x80
        return bytes(tos) + stack[4:], status_of(tos)
    if op == 0x2D:
        tos = bytearray(stack[0:8])
        exp = (from_bytes(tos) >> 52) & 0x7FF
        if exp != 0:
            tos[0] ^= 0x80
        status = ((tos[0] & 0x80) >> 1) | (0x20 if exp == 0 else 0)
        return bytes(tos) + stack[8:], status
    if op == 0x06:
        tos = bytearray(stack[0:4])
        exp = (from_bytes(tos) >> 23) & 0xFF
        new_tos = bytearray(4) if exp == 0 else tos
        return bytes(new_tos) + bytes(tos) + stack[4:12], status_of(new_tos)
    if op == 0x2E:
        tos = stack[0:8]
        return tos + tos, status_of(tos)
    if op == 0x07:
        return stack[4:] + stack[0:4], status_of(stack[4:8])
    if op == 0x2F:
        return stack[8:] + stack[0:8], status_of(stack[8:16])
    if op == 0x08:
        return stack[4:8] + stack[0:4] + stack[8:], status_of(stack[4:8])
    raise ValueError(f"not a data op: {op:#x}")


def random_word(fmt: dict, rng: random.Random) -> int:
    fraction_bits = fmt["mant"] - 1
    exponent = 0 if rng.random() < 0.08 else rng.randint(1, mask(fmt["exp"]) - 1)
    sign = rng.getrandbits(1)
    return ((sign << fmt["exp"]) | exponent) << fraction_bits | rng.getrandbits(fraction_bits)


def random_operands(op: int, fmt: dict, rng: random.Random) -> tuple[int, int]:
    if op not in (0x01, 0x02, 0x29, 0x2A) or rng.random() >= 0.75:
        return random_word(fmt, rng), random_word(fmt, rng)

    # Exercise cancellation, alignment, and the guard or sticky boundaries
    # at differences around the precision. Keep full-range cases as well.
    precision, exp_bits = fmt["mant"], fmt["exp"]
    frac_bits = precision - 1
    gap = rng.choice((0, 1, 2, precision - 2, precision - 1, precision,
                      precision + 1, precision + 2, rng.randint(0, precision + 4)))
    low = rng.randint(1, mask(exp_bits) - 1 - gap)
    a = ((rng.getrandbits(1) << exp_bits) | low) << frac_bits
    b = ((rng.getrandbits(1) << exp_bits) | (low + gap)) << frac_bits
    a |= rng.getrandbits(frac_bits)
    b |= rng.getrandbits(frac_bits)
    return (a, b) if rng.getrandbits(1) else (b, a)


def directed_vectors() -> list[tuple[int, bytes, str]]:
    cases: list[tuple[int, bytes, str]] = []
    for fmt, ops in ((SINGLE, (1, 2, 3, 4)), (DOUBLE, (0x29, 0x2A, 0x2B, 0x2C))):
        add, sub, mul, div = ops
        precision, bias = fmt["mant"], fmt["bias"]
        unit = 1 << (precision - 1)
        max_exp = mask(fmt["exp"]) - 1
        width = (precision + fmt["exp"]) // 8
        negative = 1 << (width * 8 - 1)
        one, two, half = bias * unit, (bias + 1) * unit, (bias - 1) * unit
        half_ulp = (bias - precision) * unit
        quarter_ulp = half_ulp - unit
        min_normal, max_power = unit, max_exp * unit
        max_normal = max_power + unit - 1
        half_max_ulp = (max_exp - precision) * unit
        label = "S" if fmt is SINGLE else "D"
        for name, op, nos, tos in (
            ("1+2", add, one, two),
            ("2-1", sub, two, one),
            ("1-1", sub, one, one),
            ("1*2", mul, one, two),
            ("2/1", div, two, one),
            ("1/2", div, one, two),
            ("encoded zero + 1", add, negative | 1, one),
            ("1 - encoded zero", sub, one, 1),
            ("encoded zero - 1", sub, negative, one),
            ("encoded zeros cancel", sub, negative | 1, 1),
            ("encoded zero * 1", mul, 1, one),
            ("zero / 1", div, 1, one),
            ("1 / zero", div, one, 1),
            ("zero / zero", div, negative | 1, 0),
            ("negative + positive", add, negative | two, one),
            ("above even tie", add, one, half_ulp + 1),
            ("below even tie", add, one, half_ulp - 1),
            ("tie rounds down to even", add, one, half_ulp),
            ("tie rounds up to even", add, one + 1, half_ulp),
            ("subtraction below tie", sub, one + 1, quarter_ulp + 1),
            ("sticky through left normalization", sub, one, quarter_ulp + 1),
            ("round bit through carry", add, two - 3, (bias - 2) * unit + 1),
            ("SADD/DADD highest normal exponent", add, max_power - unit, max_power - unit),
            ("SADD/DADD first overflow exponent", add, max_normal, max_normal),
            ("rounding crosses into overflow", add, max_normal, half_max_ulp),
            ("SSUB/DSUB highest normal exponent", sub, max_power - unit, negative | (max_power - unit)),
            ("SSUB/DSUB first overflow exponent", sub, max_power, negative | max_power),
            ("SMUL/DMUL highest normal exponent", mul, max_power, one),
            ("SMUL/DMUL first overflow exponent", mul, max_power, two),
            ("SMUL/DMUL wrapped overflow exponent", mul, max_power, two + unit),
            ("SDIV/DDIV highest normal exponent", div, max_power, one),
            ("SDIV/DDIV first overflow exponent", div, max_power, half),
            ("SADD/DADD minimum normal exponent", add, 2 * min_normal, negative | min_normal),
            ("SADD/DADD first underflow exponent", add, 2 * min_normal, negative | (min_normal + unit // 2)),
            ("SSUB/DSUB minimum normal exponent", sub, 2 * min_normal, min_normal),
            ("SSUB/DSUB first underflow exponent", sub, 2 * min_normal, min_normal + unit // 2),
            ("SMUL/DMUL minimum normal exponent", mul, min_normal, one),
            ("SMUL/DMUL first underflow exponent", mul, min_normal, half),
            ("SDIV/DDIV minimum normal exponent", div, min_normal, one),
            ("SDIV/DDIV first underflow exponent", div, min_normal, two),
        ):
            stack = to_bytes(tos, width) + to_bytes(nos, width) + bytes(16 - 2 * width)
            cases.append((op, stack, f"{label} {name}"))

    # Data manipulation and CLR, including the documented zero special cases.
    cases.extend([
        (0x00, bytes(range(16)), "CLR"),
        (0x05, to_bytes(0xBF800000, 4) + bytes(12), "CHSS neg"),
        (0x05, to_bytes(0x3F800000, 4) + bytes(12), "CHSS pos"),
        (0x05, bytes(16), "CHSS zero"),
        (0x2D, to_bytes(0xBFF0000000000000, 8) + bytes(8), "CHSD neg"),
        (0x2D, to_bytes(0x3FF0000000000000, 8) + bytes(8), "CHSD pos"),
        (0x2D, bytes(16), "CHSD zero"),
        (0x2D, to_bytes(0x8000000000000000, 8) + bytes(8), "CHSD signed zero"),
        (0x2D, to_bytes(0x8000000000000001, 8) + bytes(8), "CHSD zero with fraction"),
        (0x2D, to_bytes(0x0000000000000001, 8) + bytes(8), "CHSD positive zero with fraction"),
        (0x06, to_bytes(0x3F800000, 4) + to_bytes(0x40000000, 4) + bytes(8), "PTOS"),
        (0x06, to_bytes(0x80000001, 4) + to_bytes(0x40000000, 4) + bytes(8), "PTOS zero TOS"),
        (0x2E, to_bytes(0x3FF0000000000000, 8) + to_bytes(0x4000000000000000, 8), "PTOD"),
        (0x07, to_bytes(0x3F800000, 4) + to_bytes(0x40000000, 4) + bytes(8), "POPS"),
        (0x2F, to_bytes(0x3FF0000000000000, 8) + to_bytes(0x4000000000000000, 8), "POPD"),
        (0x08, to_bytes(0x3F800000, 4) + to_bytes(0x40000000, 4) + bytes(8), "XCHS"),
    ])
    return cases


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--random", type=int, default=12000)
    parser.add_argument("--seed", type=int, default=9512)
    args = parser.parse_args()
    rng = random.Random(args.seed)
    rows = directed_vectors()
    rows += [(op | 0x80, stack, name + " with SRE") for op, stack, name in rows]
    for _ in range(args.random):
        fmt = SINGLE if rng.random() < 0.5 else DOUBLE
        ops = [0x01, 0x02, 0x03, 0x04] if fmt is SINGLE else [0x29, 0x2A, 0x2B, 0x2C]
        op = rng.choice(ops)
        a, b = random_operands(op, fmt, rng)
        width = 4 if fmt is SINGLE else 8
        stack = bytearray(rng.getrandbits(8) for _ in range(16))
        stack[0:width] = to_bytes(a, width)
        stack[width:2 * width] = to_bytes(b, width)
        rows.append((op, bytes(stack), f"R {op:#04x}"))
    OUT.parent.mkdir(parents=True, exist_ok=True)
    with OUT.open("w", encoding="utf-8") as handle:
        for op, stack, name in rows:
            opcode = op & 0x7F
            fmt = SINGLE if opcode < 0x20 else DOUBLE
            expected, status = stack_after(opcode, stack, fmt)
            handle.write(f"{op:02x} {stack.hex()} {expected.hex()} {status:02x} {name}\n")
    print(f"wrote {len(rows)} vectors to {OUT}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
