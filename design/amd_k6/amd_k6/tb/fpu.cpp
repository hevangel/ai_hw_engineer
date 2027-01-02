// Floating-point unit against the processor that runs the bench (it has to be an x86).
//
// usage: fpu SEED COUNT [table]
//
// Random x87 instructions with random operands, in all rounding and precision modes, a third with
// some exceptions unmasked. The host executes each one from the state that it had after the one before; the
// unit gets them as the scheduler would give them, up to eight at a time, some of them cancelled again.
// Whenever it has computed all, its whole state has to be that of the host.
//
// Not compared: results of transcendental functions may differ by one unit in the last place, their
// C1 and PE are not looked at; what an FPREM that is not complete leaves behind belongs to the host's
// algorithm, which is the documented one with a reduction by 32 to 63.
// `table` prints the clocks of each instruction instead.
#include "Vtb_fpu.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <memory>
#include <random>
#include <string>
#include <sys/mman.h>
#include <unistd.h>
#include <vector>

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
struct Ptr { uint32_t ip = 0, dp = 0; uint16_t cs = 0, fop = 0, ds = 0; };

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

// ---- Operations as the decoders and the ROM make them ----
struct Op {
    uint64_t op = 0;
    bool mem = false;                                 // takes an operand from a load
    uint64_t data = 0;
    int stores = 0;                                   // how many times the store unit gets data
    bool ip = false, dp = false;
};
struct Ins {
    std::string name;
    uint8_t b[2];
    int n = 2;
    uint8_t m[16] = {};
    std::vector<Op> ops;
    int size = 0;                                     // bytes that it stores
    bool trans = false, prem = false;
};
static uint64_t fp(int esc, int sub, bool mem, int kind = 0) {
    return 4ull << 35 | uint64_t(kind) << 32 | uint64_t(esc) << 29 | uint64_t(sub) << 21 | uint64_t(mem) << 20;
}
static uint64_t stf(int what, int size, int sub = 0) {
    return 1ull << 36 | 9ull << 32 | uint64_t(size) << 22 | uint64_t(what) << 17 | 1ull << 16 | uint64_t(sub) << 4;
}
enum { TMP, LD80, BLD, BST, TAN, SINCOS, XTRACT, CLEX, INIT, LDCW, RAWLD };
enum { IP = 1, DP = 2 };

static Ins make(uint8_t a, uint8_t b, const uint8_t *m = nullptr) {
    Ins i;
    char t[64];
    snprintf(t, sizeof t, "%02x %02x", a, b);
    i.name = t;
    i.b[0] = a;
    i.b[1] = b;
    if (m) memcpy(i.m, m, 16);
    uint64_t q;
    uint16_t hi;
    memcpy(&q, i.m, 8);
    memcpy(&hi, i.m + 8, 2);
    int esc = a & 7, r = b >> 3 & 7;
    bool mem = b < 0xc0;
    auto add = [&](uint64_t op, bool load, uint64_t data, int stores, bool ip, bool dp) { i.ops.push_back({op, load, data, stores, ip, dp}); };
    uint16_t w = a << 8 | b;
    if (mem) {
        bool m80 = (esc == 3 && r == 5) || (esc == 7 && r == 4);
        if (m80) {
            add(fp(IP | DP, TMP, true, 1), true, q, 0, true, true);
            add(fp(IP, esc == 3 ? LD80 : BLD, true, 1), true, hi, 0, true, false);
        } else if (esc == 1 && r == 5) add(fp(0, LDCW, true, 1), true, q & 0xffff, 0, false, false);
        else if (!(esc & 1) || r == 0 || (esc == 7 && r == 5)) {
            int size = esc == 0 || esc == 1 || esc == 2 || esc == 3 ? 4 : esc == 6 || (esc == 7 && r == 0) ? 2 : 8;
            add(fp(esc, b, true), true, size == 8 ? q : q & ((1ull << 8 * size) - 1), 0, true, true);
        } else if ((esc == 1 || esc == 5) && (r == 2 || r == 3)) {
            i.size = esc == 1 ? 4 : 8;
            add(stf(r & 1, esc == 1 ? 2 : 3, b), false, 0, 1, true, true);
        } else if (esc == 3 && r == 7) {
            i.size = 10;
            add(stf(2, 3), false, 0, 1, true, true);
            add(stf(3, 1), false, 0, 1, true, false);
        } else if (esc == 7 && r == 6) {
            i.size = 10;
            add(fp(IP | DP, BST, false, 1), false, 0, 2, true, true);
        } else {
            i.size = esc == 3 ? 4 : r == 7 ? 8 : 2;
            add(fp(esc, b, false), false, 0, 1, true, true);
        }
        return i;
    }
    if (w == 0xd9f2) add(fp(IP, TAN, false, 1), false, 0, 0, true, false);
    else if (w == 0xd9fb) add(fp(IP, SINCOS, false, 1), false, 0, 0, true, false);
    else if (w == 0xd9f4) add(fp(IP, XTRACT, false, 1), false, 0, 0, true, false);
    else if (w == 0xdbe2) add(fp(0, CLEX, false, 1), false, 0, 0, false, false);
    else if (w == 0xdbe3) add(fp(0, INIT, false, 1), false, 0, 0, false, false);
    else add(fp(esc, b, false), false, 0, 0, true, false);
    i.trans = w == 0xd9f0 || w == 0xd9f1 || w == 0xd9f2 || w == 0xd9f3 || w == 0xd9f9 || w == 0xd9fb || w == 0xd9fe || w == 0xd9ff;
    i.prem = w == 0xd9f8 || w == 0xd9f5;
    return i;
}

