// The x87 of the processor that runs the bench (it has to be an x86), and random operands for it.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <sys/mman.h>

#pragma pack(push, 1)
struct Env {
    uint16_t cw, r0, sw, r1, tw, r2;
    uint32_t fip;
    uint16_t fcs, fop;
    uint32_t fdp;
    uint16_t fds, r3;
    struct Reg { uint64_t m; uint16_t e; } r[8];
};
#pragma pack(pop)

static std::mt19937_64 rng;
static uint64_t rnd(uint64_t n) { return rng() % n; }
static uint8_t *code;

// One instruction on the host, with [rdi] as its operand
static void host(const uint8_t *ins, int n, Env &s, uint8_t *mem) {
    uint8_t *p = code;
    *p++ = 0xdd; *p++ = 0x26;                        // frstor [rsi]
    memcpy(p, ins, n); p += n;
    *p++ = 0xdd; *p++ = 0x36;                        // fnsave [rsi]
    *p++ = 0xc3;
    reinterpret_cast<void (*)(void *, void *)>(code)(mem, &s);
}

static uint64_t mant() {
    switch (rnd(6)) {
        case 0: return 1ull << 63;
        case 1: return rng() | 1ull << 63;
        case 2: return (rnd(1 << 23) | 1 << 23) << 40;
        case 3: return (rng() >> 12 | 1ull << 52) << 11;
        case 4: return ~0ull;
        default: return (rnd(128) | 128) << 56;
    }
}
static void f80(uint8_t *b) {
    unsigned k = rnd(26);
    uint16_t s = rnd(2) << 15;
    uint64_t m = mant();
    uint16_t e;
    static const uint16_t edge[] = {1, 2, 0x7ffe, 0x7ffd, 0x3c01, 0x3f81, 0x43fe, 0x407e, 0x3c00, 0x3f80, 0x3bcd, 0x3f69, 0x403d, 0x403e, 0x403f, 0x401e};
    if (k == 0) e = 0, m = 0;
    else if (k == 15) {                             // a square and something small, for FSQRT with less precision
        uint64_t n = rnd(1 << 23) | 1 << 23;
        m = n * n;
        e = 0x3fff + (m >> 47 ? 1 : 0) + 2 * (rnd(9) - 4);
        while (!(m >> 63)) m <<= 1;
        m += rnd(4);
    } else if (k == 16) e = 0x3fff + 59, m = (999999999999999999ull + rnd(3)) << 4 | (rnd(2) ? 0 : 4 * rnd(4));    // the largest for FBSTP
    else if (k == 1) e = 0x7fff, m = 1ull << 63;
    else if (k == 2) e = 0x7fff, m = 3ull << 62 | rnd(1ull << 40);
    else if (k == 3) e = 0x7fff, m = 2ull << 62 | rnd(1ull << 40) | 1;
    else if (k == 4) e = 0, m = rng() >> (1 + rnd(60));
    else if (k == 5) e = edge[rnd(16)];
    else if (k == 6) e = rnd(3) ? 0x3fff : rnd(0x7fff), m = rnd(4) ? m : rng() >> 1;       // unsupported
    else if (k == 17) e = rnd(60);
    else if (k == 7) e = 0, m |= 1ull << 63;                                                // pseudo-denormal
    else if (k < 17) e = 0x3fff + rnd(9) - 4;
    else if (k < 23) e = 0x3fff + rnd(141) - 70;
    else e = 1 + rnd(0x7ffe);
    e |= s;
    memcpy(b, &m, 8);
    memcpy(b + 8, &e, 2);
}
static uint64_t f64() {
    unsigned k = rnd(14);
    uint64_t s = rnd(2) << 63;
    if (k == 0) return s;
    if (k == 1) return s | 0x7ffull << 52;
    if (k == 2) return s | 0x7ffull << 52 | rng() >> 12 | 1;
    if (k == 3) return s | rng() >> (12 + rnd(50));
    if (k < 11) return s | (1018 + rnd(11)) << 52 | (rnd(3) == 0 ? 0 : rnd(2) ? rng() >> 12 : rnd(256) << 44);
    return s | rng() >> 1;
}
static uint32_t f32() {
    unsigned k = rnd(14);
    uint32_t s = rnd(2) << 31;
    if (k == 0) return s;
    if (k == 1) return s | 0xff << 23;
    if (k == 2) return s | 0xff << 23 | rnd(1 << 23) | 1;
    if (k == 3) return s | rnd(1 << 23) >> rnd(20);
    if (k < 11) return s | (122 + rnd(11)) << 23 | (rnd(2) ? 0 : rnd(1 << 23));
    return s | rnd(1u << 31);
}
static uint64_t ival(int bits) {
    uint64_t v;
    switch (rnd(8)) {
        case 0: v = 0; break;
        case 1: v = 1; break;
        case 2: v = -1; break;
        case 3: v = 1ull << (bits - 1); break;
        case 4: v = (1ull << (bits - 1)) - 1; break;
        case 5: v = rnd(256); break;
        case 6: v = rng() >> (64 - bits / 2); break;
        default: v = rng();
    }
    return bits == 64 ? v : v & ((1ull << bits) - 1);
}

static std::string show(const Env &s) {
    char t[64];
    snprintf(t, sizeof t, "cw %04x sw %04x tw %04x", s.cw, s.sw, s.tw);
    std::string o = t;
    for (int i = 0; i < 8; i++) {
        snprintf(t, sizeof t, " %04x.%016lx", s.r[i].e, (unsigned long)s.r[i].m);
        o += t;
    }
    return o;
}
static bool same(const Env &a, const Env &b) {
    return a.cw == b.cw && a.sw == b.sw && a.tw == b.tw && !memcmp(a.r, b.r, sizeof a.r);
}

// What an instruction does, also with an exception that waits (as with IGNNE#): the flags stay. `mem`: operand and result, 16 bytes
static void model(const uint8_t *ins, int n, Env &s, uint8_t *mem) {
    uint16_t old = s.sw & 0x7f, all = s.sw;
    bool sw = (ins[0] == 0xdd && ins[1] == 0x3f);               // FNSTSW sees them
    s.sw &= ~0x80ff;
    if (ins[0] == 0xdb && (ins[1] == 0xe2 || ins[1] == 0xe3)) old = 0;
    host(ins, n, s, mem);
    if (sw) memcpy(mem, &all, 2);
    s.sw |= old;
    s.sw &= ~0x8080;
    if (s.sw & ~s.cw & 0x3f) s.sw |= 0x8080;
}
