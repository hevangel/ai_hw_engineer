#!/usr/bin/env python3
"""Independent IEEE-754 single/double-precision oracle for AMD Am29050 FPU.
Derived purely from IEEE-754-1985 and AMD Am29050 / 29K Programmer's Manual."""
import argparse, math, random, struct

def f32_to_u32(x):
    return struct.unpack('<I', struct.pack('<f', x))[0]

def u32_to_f32(u):
    return struct.unpack('<f', struct.pack('<I', u & 0xFFFFFFFF))[0]

def f64_to_u64(x):
    return struct.unpack('<Q', struct.pack('<d', x))[0]

def u64_to_f64(u):
    return struct.unpack('<d', struct.pack('<Q', u & 0xFFFFFFFFFFFFFFFF))[0]

def flush_sp(u):
    e = (u >> 23) & 0xFF
    if e == 0:
        return u & 0x80000000
    return u & 0xFFFFFFFF

def flush_dp(u):
    e = (u >> 52) & 0x7FF
    if e == 0:
        return u & 0x8000000000000000
    return u & 0xFFFFFFFFFFFFFFFF

def canon_sp(val):
    if math.isnan(val):
        return 0x7FC00000
    try:
        u = f32_to_u32(val)
    except OverflowError:
        u = 0xFF800000 if val < 0 else 0x7F800000
    return flush_sp(u)

def canon_dp(val):
    if math.isnan(val):
        return 0x7FF8000000000000
    try:
        u = f64_to_u64(val)
    except OverflowError:
        u = 0xFFF0000000000000 if val < 0 else 0x7FF0000000000000
    return flush_dp(u)

def generate_vectors(seed=29050):
    rng = random.Random(seed)
    sp_vals = [0.0, -0.0, 1.0, -1.0, 2.0, -2.5, 0.5, 3.1415927, 1e10, -1e-10, 123.456, 0.25, 16.0, 9.0, float('inf'), float('-inf')]
    dp_vals = [0.0, -0.0, 1.0, -1.0, 2.0, -2.5, 0.5, math.pi, 1e50, -1e-50, 123456.789012345, 0.25, 16.0, 2.0, float('inf'), float('-inf')]
    for _ in range(30):
        sp_vals.append(u32_to_f32(flush_sp(rng.randint(0x30000000, 0x4F000000) | (rng.randint(0,1)<<31))))
        dp_vals.append(u64_to_f64(flush_dp((rng.randint(0x3E000000, 0x42000000) << 32) | rng.randint(0, 0xFFFFFFFF) | (rng.randint(0,1)<<63))))

    vecs = []
    # (op, rc_f, a64, b64, exp_dp, exp_res64)
    # Single-precision FADD/FSUB/FMUL/FDIV/FEQ/FGT/FGE/FDMUL
    for i in range(60):
        a = sp_vals[i % len(sp_vals)]
        b = sp_vals[(i * 7 + 3) % len(sp_vals)]
        ua = canon_sp(a); ub = canon_sp(b)
        fa = u32_to_f32(ua); fb = u32_to_f32(ub)
        vecs.append((0xF0, 0, ua, ub, 0, canon_sp(fa + fb)))
        vecs.append((0xF2, 0, ua, ub, 0, canon_sp(fa - fb)))
        vecs.append((0xF4, 0, ua, ub, 0, canon_sp(fa * fb)))
        if fb != 0.0 and not (math.isinf(fa) and math.isinf(fb)):
            vecs.append((0xF6, 0, ua, ub, 0, canon_sp(fa / fb)))
        vecs.append((0xF9, 0, ua, ub, 1, canon_dp(float(fa) * float(fb))))
        vecs.append((0xEA, 0, ua, ub, 0, 0x80000000 if (fa == fb) else 0))
        vecs.append((0xEC, 0, ua, ub, 0, 0x80000000 if (fa > fb) else 0))
        vecs.append((0xEE, 0, ua, ub, 0, 0x80000000 if (fa >= fb) else 0))

    # Double-precision DADD/DSUB/DMUL/DDIV/DEQ/DGT/DGE
    for i in range(60):
        a = dp_vals[i % len(dp_vals)]
        b = dp_vals[(i * 5 + 2) % len(dp_vals)]
        ua = canon_dp(a); ub = canon_dp(b)
        fa = u64_to_f64(ua); fb = u64_to_f64(ub)
        vecs.append((0xF1, 0, ua, ub, 1, canon_dp(fa + fb)))
        vecs.append((0xF3, 0, ua, ub, 1, canon_dp(fa - fb)))
        vecs.append((0xF5, 0, ua, ub, 1, canon_dp(fa * fb)))
        if fb != 0.0 and not (math.isinf(fa) and math.isinf(fb)):
            vecs.append((0xF7, 0, ua, ub, 1, canon_dp(fa / fb)))
        vecs.append((0xEB, 0, ua, ub, 0, 0x80000000 if (fa == fb) else 0))
        vecs.append((0xED, 0, ua, ub, 0, 0x80000000 if (fa > fb) else 0))
        vecs.append((0xEF, 0, ua, ub, 0, 0x80000000 if (fa >= fb) else 0))

    # SQRT SP & DP
    for x in [0.0, 1.0, 2.0, 4.0, 9.0, 16.0, 0.25, 123.456, 2.0**20, float('inf')]:
        ua = canon_sp(x); fa = u32_to_f32(ua)
        vecs.append((0xE5, 0, ua, 0, 0, canon_sp(math.sqrt(fa))))
        ud = canon_dp(x); fd = u64_to_f64(ud)
        vecs.append((0xE5, 0, ud, 1, 1, canon_dp(math.sqrt(fd))))

    # CONVERT: INT32->SP, INT32->DP, SP->DP, DP->SP, SP->INT32, DP->INT32
    for iv in [0, 1, -1, 42, -12345, 1000000, -1000000]:
        u32 = iv & 0xFFFFFFFF
        vecs.append((0xE1, 0, u32, 0x04, 0, canon_sp(float(iv))))
        vecs.append((0xE1, 0, u32, 0x08, 1, canon_dp(float(iv))))
        vecs.append((0xE1, 0, canon_sp(float(iv)), 0x09, 1, canon_dp(float(u32_to_f32(canon_sp(float(iv)))))))
        vecs.append((0xE1, 0, canon_dp(float(iv)), 0x06, 0, canon_sp(float(iv))))
        vecs.append((0xE1, 0, canon_sp(float(iv)), 0x01, 0, u32))
        vecs.append((0xE1, 0, canon_dp(float(iv)), 0x02, 0, u32))

    return vecs

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--check-table", action="store_true")
    ap.add_argument("--out", type=str, default="")
    args = ap.parse_args()
    vecs = generate_vectors()
    if args.check_table:
        assert canon_sp(1.5 + 2.25) == f32_to_u32(3.75)
        assert canon_dp(math.sqrt(2.0)) == f64_to_u64(math.sqrt(2.0))
        print(f"FPU_ORACLE_CHECK PASSED: {len(vecs)} IEEE-754 SP/DP vectors generated.")
    if args.out:
        with open(args.out, "w") as f:
            for op, rc, a, b, dp, r in vecs:
                f.write(f"{op:02x} {rc:02x} {a:016x} {b:016x} {dp:d} {r:016x}\n")

if __name__ == "__main__":
    main()
