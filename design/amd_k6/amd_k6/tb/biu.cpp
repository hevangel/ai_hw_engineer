// Test of the bus unit: random requests of every kind, answers to inquiries from a
// model of the caches, a random board, and the bus monitor.
// usage: Vtb_biu SEED BUS_CLOCKS [GEN]          GEN as in tb_biu.sv: 1 and 2 are the K6-2
#include "Vtb_biu.h"
#include <algorithm>
#include <cstdlib>
#include <cstring>
#include <map>
#include <vector>
#include "board.h"

typedef uint64_t u64;
struct Req {
    bool wr, mio, dc, burst, lock, more, scyc, ack, pcd, pwt, loose;
    uint32_t a; uint8_t be; u64 d[4];
    int beats = 0; bool got[4] = {}, done = false;
};
static long wrong = 0;
static void bad(const char *s, long n) { if (wrong++ < 10) { printf("error: bus clock %ld: %s\n", n, s); fflush(stdout); } }

struct Bench {
    Vtb_biu t;
    Board<Vtb_biu> b{t};
    std::mt19937 rng;
    int gen = 0;
    unsigned below(unsigned k) { return rng() % k; }
    std::deque<Req> todo, waiting;               // to be given; given and not finished on the bus
    std::deque<Req> reads;                       // given, with an answer to come
    std::map<uint32_t, std::array<u64, 4>> mem, dirty;     // lines: memory, and modified ones in the caches
    std::map<uint32_t, bool> clean;              // lines that the caches hold otherwise
    std::array<u64, 4> snooped = {}; uint32_t snooped_a = 1; bool snooped_due = false;
    long accepted = 0, finished = 0, inquiries = 0, twice = 0;
    long moves[8][8] = {};
    unsigned step = 0;
    int lock_off = -1;                           // LOCK# must be on or off in the clock after a cycle
    static u64 fill(uint32_t a) { u64 x = (a >> 3) * 0x9E3779B97F4A7C15ull; return x ^ x >> 29; }
    std::array<u64, 4> &line(uint32_t a) {
        auto it = mem.find(a & ~31u);
        if (it == mem.end()) it = mem.emplace(a & ~31u, std::array<u64, 4>{fill(a & ~31u), fill((a & ~31u) + 8), fill((a & ~31u) + 16), fill((a & ~31u) + 24)}).first;
        return it->second;
    }
    uint32_t some() { return below(6) * 0x1020 + below(4) * 32; }

    explicit Bench(uint64_t seed) : rng(seed) {
        b.rng.seed(seed + 1);
        b.ken = [](uint32_t a) { return (a >> 5) % 7 != 3; };
        b.wb = [](uint32_t a) { return (a >> 5) % 5 != 2; };
        b.line = [this] { return !waiting.empty() && below(2) ? waiting[below(waiting.size())].a & ~31u : some(); };
        b.read = [this](uint32_t a, const Board<Vtb_biu>::Cycle &c) { return c.mio ? line(a)[a >> 3 & 3] : fill(a + c.be * 7919 + 1); };
        b.write = [this](uint32_t a, uint8_t be, u64 v) { for (int i = 0; i < 8; i++) if (be >> i & 1) ((uint8_t *)&line(a)[a >> 3 & 3])[i] = v >> 8 * i; };
        b.started = [this](Board<Vtb_biu>::Cycle &c) {
            if (c.inquiry) {
                if (c.pcd != t.cd && snooped_due) bad("PCD of the write-back of an inquiry", b.mon.n);
                return;
            }
            // The cycles that run are the oldest ones, in order
            size_t i = b.run.size();
            if (i >= waiting.size()) return bad("a cycle that nobody asked for", b.mon.n);
            Req &q = waiting[i];
            if (c.a != q.a || c.be != q.be || c.mio != q.mio || c.dc != q.dc || c.wr != q.wr || c.cache != q.burst || c.lock != q.lock || c.scyc != q.scyc || c.pcd != q.pcd || c.pwt != q.pwt)
                bad("a cycle differs from its request", b.mon.n);
        };
        b.ended = [this](Board<Vtb_biu>::Cycle &c) {
            if (c.inquiry) {
                if (snooped_due) {               // the line that an inquiry took
                    if (memcmp(c.d, snooped.data(), 32)) bad("wrong data in the write-back of an inquiry", b.mon.n);
                    snooped_due = false;
                    return;
                }
                // or a write-back that was waiting anyway
                auto it = std::find_if(waiting.begin(), waiting.end(), [&](Req &q) { return q.wr && q.burst && q.a == c.a; });
                if (it == waiting.end() || memcmp(c.d, it->d, 32)) bad("a write-back that is not due", b.mon.n);
                else waiting.erase(it);
                finished++;
                return;
            }
            if (waiting.empty()) return bad("the end of a cycle that nobody asked for", b.mon.n);
            Req q = waiting.front(); waiting.pop_front(); finished++;
            if (c.wr) for (int i = 0; i < (c.burst ? 4 : 1); i++) if (c.d[i] != q.d[i]) bad("wrong write data", b.mon.n);
            if (q.lock) lock_off = !q.more;
            b.mon.more = !waiting.empty() && waiting.front().more;
        };
        b.answered = [this](uint32_t a, bool, bool hit, bool hitm) {
            inquiries++;
            if (expect.empty()) return bad("the answer to an inquiry that the processor should ignore", b.mon.n);
            auto e = expect.front(); expect.pop_front();
            if (e[0] != hit || e[1] != hitm) bad("HIT# or HITM#", b.mon.n);
            (void)a;
        };
    }
    std::deque<std::array<bool, 2>> expect;

