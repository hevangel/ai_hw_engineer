#!/usr/bin/env python3
"""Tables for the first estimate of a reciprocal and a reciprocal square root (specification 13.6, A10): src/k7_fest.sv.

An estimate is 1.f with 16 bits f = P + Q. For the significand 1.b1 b2 ... P is found with b1..b10 and Q with b1..b5 b11..b15; for the
root both also with the parity of the exponent (DIV 4.2). The program finds the entries with the smallest error there is and then proves with
integers that every interval of b1..b15 stays within the bounds that the iterations need (OBE 4.1.2, 4.2) and DIV lemma 4.2.

usage: gen_recip.py [--check]       --check: src/k7_fest.sv has to be the same
"""
import math
import os
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "..", "src", "k7_fest.sv")
RECIP, ROOT = 14.75, 15.2           # bits that the widest error of OBE 4.1.2 and 4.2 permits


def ideal(kind, m):
    """Estimate times 2^16 for the significand m: 2/m; 2/sqrt(m); 2/sqrt(2m)"""
    return 2**17 / (m if kind == 0 else math.sqrt(m) if kind == 1 else math.sqrt(2 * m))


def fit(low, high):
    """Integers p[j] + q[k] between low[j][k] and high[j][k], with q from 0 to 127, or None. Shortest paths (Bellman-Ford) over
    p[j] and -q[k]: p[j] - (-q[k]) <= high and (-q[k]) - p[j] <= -low"""
    p, n = [0] * 32, [0] * 32
    zero = 0
    for _ in range(70):
        old = p[:], n[:], zero
        p = [min(p[j], min(n[k] + high[j][k] for k in range(32))) for j in range(32)]
        n = [min(n[k], min(p[j] - low[j][k] for j in range(32)), zero) for k in range(32)]      # -q <= 0
        zero = min(zero, min(n) + 127)
        if old == (p, n, zero):
            return [v - zero for v in p], [zero - v for v in n]
    return None


def tables(kind):
    p, q = [0] * 1024, [0] * 1024
    for i in range(32):
        m = [[1 + (i << 10 | j << 5 | k) / 2**15 for k in range(32)] for j in range(32)]
        good, a, b = None, 2**-17, 2**-14           # the smallest error for which there are entries
        for _ in range(14):
            e = (a + b) / 2
            r = fit([[math.ceil(ideal(kind, x) * (1 - e)) for x in row] for row in m],
                    [[math.floor(ideal(kind, x + 2**-15) * (1 + e)) for x in row] for row in m])
            if r:
                good, b = r, e
            else:
                a = e
        for j in range(32):
            p[i << 5 | j] = good[0][j] - 65536
            q[i << 5 | j] = good[1][j]
    return p, q


def prove(kind, p, q):
    """The greatest |1 - x b| or |1 - x sqrt(b)| over whole intervals, as bits"""
    worst = 0.0
    for n in range(2**15):
        f = p[n >> 5] + q[n >> 10 << 5 | n & 31]
        assert 0 <= f < 65536
        r = 65536 + f
        # x b, or x^2 b, is monotonic in b. Integers: no rounding in the comparison
        for m in (2**15 + n, 2**15 + n + 1):
            if kind == 0:
                e = abs(r * m - 2**32) / 2**32
            else:
                e = abs(1 - math.sqrt(r * r * m * (1 if kind == 1 else 2) / 2**49))
            worst = max(worst, e)
        if kind == 0:               # DIV lemma 4.2
            assert 2**32 - 3 * 2**16 < r * (2**15 + n) and r * (2**15 + n + 1) < 2**32 + 3 * 2**16
        else:
            one = 2**49 if kind == 1 else 2**48
            d = 3 * 2**33 if kind == 1 else 3 * 2**32
            assert one - d < r * r * (2**15 + n) and r * r * (2**15 + n + 1) < one + d
    return -math.log2(worst)


def rom(name, values, bits):
    width = len(values).bit_length() - 1
    rows = []                       # an entry of P may be below 0: the sum is right modulo 2^16
    for i in range(0, len(values), 16):
        rows.append("        " + ", ".join(f"{bits}'h{v % 2**bits:0{(bits + 3) // 4}x}" for v in values[i:i + 16]))
    return f"    localparam logic [{bits - 1}:0] {name} [{1 << width}] = '{{\n" + ",\n".join(rows) + "};\n"


def main():
    t = [tables(k) for k in range(3)]
    bits = [prove(k, *t[k]) for k in range(3)]
    print("reciprocal: %.2f bits; root, even exponent: %.2f, odd: %.2f" % tuple(bits), file=sys.stderr)
    assert bits[0] >= RECIP and min(bits[1:]) >= ROOT
    text = f"""// First estimate of 1/b or 1/sqrt(b) for FDIV and FSQRT (specification 13.6). Made by scripts/gen_recip.py.
//
// Three clocks: tables, sum, result. The value is 1.f times 1/2, and differs from the true one by less than 2^-{RECIP} or 2^-{ROOT}.
module k7_fest (
    input  logic        clk,
    input  logic        root,               // reciprocal square root
    input  logic        odd,                // of it: the exponent is odd, b counts twice
    input  logic [14:0] b,                  // behind the leading bit
    output logic [15:0] f
);
{rom("RP", t[0][0], 16)}{rom("RQ", t[0][1], 7)}{rom("SP", t[1][0] + t[2][0], 16)}{rom("SQ", t[1][1] + t[2][1], 7)}
    logic [15:0] p, s;
    logic [6:0]  q;
    always_ff @(posedge clk) begin
        p <= root ? SP[{{odd, b[14:5]}}] : RP[b[14:5]];
        q <= root ? SQ[{{odd, b[14:10], b[4:0]}}] : RQ[{{b[14:10], b[4:0]}}];
        s <= p + 16'(q);
        f <= s;
    end
endmodule
"""
    if "--check" in sys.argv:
        same = os.path.exists(OUT) and open(OUT).read() == text
        print("PASS: k7_fest.sv" if same else "FAIL: k7_fest.sv is not what gen_recip.py makes")
        sys.exit(not same)
    open(OUT, "w").write(text)


main()
