// Floating-point unit against the processor that runs the bench (it has to be an x86).
//
// usage: x87 SEED COUNT | x87 latency
//
// Random x87 instructions with random operands, in all rounding and precision modes, a third with some exceptions unmasked. The host executes
// each one from the state that it had after the one before. The unit gets them as MacroOps in lines; loads come late, twice or in another order,
// branches turn out to be wrong, and the ICU retires. After each clock with a retirement the whole x87 state has to be that of the host, and
// each store has to have the host's bytes, or none.
// `latency` measures the clocks of OPT table 22 and the repeat rates of division and root.
#include "Vtb_x87.h"
#include "verilated.h"
#include "x87_host.h"
#include <deque>
#include <map>
#include <memory>
#include <unistd.h>
#include <vector>

enum { F_ADD, F_MUL, F_SUB, F_DIV, F_COM, F_UCOM, F_TST, F_ABS, F_CHS, F_LD, F_ILD, F_IST, F_MOV, F_XCH, F_FREE, F_INC, F_DEC, F_NOP, F_CONST,
       F_PREM, F_PREM1, F_SQRT, F_ST, F_LD80, F_ST80L, F_ST80H, F_RND, F_SCALE, F_STCW, F_STSW, F_TMP, F_XAM, F_LDCW, F_CLEX, F_INIT };
enum { P_ADD = 1, P_MUL = 2, P_ALU = 3, P_ST = 4, P_ANY = 7 };

struct Mop {
    bool raw = false, br = false, ld = false, st = false;
    int fop = 0, pipe = P_ANY, msz = 3, pop = 0, d = -1, a = -1, b = -1;
    bool push = false;
    int off = 0;                                        // of its bytes in the operand
    // In flight
    int id = 0, tag = 0;
    bool ends = false, none = false, must = false, sent = false, stored = false, computed = false;
    uint64_t data = 0, want = 0, got = 0;
    Env after;
    std::string name;
};
struct Ins {
    uint8_t b[2], m[16] = {};
    std::vector<Mop> ops;
    int size = 0;                                       // bytes that it stores
    bool ser = false;
};

static Mop raw(int fop, int pipe, int d, int a, int b) {
    Mop o;
    o.raw = true; o.fop = fop; o.pipe = pipe; o.d = d; o.a = a; o.b = b;
    return o;
}
static Mop load(int fop, int pipe, int d, int a, int msz, int off = 0) {
    Mop o = raw(fop, pipe, d, a, -1);
    o.ld = true; o.msz = msz; o.off = off;
    return o;
}
static Mop store(int fop, int b, int msz, int off = 0) {
    Mop o = raw(fop, P_ST, -1, -1, b);
    o.st = true; o.msz = msz; o.off = off;
    return o;
}

// The MacroOps: one from EDEC, or what microcode will have (registers 8 and up are its own)
static Ins make(uint8_t a, uint8_t b, const uint8_t *m = nullptr) {
    Ins i;
    i.b[0] = a; i.b[1] = b;
    if (m) memcpy(i.m, m, 16);
    int esc = a & 7, r = b >> 3 & 7;
    uint16_t w = a << 8 | b;
    if (b < 0xc0) {
        if (esc == 3 && r == 5) {
            i.ops = {load(F_TMP, P_ANY, 8, -1, 3), load(F_TMP, P_ANY, 9, -1, 1, 8), raw(F_LD80, P_ST, 0, 8, 9)};
            i.ops[2].push = true;
        } else if (esc == 3 && r == 7) {
            i.size = 10;
            i.ops = {store(F_ST80L, 0, 3), store(F_ST80H, 0, 1, 8)};
            i.ops[1].pop = 1;
        } else if (a == 0xda || a == 0xde) {            // with an integer
            static const int f[] = {F_ADD, F_MUL, F_COM, F_COM, F_SUB, F_SUB, F_DIV, F_DIV};
            bool rev = r == 5 || r == 7, com = r == 2 || r == 3;
            i.ops = {load(F_ILD, P_ST, 8, -1, a == 0xda ? 2 : 1), raw(f[r], r == 1 || r >= 6 ? P_MUL : P_ADD, com ? -1 : 0, rev ? 8 : 0, rev ? 0 : 8)};
            i.ops[1].pop = r == 3;
        } else if (a == 0xd9 && r == 5) { i.ops = {load(F_LDCW, P_ST, -1, -1, 1)}; i.ser = true; }
        else if ((a == 0xd9 && r == 7) || (a == 0xdd && r == 7)) {
            i.ops = {store(a == 0xd9 ? F_STCW : F_STSW, -1, 1)};
            i.size = 2; i.ser = true;
        } else {
            Mop o;
            bool st = (esc & 1) && r != 0 && !(esc == 7 && r == 5);
            o.ld = !st; o.st = st;
            o.msz = esc < 4 ? 2 : esc == 7 && r < 4 ? 1 : 3;
            if (st) i.size = 1 << o.msz;
            i.ops = {o};
        }
        return i;
    }
    if (w == 0xdbe2) { i.ops = {raw(F_CLEX, P_ANY, -1, -1, -1)}; i.ser = true; }
    else if (w == 0xdbe3) { i.ops = {raw(F_INIT, P_ANY, -1, -1, -1)}; i.ser = true; }
    else if (w == 0xd9fc) i.ops = {raw(F_RND, P_ST, 0, -1, 0)};
    else if (w == 0xd9fd) i.ops = {raw(F_SCALE, P_ST, 0, 0, 1)};
    else if (w == 0xd9e5) i.ops = {raw(F_XAM, P_ADD, -1, -1, 0)};
    else i.ops = {Mop()};
    return i;
}