    // A new request, or a locked sequence
    void make() {
        Req q = {};
        q.mio = true; q.dc = true; q.pcd = below(2); q.pwt = below(2);
        q.a = some() + 8 * below(4);
        int n = 1 + below(8), at = below(9 - n);
        q.be = uint8_t((1 << n) - 1) << at;
        for (auto &d : q.d) d = u64(rng()) << 32 | rng();
        switch (below(12)) {
            case 0: case 1: case 2: q.burst = true; q.pcd = false; q.dc = below(2); if (!q.dc) q.be = 0xff; break;      // line fill
            case 3: q.dc = below(2); break;
            case 4: case 5: case 6: q.wr = true; q.ack = below(3) == 0; q.loose = gen == 2 && below(2); break;
            case 7: case 8: case 9: {            // write-back of a line that is modified now
                if (dirty.empty()) return;
                auto it = dirty.begin(); std::advance(it, below(dirty.size()));
                q.wr = q.burst = true; q.a = it->first; q.be = 0xff;
                memcpy(q.d, it->second.data(), 32);
                break;
            }
            case 10: q.mio = false; q.wr = below(2); q.ack = true; q.a &= 0xffff;
                if (below(3) == 0) {             // DS table 24
                    static const uint8_t code[] = {0x04, 0x10, 0x08, 0x02, 0x01};
                    q.dc = false; q.wr = true; q.a = 0; q.be = code[below(5)];
                    if (q.be == 4 && below(2)) q.a = 0x10;
                }
                break;
            default: {                           // interrupt acknowledge, or a locked sequence of two or four
                q.lock = true; q.ack = true;
                if (below(3) == 0) {
                    q.mio = q.dc = false; q.a = 0; q.be = 0x10; q.more = true; todo.push_back(q);
                    q.be = 1; q.more = false; todo.push_back(q);
                    return;
                }
                bool split = below(2);
                q.scyc = split; q.more = true;
                Req u = q;
                if (split) { q.be = 0x80; u.a += 8; u.be = 0x07; }
                todo.push_back(q);
                if (split) todo.push_back(u);
                q.wr = u.wr = true; q.more = split; u.more = false;
                if (split) { todo.push_back(q); todo.push_back(u); } else todo.push_back(q);
                return;
            }
        }
        todo.push_back(q);
    }

