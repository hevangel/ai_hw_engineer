// Test vectors for the integer units, taken from the x86 processor this
// program runs on. Undefined flags and results are masked out by the rules
// of Intel 242691. Link with -no-pie: 32-bit code returns to an address below
// 4 GB. Output: op size a b f imm | d flags mask fault.
#define _GNU_SOURCE
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
typedef uint64_t u64; typedef uint32_t u32; typedef unsigned __int128 u128;
enum {ADD, OR, ADC, SBB, AND, SUB, XOR, CMP, ROL, ROR, RCL, RCR, SHL, SHR, SHLD, SAR, BT, BTS, BTR, BTC, BSF, BSR, BSWAP, SHRD,
      LEA, MOV = 28, SX8, SX16, NOT, CC, CMOV, SET, CAT, HIGH, RDF, WRF, CMC, DAA, DAS, AAA, AAS, MUL = 48, IMUL, DIV, IDIV};
static u64 s = 88172645463325252ull;
static u64 rnd(void) { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s * 0x2545F4914F6CDD1Dull; }
static u32 val(void) {
    u32 r = rnd() >> 32;
    switch (rnd() >> 61) {
        case 0: return r & 0xff; case 1: return (u32)-(int)(r & 0xff); case 2: return 1u << (r & 31);
        case 3: return 0x80808080u + (r % 3) - 1; case 4: return r & 0xffff; case 5: return 0x7fffffffu + (r % 3);
        default: return r;
    }
}
static u64 pack(u64 e) { return (e & 1) | (e >> 1 & 2) | (e >> 2 & 4) | (e >> 3 & 8) | (e >> 3 & 16) | (e >> 6 & 32); }
static u64 unpack(u64 f) { return (f & 1) | (f & 2) << 1 | (f & 4) << 2 | (f & 8) << 3 | (f & 16) << 3 | (f & 32) << 6 | 2; }
#define CF 1
#define ZF 8
#define OF 32
#define ALL 63
#define AF 4
#define RUN(ins) asm volatile("push %[fl]; popfq; " ins "; pushfq; pop %[fl]" : "+a"(a), "+d"(d), "+c"(c), [fl] "+r"(fl) : : "cc")
#define TWO(ins) switch (sz) { case 0: RUN(ins "b %%dl, %%al"); break; case 1: RUN(ins "w %%dx, %%ax"); break; default: RUN(ins "l %%edx, %%eax"); }
#define SH(ins) switch (sz) { case 0: RUN(ins "b %%cl, %%al"); break; case 1: RUN(ins "w %%cl, %%ax"); break; default: RUN(ins "l %%cl, %%eax"); }
#define ONE(ins) switch (sz) { case 0: RUN(ins "b %%cl"); break; case 1: RUN(ins "w %%cx"); break; default: RUN(ins "l %%ecx"); }
#define WL(ins) if (sz == 1) RUN(ins "w %%dx, %%ax"); else RUN(ins "l %%edx, %%eax")
#define DS(ins) if (sz == 1) RUN(ins "w %%cl, %%dx, %%ax"); else RUN(ins "l %%cl, %%edx, %%eax")
#define C1(n, cc) case n: if (set) RUN("set" cc " %%al"); else RUN("cmov" cc "l %%edx, %%eax"); break;
static uint8_t *low; static struct __attribute__((packed)) {u32 off; uint16_t cs;} far32;
static void old(int k, u64 *pa, u64 *pf) {        // instructions without a 64-bit form
    u64 a = *pa, fl = *pf; u64 st = (u64)low + 4096; far32.off = (u32)(u64)(low + 16 * k); far32.cs = 0x23;
    asm volatile("mov %%rsp, %%r12; mov %[st], %%rsp; push %[fl]; popfq; lcalll *%[p]; pushfq; pop %[fl]; mov %%r12, %%rsp"
                 : "+a"(a), [fl] "+r"(fl) : [st] "r"(st), [p] "m"(far32) : "r12", "cc", "memory");
    *pa = a; *pf = fl;
}
int main(int argc, char **argv) {
    long n = argc > 1 ? atol(argv[1]) : 100000;
    static const int ops[] = {ADD, OR, ADC, SBB, AND, SUB, XOR, CMP, ROL, ROR, RCL, RCR, SHL, SHR, SHLD, SAR, BT, BTS, BTR, BTC, BSF, BSR, BSWAP, SHRD,
        LEA, LEA + 1, LEA + 2, LEA + 3, MOV, SX8, SX16, NOT, CC, CMOV, SET, CAT, HIGH, RDF, WRF, CMC, DAA, DAS, AAA, AAS, MUL, IMUL, DIV, IDIV};
    static const uint8_t code[4] = {0x27, 0x2f, 0x37, 0x3f};
    low = mmap(0, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS | MAP_32BIT, -1, 0);
    if (low == MAP_FAILED) return 1;
    for (int i = 0; i < 4; i++) { low[16 * i] = code[i]; low[16 * i + 1] = 0xcb; }
    for (long i = 0; i < n; i++) {
        int op = ops[rnd() % (sizeof ops / sizeof *ops)], sz = rnd() % 3, fault = 0, flt = 0;
        u64 a = val(), d = val(), c = rnd() % 3 ? rnd() & 31 : rnd() & 255, f = rnd() & 63, fl = unpack(f), mask = 0;
        u32 imm = val(); u64 ms = sz == 0 ? 0xff : sz == 1 ? 0xffff : 0xffffffff, a0 = a, d0 = d; int bits = 8 << sz, k = c & 31;
        u128 ia, ib = d, r; int embed = 0;
        ia = a;
        if (op == SHLD || op == SHRD || op == BT || op == BTS || op == BTR || op == BTC || op == BSF || op == BSR || op == CMOV) { if (sz == 0) sz = 1, bits = 16, ms = 0xffff; }
        if (op == BSWAP || op == CMOV) sz = 2, ms = 0xffffffff;
        if ((op == SHLD || op == SHRD) && k > bits) c = k = bits;
        switch (op) {
            case ADD: TWO("add"); mask = ALL; break; case OR: TWO("or"); mask = ALL & ~AF; break;
            case AND: TWO("and"); mask = ALL & ~AF; break; case XOR: TWO("xor"); mask = ALL & ~AF; break;
            case SUB: TWO("sub"); mask = ALL; break; case CMP: TWO("sub"); mask = ALL; break;
            case ADC: TWO("adc"); mask = ALL; embed = 1; break; case SBB: TWO("sbb"); mask = ALL; embed = 1; break;
            case ROL: SH("rol"); break; case ROR: SH("ror"); break; case RCL: SH("rcl"); embed = 1; break; case RCR: SH("rcr"); embed = 1; break;
            case SHL: SH("shl"); break; case SHR: SH("shr"); break; case SAR: SH("sar"); break;
            case SHLD: DS("shld"); break; case SHRD: DS("shrd"); break;
            case BT: WL("bt"); mask = CF | ZF; break; case BTS: WL("bts"); mask = CF | ZF; break;
            case BTR: WL("btr"); mask = CF | ZF; break; case BTC: WL("btc"); mask = CF | ZF; break;
            case BSF: WL("bsf"); mask = ZF; break; case BSR: WL("bsr"); mask = ZF; break;
            case BSWAP: RUN("bswap %%eax"); mask = ALL; break;
            case LEA: case LEA + 1: case LEA + 2: case LEA + 3: a = (u32)((u32)a + ((u32)d << (op - LEA)) + imm); mask = ALL; break;
            case MOV: a = d; mask = ALL; break;
            case SX8: if (sz == 0) sz = 1, ms = 0xffff; if (sz == 1) RUN("movsbw %%dl, %%ax"); else RUN("movsbl %%dl, %%eax"); mask = ALL; break;
            case SX16: sz = 2; ms = 0xffffffff; RUN("movswl %%dx, %%eax"); mask = ALL; break;
            case NOT: if (sz == 0) RUN("notb %%al"); else if (sz == 1) RUN("notw %%ax"); else RUN("notl %%eax"); mask = ALL; break;
            case CMC: RUN("cmc"); mask = ALL; break;
            case RDF: sz = 2; ms = 0xffffffff; RUN("pushfq; pop %%rax; and $0x8ff, %%eax"); fl = unpack(f); mask = ALL; break;   // AND has changed the flags
            case WRF: RUN("push %%rax; andl $0x8d5, (%%rsp); popfq"); mask = ALL; break;
            case CMOV: case SET: {
                int set = op == SET; if (set) sz = 0, ms = 0xff; else embed = 1;
                switch (imm & 15) { C1(0, "o") C1(1, "no") C1(2, "b") C1(3, "ae") C1(4, "e") C1(5, "ne") C1(6, "be") C1(7, "a")
                                    C1(8, "s") C1(9, "ns") C1(10, "p") C1(11, "np") C1(12, "l") C1(13, "ge") C1(14, "le") C1(15, "g") }
                mask = ALL; break; }
            case DAA: case DAS: case AAA: case AAS: sz = 1; ms = 0xffff; old(op - DAA, &a, &fl); mask = op < AAA ? ALL & ~OF : CF | AF; break;
            case MUL: d = 0; c = ib; { u64 x = a; ONE("mul"); (void)x; } mask = CF | OF; break;
            case IMUL: d = 0; c = ib; ONE("imul"); mask = CF | OF; break;
            default: mask = ALL;
        }
        r = a & ms;
        if (op == CC) { ia = (u128)rnd(); r = ia | (u128)f << 64; }
        if (op == CAT) r = (u64)(a0 & ms) << bits | (d0 & ms);
        if (op == HIGH) { ia = (u128)rnd(); r = (u64)ia >> bits & ms; }
        if (embed) ia |= (u128)f << 64;
        if (op == ROL || op == ROR || op == RCL || op == RCR || op == SHL || op == SHR || op == SAR || op == SHLD || op == SHRD) {
            ib = c;
            if (op == SHLD) ia = (u64)(a0 & ms) << bits | (d0 & ms);
            if (op == SHRD) ia = (u64)(d0 & ms) << bits | (a0 & ms);
            mask = k == 0 ? ALL : k == 1 ? ALL : ALL & ~OF;
            if (k != 0 && !(op >= ROL && op <= RCR)) mask &= ~AF;
            if ((op == SHL || op == SHR) && k >= bits) mask &= ~CF;
        }
        if (op == MUL || op == IMUL) r = sz == 0 ? a & 0xffff : (d & ms) << bits | (a & ms);
        if (op == DIV || op == IDIV) {
            u64 v = rnd(), q, m; u64 dm = sz == 0 ? 0xffff : sz == 1 ? 0xffffffff : ~0ull; u32 w = d0 & ms;
            if (rnd() & 7) {                      // mostly a quotient that fits, often just so
                __int128 t = (__int128)w * (val() & ms) + (w ? (rnd() & ms) % w : 0);
                if (op == IDIV) { int64_t y = (int64_t)((u64)w << (64 - bits)) >> (64 - bits), z = (int64_t)((u64)val() << (64 - bits)) >> (64 - bits); t = (__int128)y * z + (y ? (int64_t)(rnd() >> 2) % y : 0); }
                v = t;
            }
            v &= dm; ia = v; ib = w; q = m = 0; fl = unpack(f); mask = 0;
            if (w == 0) flt = 1;
            else if (op == DIV) { q = v / w; m = v % w; if (q > ms) flt = 1; }
            else {
                __int128 x = sz == 2 ? (int64_t)v : sz == 1 ? (int32_t)v : (int16_t)v, y = (int64_t)((u64)w << (64 - bits)) >> (64 - bits);
                __int128 qq = x / y, l = (__int128)1 << (bits - 1);
                if (qq >= l || qq < -l) flt = 1;
            }
            if (!flt) {                           // the processor's own answer
                c = w; a = sz == 0 ? v : v & ms; d = v >> bits & ms;
                if (op == DIV) { ONE("div"); } else { ONE("idiv"); }
                if (sz == 0) { q = a & 0xff; m = a >> 8 & 0xff; } else { q = a & ms; m = d & ms; }
                r = (u64)m << bits | q;
            } else r = 0;
            fault = flt;
        }
        printf("%d %d %x %016lx %016lx %lx %x %x %016lx %lx %lx %d\n", op, sz, (u32)(ia >> 64), (u64)ia, (u64)ib, f, imm,
               (u32)(r >> 64), (u64)r, pack(fl) & mask, mask, fault);
    }
    return 0;
}