static Ins random_ins(const Env &s, bool err) {
    uint8_t m[16] = {};
    int top = s.sw >> 11 & 7, valid = 0;
    for (int i = 0; i < 8; i++) valid += (s.tw >> 2 * i & 3) != 3;
    (void)top;
    unsigned k = rnd(100), i = rnd(8);
    if (err && rnd(3)) return make(0xdb, 0xe2);
    if ((s.r[0].m & 0xffff) && (s.r[0].m & 0xffff) < 4 && rnd(3) == 0) return make(0xd9, 0xfa);
    if ((s.r[0].e & 0x7fff) < 60 && s.r[0].m && rnd(3) == 0) {  // what tiny numbers are for these is easily missed
        static const uint8_t t[] = {0xfd, 0xfd, 0xf8, 0xf5, 0xf4, 0xfa, 0xf1, 0xf3, 0xc0, 0xc0, 0xc0, 0xc0};     // twice the same: a remainder of zero
        if (s.r[1].m == s.r[0].m && s.r[1].e == s.r[0].e) return make(0xd9, rnd(2) ? 0xf8 : 0xf5);
        return make(0xd9, t[rnd(12)]);
    }
    if (valid < 3 && rnd(3)) k = rnd(24);                       // keep some registers full
    if (valid > 6 && rnd(3)) k = 60 + rnd(12);
    auto word = [&](uint64_t v, int n) { memcpy(m, &v, n); };
    if (k < 20) {
        switch (rnd(8)) {
            case 0: case 1: f80(m); return make(0xdb, 0x2f, m);
            case 2: word(f64(), 8); return make(0xdd, 0x07, m);
            case 3: word(f32(), 4); return make(0xd9, 0x07, m);
            case 4: word(ival(64), 8); return make(0xdf, 0x2f, m);
            case 5: word(ival(32), 4); return make(0xdb, 0x07, m);
            case 6: word(ival(16), 2); return make(0xdf, 0x07, m);
            default: {
                int digits = rnd(3) ? 18 : rnd(4);
                for (int j = 0; j < digits; j++) m[j / 2] |= (rnd(5) ? rnd(10) : 0) << 4 * (j & 1);
                m[9] = rnd(2) << 7;
                return make(0xdf, 0x27, m);
            }
        }
    }
    if (k < 24) return make(0xd9, 0xe8 + rnd(7));
    if (k < 40) {
        static const uint8_t esc[] = {0xd8, 0xdc, 0xde}, op[] = {0, 1, 4, 5, 6, 7};
        return make(esc[rnd(3)], 0xc0 | op[rnd(6)] << 3 | i);
    }
    if (k < 52) {
        int f = rnd(4);
        word(f == 0 ? f32() : f == 1 ? f64() : f == 2 ? ival(32) : ival(16), f == 1 ? 8 : 4);
        static const uint8_t esc[] = {0xd8, 0xdc, 0xda, 0xde};
        return make(esc[f], rnd(8) << 3 | 7, m);
    }
    if (k < 60) {
        switch (rnd(8)) {
            case 0: return make(0xd8, 0xd0 + i);
            case 1: return make(0xd8, 0xd8 + i);
            case 2: return make(0xde, 0xd9);
            case 3: return make(0xda, 0xe9);
            case 4: return make(0xdd, 0xe0 + i);
            case 5: return make(0xdd, 0xe8 + i);
            case 6: return make(0xd9, 0xe4);
            default: return make(0xd9, 0xe5);
        }
    }
    if (k < 72) {
        static const uint8_t st[][2] = {{0xd9, 0x17}, {0xd9, 0x1f}, {0xdd, 0x17}, {0xdd, 0x1f}, {0xdb, 0x3f}, {0xdb, 0x17}, {0xdb, 0x1f},
                                        {0xdf, 0x17}, {0xdf, 0x1f}, {0xdf, 0x3f}, {0xdf, 0x37}};
        auto *p = st[rnd(11)];
        for (int j = 0; j < 10; j++) m[j] = 0xa5;
        return make(p[0], p[1], m);
    }
    if (k < 88) {
        switch (rnd(12)) {
            case 0: return make(0xd9, 0xe0);
            case 1: return make(0xd9, 0xe1);
            case 2: return make(0xd9, 0xfa);
            case 3: return make(0xd9, 0xfc);
            case 4: return make(0xd9, 0xfd);
            case 5: return make(0xd9, 0xf4);
            case 6: return make(0xd9, 0xf8);
            case 7: return make(0xd9, 0xf5);
            case 8: return make(0xd9, 0xc8 + i);
            case 9: return make(0xd9, 0xc0 + i);
            case 10: return make(0xdd, 0xd0 + i);
            default: return make(0xdd, 0xd8 + i);
        }
    }
    if (k < 92) {
        static const uint8_t t[] = {0xf0, 0xf1, 0xf2, 0xf3, 0xf9, 0xfb, 0xfe, 0xff};
        return make(0xd9, t[rnd(8)]);
    }
    if (k < 97) {
        static const uint8_t t[] = {0x3f, 0x3f, 0x3f, 0x3f, 0x3f};
        unsigned mask = rnd(3) ? t[0] : rnd(64);
        static const uint8_t pc[] = {0, 2, 3, 3, 3, 1};
        word(mask | pc[rnd(6)] << 8 | rnd(4) << 10, 2);
        return make(0xd9, 0x2f, m);
    }
    switch (rnd(6)) {
        case 0: return make(0xd9, 0xf6);
        case 1: return make(0xd9, 0xf7);
        case 2: return make(0xdd, 0xc0 + i);
        case 3: return make(0xdb, 0xe2);
        case 4: return make(0xd9, 0xd0);
        default: return rnd(8) ? make(0xd9, 0xd0) : make(0xdb, 0xe3);
    }
}

