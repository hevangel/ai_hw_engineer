// x87 vectors from the processor this program runs on, for tb_fpx.sv: random
// precision and rounding. Optionally vary the range and precision masks.
// Output per line: op cw a b | d flags c1 cc   (a, b, d: 20 hex digits)
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef uint64_t u64;
typedef struct __attribute__((packed)) { u64 m; uint16_t e; uint8_t pad[6]; } x80;
enum { ADD, SUB, MUL, DIV, SQRT, RND, COM, UCOM, LD32, LD64, ILD, LD80, ST32, ST64, IST16, IST32, IST64, ST80, CHS, ABS_, ILD64_, COMI, UCOMI, XAM };
static u64 s = 88172645463325252ull;
static u64 rnd(void) { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s * 0x2545F4914F6CDD1Dull; }
static x80 val(void) {
    x80 v = {0}; u64 m = rnd(); unsigned e; int k = rnd() % 16;
    if (rnd() % 4 == 0) m &= rnd() | 0xffffff0000000000ull;             // short fractions: halves and exact results
    switch (k) {
        case 0: v.m = 0; v.e = 0; break;
        case 1: v.m = m >> (1 + rnd() % 8); v.e = 0; break;              // denormal
        case 2: v.m = 0x8000000000000000ull; v.e = 0x7fff; break;        // infinity
        case 3: v.m = 0x8000000000000000ull | (m >> 1); v.e = 0x7fff; break;   // NaN
        case 4: v.m = m >> 1; v.e = 1 + rnd() % 0x7ffe; break;          // unsupported
        case 5: case 6: e = rnd() % 70; v.m = m | 1ull << 63; v.e = rnd() & 1 ? 1 + e : 0x7ffe - e; break;
        case 7: case 8: e = 0x3fff + rnd() % 80 - 10; v.m = m | 1ull << 63; v.e = e; break;
        case 9: v.m = 0x8000000000000000ull; v.e = 0x3ff0 + rnd() % 32; break;
        default: v.m = m | 1ull << 63; v.e = 0x3fff + rnd() % 9 - 4; break;
    }
    v.e |= (rnd() & 1) << 15;
    return v;
}
static u64 mem32(void) {
    u64 r = rnd() >> 32; int k = rnd() % 8;
    if (k == 0) r &= 0x807fffff; else if (k == 1) r |= 0x7f800000; else if (k == 2) r &= 0x80000000; else if (k == 3) r = (r & 0x807fffff) | 0x3f800000;
    return r;
}
static u64 mem64(void) {
    u64 r = rnd(); int k = rnd() % 8;
    if (k == 0) r &= 0x800fffffffffffffull; else if (k == 1) r |= 0x7ff0000000000000ull; else if (k == 2) r &= 0x8000000000000000ull;
    return r;
}
int main(int argc, char **argv) {
    long n = argc > 1 ? atol(argv[1]) : 200000;
    for (long i = 0; i < n; i++) {
        int op = rnd() % 24;
        if (op == ILD64_) op = XAM;
        int pc = (int[]){0, 2, 3}[rnd() % 3], rc = rnd() % 4;
        uint16_t cw = 0x007f | pc << 8 | rc << 10, sw = 0;
        // FNSTSW captures the pending exception. FNCLEX permits a
        // subsequent waiting store of the register result without #MF.
        if (argc > 2 && !strcmp(argv[2], "unmasked"))
            cw &= ~(rnd() & 0x38);
        x80 a = val(), b = val(), d = {0};
        u64 mem = 0, out = 0;
        if (rnd() % 8 == 0) { b = a; b.m ^= rnd() % 3; b.e ^= (rnd() & 1) << 15; }   // cancellation
        if (op == LD32) mem = mem32(); else if (op == LD64) mem = mem64(); else if (op == ILD) mem = rnd() >> (rnd() % 64);
        if (op >= IST16 && op <= IST64 && rnd() % 2) a.e = (a.e & 0x8000) | (0x3fff + rnd() % 66);
        if ((op == ST32 || op == ST64) && rnd() % 2) {       // around the ends of the smaller formats
            int c = op == ST32 ? (rnd() & 1 ? 0x3f81 : 0x407e) : (rnd() & 1 ? 0x3c01 : 0x43fe);
            a.e = (a.e & 0x8000) | (c + (int)(rnd() % 40) - 30); a.m |= 1ull << 63;
        }
#define OP(pre, ins) asm volatile("fninit; fldcw %[cw];" pre "fnclex;" ins : [sw] "=m"(sw), [d] "=m"(d), [out] "+m"(out) : [cw] "m"(cw), [a] "m"(a), [b] "m"(b), [mem] "m"(mem) : "st", "st(1)", "memory")
#define TWO(ins) OP("fldt %[b]; fldt %[a];", ins "; fnstsw %[sw]; fnclex; fstpt %[d]")
#define ONE(ins) OP("fldt %[a];", ins "; fnstsw %[sw]; fnclex; fstpt %[d]")
        switch (op) {
            case ADD: TWO("fadd %%st(1), %%st"); break;
            case SUB: TWO("fsub %%st(1), %%st"); break;
            case MUL: TWO("fmul %%st(1), %%st"); break;
            case DIV: TWO("fdiv %%st(1), %%st"); break;
            case SQRT: ONE("fsqrt"); break;
            case RND: ONE("frndint"); break;
            case COM: OP("fldt %[b]; fldt %[a];", "fcom %%st(1); fnstsw %[sw]"); break;
            case UCOM: OP("fldt %[b]; fldt %[a];", "fucom %%st(1); fnstsw %[sw]"); break;
            case LD32: OP("", "flds %[mem]; fnstsw %[sw]; fnclex; fstpt %[d]"); break;
            case LD64: OP("", "fldl %[mem]; fnstsw %[sw]; fnclex; fstpt %[d]"); break;
            case ILD: OP("", "fildll %[mem]; fnstsw %[sw]; fnclex; fstpt %[d]"); break;
            case LD80: OP("", "fldt %[a]; fnstsw %[sw]; fnclex; fstpt %[d]"); break;
            case ST32: OP("fldt %[a];", "fstps %[out]; fnstsw %[sw]"); break;
            case ST64: OP("fldt %[a];", "fstpl %[out]; fnstsw %[sw]"); break;
            case IST16: OP("fldt %[a];", "fistps %[out]; fnstsw %[sw]"); break;
            case IST32: OP("fldt %[a];", "fistpl %[out]; fnstsw %[sw]"); break;
            case IST64: OP("fldt %[a];", "fistpll %[out]; fnstsw %[sw]"); break;
            case ST80: OP("fldt %[a];", "fstpt %[d]; fnstsw %[sw]"); break;
            case CHS: ONE("fchs"); break;
            // FCOMI and FUCOMI: ZF, PF and CF take the place of C3, C2 and C0
            case COMI: OP("fldt %[b]; fldt %[a];", "fcomi %%st(1), %%st; pushfq; popq %[out]; fnstsw %[sw]"); break;
            case UCOMI: OP("fldt %[b]; fldt %[a];", "fucomi %%st(1), %%st; pushfq; popq %[out]; fnstsw %[sw]"); break;
            case XAM: OP("fldt %[a];", "fxam; fnstsw %[sw]"); break;
            default: ONE("fabs"); break;
        }
        asm volatile("fninit" ::: "memory");
        if (!!(sw & 0x80) != !!(sw & ~cw & 0x3f)) return 1;
        if (op >= ST32 && op <= IST64) { memset(&d, 0, sizeof d); d.m = out; }
        if (op == LD32 || op == LD64 || op == ILD) { memset(&a, 0, sizeof a); a.m = mem; }
        if (op == COM || op == UCOM) memset(&d, 0, sizeof d);
        int cc = (sw >> 14 & 1) << 2 | (sw >> 10 & 1) << 1 | (sw >> 8 & 1);
        if (op == COMI || op == UCOMI) {
            if (out & 0x890) { fprintf(stderr, "OF, SF or AF set after FCOMI\n"); return 1; }
            cc = (out >> 6 & 1) << 2 | (out >> 2 & 1) << 1 | (out & 1);
        }
        if (op >= COMI) memset(&d, 0, sizeof d);
        printf("%d %x %04x%016llx %04x%016llx %04x%016llx %02x %d %d\n", op, cw, a.e, (unsigned long long)a.m, b.e, (unsigned long long)b.m,
               d.e, (unsigned long long)d.m, sw & 0x3f, sw >> 9 & 1, (op == COM || op == UCOM || op >= COMI) ? cc : 0);
    }
    return 0;
}