static Ins random_ins(const Env &s, bool err) {
    uint8_t m[16] = {};
    int valid = 0;
    for (int i = 0; i < 8; i++) valid += (s.tw >> 2 * i & 3) != 3;
    unsigned k = rnd(100), i = rnd(8);
    if (err && rnd(3)) return make(0xdb, 0xe2);
    if ((s.r[0].m & 0xffff) && (s.r[0].m & 0xffff) < 4 && rnd(3) == 0) return make(0xd9, 0xfa);
    if ((s.r[0].e & 0x7fff) < 60 && s.r[0].m && rnd(3) == 0) {  // what tiny numbers are for these is easily missed
        static const uint8_t t[] = {0xfd, 0xfd, 0xf8, 0xf5, 0xfa, 0xfa, 0xe5, 0xe4, 0xc0, 0xc0, 0xc0, 0xc0};     // twice the same: a remainder of zero
        if (s.r[1].m == s.r[0].m && s.r[1].e == s.r[0].e) return make(0xd9, rnd(2) ? 0xf8 : 0xf5);
        return make(0xd9, t[rnd(12)]);
    }
    if (valid < 3 && rnd(3)) k = rnd(24);                       // keep some registers full
    if (valid > 6 && rnd(3)) k = 60 + rnd(12);
    auto word = [&](uint64_t v, int n) { memcpy(m, &v, n); };
    if (k < 20)
        switch (rnd(8)) {
            case 0: case 1: f80(m); return make(0xdb, 0x2f, m);
            case 2: case 7: word(f64(), 8); return make(0xdd, 0x07, m);
            case 3: word(f32(), 4); return make(0xd9, 0x07, m);
            case 4: word(ival(64), 8); return make(0xdf, 0x2f, m);
            case 5: word(ival(32), 4); return make(0xdb, 0x07, m);
            default: word(ival(16), 2); return make(0xdf, 0x07, m);
        }
    if (k < 24) return make(0xd9, 0xe8 + rnd(7));
    if (k < 40) {
        static const uint8_t esc[] = {0xd8, 0xdc, 0xde}, op[] = {0, 1, 4, 5, 6, 7};
        return make(esc[rnd(3)], 0xc0 | op[rnd(6)] << 3 | i);
    }
    if (k < 54) {
        int f = rnd(6);
        f = f > 3 ? f - 4 : f;
        word(f == 0 ? f32() : f == 1 ? f64() : f == 2 ? ival(32) : ival(16), f == 1 ? 8 : 4);
        static const uint8_t esc[] = {0xd8, 0xdc, 0xda, 0xde};
        return make(esc[f], rnd(8) << 3 | 7, m);
    }
    if (k < 60)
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
    if (k < 72) {
        static const uint8_t st[][2] = {{0xd9, 0x17}, {0xd9, 0x1f}, {0xdd, 0x17}, {0xdd, 0x1f}, {0xdb, 0x3f}, {0xdb, 0x17}, {0xdb, 0x1f},
                                        {0xdf, 0x17}, {0xdf, 0x1f}, {0xdf, 0x3f}};
        auto *p = st[rnd(10)];
        return make(p[0], p[1]);
    }
    if (k < 90) {
        static const uint8_t t[] = {0xe0, 0xe1, 0xfa, 0xfa, 0xfc, 0xfd, 0xf8, 0xf5};
        switch (rnd(13)) {
            case 0: return make(0xd9, 0xc8 + i);
            case 1: return make(0xd9, 0xc0 + i);
            case 2: return make(0xdd, 0xd0 + i);
            case 3: return make(0xdd, 0xd8 + i);
            case 4: return make(0xd9, 0xc9);
            default: return make(0xd9, t[rnd(8)]);
        }
    }
    if (k < 94) {
        static const uint8_t pc[] = {0, 2, 3, 3, 3, 1};
        word((rnd(3) ? 0x3f : rnd(64)) | pc[rnd(6)] << 8 | rnd(4) << 10 | (rnd(4) == 0) << 12 | rnd(8) << 13 | rnd(4) << 6, 2);
        return make(0xd9, 0x2f, m);
    }
    switch (rnd(8)) {
        case 0: return make(0xd9, 0xf6);
        case 1: return make(0xd9, 0xf7);
        case 2: return make(0xdd, 0xc0 + i);
        case 3: return make(0xdb, 0xe2);
        case 4: return make(0xd9, 0x3f);
        case 5: return make(0xdd, 0x3f);
        case 6: return rnd(8) ? make(0xdf, 0xc0 + i) : make(0xdb, 0xe3);
        default: return make(0xd9, 0xd0);
    }
}

