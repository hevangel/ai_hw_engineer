// The multimedia unit against the MMX instructions of the processor of this machine.
//
// usage: Vtb_mmx SEED COUNT
//
// Every operation, with a register or an immediate second operand, and of a
// 32-bit source (MOVD). Operands are often at the edges of bytes, words and
// doublewords. The result of a multiplication is read one clock later, while
// the next operation is in the first stage.
#include <mmintrin.h>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>
#include "Vtb_mmx.h"
#include "verilated.h"

#define OPS(X) \
    X(0x60, _mm_unpacklo_pi8) X(0x61, _mm_unpacklo_pi16) X(0x62, _mm_unpacklo_pi32) X(0x63, _mm_packs_pi16) \
    X(0x64, _mm_cmpgt_pi8) X(0x65, _mm_cmpgt_pi16) X(0x66, _mm_cmpgt_pi32) X(0x67, _mm_packs_pu16) \
    X(0x68, _mm_unpackhi_pi8) X(0x69, _mm_unpackhi_pi16) X(0x6a, _mm_unpackhi_pi32) X(0x6b, _mm_packs_pi32) \
    X(0x74, _mm_cmpeq_pi8) X(0x75, _mm_cmpeq_pi16) X(0x76, _mm_cmpeq_pi32) \
    X(0xd1, _mm_srl_pi16) X(0xd2, _mm_srl_pi32) X(0xd3, _mm_srl_si64) X(0xd5, _mm_mullo_pi16) \
    X(0xd8, _mm_subs_pu8) X(0xd9, _mm_subs_pu16) X(0xdb, _mm_and_si64) X(0xdc, _mm_adds_pu8) X(0xdd, _mm_adds_pu16) \
    X(0xdf, _mm_andnot_si64) X(0xe1, _mm_sra_pi16) X(0xe2, _mm_sra_pi32) X(0xe5, _mm_mulhi_pi16) \
    X(0xe8, _mm_subs_pi8) X(0xe9, _mm_subs_pi16) X(0xeb, _mm_or_si64) X(0xec, _mm_adds_pi8) X(0xed, _mm_adds_pi16) \
    X(0xef, _mm_xor_si64) X(0xf1, _mm_sll_pi16) X(0xf2, _mm_sll_pi32) X(0xf3, _mm_sll_si64) X(0xf5, _mm_madd_pi16) \
    X(0xf8, _mm_sub_pi8) X(0xf9, _mm_sub_pi16) X(0xfa, _mm_sub_pi32) \
    X(0xfc, _mm_add_pi8) X(0xfd, _mm_add_pi16) X(0xfe, _mm_add_pi32)

static uint64_t host(int code, uint64_t a, uint64_t b) {
    __m64 x = _mm_cvtsi64_m64(a), y = _mm_cvtsi64_m64(b);
    switch (code) {
#define CASE(c, f) case c: return _mm_cvtm64_si64(f(x, y));
        OPS(CASE)
#undef CASE
        default: return b;                              // MOVQ
    }
}
// PSxxW, PSxxD, PSxxQ with an immediate count; grp 2: right, 4: arithmetic, 6: left
static uint64_t host_imm(int code, int grp, uint64_t a, int n) {
    int width = code & 3;                               // 71h, 72h, 73h
    int same = (grp == 2 ? 0xd0 : grp == 4 ? 0xe0 : 0xf0) | width;
    return host(same, a, n);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    unsigned seed = argc > 1 ? atoi(argv[1]) : 1;
    long count = argc > 2 ? atol(argv[2]) : 100000;
    std::mt19937_64 rng(seed);
    auto operand = [&]() {
        static const uint16_t edge[] = {0, 1, 2, 0x7f, 0x80, 0x81, 0xff, 0x100, 0x7fff, 0x8000, 0x8001, 0xfffe, 0xffff, 0xff7f, 0xff80, 0x00ff};
        uint64_t v = 0;
        if (rng() % 4 == 0) return (uint64_t)rng();
        for (int i = 0; i < 4; i++)
            v |= (uint64_t)(rng() % 3 ? edge[rng() % 16] : (uint16_t)rng()) << (16 * i);
        return v;
    };
    static const int codes[] = {
#define CODE(c, f) c,
        OPS(CODE)
#undef CODE
        0x6f};
    const int n_codes = sizeof(codes) / sizeof(codes[0]);
    Vtb_mmx dut;
    long wrong = 0, done = 0;
    bool pending = false;
    uint64_t due = 0;
    for (long i = 0; i < count; i++) {
        bool imm = rng() % 8 == 0;
        int code = imm ? 0x71 + rng() % 3 : codes[rng() % n_codes];
        int grp = 0, n = 0;
        uint64_t a = operand(), b = operand();
        if (code >= 0xd1 && code <= 0xf3 && (code & 0x0f) <= 3 && (code & 0x0f) >= 1 && rng() % 4) b = rng() % 80;
        bool half = !imm && rng() % 8 == 0;
        if (imm) {
            grp = code == 0x73 ? (rng() % 2 ? 2 : 6) : (int[]){2, 4, 6}[rng() % 3];
            n = rng() % 4 ? rng() % 72 : rng() % 256;
        }
        dut.op = (uint64_t)0x9 << 34 | (uint64_t)code << 26 | (uint64_t)half << 25 | (uint64_t)grp << 22 |
                 (imm ? 1u << 8 | n : 0);
        dut.src1 = a;
        dut.src2 = b;
        dut.clk = 0;
        dut.eval();
        bool mul = code == 0xd5 || code == 0xe5 || code == 0xf5;
        uint64_t want = imm ? host_imm(code, grp, a, n) : host(code, a, half ? (uint32_t)b : b);
        if (pending && dut.mul_res != due) {            // of the operation before
            if (++wrong < 10) printf("multiplication before %ld: %016lx, host %016lx\n", i, (unsigned long)dut.mul_res, due);
        }
        if (!mul && dut.res != want) {
            if (++wrong < 10)
                printf("%02x /%d imm %d half %d: %016lx %016lx: %016lx, host %016lx\n", code, grp, n, half,
                       (unsigned long)a, (unsigned long)b, (unsigned long)dut.res, (unsigned long)want);
        }
        dut.clk = 1;
        dut.eval();
        pending = mul;
        due = want;
        done++;
    }
    _mm_empty();
    printf("mmx: %ld operations of %d opcodes, %ld wrong\n%s\n", done, n_codes + 3, wrong, wrong ? "FAIL" : "PASS");
    return wrong != 0;
}