    // One processor clock
    void clock(bool requests) {
        bool ce = b.edge();
        t.ce = ce;
        // Requests
        if (requests && todo.empty() && below(idle) == 0) make();
        t.p_v = 0;
        if (!todo.empty() && (todo.front().lock || below(3))) {
            Req &q = todo.front();
            // A line leaves the caches when its write-back is handed over
            if (q.wr && q.burst && !dirty.count(q.a)) todo.pop_front();
            else {
                t.p_v = 1; t.p_wr = q.wr; t.p_mio = q.mio; t.p_dc = q.dc; t.p_burst = q.burst; t.p_lock = q.lock; t.p_more = q.more; t.p_scyc = q.scyc;
                t.p_ack = q.ack; t.p_loose = q.loose; t.p_pcd = q.pcd; t.p_pwt = q.pwt; t.p_addr = q.a >> 3; t.p_be = q.be; memcpy(&t.p_data, q.d, 32);
            }
        }
        t.eval();
        if (t.empty != (waiting.empty() && !snooped_due)) bad("`empty` is wrong", b.mon.n);
        // An inquiry: the caches answer at once
        t.sr_hit = below(2); t.sr_hitm = below(2);
        for (int i = 0; i < 8; i++) t.sr_line[i] = rng();
        if (t.sn_v) {
            uint32_t a = t.sn_a << 5;
            auto it = dirty.find(a);
            t.sr_hitm = it != dirty.end();
            t.sr_hit = t.sr_hitm || clean.count(a);
            bool here = std::any_of(waiting.begin(), waiting.end(), [&](Req &q) { return q.wr && q.burst && q.a == a; });
            if (here) twice++;
            expect.push_back({t.sr_hit || here, t.sr_hitm || here});
            if (t.sr_hitm) {
                snooped = it->second; snooped_a = a; snooped_due = true;
                memcpy(&t.sr_line, snooped.data(), 32);
                dirty.erase(it);
            }
            if (t.sn_inv) clean.erase(a);
        }
        t.eval();
        bool singles = std::any_of(waiting.begin(), waiting.end(), [](Req &q) { return q.wr && !q.burst; });
        if (t.ordered != (!singles && !(ewbe_wait && !t.ew_off))) bad("`ordered` is wrong", b.mon.n);
        // K6-2 (DS2 8.1): writes marked as loose hold nothing back, neither before nor behind their end
        bool strict = std::any_of(waiting.begin(), waiting.end(), [](Req &q) { return q.wr && !q.burst && !q.loose; });
        if (gen == 2 && t.ordered_s != (!strict && !(ewbe_strict && !t.ew_off))) bad("`ordered_s` is wrong", b.mon.n);
        looser += gen == 2 && t.ordered_s && !t.ordered;
        if (t.p_v && t.p_ready) {
            Req q = todo.front(); todo.pop_front(); accepted++;
            waiting.push_back(q);
            if (!q.wr || q.ack) reads.push_back(q);
            if (q.wr && q.burst) dirty.erase(q.a);
            b.mon.more = waiting.front().more;
        }
        if (t.r_v) answer();
        int st = t.st;
        if (ce) {
            bool wr_end = false, strict_end = false;
            if (!b.run.empty() && b.brdy_now && t.boff_n) {
                wr_end = b.run.front().wr && !b.run.front().burst;
                strict_end = wr_end && !b.run.front().inquiry && !waiting.empty() && !waiting.front().loose;
            }
            b.sample();
            if (wr_end || ewbe_wait) ewbe_wait = t.ewbe_n;
            if (strict_end || ewbe_strict) ewbe_strict = t.ewbe_n;
        }
        t.clk = 1; t.eval(); t.clk = 0; t.eval();
        if (ce) {
            moves[st][int(t.st)]++;
            if (lock_off >= 0) {
                if (t.c_oe && t.lock_n != lock_off) bad("LOCK# in the clock after a locked cycle", b.mon.n);
                lock_off = -1;
            }
            b.drive();
            // The caches of the model change: some lines are modified, some just there
            if (below(4) == 0) {
                uint32_t a = some();
                bool here = std::any_of(waiting.begin(), waiting.end(), [&](Req &q) { return q.a >> 5 == a >> 5 && q.mio; });
                if (!here && !(snooped_due && snooped_a == a) && !dirty.count(a)) {
                    if (below(2)) { clean.erase(a); for (auto &d : dirty[a]) d = u64(rng()) << 32 | rng(); }
                    else clean[a] = true;
                }
            }
        }
        step++;
    }
    bool ewbe_wait = false, ewbe_strict = false;  // EWBE# was high since the last write, the last one that is not loose
    long looser = 0;
    unsigned idle = 4;

    void answer() {
        if (reads.empty()) return bad("an answer that nobody waits for", b.mon.n);
        Req &q = reads.front();
        bool ken = q.burst ? b.ken(q.a) : false;
        int n = !q.wr && q.burst && ken ? 4 : 1;
        if (!q.wr) {
            int i = (q.a >> 3 ^ t.r_qw) & 3;
            uint32_t a = q.a ^ 8 * i;
            u64 want = q.mio ? line(a)[a >> 3 & 3] : fill(a + q.be * 7919 + 1), mask = 0;
            for (int k = 0; k < 8; k++) if (n == 4 || q.be >> k & 1) mask |= 0xffull << 8 * k;
            if (i >= n) bad("a quadword that was not asked for", b.mon.n);
            else q.got[i] = true;
            if ((t.r_data ^ want) & mask) bad("wrong read data", b.mon.n);
            if (q.burst && t.r_ken != ken) bad("KEN# of an answer", b.mon.n);
        }
        if (t.r_wb != b.wb(q.a) && (i_first(q) || q.wr)) bad("WB/WT# of an answer", b.mon.n);
        // After BOFF# the transfers come again from the first one
        if (t.r_last) {
            for (int i = 0; i < n; i++) if (!q.wr && !q.got[i]) bad("the last transfer came before the others", b.mon.n);
            reads.pop_front();
        }
    }
    bool i_first(Req &) { return true; }