// Quotients and roots that are next to a number of p bits or to the middle between two (OBE 5.1)
static void hard(const Env &s, std::deque<Ins> &plan) {
    static const int bits[] = {24, 24, 53, 64};
    int p = bits[s.cw >> 8 & 3] + rnd(2);
    if (p > 64) p = 64;                                 // the middle of two numbers of 64 bits has 65: for these only the first kind
    uint64_t q = (rng() | 1ull << 63) >> (64 - p) << (64 - p), b = mant() | 1ull << 63, low;
    uint8_t x[16] = {}, y[16] = {};
    uint16_t e = 0x3fff;
    bool root = rnd(2);
    unsigned __int128 v = (unsigned __int128)q * (root ? q : b);
    if (v >> 127) e++; else v <<= 1;
    low = v >> 64;
    low += rnd(3) - 1;
    low |= 1ull << 63;
    memcpy(x, &low, 8); memcpy(x + 8, &e, 2);
    e = 0x3fff;
    memcpy(y, &b, 8); memcpy(y + 8, &e, 2);
    if (!root) plan.push_back(make(0xdb, 0x2f, y));
    plan.push_back(make(0xdb, 0x2f, x));
    if (rnd(2)) plan.push_back(make(0xd9, 0xe0));
    if (root && plan.size() > 1) plan.pop_back();
    plan.push_back(root ? make(0xd9, 0xfa) : make(0xde, 0xf9));
    plan.push_back(make(0xdd, 0xd8));
}

// A product exactly in the middle of two numbers, or a quotient of FPREM1 in the middle of two integers
static void middle(const Env &s, std::deque<Ins> &plan) {
    static const int bits[] = {24, 24, 53, 64};
    int p = bits[s.cw >> 8 & 3], n = 2 + rnd(p - 2);
    if (rnd(3) == 0) {
        uint64_t b = (rng() | 1ull << 63) >> (32 + rnd(31)), a = b * ((rng() | 1ull << 63) >> (33 + rnd(30)) | 1);
        for (int k = 0; k < 2; k++) {                       // b and a / 2
            uint64_t m = k ? a : b;
            int z = __builtin_clzll(m);
            uint8_t x[16] = {};
            uint16_t e = (0x3fff + 63 - z - k) | rnd(2) << 15;
            m <<= z;
            memcpy(x, &m, 8); memcpy(x + 8, &e, 2);
            plan.push_back(make(0xdb, 0x2f, x));
        }
        plan.push_back(make(0xd9, 0xf5));
        plan.push_back(make(0xde, 0xd9));
        return;
    }
    for (;;) {
        uint64_t a = (rng() | 1ull << 63) >> (64 - n) | 1, b = (rng() | 1ull << 63) >> (63 - (p - n) - rnd(2)) | 1;
        unsigned __int128 v = (unsigned __int128)a * b;
        if (v >> (p + 1) || !(v >> p)) continue;            // one bit more than fits, and that bit is set
        for (uint64_t m : {a, b}) {
            uint8_t x[16] = {};
            uint16_t e = 0x3fff | rnd(2) << 15;
            m <<= __builtin_clzll(m);
            memcpy(x, &m, 8); memcpy(x + 8, &e, 2);
            plan.push_back(make(0xdb, 0x2f, x));
        }
        break;
    }
    plan.push_back(make(0xde, 0xc9));
    plan.push_back(make(0xdd, 0xd8));
}

