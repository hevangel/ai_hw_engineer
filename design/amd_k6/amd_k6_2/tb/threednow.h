// What the 3DNow! instructions compute, written from the 3DNow! manual (21928G) and Hot Chips 10, not from the RTL.
// Sums and products are those of the host's IEEE arithmetic (round to nearest), with the manual's rules for zeros and
// for results that are too large or too small. The table of PFRCP and PFRSQRT comes from tools/tables.py.
#pragma once
#include <cmath>
#include <cstdint>
#include <cstring>

namespace threednow {
typedef uint32_t u32;
typedef uint64_t u64;
static const u32 MAX = 0x7f7fffff, SIGN = 0x80000000;
static const int CODES[] = {0x9e, 0x9a, 0xaa, 0xae, 0x90, 0xa0, 0xb0, 0x94, 0xa4, 0x0d, 0x1d, 0x96, 0x97, 0xb4, 0xa6, 0xa7, 0xb6};
static const int NCODES = 17;
extern const u32 rom_base[3][1024], rom_diff[3][1024];

inline float f(u32 x) { float r; memcpy(&r, &x, 4); return r; }
inline u32 bits(float x) { u32 r; memcpy(&r, &x, 4); return r; }
inline bool zero(u32 x) { return !(x & 0x7f800000); }

// Rounds a value that a double holds exactly to 24 bits, for any exponent, then applies the limits
inline u32 limit(double v, u32 sign) {
    int e;
    double m = std::frexp(std::fabs(v), &e);                    // 1/2 to 1
    double r = std::ldexp((double)(float)m, e);
    if (r >= std::ldexp(1.0, 128)) return sign | MAX;
    if (r < std::ldexp(1.0, -126)) return sign;
    return sign | bits((float)r);
}

// Tables 7, 19 and 20. minus: which operand is subtracted (0 none, 1 the first, 2 the second)
inline u32 add(u32 x, u32 y, int minus) {
    u32 sx = (x & SIGN) ^ (minus == 1 ? SIGN : 0), sy = (y & SIGN) ^ (minus == 2 ? SIGN : 0);
    u32 vx = (x & ~SIGN) | sx, vy = (y & ~SIGN) | sy;
    if (zero(x) && zero(y)) return sx & sy;
    if (zero(x)) return vy;
    if (zero(y)) return vx;
    if (vx == (vy ^ SIGN)) return (minus == 1 ? y : x) & SIGN;
    // The host adds with one rounding; scaled so that neither end of the range matters
    float big = std::fabs(f(vx)) > std::fabs(f(vy)) ? f(vx) : f(vy), small = big == f(vx) ? f(vy) : f(vx);
    u32 sign = bits(big) & SIGN;
    int e = (int)(bits(big) >> 23 & 255) - 127;
    if (e - ((int)(bits(small) >> 23 & 255) - 127) > 30) return bits(big);
    volatile float a = std::ldexp(big, -e), b = std::ldexp(small, -e), s = a + b;
    return limit(std::ldexp((double)s, e), sign);
}

inline u32 mul(u32 x, u32 y) {
    u32 s = (x ^ y) & SIGN;
    return zero(x) || zero(y) ? s : limit((double)f(x) * (double)f(y), s);     // 48 bits are exact
}

inline u32 estimate(u32 x, bool root) {
    int e = (int)(x >> 23 & 255), i = x >> 18 & 31, j = x >> 13 & 31, k = x >> 8 & 31, n = !root ? 0 : (e & 1) ? 1 : 2;
    if (!e) return (x & SIGN) | MAX;
    double y = std::ldexp((double)(rom_base[n][i * 32 + j] + rom_diff[n][i * 32 + k]), -18);
    int back = !root ? -(e - 127) : -(e - (n == 1 ? 127 : 128)) / 2;
    return limit(std::ldexp(y, back), x & SIGN);
}

// 2 - b * x or (3 - b * x) / 2 in units of 2^-31, as the 24 bits that the register holds. e: the scale of the product
inline u32 step1(u32 x, u32 y, bool root) {
    if (zero(x) || zero(y)) return (x ^ y) & SIGN;
    // b * x without its exponents, which is 1/2 to 2 for defined operands
    int e = (int)(x >> 23 & 255) + (int)(y >> 23 & 255) - 254;
    u64 p = (u64)((x & 0x7fffff) | 0x800000) * ((y & 0x7fffff) | 0x800000);     // units of 2^-46
    u64 r = (e & 1 ? (p >> 15) + 1 : (p >> 14) + 1) >> 1;                       // of 2^-31, rounded
    u32 v = (u32)(0xffffffffull - r);
    if (root) v = (u32)((0x80000000ull + v) >> 1);
    return (v >> 31 ? 0x3f800000 : 0x3f000000) | (v & 0x7fffff);
}

inline u32 step2(u32 r, u32 x) {
    u32 s = (r ^ x) & SIGN;
    if (zero(r) || zero(x)) return s;
    u64 v = (r & 0x800000) ? 0x80000000ull | (r & 0x7fffff) : 0x7f800000ull | (r & 0x7fffff);
    u64 p = v * ((x & 0x7fffff) | 0x800000) + 0xc00000;                         // units of 2^-54, 56 bits
    // The product rounds to 24 bits, half to even
    int n = 63 - __builtin_clzll(p), drop = n - 23;
    if (n < 53) { drop = 30; }                                                  // out of the defined range
    u64 q = p >> drop, rest = p & ((1ull << drop) - 1), h = 1ull << (drop - 1);
    if (rest > h || (rest == h && (q & 1))) q++;
    int e = (int)(x >> 23 & 255) - 127;
    double m = std::ldexp((double)q, drop - 54);
    if (std::ldexp(m, e) >= std::ldexp(1.0, 128)) return s | MAX;
    if (std::ldexp(m, e) < std::ldexp(1.0, -126)) return s;
    return s | bits((float)std::ldexp(m, e));
}

inline u32 pi2fd(u32 x) {
    int64_t v = (int32_t)x, m = v < 0 ? -v : v;
    while (m >> 24 && (m & ((2ll << (63 - __builtin_clzll((u64)m) - 24)) - 1))) m &= m - 1;       // truncation
    return bits((float)(v < 0 ? -m : m));
}

inline u32 pf2id(u32 x) {
    if (zero(x)) return 0;
    if ((x & ~SIGN) >= 0x4f000000) return x & SIGN ? 0x80000000 : 0x7fffffff;
    return (u32)(int32_t)f(x);
}

// The half h (0 or 1) of the result
inline u32 half(int code, u64 d, u64 s, int h) {
    u32 x = (u32)(d >> 32 * h), y = (u32)(s >> 32 * h);
    float fx = zero(x) ? 0.0f : f(x), fy = zero(y) ? 0.0f : f(y);
    switch (code) {
    case 0x9e: return add(x, y, 0);
    case 0x9a: return add(x, y, 2);
    case 0xaa: return add(x, y, 1);
    case 0xae: return h ? add((u32)s, (u32)(s >> 32), 0) : add((u32)d, (u32)(d >> 32), 0);
    case 0x90: return fx >= fy ? ~0u : 0;
    case 0xa0: return fx > fy ? ~0u : 0;
    case 0xb0: return fx == fy ? ~0u : 0;
    case 0x94: return bits((fx < fy ? fx : fy) + 0.0f);         // -0 + 0 is +0
    case 0xa4: return bits((fx > fy ? fx : fy) + 0.0f);
    case 0x0d: return pi2fd(y);
    case 0x1d: return pf2id(y);
    case 0x96: return estimate((u32)s, false);
    case 0x97: return estimate((u32)s, true);
    case 0xb4: return mul(x, y);
    case 0xa6: return step1(x, y, false);
    case 0xa7: return step1(x, y, true);
    default: return step2(x, y);
    }
}
inline u64 result(int code, u64 d, u64 s) { return (u64)half(code, d, s, 1) << 32 | half(code, d, s, 0); }
}