    void restart(unsigned bf) {
        b.reset();
        t.bf = bf; t.reset = 1; t.flush_n = t.smi_n = t.stpclk_n = t.ignne_n = t.a20m_n = 1; t.nmi = t.init = t.intr = 0;
        t.nmi_ack = t.init_ack = t.flush_ack = t.smi_ack = 0; t.cd = 0; t.p_v = 0;
        todo.clear(); waiting.clear(); reads.clear(); expect.clear(); dirty.clear(); clean.clear(); snooped_due = false; ewbe_wait = ewbe_strict = false; lock_off = -1;
        b.mon.more = false;
        for (int i = 0; i < 60; i++) { t.ce = i & 1; if (t.ce) b.sample(); t.clk = 1; t.eval(); t.clk = 0; t.eval(); if (t.ce) b.drive(); }
        b.phase = 0;
    }
    void settle() {
        int k = 0;
        int m = b.masters; b.masters = 0;
        while (!(todo.empty() && waiting.empty() && !snooped_due && !b.asking() && expect.empty()) && k++ < 20000) clock(false);
        if (k > 20000) bad("cycles did not end", b.mon.n);
        for (k = 0; k < 40; k++) clock(false);
        if (!reads.empty()) bad("an answer is missing", b.mon.n);
        b.masters = m;
    }
    // One clock of CLK without requests
    void bus(int n = 1) { while (n--) do { clock(false); } while (!t.ce); }

    // ---- The other pins ----
    void pins() {
        // DS table 13
        const int half[8] = {9, 10, 8, 11, 5, 6, gen == 2 ? 12 : 4, 7};   // DS2 table 32 for Model 8/[F:8]
        for (int bf = 0; bf < 8; bf++) {
            restart(bf);
            for (int k = 0; k < 4; k++) {        // BRDYC# and FLUSH# in the last clock of RESET; other levels just before and after
                t.reset = 1; t.brdyc_n = 1; t.flush_n = 1; bus(3);
                b.calm = true;
                t.bf = bf; t.brdyc_n = !(k & 1); t.flush_n = !(k & 2); edge();
                t.reset = 0; t.bf = ~bf; t.brdyc_n = k & 1; t.flush_n = (k & 2) != 0; edge();
                t.bf = ~bf; t.brdyc_n = 1; edge(); edge(); edge();
                if (t.ratio != half[bf]) bad("clock ratio", b.mon.n);
                if (t.drive_hi != (k & 1)) bad("drive strength", b.mon.n);
                if (t.float_all != (k >> 1)) bad("Tri-State Test mode", b.mon.n);
                t.reset = 1; edge(); edge();
                if (t.float_all) bad("RESET does not end Tri-State Test mode", b.mon.n);
            }
        }
        restart(6); t.reset = 0; edge(); edge(); edge(); edge();
        t.hold = 1; edge(); edge(); edge();
        if (!t.hlda) bad("HLDA", b.mon.n);
        t.reset = 1; for (int i = 0; i < 8; i++) edge();           // the monitor looks at the levels
        t.hold = 0; edge(); edge(); t.reset = 0; edge(); edge(); edge(); edge();
        auto state = [&] { return t.nmi_q | t.init_q << 1 | t.flush_q << 2 | t.smi_q << 3; };
        auto set = [&](int i, bool on) { if (i == 0) t.nmi = on; if (i == 1) t.init = on; if (i == 2) t.flush_n = !on; if (i == 3) t.smi_n = !on; };
        auto ack = [&](int m) { t.nmi_ack = m & 1; t.init_ack = m >> 1 & 1; t.flush_ack = m >> 2 & 1; t.smi_ack = m >> 3 & 1; tick(); t.nmi_ack = t.init_ack = t.flush_ack = t.smi_ack = 0; };
        if (state()) bad("an interrupt after RESET", b.mon.n);
        for (int i = 0; i < 4; i++) for (int held = 0; held < 2; held++) {
            set(i, true); edge(); if (!held) set(i, false); edge(); edge(); edge();
            if (state() != 1 << i) bad("an edge is not remembered", b.mon.n);
            edge(); edge();
            ack(1 << i); edge(); edge(); edge(); edge();
            if (state()) bad("a level counts twice", b.mon.n);
            set(i, false); edge(); edge(); edge(); edge();
            if (state()) bad("the wrong edge counts", b.mon.n);
        }
        for (int i = 0; i < 4; i++) { set(i, true); edge(); set(i, false); edge(); }       // INIT last but for FLUSH# and SMI#
        edge(); edge(); edge();
        if (state() != 14) bad("INIT must drop NMI only", b.mon.n);
        ack(15);
        set(2, true); set(3, true); edge(); set(1, true); edge(); set(1, false); set(2, false); set(3, false); edge(); edge(); edge(); edge();
        if (state() != 14) bad("INIT must keep FLUSH# and SMI#", b.mon.n);
        for (int m = 0; m < 16; m++) {
            t.intr = m & 1; t.stpclk_n = !(m >> 1 & 1); t.ignne_n = !(m >> 2 & 1); t.a20m_n = !(m >> 3 & 1); edge(); edge(); edge();
            if ((t.intr_q | t.stpclk_q << 1 | t.ignne_q << 2 | t.a20m_q << 3) != m) bad("a level input", b.mon.n);
        }
    }
    void tick() { t.ce = 0; t.clk = 1; t.eval(); t.clk = 0; t.eval(); }
    void edge() { tick(); t.ce = 1; b.sample(); t.clk = 1; t.eval(); t.clk = 0; t.eval(); t.ce = 0; auto br = t.brdyc_n; b.drive(); t.brdyc_n = br; }
};

