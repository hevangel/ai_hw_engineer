// Test of the 3DNow! units. usage: Vtb_3dnow [random operands per instruction] [seed]
#include "Vtb_3dnow.h"
#include "threednow.h"
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>
using namespace threednow;

static Vtb_3dnow top;
static long runs, wrong;
static bool alu(int c) { return c != 0xb4 && c != 0xa6 && c != 0xa7 && c != 0xb6; }

// One operation per clock: the result of the one before comes with the next
struct Pending { int code; u64 a, b, want; };
static std::vector<u64> *keep;
static Pending last;
static bool have;
static void op(int code, u64 a, u64 b, bool check = true) {
    top.clk = 0; top.code = code; top.a = a; top.b = b; top.eval();
    if (have) {
        u64 got = alu(last.code) ? top.alu : top.mul;
        if (keep) keep->push_back(got);
        if (last.want != got && ++wrong <= 20)
            printf("%02x %016lx %016lx: %016lx, not %016lx\n", last.code, last.a, last.b, got, last.want);
    }
    last = {code, a, b, result(code, a, b)};
    have = check;
    runs++;
    top.clk = 1; top.eval();
}
static void flush() { op(0x9e, 0, 0, false); }

// A pass over all fractions through the unit
static std::vector<u64> pass(int code, const std::vector<u64> &a, const std::vector<u64> &b) {
    std::vector<u64> r;
    keep = &r;
    for (size_t i = 0; i < a.size(); i++) op(code, a[i], b[i]);
    flush();
    keep = nullptr;
    return r;
}

static void need(bool ok, const char *what) { if (!ok) { wrong++; printf("WRONG: %s\n", what); } }

// Correctly rounded 1/sqrt(x) by exact integers: r is right if (r - 1/2)^2 * x < 1 < (r + 1/2)^2 * x
static int root_error(u32 x, u32 r) {
    u64 m = (x & 0x7fffff) | 0x800000;
    int e = (int)(x >> 23) - 127 - 23;                          // x = m * 2^e
    for (int d = -2; d <= 2; d++) {
        u32 t = r + d;
        u64 n = (t & 0x7fffff) | 0x800000;
        int k = (int)(t >> 23) - 127 - 23;
        unsigned __int128 lo = (unsigned __int128)(2 * n - 1) * (2 * n - 1) * m, hi = (unsigned __int128)(2 * n + 1) * (2 * n + 1) * m;
        unsigned __int128 one = (unsigned __int128)1 << (2 - 2 * k - e);
        if (lo < one && one < hi) return -d;
    }
    return 99;
}
static int inverse_error(u32 x, u32 r) {
    u64 m = (x & 0x7fffff) | 0x800000;
    for (int d = -2; d <= 2; d++) {
        u32 t = r + d;
        u64 n = (t & 0x7fffff) | 0x800000;
        int sh = 47 + 127 - (int)(t >> 23) + (127 - (int)(x >> 23));
        u64 one = 1ull << sh;
        if ((2 * n - 1) * m <= one && one <= (2 * n + 1) * m) return -d;
    }
    return 99;
}

static void accuracy() {
    const u32 n = 1 << 23;
    // Reciprocals of 1 to 2, two at a time in the second step
    std::vector<u64> b(n), zero64(n), x0, x1, x2, x3;
    for (u32 i = 0; i < n; i++) b[i] = (u64)(0x3f800000 | i) << 32 | (0x3f800000 | i);
    x0 = pass(0x96, zero64, b);
    x1 = pass(0xa6, b, x0);
    x2 = pass(0xb6, x1, x0);
    double worst = 0;
    long right = 0, far = 0;
    for (u32 i = 0; i < n; i++) {
        worst = std::max(worst, std::fabs((double)f((u32)x0[i]) * f((u32)b[i]) - 1));
        int e = inverse_error((u32)b[i], (u32)x2[i]);
        right += e == 0;
        far += abs(e) > 1;
    }
    printf("PFRCP: %.2f bits. After two steps: %.2f%% correctly rounded, %ld more than one unit off\n", -std::log2(worst), 100.0 * right / n, far);
    need(-std::log2(worst) >= 14.9 && right > 0.99 * n && !far, "accuracy of reciprocals (HC: 14.9 bits, 99%, one unit)");
    right = far = 0; worst = 0;
    for (int k = 0; k < 2; k++) {
        for (u32 i = 0; i < n; i++) { u32 v = (0x3f800000 + (k << 23)) | i; b[i] = (u64)v << 32 | v; }
        x0 = pass(0x97, zero64, b);
        x1 = pass(0xb4, x0, x0);
        x2 = pass(0xa7, b, x1);
        x3 = pass(0xb6, x2, x0);
        for (u32 i = 0; i < n; i++) {
            worst = std::max(worst, std::fabs((double)f((u32)x0[i]) * std::sqrt((double)f((u32)b[i])) - 1));
            int e = root_error((u32)b[i], (u32)x3[i]);
            right += e == 0;
            far += abs(e) > 1;
        }
    }
    printf("PFRSQRT: %.2f bits. After three steps: %.2f%% correctly rounded, %ld more than one unit off\n", -std::log2(worst), 50.0 * right / n, far);
    need(-std::log2(worst) >= 15.8 && right > 2 * 0.87 * n && !far, "accuracy of square roots (HC: 15.8 bits, 87%, one unit)");
}

int main(int argc, char **argv) {
    long count = argc > 1 ? atol(argv[1]) : 1000000;
    std::mt19937_64 rng(argc > 2 ? atol(argv[2]) : 1);
    // Numbers at the edges; exponents of FFh are not supported
    std::vector<u32> edge;
    for (u32 e : {0, 1, 2, 3, 24, 63, 64, 125, 126, 127, 128, 129, 149, 150, 151, 157, 158, 159, 190, 191, 230, 252, 253, 254})
        for (u32 m : {0u, 1u, 2u, 0x3fffffu, 0x400000u, 0x400001u, 0x7ffffeu, 0x7fffffu})
            for (u32 s : {0u, SIGN}) edge.push_back(s | e << 23 | m);
    for (int code : CODES) {
        for (u32 x : edge) for (u32 y : edge) op(code, (u64)y << 32 | x, (u64)x << 32 | y);
        for (long i = 0; i < count; i++) {
            u32 v[4];
            int near = (int)(1 + rng() % 254), kind = (int)(rng() % 4);
            for (u32 &x : v) {
                u64 r = rng();
                int e = kind == 0 ? (int)(r >> 40) % 255 : near + (int)(r >> 40) % 5 - 2;
                x = (u32)(r & 0x807fffff) | (u32)std::min(std::max(e, 0), 254) << 23;
                if (kind == 3) x &= ~0u << (r >> 50) % 23;      // short fractions: ties
            }
            if (rng() % 16 == 0) v[1] = v[0] ^ (rng() & 1 ? SIGN : 0);
            if (code == 0x0d) v[0] = (u32)rng() >> rng() % 32, v[1] = (u32)-(int64_t)(rng() >> (32 + rng() % 32));
            op(code, (u64)v[2] << 32 | v[0], (u64)v[3] << 32 | v[1]);
        }
    }
    flush();
    accuracy();
    printf("3DNow!: %ld operations, %ld wrong\n%s\n", runs, wrong, wrong ? "FAIL" : "PASS");
    return wrong != 0;
}