static std::unique_ptr<Vtb_fpu> d;
static uint64_t clocks = 0;
static const bool cancels = !getenv("NOCANCEL"), one = getenv("ONE");
static uint64_t moved = 0;                              // the clock of the last completion
static std::string doing;
static void tick() {
    d->clk = 0; d->eval(); d->clk = 1; d->eval(); clocks++;
    if (clocks - moved > 3000) {
        printf("nothing completes: %s\n", doing.c_str());
        fflush(stdout);
        _exit(1);
    }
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
static Env seen() {                                     // of the unit, as FNSAVE has it
    Env s;
    memset(&s, 0, sizeof s);
    s.cw = d->cw;
    s.sw = d->sw;
    int top = s.sw >> 11 & 7;
    for (int i = 0; i < 8; i++) {
        auto &x = d->r[(top + i) & 7];
        s.r[i].m = x.at(0) | uint64_t(x.at(1)) << 32;
        s.r[i].e = x.at(2);
    }
    for (int i = 0; i < 8; i++) {
        auto &x = d->r[i];
        uint64_t m = x.at(0) | uint64_t(x.at(1)) << 32;
        unsigned e = x.at(2) & 0x7fff;
        s.tw |= (d->emp >> i & 1 ? 3 : !e && !m ? 1 : !e || e == 0x7fff || !(m >> 63) ? 2 : 0) << 2 * i;
    }
    return s;
}
static bool same(const Env &a, const Env &b) {
    return a.cw == b.cw && a.sw == b.sw && a.tw == b.tw && !memcmp(a.r, b.r, sizeof a.r);
}
// The most units in the last place between two values
static uint64_t apart(const Env::Reg &a, const Env::Reg &b) {
    // The first below the range, as unmasked underflow gives it, and the lowest number of the range
    if ((a.e & 0x7fff) == 0x6000 && a.m == ~0ull && (b.e & 0x7fff) == 1 && b.m == 1ull << 63 && !((a.e ^ b.e) & 0x8000)) return 1;
    if ((a.e ^ b.e) & 0x8000) return a.m || b.m ? ~0ull : 0;
    __int128 x = (__int128)(a.e & 0x7fff) << 63 | (a.m & ~0ull >> 1), y = (__int128)(b.e & 0x7fff) << 63 | (b.m & ~0ull >> 1);
    __int128 v = x > y ? x - y : y - x;
    return v > 1000000 ? 1000000 : (uint64_t)v;
}

static unsigned empties(uint16_t tw) { return tw & tw >> 1 & 0x5555; }

struct Sent {
    int ins;
    Op op;
    Env after;                                          // valid for the last operation of an instruction
    bool ends;
    int stores;                                         // still to come
    Ptr p;
};

static Env state;                                       // of the host
static long done_n = 0, bad = 0, near_n = 0, undone = 0, unm = 0;
static std::map<std::string, long> kinds;

// What the host does, also with an exception that waits (IGNNE#): the flags stay
static void model(Ins &i, Env &s, uint8_t *mem) {
    uint16_t old = s.sw & 0x7f;
    s.sw &= ~0x80ff;
    memset(mem, 0xa5, 16);
    if (!i.size) memcpy(mem, i.m, 16);
    if (i.b[0] == 0xdb && i.b[1] == 0xe2) old = 0;
    if (i.b[0] == 0xdb && i.b[1] == 0xe3) old = 0;
    host(i.b, i.n, s, mem);
    s.sw |= old;
    s.sw &= ~0x8080;
    if (s.sw & ~s.cw & 0x3f) s.sw |= 0x8080;
}

static std::deque<std::string> trail;                   // the last instructions

static void fail(const std::string &what, const Ins &i, const Env &before, const Env &want) {
    if (++bad > 25) return;
    printf("%s: %s", what.c_str(), i.name.c_str());
    for (int k = 0; k < 10; k++) printf(" %02x", i.m[k]);
    printf("\n  after");
    for (auto &x : trail) printf(" |%s", x.c_str());
    printf("\n  before %s\n  host   %s\n  unit   %s\n", show(before).c_str(), show(want).c_str(), show(seen()).c_str());
}

static void reset() {
    d->rst_n = 0;
    d->in_v = d->la_v = d->sd_pop = d->kill = d->sr_we = d->commit_n = 0;
    tick(); tick();
    d->rst_n = 1;
    memset(&state, 0, sizeof state);
    state.cw = 0x37f;
    state.tw = 0xffff;
    d->in_v = 1;
    d->in_op = fp(0, INIT, false, 1);
    tick();
    d->in_v = 0;
    d->commit_n = 1;
    tick();
    d->commit_n = 0;
    while (!d->idle) tick();
}

static void run(long count) {
    std::deque<Sent> q;                                 // issued, not complete
    std::deque<std::pair<Ins, Env>> hist;               // instructions of these, with the state before
    std::deque<Op> todo;                                // operations of the last instruction that are not issued
    std::deque<uint32_t> loads;
    struct Store { uint64_t x; int size; bool none; int seq; bool first; std::string name; };
    std::deque<Store> stores;
    int base = 0, wait = 0;
    std::pair<Ins, Env> h;                              // the youngest instruction
    bool slow = false;
    bool fresh = false;                                 // it has not been compared
    bool hold = false;                                  // until a transcendental result has been seen
    Ptr done_p, now_p;
    int seq = 0;
    uint32_t ip = 0x1000;
    while (done_n < count && bad < 20) {
        d->in_v = d->la_v = d->sd_pop = d->kill = 0;
        d->commit_n = 0;
        d->cs = 0x8;
        d->eval();
        // Everything computed: compare
        if (!d->busy && todo.empty() && fresh) {
            fresh = false;
            Env u = seen();
            if (!same(u, state)) {
                bool ok = false;
                if (h.first.trans) {
                    // C1. PE too, and the summary if only PE is unmasked and set, if one of the two is exact by chance
                    uint64_t e0 = apart(u.r[0], state.r[0]), e1 = apart(u.r[1], state.r[1]);
                    uint16_t diff = u.sw ^ state.sw, may = e0 || e1 ? 0x0220 : 0x0200;
                    if ((may & diff & 0x20) && !(state.cw & 0x20)) may |= 0x8080;
                    // One unit off at the lowest exponent: underflow for one of the two
                    for (int k = 0; k < 2; k++)
                        if (apart(u.r[k], state.r[k]) == 1 && (state.r[k].e & 0x7fff) < 2) may |= state.cw & 0x10 ? 0x10 : 0x8090;
                    ok = !(diff & ~may) && u.cw == state.cw && empties(u.tw) == empties(state.tw) && e0 <= 1 && e1 <= 1 && !memcmp(u.r + 2, state.r + 2, 60);
                    if (ok) near_n++;
                }
                if (!ok) {
                    fail("state", h.first, h.second, state);
                    return;
                }
                state = u;
                for (auto &s : q) if (s.ends && s.ins == base + (int)hist.size() - 1) s.after = u;
            }
            hold = false;
            if (d->idle && q.empty() && rnd(4) == 0) {   // the pointers
                uint32_t want[] = {done_p.ip, (uint32_t)done_p.fop << 16 | done_p.cs, done_p.dp, done_p.ds};
                static const int num[] = {3, 4, 5, 6};
                for (int k = 0; k < 4; k++) {
                    d->sr_num = num[k];
                    d->eval();
                    if (d->sr_rdata != want[k]) {
                        printf("pointer %d is %08x, not %08x after %s\n", k, d->sr_rdata, want[k], h.first.name.c_str());
                        bad++;
                    }
                }
            }
        }
        // Store unit
        if (rnd(200) == 0) slow = rnd(4) == 0;              // a store unit that waits fills the queue
        if (d->sd_v && !stores.empty() && (slow ? rnd(40) == 0 : rnd(3) != 0)) {
            Store s = stores.front();
            stores.pop_front();
            uint64_t mask = s.size == 8 ? ~0ull : (1ull << 8 * s.size) - 1;
            if (d->sd_none != s.none || (!s.none && ((d->sd ^ s.x) & mask))) {
                printf("store %s: %016lx none %d, host %016lx none %d\n", s.name.c_str(), (unsigned long)d->sd, d->sd_none, (unsigned long)s.x, s.none);
                fail("store", h.first, h.second, state);
                return;
            }
            d->sd_pop = 1;
            d->sa = 0x5000 + s.seq;
            d->sa_sel = 0x33;
            for (auto &e : q) if (e.stores) { e.stores--; break; }
        }
        // Completion and cancellation: whole instructions
        int n = 0, last = 0;
        for (size_t k = 0; k < q.size() && k < 4; k++) {
            if (q[k].stores) break;
            if (q[k].ends) last = k + 1;
        }
        if (last && rnd(3) == 0) n = 1 + rnd(last);
        while (n && !q[n - 1].ends) n--;
        for (int k = 0; k < n; k++) {
            if (q[0].op.ip || q[0].op.dp || (q[0].op.op >> 21 & 255) == INIT) done_p = q[0].p;
            if (q[0].ends) {
                done_n++;
                moved = clocks;
                hist.pop_front();
                base++;
            }
            q.pop_front();
        }
        d->commit_n = n;
        if (cancels && rnd(60) == 0 && !hold) {
            d->kill = 1;
            for (auto &s : q) undone += s.ends;
            if (!hist.empty()) state = hist.front().second;
            hist.clear();
            q.clear();
            todo.clear();
            loads.clear();
            stores.clear();
            now_p = done_p;
            base = 0;
            fresh = false;
            tick();
            // the state that comes back is compared with the next instruction
            if (rnd(2)) {
                d->kill = 0;
                d->commit_n = 0;
                d->sd_pop = 0;
                while (d->busy) tick();
                Env u = seen();
                if (!same(u, state)) {
                    fail("cancelled", make(0, 0), state, state);
                    return;
                }
            }
            continue;
        }
        // The next operation
        if (todo.empty() && !hold && !wait) {
            Ins i;
            // Arguments for which F2XM1 and FYL2XP1 are defined
            auto &r = state.r[0];
            unsigned e = r.e & 0x7fff;
            do i = random_ins(state, state.sw & 0x80);
            while (i.trans && ((i.b[1] == 0xf0 && e >= 0x3fff && e != 0x7fff) ||
                               (i.b[1] == 0xf9 && e >= 0x3ffd && e != 0x7fff && !(e == 0x3ffd && (r.m >> 56) < 0x95))));
            hold = i.trans;
            if (one) hold = true;
            Env before = state;
            uint8_t mem[16];
            model(i, state, mem);
            kinds[i.name]++;
            char text[64];
            snprintf(text, sizeof text, "%s %02x%02x%02x%02x%02x%02x%02x%02x", i.name.c_str(), i.m[7], i.m[6], i.m[5], i.m[4], i.m[3], i.m[2], i.m[1], i.m[0]);
            trail.push_back(text);
            if (trail.size() > 12) trail.pop_front();
            doing = i.name + (d->busy ? " busy" : " free");
            if (state.sw & 0x80) unm++;
            if (i.prem && (state.sw & 0x400) && state.cw) hold = true;
            hist.push_back({i, before});
            h = hist.back();
            fresh = true;
            for (auto &o : i.ops) todo.push_back(o);
            if (i.size) {
                bool none = true;
                for (int k = 0; k < i.size; k++) none &= mem[k] == 0xa5;
                uint64_t lo, hi = 0;
                memcpy(&lo, mem, 8);
                memcpy(&hi, mem + 8, 2);
                stores.push_back({lo, std::min(i.size, 8), none, seq, true, i.name});
                if (i.size == 10) stores.push_back({hi, 2, none, seq, false, i.name});
            }
            ip = rng();
            wait = rnd(4) ? 0 : rnd(12);
        } else if (wait && todo.empty()) wait--;
        if (!todo.empty() && d->ready && rnd(5)) {
            Op o = todo.front();
            const Ins &i = h.first;
            if (o.mem && loads.empty()) {
                loads.push_back(rng());
                d->la_v = 1;
                d->la = loads.back();
                d->la_sel = loads.back() >> 16;
            } else {
                todo.pop_front();
                d->in_v = 1;
                d->in_op = o.op;
                d->in_data = o.data;
                d->in_ip = ip;
                d->in_fop = (i.b[0] & 7) << 8 | i.b[1];
                if (o.ip) now_p.ip = ip, now_p.fop = d->in_fop, now_p.cs = 8;
                if (o.dp && o.mem) now_p.dp = loads.front(), now_p.ds = loads.front() >> 16;
                if (o.dp && !o.mem) now_p.dp = 0x5000 + seq, now_p.ds = 0x33;
                if (!o.ip && (o.op >> 21 & 255) == INIT) now_p = Ptr();
                if (o.mem) loads.pop_front();
                q.push_back({base + (int)hist.size() - 1, o, state, todo.empty(), o.stores, now_p});
                if (todo.empty()) seq++;
            }
        }
        tick();
    }
}

static void table() {
    static const struct { const char *name; uint8_t a, b; } list[] = {
        {"FADD", 0xd8, 0xc1}, {"FMUL", 0xd8, 0xc9}, {"FCOM", 0xd8, 0xd1}, {"FXCH", 0xd9, 0xc9}, {"FLD", 0xd9, 0xc1}, {"FCHS", 0xd9, 0xe0},
        {"FDIV", 0xd8, 0xf1}, {"FSQRT", 0xd9, 0xfa}, {"FRNDINT", 0xd9, 0xfc}, {"FPREM", 0xd9, 0xf8}, {"FSIN", 0xd9, 0xfe},
        {"FPTAN", 0xd9, 0xf2}, {"FSINCOS", 0xd9, 0xfb}, {"F2XM1", 0xd9, 0xf0}, {"FPATAN", 0xd9, 0xf3}, {"FYL2X", 0xd9, 0xf1}, {"FYL2XP1", 0xd9, 0xf9}};
    for (auto &t : list) {
        printf("%-8s", t.name);
        for (int pc : {0, 2, 3}) {
            reset();
            uint8_t m[16] = {};
            uint16_t cw = 0x3f | pc << 8, e = 0x3ffd;
            uint64_t v = 0xc123456789abcdefull;
            memcpy(m, &v, 8);
            memcpy(m + 8, &e, 2);
            std::vector<Ins> pre = {make(0xd9, 0x2f, reinterpret_cast<uint8_t *>(&cw) - 0)};
            memset(pre[0].m, 0, 16);
            pre[0].ops[0].data = cw;
            pre.push_back(make(0xd9, 0xeb));
            pre.push_back(make(0xdb, 0x2f, m));
            pre.push_back(make(t.a, t.b));
            uint64_t from = 0;
            moved = clocks;
            doing = t.name;
            for (auto &i : pre)
                for (auto &o : i.ops) {
                    if (o.mem) { d->la_v = 1; tick(); d->la_v = 0; }
                    d->in_v = 1;
                    d->in_op = o.op;
                    d->in_data = o.data;
                    from = clocks;
                    tick();
                    d->in_v = 0;
                    d->commit_n = 1;
                    tick();
                    d->commit_n = 0;
                    while (d->busy) tick();
                }
            printf(" %4lu", (unsigned long)(clocks - from - 1));
        }
        printf("\n");
    }
}

int main(int argc, char **argv) {
    uint64_t seed = argc > 1 ? strtoull(argv[1], nullptr, 0) : 1;
    long count = argc > 2 ? atol(argv[2]) : 100000;
    rng.seed(seed);
    code = static_cast<uint8_t *>(mmap(nullptr, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0));
    d = std::make_unique<Vtb_fpu>();
    if (argc > 3) {
        printf("clocks for 24, 53, 64 bits\n");
        table();
        fflush(stdout);
        _exit(0);
    }
    while (done_n < count && bad < 20) {
        reset();
        run(done_n + std::min(count - done_n, 20000l));
    }
    printf("%ld x87 instructions, %ld cancelled, %ld with an unmasked exception, %ld transcendental results one unit off, %zu forms, %ld wrong\n",
           done_n, undone, unm, near_n, kinds.size(), bad);
    fflush(stdout);
    _exit(bad != 0);                                    // the model outlives its context otherwise
}