// Results at both ends of the range, with every rounding and precision
static void edge(std::deque<Ins> &plan) {
    static const uint8_t pc[] = {0, 2, 3, 3};
    auto f = [&](int e, bool full = false) {
        uint8_t x[16] = {};
        uint64_t m = full ? ~0ull << rnd(12) : mant() | 1ull << 63;
        uint16_t s = e | rnd(2) << 15;
        memcpy(x, &m, 8); memcpy(x + 8, &s, 2);
        plan.push_back(make(0xdb, 0x2f, x));
    };
    uint8_t c[16] = {};
    uint16_t cw = (rnd(4) ? 0x3f : rnd(64)) | pc[rnd(4)] << 8 | rnd(4) << 10;
    memcpy(c, &cw, 2);
    plan.push_back(make(0xdb, 0xe2));
    plan.push_back(make(0xd9, 0x2f, c));
    if (rnd(5) == 0) {                                  // an empty register that still holds something
        static const uint8_t op[][2] = {{0xd9, 0xfc}, {0xd9, 0xfc}, {0xd9, 0xfd}, {0xd9, 0xe0}, {0xd9, 0xfa}, {0xd9, 0xe5}, {0xdd, 0x17}, {0xd9, 0x17}, {0xdf, 0x17}, {0xdb, 0x3f}, {0xd8, 0xc0}, {0xd9, 0xe4}};
        uint8_t x[16] = {};
        f80(x);
        plan.push_back(make(0xdb, 0x2f, x));
        plan.push_back(make(0xdd, 0xc0));
        auto &o = op[rnd(12)];
        plan.push_back(make(o[0], o[1]));
        return;
    }
    bool low = rnd(4) != 0;
    int a = low ? 1 + rnd(70) : 0x7ffe - rnd(4), b = rnd(68);
    switch (rnd(6)) {
        // Just below the range, and rounding may reach it
        case 5: if (rnd(2)) { f(0x3f80, true); plan.push_back(make(0xd9, 0x17)); } else { f(0x3c00, true); plan.push_back(make(0xdd, 0x17)); } break;
        case 0: f(a); f(low ? 0x3ffe - b : 0x3ffe + b); plan.push_back(make(0xde, 0xc9)); break;
        case 1: f(a); f(low ? 0x3fff + b : 0x3fff - b); plan.push_back(make(0xde, 0xf9)); break;
        case 2: f(a); f(low ? std::max(1, a + (int)rnd(3) - 1) : 0x7ffe - rnd(2)); plan.push_back(make(0xde, rnd(2) ? 0xc1 : 0xe9)); break;
        case 3: { uint8_t i[16] = {}; int16_t n = low ? -b : b; memcpy(i, &n, 2); plan.push_back(make(0xdf, 0x07, i)); f(a); plan.push_back(make(0xd9, 0xfd)); break; }
        default: f((low ? 0x3f81 : 0x407e) + (int)rnd(28) - 24); plan.push_back(make(0xd9, 0x17)); f((low ? 0x3c01 : 0x43fe) + (int)rnd(56) - 53); plan.push_back(make(0xdd, 0x17));
    }
}

static std::unique_ptr<Vtb_x87> d;
static uint64_t now_ = 0;
static long bad = 0, done_n = 0, undone = 0, stops = 0, finished = 0, hard_n = 0, full = 0;
static std::map<std::string, long> kinds;
static std::deque<std::string> trail;
static std::map<int, uint64_t> when;                    // latency: clock in which a MacroOp of this tag was complete
static void tick() { d->clk = 0; d->eval(); d->clk = 1; d->eval(); now_++; }
static Env seen() {
    Env s;
    memset(&s, 0, sizeof s);
    s.cw = d->cw; s.sw = d->sw;
    int top = s.sw >> 11 & 7;
    for (int i = 0; i < 8; i++) {
        // 8 registers of 80 bits side by side
        auto get = [&](int bit) { return d->r[bit / 32] >> (bit % 32) & 0xffff; };
        int n = (top + i) & 7;
        for (int j = 0; j < 4; j++) s.r[i].m |= (uint64_t)get(80 * n + 16 * j) << 16 * j;
        s.r[i].e = get(80 * n + 64);
        uint64_t m = s.r[i].m;
        unsigned e = s.r[i].e & 0x7fff;
        s.tw |= (d->emp >> n & 1 ? 3 : !e && !m ? 1 : !e || e == 0x7fff || !(m >> 63) ? 2 : 0) << 2 * n;
    }
    return s;
}
static void fail(const char *what, const Mop &o, const Env &want) {
    if (++bad > 20) return;
    printf("%s: %s, clock %lu\n  after", what, o.name.c_str(), (unsigned long)now_);
    for (auto &x : trail) printf(" | %s", x.c_str());
    printf("\n  host %s\n  unit %s\n", show(want).c_str(), show(seen()).c_str());
}