int main(int ac, char **av) {
    uint64_t seed = ac > 1 ? strtoull(av[1], 0, 10) : 1;
    long clocks = ac > 2 ? atol(av[2]) : 200000;
    Bench x(seed);
    x.gen = ac > 3 ? atoi(av[3]) : 0;
    x.pins();
    const int parts = 32;
    for (int i = 0; i < parts; i++) {
        x.b.calm = true; x.b.masters = 0;
        x.restart(i % 8);
        x.t.reset = 0; x.bus(6);
        x.b.calm = i == 0;
        x.b.slow = 1 + x.below(i % 3 ? 3 : 10);
        x.b.na = i % 4 ? 1 + x.below(3) : 0;
        x.b.masters = i % 5 ? 1 + x.below(30) : 0;
        x.b.ewbe = i % 2 ? 2 + x.below(6) : 0;
        x.b.parity = i % 3 == 1 ? 3 : 0;
        x.idle = 1 + x.below(6);
        x.t.cd = i & 1;
        x.t.ew_off = x.gen == 2 && i % 8 == 3;
        for (long end = x.b.mon.n + clocks / parts; x.b.mon.n < end;) x.clock(true);
        if (i % 4 != 2) x.settle();              // else RESET comes in the middle
        if (wrong || x.b.mon.errors) { printf("in part %d\n", i); break; }
    }
    auto &m = x.b.mon;
    printf("bus unit: %ld requests, %ld inquiries (%ld hits, %ld to a write-back under way), %ld HOLD, %ld BOFF# (%ld cycles stopped), %ld overlapping cycles, %ld turns of the data bus\n",
           x.accepted, x.inquiries, m.hits, x.twice, m.holds, m.boffs, x.b.aborted, m.overlap, m.turns);
    // Each arrow of DS figure 44 has been taken: states IDLE ADDR DATA DATA_NA PIPE_A PIPE_D TRANS
    static const int arrows[][2] = {{0, 0}, {0, 1}, {1, 2}, {2, 0}, {2, 2}, {2, 3}, {3, 0}, {3, 1}, {3, 3}, {3, 4}, {4, 5}, {4, 2}, {4, 6}, {5, 5}, {5, 2}, {5, 3}, {5, 6}, {6, 2}, {6, 3}, {6, 4}};
    long rest = 0;
    for (auto &a : x.moves) for (long k : a) rest += k;
    for (auto &a : arrows) { if (!x.moves[a[0]][a[1]]) { printf("arrow %d to %d of figure 44 was not taken\n", a[0], a[1]); wrong++; } rest -= x.moves[a[0]][a[1]]; }
    printf("%ld other transitions, by BOFF#\n", rest);
    if (x.gen == 2 && !x.looser) { printf("no loose write was seen\n"); wrong++; }
    bool ok = !wrong && !m.errors;
    printf(ok ? "PASS\n" : "FAIL\n");
    return !ok;
}
