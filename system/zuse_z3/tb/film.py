"""Compare the Z3 film reader with exact rational arithmetic."""

from fractions import Fraction
from math import isqrt
from random import Random

ZERO, INF, SIGN = 0x100000, 0xFC000, 0x200000


def encode(value):
    v = abs(Fraction(value))
    sign = SIGN if value < 0 else 0
    if not v or v < Fraction(2) ** -63:
        return ZERO
    if v >= 2**63:
        return sign | INF
    exponent = v.numerator.bit_length() - v.denominator.bit_length()
    if v < Fraction(2) ** exponent:
        exponent -= 1
    fraction = int(v * Fraction(2) ** (14 - exponent)) - 16384
    return sign | ((exponent & 127) << 14) | fraction


def check(panel):
    def film(rows, a=0, b=0):
        commands = panel.control({"action": "FILM", "source": rows})
        return panel.runner.act(commands + [f"PUT 0 {a:x}", f"PUT 1 {b:x}", "RUN 64"])

    def output(s):
        assert s["halted"] and not s["fault"], s["history"]
        return int(s["memory"][127], 16)

    # Rojas, p. 8. Independent expression, including negative values of x.
    for x in range(-8, 9):
        s = panel.runner.act(
            panel.control({"action": "RESET"}) + [f"PUT 5 {encode(x):x}", "RUN 16"]
        )
        assert [row[0] for row in s["history"]] == list(range(14))
        assert output(s) == encode(4 * x**3 + 3 * x**2 + 2 * x + 1)
    rng = Random(500)
    for _ in range(64):
        a, b = (
            Fraction(rng.randrange(16384, 32768) * rng.choice((-1, 1)))
            * Fraction(2) ** rng.randrange(-70, 44)
            for _ in range(2)
        )
        for op, expected in [
            ("48", a * b),
            ("50", a / b),
            ("60", a + b),
            ("68", a - b),
        ]:
            actual = output(film(f"C0 C1 {op} 78", encode(a), encode(b)))
            assert actual == encode(expected), (
                a,
                b,
                op,
                hex(actual),
                hex(encode(expected)),
            )
    for n in range(1, 33):
        assert output(film("C0 58 78", encode(n))) == encode(
            Fraction(isqrt(n << 28), 16384)
        )
    assert output(film("C0 C0 68 78")) == ZERO
    assert output(film("C0 C1 50 78", SIGN, ZERO)) == SIGN | INF
    assert output(film("C0 C1 48 78", encode(2**62), encode(2))) == INF
    for rows, a, b in [
        ("C0 C1 50", ZERO, ZERO),
        ("C0 C1 68", INF, INF),
        ("C0 C1 50", INF, INF),
        ("C0 C1 48", ZERO, INF),
        ("C0 58", SIGN, 0),
        ("01", 0, 0),
    ]:
        assert film(rows, a, b)["fault"]
    s = film("70 82 C1 C2 68 78 C2 78", 0, encode(7))
    assert s["halted"] and s["pc"] == 0
    s = panel.runner.act([f"PUT 126 {encode(4):x}", "RUN 16"])
    assert output(s) == encode(3) and s["pc"] == 5
    assert output(panel.runner.act(["PUT 127 0", "RUN 16"])) == encode(4)
    print("Z3 polynomial, arithmetic, exceptions and operator stops passed")