struct Bench {
    std::deque<Mop> q;                                  // in flight
    std::deque<Ins> plan;
    struct Ld { int tag; uint64_t at; };
    std::vector<Ld> loads, stores, branches;
    Env state, done;                                    // after the youngest instruction; after the last one that retired
    Mop last;
    int next = 1, done_id = 0;
    bool dead = false;                                  // start again from reset
    bool check = false, ser = false, late_trap = false, simple = false;
    bool missed[2] = {};
    int wrong = -1, calm = 0, gap = 0;
    uint64_t moved = 0;

    Mop *find(int tag) {
        for (auto &o : q) if (o.tag == tag) return &o;
        return nullptr;
    }
    void reset() {
        d->rst_n = 0;
        tick(); tick();
        d->rst_n = 1;
        memset(&state, 0, sizeof state);
        state.cw = 0x40; state.tw = 0x5555;
        done = state;
        check = true;
        last.name = "reset";
        plan.push_back(make(0xdb, 0xe3));
        moved = now_;
    }
    void squash(size_t n) {                             // all but the first n
        for (size_t i = n; i < q.size(); i++) undone += q[i].ends;
        q.resize(n);
        state = n ? q.back().after : done;
        next = n ? q.back().id + 1 : done_id + 1;
        auto gone = [&](std::vector<Ld> &v) {
            for (size_t i = 0; i < v.size();) if (!find(v[i].tag)) v.erase(v.begin() + i); else i++;
        };
        gone(loads); gone(stores); gone(branches);
        ser = false;
        plan.clear();
    }
    // One instruction, executed by the host
    std::vector<Mop> issue(Ins &i) {
        uint8_t mem[16];
        memset(mem, 0xa5, 16);
        if (!i.size) memcpy(mem, i.m, 16);
        uint16_t old = state.sw;
        model(i.b, 2, state, mem);
        char t[80];
        snprintf(t, sizeof t, "%02x %02x", i.b[0], i.b[1]);
        kinds[t]++;
        uint64_t lo; uint16_t hi;
        memcpy(&lo, i.m, 8); memcpy(&hi, i.m + 8, 2);
        if (i.b[1] < 0xc0 && !i.size) snprintf(t + 5, 40, " %04x.%016lx", hi, (unsigned long)lo);
        bool none = i.size > 0;
        for (int k = 0; k < i.size; k++) none &= mem[k] == 0xa5;
        std::vector<Mop> v = i.ops;
        for (size_t k = 0; k < v.size(); k++) {
            Mop &o = v[k];
            o.id = next; o.name = t; o.after = state;
            o.ends = k + 1 == v.size();
            o.none = none;
            o.data = rng();
            int n = 1 << o.msz;
            if (o.ld) memcpy(&o.data, i.m + o.off, n);
            if (o.st) memcpy(&o.want, mem + o.off, n);
            o.must = (state.sw & ~old & ~state.cw & 0x3f) != 0;
        }
        next++;
        return v;
    }
    void put(int k, const Mop &o, const Ins *i) {
        d->p_v |= 1 << k;
        d->p_br |= o.br << k;
        d->p_raw |= o.raw << k;
        d->p_eip[k] = o.id;
        auto set8 = [&](auto &v, int x) { v = (v & ~(0xff << 8 * k)) | (x & 0xff) << 8 * k; };
        auto set4 = [&](auto &v, int x) { v = (v & ~(0xf << 4 * k)) | (x & 0xf) << 4 * k; };
        auto set3 = [&](auto &v, int x) { v = (v & ~(7 << 3 * k)) | (x & 7) << 3 * k; };
        if (i) { set8(d->p_op, i->b[0]); set8(d->p_m, i->b[1]); }
        set8(d->r_fop, o.fop); set3(d->r_pipe, o.pipe); set3(d->r_msz, o.msz);
        d->r_ld |= o.ld << k; d->r_st |= o.st << k; d->r_push |= o.push << k;
        d->r_dv |= (o.d >= 0) << k; d->r_av |= (o.a >= 0) << k; d->r_bv |= (o.b >= 0) << k;
        set4(d->r_d, o.d); set4(d->r_a, o.a); set4(d->r_b, o.b);
        d->r_pop = (d->r_pop & ~(3 << 2 * k)) | o.pop << 2 * k;
    }
    void line() {
        std::vector<Mop> l;
        int places = simple ? 1 : 1 + rnd(3);
        d->p_v = d->p_br = d->p_raw = d->r_ld = d->r_st = d->r_push = d->r_dv = d->r_av = d->r_bv = 0;
        d->in_atom = 0;
        while ((int)l.size() < places) {
            if (!simple && rnd(12) == 0) {
                Mop o;
                o.br = o.ends = true; o.id = next++; o.after = state; o.name = "branch";
                put(l.size(), o, nullptr);
                l.push_back(o);
                continue;
            }
            if (plan.empty()) {
                if (simple) break;
                if (rnd(25) == 0) { if (rnd(3)) hard(state, plan); else middle(state, plan); hard_n++; }
                else if (rnd(25) == 0) edge(plan);
                else plan.push_back(random_ins(state, state.sw & 0x80));
            }
            Ins i = plan.front();
            if ((i.ser || i.ops.size() > 1 || i.ops[0].raw) && !l.empty()) break;       // microcode has its own lines
            if (i.ser && !(q.empty() && d->empty)) return;
            plan.pop_front();
            auto v = issue(i);
            bool own = i.ser || v.size() > 1 || v[0].raw;
            d->in_atom = own;
            for (auto &o : v) { put(l.size(), o, &i); l.push_back(o); }
            ser = i.ser;
            if (own) break;
        }
        if (l.empty()) return;
        d->in_v = 1;
        d->eval();
        for (size_t k = 0; k < l.size(); k++) {
            Mop &o = l[k];
            o.tag = d->line << 2 | k;
            if ((d->is_ld >> k & 1) != o.ld || (d->is_st >> k & 1) != o.st) fail("decoder", o, state);
            if (o.ld) loads.push_back({o.tag, now_ + 4 + (simple || rnd(2) ? 0 : rnd(4) ? rnd(6) : rnd(60))});
            if (o.br) branches.push_back({o.tag, now_ + 3 + rnd(rnd(3) ? 5 : 60)});
            q.push_back(o);
        }
    }
    void clock() {
        d->in_v = 0;
        // Branches: the result, and one clock later whether it was wrong
        d->wrong_v = 0;
        int w = wrong;
        wrong = -1;
        if (w >= 0) { d->wrong_v = 1; d->wrong_tag = w; }
        d->br_v = 0;
        if (calm) calm--;
        for (size_t i = 0; i < branches.size(); i++) if (w < 0 && !calm && branches[i].at <= now_) {
            d->br_v = 1; d->br_tag = branches[i].tag;
            if (rnd(2)) { wrong = branches[i].tag; calm = 2; }
            branches.erase(branches.begin() + i);
            break;
        }
        // Loads
        d->miss = missed[0] | missed[1] << 1;
        d->ld_v = 0;
        for (int n = 0; n < 2; n++) {
            missed[n] = false;
            for (int j = 0; j < 4; j++) for (int w_ = 0; w_ < 2; w_++) d->ld_d[2 * n + w_] = rng();
            std::vector<size_t> can;
            for (size_t i = 0; i < loads.size(); i++) if (loads[i].at <= now_) can.push_back(i);
            if (can.empty() || (!simple && rnd(8) == 0)) continue;
            size_t i = can[rnd(can.size())];
            d->ld_v |= 1 << n;
            uint64_t t = d->ld_tag & ~(0x7f << 7 * n);
            d->ld_tag = t | loads[i].tag << 7 * n;
            if (!simple && rnd(5) == 0) { missed[n] = true; loads[i].at = now_ + 2 + rnd(20); }
            else {
                uint64_t v = find(loads[i].tag)->data;
                d->ld_d[2 * n] = v; d->ld_d[2 * n + 1] = v >> 32;
                loads.erase(loads.begin() + i);
            }
        }
        d->st_v = 0;
        for (size_t i = 0; i < stores.size(); i++) if (stores[i].at <= now_) {
            d->st_v = 1; d->st_tag = stores[i].tag;
            stores.erase(stores.begin() + i);
            break;
        }
        d->eval();
        if (check && !d->late) {
            check = false;
            if (!same(seen(), done) || d->rough) { fail(d->rough ? "bits" : "state", last, done); dead = true; return; }
        }
        if (late_trap && !d->late && !(done.sw & 0x80)) fail("needless stop", last, done);
        finished += late_trap && d->late;
        late_trap = false;
        if (gap) gap--;
        else if (d->ready && !(ser && !(q.empty() && d->empty)) && (simple || rnd(8))) {
            line();
            if (!simple && rnd(40) == 0) gap = rnd(60);
        }
        d->eval();
        // ---- What happens in this clock ----
        full += d->full;
        if (d->clash) fail("two results", last, done);
        for (int k = 0; k < 3; k++) if (d->done_v >> k & 1) {
            int tag = d->done_tag >> 7 * k & 0x7f;
            when[tag] = now_;
            Mop *o = find(tag);
            if (o && o->computed) fail("complete twice", *o, done);
            if (o) o->computed = true;
        }
        if (d->sd_v) {
            Mop *o = find(d->sd_tag);
            uint64_t mask = o && o->msz < 3 ? (1ull << (8 << o->msz)) - 1 : ~0ull;
            if (!o || !o->st || o->sent) { printf("store data for %d\n", d->sd_tag); bad++; }
            else {
                o->sent = true;
                o->got = d->sd & mask;                  // compared when it retires
                o->want &= mask;
                stores.push_back({o->tag, now_ + 1 + rnd(simple ? 1 : 10)});
            }
        }
        size_t left = q.size();
        for (int k = 0; k < 3; k++) if (d->ret >> k & 1) {
            if (q.empty()) { printf("nothing can retire\n"); bad++; break; }
            Mop o = q.front();
            q.pop_front();
            if ((o.tag & 3) != k) fail("place", o, o.after);
            if (o.st && ((d->ret_st >> k & 1) == o.none || !o.sent)) fail(o.none ? "stores" : "does not store", o, o.after);
            if (o.st && !o.none && o.got != o.want) {
                printf("store %016lx, host %016lx\n", (unsigned long)o.got, (unsigned long)o.want);
                fail("store", o, o.after);
            }
            if (!o.br && !o.computed) fail("not complete", o, o.after);
            last = o;
            if (o.ends) {
                done = o.after; done_id = o.id; done_n += !o.br;
                trail.push_back(o.name);
                if (trail.size() > 10) trail.pop_front();
                check = true;
                if (o.must && !d->trap) fail("no stop", o, o.after);
            }
        }
        if (q.size() != left || q.empty()) moved = now_;
        if (d->wrong_v)
            for (size_t i = 0; i < q.size(); i++) if (q[i].tag == (int)d->wrong_tag) { squash(i + 1); break; }
        if (d->trap) {
            if (d->trap_exc != 7) fail("exception", last, done);            // X_SYNC
            if ((int)d->trap_eip != done_id + 1) fail("address", last, done);
            squash(0);
            stops++;
            late_trap = true;
            wrong = -1;
        }
        tick();
        if (now_ - moved > 2000) { fail("nothing retires", q.empty() ? last : q.front(), done); bad = 100; }
    }
};

// ---- OPT table 22: clocks from the result of a producer to that of the instruction, and between two of a kind ----
static int latency() {
    struct { const char *name; std::vector<Ins> ins; int pc, want; } list[] = {
        {"FADD", {make(0xd8, 0xc1)}, 3, 4}, {"FSUB", {make(0xd8, 0xe1)}, 3, 4}, {"FMUL", {make(0xd8, 0xc9)}, 3, 4},
        {"FABS", {make(0xd9, 0xe1)}, 3, 2}, {"FCHS", {make(0xd9, 0xe0)}, 3, 2}, {"FCOM", {make(0xd8, 0xd1)}, 3, 2},
        {"FUCOM", {make(0xdd, 0xe1)}, 3, 2}, {"FTST", {make(0xd9, 0xe4)}, 3, 2}, {"FLD ST(i)", {make(0xd9, 0xc0)}, 3, 2},
        {"FST ST(i)", {make(0xdd, 0xd1)}, 3, 2}, {"FST m64", {make(0xdd, 0x17)}, 3, 2}, {"FSTP m64", {make(0xdd, 0x1f)}, 3, 4},
        {"FIST", {make(0xdb, 0x17)}, 3, 4}, {"FISTP", {make(0xdb, 0x1f)}, 3, 4},
        {"FDIV 24", {make(0xd8, 0xf1)}, 0, 16}, {"FDIV 53", {make(0xd8, 0xf1)}, 2, 20}, {"FDIV 64", {make(0xd8, 0xf1)}, 3, 24},
        {"FSQRT 24", {make(0xd9, 0xfa)}, 0, 19}, {"FSQRT 53", {make(0xd9, 0xfa)}, 2, 27}, {"FSQRT 64", {make(0xd9, 0xfa)}, 3, 35},
        {"FPREM", {make(0xd9, 0xf8)}, 3, 9 + 2 + 0}, {"FPREM1", {make(0xd9, 0xf5)}, 3, 9 + 2 + 2}};
    int wrong = 0;
    auto show_ = [&](const char *n, int got, int want) { printf("%-14s %3d%s\n", n, got, got == want ? "" : "   wrong"); wrong += got != want; };
    // 1.5 and then 7.x: the exponents differ by 2. FPREM leaves 1.25, and FPREM1 a little less than 0.25: no and three shifts
    uint16_t e1 = 0x3fff, e2 = 0x4001;
    uint64_t m1 = 0xc000000000000001, m2 = 0xe800000000000123;
    uint8_t x[16] = {}, y[16] = {};
    memcpy(x, &m1, 8); memcpy(x + 8, &e1, 2); memcpy(y, &m2, 8); memcpy(y + 8, &e2, 2);
    auto run = [&](std::vector<Ins> v, int pc, size_t from) {       // from the result of the last but `from`
        Bench b;
        b.simple = true;
        b.reset();
        uint8_t c[16] = {};
        uint16_t cw = 0x3f | pc << 8;
        memcpy(c, &cw, 2);
        b.plan.push_back(make(0xd9, 0x2f, c));
        b.plan.push_back(make(0xdb, 0x2f, x));
        b.plan.push_back(make(0xdb, 0x2f, y));
        for (auto &i : v) b.plan.push_back(i);
        std::vector<int> tags;
        for (int i = 0; i < 400; i++) {
            int t = b.q.empty() ? -1 : b.q.back().tag;
            b.clock();
            if (b.q.size() && b.q.back().tag != t) tags.push_back(b.q.back().tag);
        }
        return std::abs((int)(when[tags.back()] - when[tags[tags.size() - 1 - from]]));   // the younger one may be first
    };
    Ins neg = make(0xd9, 0xe0);
    for (auto &l : list) show_(l.name, run({neg, neg, l.ins[0]}, l.pc, 1), l.want);
    // Repeat rates: two of a kind that do not depend on each other
    Ins root = make(0xd9, 0xfa), xch = make(0xd9, 0xc9);
    static const int pcs[] = {0, 2, 3}, rd[] = {13, 17, 21}, rs[] = {16, 24, 32};
    for (int i = 0; i < 3; i++) {
        char t[32];
        snprintf(t, sizeof t, "FDIV again %d", i);
        show_(t, run({make(0xd9, 0xc1), make(0xd9, 0xc1), make(0xd8, 0xf2), xch, make(0xd8, 0xf2)}, pcs[i], 2), rd[i]);
        snprintf(t, sizeof t, "FSQRT again %d", i);
        show_(t, run({root, xch, root}, pcs[i], 2), rs[i]);
    }
    printf("%s: latencies of OPT table 22\n", wrong || bad ? "FAIL" : "PASS");
    return wrong || bad;
}

int main(int argc, char **argv) {
    code = static_cast<uint8_t *>(mmap(nullptr, 4096, PROT_READ | PROT_WRITE | PROT_EXEC, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0));
    d = std::make_unique<Vtb_x87>();
    if (argc > 1 && !strcmp(argv[1], "latency")) { int r = latency(); fflush(stdout); _exit(r); }
    uint64_t seed = argc > 1 ? strtoull(argv[1], nullptr, 0) : 1;
    long count = argc > 2 ? atol(argv[2]) : 100000;
    rng.seed(seed);
    while (done_n < count && bad < 20) {
        Bench b;
        b.reset();
        long end = std::min(count, done_n + 50000);
        while (done_n < end && bad < 20 && !b.dead) b.clock();
    }
    printf("seed %lu: %ld x87 instructions in %lu clocks, %zu forms, %ld undone, %ld stops, %ld of them for a small result, %ld hard cases, %ld clocks with a full scheduler, %ld wrong\n",
           (unsigned long)seed, done_n, (unsigned long)now_, kinds.size(), undone, stops, finished, hard_n, full, bad);
    fflush(stdout);
    _exit(bad != 0);                                    // the model outlives its context otherwise
}
