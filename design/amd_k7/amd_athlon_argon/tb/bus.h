// The other side of the bus, written from EV6 chapter 4, DS chapters 2 and 4 and NB chapter 5, not from k7_biu.sv: a system
// controller with memory and a second processor that has a MOESI cache. It checks each packet, each state and all data.
#pragma once
#include <array>
#include <functional>

struct Sys {
    enum { I, S, E, O, M };
    typedef std::array<unsigned char, 64> Line;
    Vtb_l1 &t; Mem &mem, &ref; std::mt19937 rng;
    // How this system behaves
    bool other = false, slow = false, gaps = false, share = false, flips = false, discon = false, own = false, wt = false;        // wt: without the L2, L1 has WT and WP lines as S or O only
    int r2 = 10;                                        // twice the ratio of core clock and SYSCLK
    int wrong = 0;                                      // bit 0: one wrong bit in each line, bit 1: two
    std::function<const char *(u32)> emptied;
    std::string error;
    Sys(Vtb_l1 &t, Mem &mem, Mem &ref, u32 seed) : t(t), mem(mem), ref(ref), rng(seed * 7919u + 13) {}
    void fail(const char *f, ...) {
        if (!error.empty()) return;
        char b[300]; va_list v; va_start(v, f); vsnprintf(b, sizeof b, f, v); va_end(v); error = b;
    }
    unsigned r(unsigned n) { return rng() % n; }

    // ---- Time: 16 units are a core clock, 4 * r2 a transfer ----
    u64 now = 0, next_edge = 0;                         // next_edge: of SYSCLK
    struct Ev { int kind; u32 a; u64 d; unsigned c; };  // 0: address channel, 1 to 4: a group of the data channel
    std::multimap<u64, Ev> wire;                        // towards the processor
    int skew[5] = {0, 0, 0, 0, 0}, flight = 20;
    bool log = false;                                   // each event, on stderr
    #define LOG(...) { if (log) { fprintf(stderr, "%llu n%d con%d: ", now / 16, n, con); fprintf(stderr, __VA_ARGS__); fputc('\n', stderr); } }
    void clock() {                                      // after the rising edge of the core clock
        u64 end = now + 16;
        unsigned todo = 0;                              // events that the circuit has not seen; one of a kind at a time
        listen();
        while (true) {
            u64 a = next_edge, b = wire.empty() ? ~0ull : wire.begin()->first;
            if (a > end && b > end) break;
            if (a <= b) {
                now = std::max(now, a); next_edge += 4 * r2;
                bool rdy = t.procrdy;
                t.sysclk = !t.sysclk;
                if (t.sysclk) { t.eval(); todo = 0; sysclk(rdy); }      // the flip-flops have the old values
                tick();
            } else {
                Ev e = wire.begin()->second; wire.erase(wire.begin());
                if (todo >> e.kind & 1) { t.eval(); todo = 0; }
                todo |= 1u << e.kind;
                if (!e.kind) {
                    t.saddin_n = ~e.a & 0x1fff; t.sfillval_n = !(e.a >> 13 & 1); t.sdatainval_n = !(e.a >> 14 & 1); t.sdataoutval_n = !(e.a >> 15 & 1);
                    t.saddinclk_n = !t.saddinclk_n;
                } else {
                    int g = e.kind - 1;
                    u64 m = 0xffffull << 16 * g;
                    t.sdata_in_n = (t.sdata_in_n & ~m) | (~(u64)e.a << 16 * g & m);
                    t.scheck_in_n = (t.scheck_in_n & ~(3u << 2 * g)) | (~e.c << 2 * g & 3u << 2 * g);
                    t.sdatainclk_n ^= 1u << g;
                    if (e.d && t.sdata_oe) fail("both sides drive SDATA");
                }
            }
        }
        now = end;
    }

    // ---- CONNECT, CLKFWDRST (DS figure 6, NB table 7) ----
    enum Con { RESET, W_RDY, FWD_LOW, FWD_HIGH, SIP, W_READY, RUN3, CONNECT, DIS_REQ, DIS_PEND, DIS, RE_PEND, PRB1, RUN3P } con = RESET;
    int cn = 0; bool clocks = false, was_wake = false;
    unsigned sip = 0x5a5a5a5; int quiet_for = 0, conns = 0, by_cpu = 0, probes_re = 0, cancels = 0, specials = 0;
    void go(Con c) { con = c; cn = 0; LOG("connection") }
    void sysclk(bool rdy) {                             // new values after a rising edge; what PROCRDY was
        cn++;
        switch (con) {
            case RESET: t.connect = 1; t.clkfwdrst = 1; if (cn > 2) { t.connect = 0; if (t.rst_n && cn > 4) go(W_RDY); } break;
            case W_RDY: if (!rdy && !r(3)) { t.clkfwdrst = 0; go(FWD_LOW); } break;
            case FWD_LOW: if (!r(3)) {
                t.clkfwdrst = 1;
                if (r(2)) { t.connect = 1; go(SIP); } else go(FWD_HIGH);
            } break;
            case FWD_HIGH: if (!r(3)) { t.connect = 1; go(SIP); } break;
            case SIP: if (cn <= 27) t.connect = sip >> (cn - 1) & 1; else { t.connect = 1; go(W_READY); } break;
            case W_READY: if (rdy && cn > 1 && !r(2)) { t.clkfwdrst = 0; go(RUN3); } break;
            case RUN3: case RUN3P: if (cn == 3) { start(); go(con == RUN3P ? DIS_REQ : CONNECT); quiet_for = 0; conns++; } break;
            case CONNECT: case DIS_REQ:
                quiet_for = busy() || !out.empty() ? 0 : quiet_for + 1;
                if (con == CONNECT && discon && !r(60)) go(DIS_REQ);
                else if (con == DIS_REQ && quiet_for >= 8) { t.connect = 0; go(DIS_PEND); }
                break;
            case DIS_PEND: if (!rdy) { t.clkfwdrst = 1; go(DIS); } break;
            case DIS: {
                if (cn == 1) { clocks = false; wire.clear(); idle_pins(); }
                bool want = !flush.empty() || !ops.empty() || (other && r(20) == 0);
                if (rdy) { t.connect = 1; go(RE_PEND); }
                else if (want && cn > 2) { t.connect = 1; go(PRB1); }
                break;
            }
            case RE_PEND: t.clkfwdrst = 0; by_cpu++; was_wake = true; go(RUN3); break;
            case PRB1: if (rdy) { t.clkfwdrst = 0; probes_re++; was_wake = true; go(RUN3P); } break;
        }
    }
    void idle_pins() {
        t.saddin_n = 0x1fff; t.saddinclk_n = 1; t.sdatainclk_n = 15; t.sfillval_n = t.sdatainval_n = t.sdataoutval_n = 1;
        t.sdata_in_n = ~0ull; t.scheck_in_n = 255;
    }
    int phase = 0;
    void start() {
        clocks = true; n = 0; rn = 0; locked = false; packet.clear(); iv.clear(); ov.clear(); fv.clear(); dout.clear(); expect.clear(); words.clear(); not_before.clear();
        last_iv = last_ov = -1; wend[0] = wend[1] = -100; oldclk = t.saddoutclk_n;
        no_data_before = 2;                             // four SYSCLK after CLKFWDRST has fallen
        phase = r(2);                                   // the first packet begins with an even or an odd transfer
        if (phase) packet.push_back(0);
    }

    // ---- From the processor ----
    struct Word { u64 when; int n; u32 a; bool oe; u64 d; unsigned c; };
    std::deque<Word> words;
    int rn = 0; bool oldclk = true, locked = false;
    unsigned oldd = 15;
    void listen() {
        if (clocks && t.saddoutclk_n != oldclk) {
            oldclk = t.saddoutclk_n;
            if ((t.sdataoutclk_n == 0) != (oldclk == 0) || (t.sdataoutclk_n != 0 && t.sdataoutclk_n != 15)) fail("the clocks of the data do not run with the address clock");
            words.push_back({now + flight, rn++, ~t.saddout_n & 0x1fffu, (bool)t.sdata_oe, ~(u64)t.sdata_out_n, ~t.scheck_out_n & 255u});
        }
    }
    u32 pk[4]; int pi = 0;
    static unsigned bits(u32 w, int hi, int lo) { return w >> (lo - 2) & ((1u << (hi - lo + 1)) - 1); }     // by pin number
    struct Cmd { unsigned op, id, mask; u64 pa; u64 line; int when; bool cancelled = false, released = false; };
    std::vector<Cmd> pend;                              // commands that wait, oldest first
    int un_acked = 0, acks = 0, commands = 0;
    struct Probe { unsigned type; u64 line; };
    std::deque<Probe> asked;
    static u64 ecc_row(int k) {
        static const char *row[8] = {
            "0111010011010010011101001101001010001011001011011000101100101101", "1110101010101000111010101010100011101010101010001110101010101000",
            "1001100101100101100110010110010110011001011001011001100101100101", "1100011100011100110001110001110011000111000111001100011100011100",
            "0011111100000011001111110000001100111111000000110011111100000011", "0000000011111111000000001111111100000000111111110000000011111111",
            "1111111100000000000000001111111111111111000000000000000011111111", "1111111100000000000000001111111100000000111111111111111100000000"};
        static u64 v[8]; static bool have = false;
        if (!have) { for (int k = 0; k < 8; k++) for (int i = 0; i < 64; i++) if (row[k][i] == '1') v[k] |= 1ull << i; have = true; }
        return v[k];
    }
    static unsigned ecc(u64 d) { unsigned c = 0; for (int k = 0; k < 8; k++) c |= __builtin_parityll(d & ecc_row(k)) << k; return c; }

    void hear() {                                       // one transfer
        Word w = words.front(); words.pop_front();
        auto e = expect.find(w.n);
        if (e != expect.end()) {
            Beat b = e->second; expect.erase(e);
            if (!w.oe) fail("no data in transfer %d", w.n);
            if (b.check && ecc(w.d) != w.c) fail("wrong check bits");
            memcpy(b.j->d.data() + 8 * b.q, &w.d, 8);
            if (b.last) b.j->done();
        } else if (w.oe) fail("data that nobody has asked for in transfer %d", w.n);
        if (!locked) { if (!w.a) return; locked = true; pi = 0; }
        pk[pi++] = w.a;
        if (pi < 4) return;
        pi = 0;
        unsigned op = bits(pk[0], 13, 9), m1 = pk[0] >> 12, m2 = pk[2] >> 12;
        if (op == 1) return response();
        if (m2 || bits(pk[2], 5, 5)) fail("M2 or CH");
        if (!(pk[3] >> 12)) fail("RV is 0");
        if (m1) answer(true, 0, false, false, 0, false, 0);
        if (op == 2) return;
        Cmd c; c.op = op; c.id = bits(pk[2], 4, 2); c.mask = bits(pk[2], 13, 6);
        c.pa = (u64)bits(pk[0], 8, 2) << 28 | (u64)(pk[1] >> 7) << 22 | (u64)(pk[1] & 127) << 6 | (u64)bits(pk[3], 13, 5) << 13 | (u64)bits(pk[3], 4, 2) << 3;
        c.line = (c.pa & 0x3ffffffffull) >> 6;
        c.when = n + 2 + (slow ? r(r(8) ? 40 : 300) : 6);
        commands++;
        LOG("command %02x id %d mask %02x pa %llx", op, c.id, c.mask, c.pa)
        if (++un_acked > 4) fail("more than four commands without an acknowledge");
        if (op == 13 && c.pa == 0x1f8000000ull) { specials++; }
        bool read = op == 16 || op == 17 || op == 18 || op == 29 || (op >= 8 && op <= 10), write = op == 4 || (op >= 12 && op <= 14);
        if (!read && !write) fail("command %02x", op);
        for (auto &o : pend) {
            bool oread = !(o.op == 4 || (o.op >= 12 && o.op <= 14));
            if (o.id == c.id && (read ? oread : o.op == 4 ? op == 4 : !oread && op != 4)) fail("ID %d is in use (command %02x)", c.id, op);
            if (read && op >= 16 && !o.released && o.line == c.line && o.op >= 4 && (o.op == 4 || o.op >= 16)) fail("command %02x for line %llx while %02x is not answered", op, c.line, o.op);
        }
        if (op >= 16) {
            int k = K(c.line);
            // E: a probe with next state E came after the store had asked
            if (op == 29 && k == M) fail("asks for the right to write %llx, which it has", c.line);
            if (op != 29 && (k == M || k == O)) fail("asks for line %llx, which it has", c.line);
            if (c.pa >> 34) fail("block command with PA[34]");
        }
        if (op == 4 && !dev.count(c.line) && K(c.line) != M && K(c.line) != O && K(c.line) != E) fail("victim %llx in state %d", c.line, K(c.line));
        if (op >= 8 && op <= 10 && c.pa >> 34) fail("masked read of memory");
        pend.push_back(c);
        if (op == 10 && c.mask == 255) dev.insert(c.line);
        if (op >= 16 || op == 4) recent.push_back(c.line); if (recent.size() > 12) recent.erase(recent.begin());
    }
    void response() {
        if (pk[0] >> 12) fail("M1 in a response");
        answer(false, bits(pk[0], 8, 7), bits(pk[0], 6, 6), bits(pk[0], 5, 5), bits(pk[0], 4, 2), bits(pk[1], 5, 5), bits(pk[1], 4, 2));
    }

    // ---- States ----
    std::unordered_map<u64, int> k1;                    // what the system knows of the processor under test
    std::set<u64> wp;                                   // lines with stores of type WP
    std::set<u64> stale;                                // of these the ones that the processor holds with old contents
    bool undefined = false;
    std::set<u64> dev;                                  // lines that a device gave: they may be cached, but nobody else has them
    int K(u64 l) { auto i = k1.find(l); return i == k1.end() ? I : i->second; }
    struct Copy { int st; Line d; };
    std::unordered_map<u64, Copy> p2;
    int P(u64 l) { auto i = p2.find(l); return i == p2.end() ? I : i->second.st; }
    std::set<u64> locked_;                              // a transaction is under way
    std::map<u64, int> not_before;                      // the first transfer of a probe may come from here on
    Line load(u64 l) { Line d; memcpy(d.data(), mem.at(l << 6), 64); return d; }
    void save(u64 l, const Line &d) { memcpy(mem.at(l << 6), d.data(), 64); }
    void check(u64 l, const Line &d, const char *what) {
        if (!past.count(l) && memcmp(d.data(), ref.at(l << 6), 64)) for (int i = 0; i < 64; i++) if (d[i] != *ref.at(l << 6 | i)) {
            fail("%s: byte %llx is %02x, not %02x", what, l << 6 | i, d[i], *ref.at(l << 6 | i)); break; }
    }
    std::unordered_set<u64> past;                       // lines with stores past the caches: `ref` can have them earlier than memory
    void give_up2(u64 l) { auto i = p2.find(l); if (i == p2.end()) return; if (i->second.st >= O) save(l, i->second.d); p2.erase(i); }

    // ---- To the processor ----
    int n = 0;                                          // number of the next transfer
    std::deque<u32> packet;
    std::map<int, bool> iv, ov, fv;
    struct D { u64 d; unsigned c; };
    std::map<int, D> dout;
    struct Job { Line d; std::function<void()> done; };
    struct Beat { std::shared_ptr<Job> j; int q; bool last, check; };
    std::map<int, Beat> expect;
    int last_iv = -1, last_ov = -1, wend[2] = {-100, -100}, no_data_before = 0;     // wend: last transfer of data in, out
    std::vector<int> pattern(int at, bool in) {         // when the valid signal is there
        std::vector<int> v;
        for (int i = 0; i < 8; i++) { if (gaps && i && (!in || !(i & 1)) && !r(4)) at += (in ? 1 : 1) * (1 + r(5)); v.push_back(at++); }
        return v;
    }
    // Is the data bus free for a command in transfer `at`? Two transfers between the directions
    bool room(int at, bool in, const std::vector<int> &v) {
        if (at < no_data_before || at <= (in ? last_iv : last_ov)) return false;
        int a = v[0] + (in ? 4 : 22), b = v[7] + (in ? 4 : 22);
        for (auto &d : dout) if (in ? d.first >= a && d.first <= b : d.first >= a - 3 && d.first <= b + 3) return false;
        for (auto &e : expect) if (in ? e.first >= a - 3 && e.first <= b + 3 : e.first >= a && e.first <= b) return false;
        return true;
    }
    u32 data1(unsigned op, bool rvb, bool rpb, unsigned id) { if (op || rvb || rpb) LOG("  sysdc %02x rvb %d rpb %d id %d", op, rvb, rpb, id) bool a = acks > 0 && !r(2); if (a) { acks--; un_acked--; } return op << 7 | rvb << 6 | rpb << 5 | (unsigned)a << 4 | id; }
    void order(u32 a, const Probe *p) {                 // a data command, alone or in a probe
        if (!p) { packet.push_back(a); packet.push_back(r(4096)); return; }
        u64 l = p->line << 6;
        packet.push_back(1u << 12 | p->type << 7 | (l >> 28 & 127));
        packet.push_back((l >> 22 & 63) << 7 | (l >> 6 & 127));
        packet.push_back(a);
        packet.push_back((l >> 13 & 511) << 3 | r(8));
    }
    // Eight quadwords. `x` is the first octaword; double: each comes twice. Returns the transfer of the second one
    int send(int at, const std::vector<int> &v, const Line &d, unsigned x, bool twice, unsigned half, bool good, bool checked) {
        int one = checked && (wrong || (flips && !r(3))) ? r(8) : -1;
        for (int i = 0; i < 8; i++) {
            unsigned q = twice ? half << 2 | (x ^ i >> 1) : 2 * x ^ i;
            D w; memcpy(&w.d, d.data() + 8 * q, 8); w.c = checked ? ecc(w.d) : r(256);
            if (i == one) { int b = r(72); if (b < 64) w.d ^= 1ull << b; else w.c ^= 1u << (b - 64); if (wrong & 2) w.d ^= b == 5 ? 1ull << 6 : 1ull << 5; }
            iv[v[i]] = true; dout[v[i] + 4] = w;
        }
        int d0 = v[0] + 4, d1 = v[1] + 4, w = r(3);
        fv[d0] = good && w != 0; fv[d1] = good && w != 1;
        last_iv = v[7]; wend[0] = v[7] + 4;
        return d1;
    }
    void fetch(int at, const std::vector<int> &v, unsigned x, bool checked, std::function<void(Line &)> f) {
        auto j = std::make_shared<Job>();
        Job *p = j.get(); j->done = [p, f] { f(p->d); };
        for (int i = 0; i < 8; i++) { ov[v[i]] = true; expect[v[i] + 22] = {j, (int)(2 * x ^ i), i == 7, checked}; }
        last_ov = v[7]; wend[1] = v[7] + 22;
    }

    // ---- The second processor ----
    struct Op {
        unsigned type; u64 line; bool write, dma; int id = -1; bool vs = false, wait = false, asked = false; std::function<void(Copy &)> f;
    };
    std::vector<std::shared_ptr<Op>> ops, out;          // to be asked; asked, in order of the probes
    std::vector<std::shared_ptr<Op>> move;              // data have to be fetched
    struct Rel { unsigned id; bool v, p; u64 line = ~0ull; bool early = false; unsigned op = 0; };   // early: the data are still on their way       // the line may be asked for afterwards
    std::vector<Rel> rel;                               // buffers to be released
    std::vector<u64> recent, flush;                     // flush: at the end
    int racing[6] = {0, 0, 0, 0, 0, 0};                 // VS, MS, victim not sent, given back, cancelled, all states
    bool busy2(u64 l) { return locked_.count(l); }
    // Reads or writes a line; false: later
    bool access2(u64 l, bool write, std::function<void(Copy &)> f, int kind = -1) {
        if (busy2(l)) return false;
        int s = P(l);
        if (s != I && (!write || s == M || s == E)) { Copy &c = p2[l]; if (write) c.st = M; if (f) f(c); return true; }
        auto o = std::make_shared<Op>(); o->line = l; o->write = write; o->dma = false; o->f = f;
        static const unsigned reads[] = {0x16, 0x0a, 0x13, 0x0c, 0x15, 0x0d, 0x0e, 0x1e}, writes[] = {0x15, 0x0d, 0x1d};
        o->type = write ? writes[r(3)] : reads[kind >= 0 ? kind : r(8)];
        locked_.insert(l); ops.push_back(o);
        return true;
    }
    void dma(u64 l) {                                   // of a device: reads, writes back, or writes a whole line
        if (busy2(l) || P(l) != I) return;
        auto o = std::make_shared<Op>(); o->line = l; o->write = false; o->dma = true;
        static const unsigned t[] = {0x10, 0x11, 0x05, 0x00, 0x08, 0x12};
        o->type = t[r(6)]; locked_.insert(l); ops.push_back(o);
    }
    void answer(bool miss, unsigned status, bool dm, bool vs, unsigned vdb, bool ms, unsigned maf) {
        if (out.empty()) return fail("an answer without a probe");
        auto o = out.front(); out.erase(out.begin());
        u64 l = o->line; int k = K(l);
        LOG("answer for %llx: miss %d status %d dm %d vs %d vdb %d ms %d maf %d, known %d", l << 6, miss, status, dm, vs, vdb, ms, maf, k)
        unsigned want = o->type >> 3, next = o->type & 7;
        static const int by[4] = {E, S, M, O};
        int s = miss ? I : by[status];
        const Cmd *vic = nullptr, *up = nullptr;
        for (auto &c : pend) if (c.line == l) { if (c.op == 4) vic = &c; if (c.op == 29) up = &c; }
        // Is this possible?
        if (miss && (k == M || k == O)) fail("probe of %llx misses, but it was in state %d", l, k);
        if (!miss && !(k == I && dev.count(l)) && (k == I || (k == S && s != S) || (k == O && s != O) || (k == M && s != M && !(s == O && wt)) || (k == E && s != E && s != M && !(s == S && wt)))) fail("probe of %llx finds state %d, not %d", l, s, k);
        if (vs != (vic != nullptr)) fail("VS is %d for line %llx", vs, l);
        if (!miss && ms != (up != nullptr)) fail("MS is %d for line %llx", ms, l);
        if (!error.empty()) return;
        if (ms && maf != up->id) fail("MAF %d instead of %d", maf, up->id);
        bool dirty = s == M || s == O;
        if (dm != (!miss && (want == 1 || want == 3 || (want == 2 && dirty)))) fail("DM is %d: probe %02x, state %d", dm, o->type, s);
        if (dm && stale.count(l)) undefined = true;
        if (ms) racing[1]++;
        o->vs = vs; o->id = vdb;
        if (vs) {                                       // the line is in the buffer only
            racing[0]++;
            if (vdb != vic->id) fail("VDB %d instead of %d", vdb, vic->id);
            if (want || next == 5) k1[l] = I;           // else it stays there and is still to be fetched
        } else switch (next) {
            case 0: if (!miss) k1[l] = s; break;
            case 1: if (!miss) k1[l] = E; break;
            case 2: if (!miss) k1[l] = S; break;
            case 3: if (!miss) k1[l] = s == M ? I : S; break;
            case 4: if (!miss) k1[l] = O; break;
            case 5: k1[l] = I; break;
            case 6: if (!miss) k1[l] = dirty ? O : S; break;
        }
        if (miss) k1[l] = I;
        // The copy for the second processor
        int left = K(l);
        int st = o->write ? M : left == I ? (dirty && !vs ? M : E) : (left == S && dirty && next == 3) ? O : S;
        if (o->dma) st = I;
        auto fin = [this, o, l, st, dirty, vs, next](const Line &d, bool newer) {
            // newer: `d` is not in memory
            if (newer && (vs || ((st == I || st == S || st == E) && next != 0))) save(l, d);
            if (o->type == 5) { Line x; memcpy(x.data(), ref.at(l << 6), 64); save(l, x); }
            bool held = false;                          // no other probe before the buffer is released
            if (vs) {                                   // the system does not need the victim any more
                for (size_t i = 0; i < pend.size(); i++) if (pend[i].op == 4 && pend[i].line == l) { acked(pend[i]); held = true; rel.push_back({pend[i].id, true, false, l}); pend.erase(pend.begin() + i); break; }
            }
            if (!held) locked_.erase(l);
            if (st != I) { Copy c; c.st = P(l) == O && st == S ? O : st; c.d = d; p2[l] = c; if (o->f) o->f(p2[l]); }
        };
        if (dm) {
            bool same = !(next == 0 || next == 1) || vs;        // else the processor may go on writing
            o->f = [this, o, fin, l, dirty, same, f = o->f](Copy &c) { o->f = f; if (same) check(l, c.d, "data of a probe"); fin(c.d, dirty); };
            move.push_back(o);
        } else if (vs && !want && next != 5) {          // no data were wanted: the victim is still coming
            locked_.erase(l);
        } else {
            if (P(l) != I) { Line d = p2[l].d; fin(d, false); } else { Line d = load(l); fin(d, false); }
        }
    }

    // ---- What goes out next ----
    bool busy() { return !pend.empty() || !ops.empty() || !out.empty() || !move.empty() || !rel.empty() || !expect.empty() || !dout.empty() || acks || !ack_at.empty(); }
    int limit = 8;
    int errors = 0;
    bool ones(u64 l) { if (P(l) != I) return false; for (int i = 0; i < 64; i++) if (*mem.at(l << 6 | i) != 0xff) return false; return true; }
    bool serve(size_t i, int at, const Probe *p) {      // answers pend[i] with a data command in transfer `at`
        Cmd c = pend[i];
        for (size_t j = 0; j < i; j++) {                // in order: one line; all masked commands
            if (pend[j].line == c.line) return false;
            if (pend[j].op >= 8 && pend[j].op <= 14 && c.op >= 8 && c.op <= 14) return false;
        }
        if (c.when > at || (locked_.count(c.line))) return false;
        bool in = c.op >= 8 && c.op != 12 && c.op != 13 && c.op != 14, memory = c.op >= 16 || c.op == 4 || c.pa >> 34;
        auto v = pattern(at, in);
        unsigned x = r(4);
        if (c.op == 29) {                               // the right to write
            int k = K(c.line), s = P(c.line);
            bool data = false, good = false;
            u64 line = 0;
            if (k != I) { good = r(8) != 0; data = good && !r(8); }
            else data = r(2);
            if (data && !room(at, true, v)) return false;
            if (good || data) {
                Line d = s >= O ? p2[c.line].d : k == O ? Line() : load(c.line);
                if (k == O) data = false;               // only the processor has the newest data
                if (data) { racing[3] += k == I; int d1 = send(at, v, d, x, false, 0, true, true); order(data1(0x14 | x, 0, 0, c.id), p); not_before[c.line] = d1 - 3; line = c.line; }
                else { order(data1(4, 0, 0, c.id), p); not_before[c.line] = at + 2; line = c.line; }
                p2.erase(c.line); k1[c.line] = M;
            } else order(data1(5, 0, 0, c.id), p);
            acked(c); pend.erase(pend.begin() + i);
            if (line) hot(line);
            return true;
        }
        if (!room(at, in, v)) return false;
        if (!in) {
            unsigned id = c.op == 4 ? c.id : 8 | c.id;
            bool later = !r(4), early = later && r(2);  // the buffer is released by itself, perhaps before its data are here
            order(data1(8 | x, !later, 0, id), p);
            acked(c);
            locked_.insert(c.line);
            if (c.op == 4) k1[c.line] = I;
            fetch(at, v, x, c.op == 4, [this, c, later, early, id](Line &d) {
                if (early) {
                    auto e = std::find_if(rel.begin(), rel.end(), [&](const Rel &x) { return x.early && x.id == id; });
                    if (e != rel.end()) e->early = false; else locked_.erase(c.line);
                } else if (later) rel.push_back({id, true, false, c.line}); else locked_.erase(c.line);
                for (size_t j = 0; j < pend.size(); j++) if (pend[j].op == c.op && pend[j].id == c.id) { pend.erase(pend.begin() + j); break; }
                if (c.op == 4) { check(c.line, d, "victim"); save(c.line, d); return; }
                if (c.pa == 0x1f8000000ull) { u32 y; memcpy(&y, d.data(), 4); if (c.op != 13 || c.mask != 1) fail("a special cycle with op %d mask %x", c.op, c.mask); special(y); return; }
                // Also for devices: fixed MTRRs can send reads to memory and writes to devices, which are one array here
                give_up2(c.line);
                // A store to WP memory leaves the line as it is in the caches (OPT table 12). If it is there in state O, it will
                // overwrite this store; if it is clean, a probe for its data gets the old ones. Neither has a defined result.
                // UC and CD stores have removed the line before
                if (wp.count(c.line) && K(c.line) != I) { stale.insert(c.line); if (K(c.line) == O || K(c.line) == M) undefined = true; }
                for (int q = 0; q < 8; q++) for (int b = 0; b < 8; b++) {
                    int a = 8 * q + b; bool w;
                    if (c.op == 14) w = c.mask >> q & 1;
                    else if (c.op == 13) w = (c.pa >> 5 & 1) == (unsigned)q >> 2 && c.mask >> (a / 4 & 7) & 1;
                    else w = (c.pa >> 3 & 7) == (unsigned)q && c.mask >> b & 1;
                    if (w) *mem.at(c.line << 6 | a) = d[a];
                }
            });
            if (early) { rel.push_back({id, true, false, c.line}); rel.back().early = true; rel.back().op = c.op; }
            // The command stays in `pend` until its data are here
            pend[i].when = 1 << 30; pend[i].released = !later;
            return true;
        }
        bool good = !gaps || r(6) != 0;                 // SFILLVAL
        if (!memory) {
            bool twice = c.op != 10;
            Line d = load(c.line);
            if (twice) x = c.pa >> 3 & 3;
            bool error = good && !is_port(c.pa) && ones(c.line) && r(2);
            if (!good || error || is_port(c.pa)) for (auto &b : d) b = r(256);
            if (good && is_port(c.pa)) for (int a = 0; a < 64; a++) {
                int q = a / 8;
                bool w = c.op == 10 ? c.mask >> q & 1 : c.op == 9 ? (c.pa >> 5 & 1) == (unsigned)q >> 2 && c.mask >> (a / 4 & 7) & 1
                                    : (c.pa >> 3 & 7) == (unsigned)q && c.mask >> (a & 7) & 1;
                if (w && c.pa >> 6 == SPECIAL >> 6) { u64 v = port_read(SPECIAL, 1); memcpy(d.data(), &v, 8); break; }
                if (w) d[a] = port_byte((c.line << 6 | a) & 0xffffffffull);
            }
            errors += error;
            send(at, v, d, x, twice, c.pa >> 5 & 1, good, false);
            order(data1(error ? 1 : 0x10 | x, 0, 0, c.id), p);
        } else if (good && ones(c.line) && r(2)) {              // ReadDataError: the processor has to make ones of any data
            Line d; for (auto &b : d) b = r(256);
            int d1 = send(at, v, d, x, false, 0, true, false);
            order(data1(1, 0, 0, c.id), p);
            stale.erase(c.line); k1[c.line] = c.op == 17 ? M : E; not_before[c.line] = d1 - 3; errors++;
        } else {
            int s = P(c.line), st;
            Line d = s != I ? p2[c.line].d : load(c.line);
            if (!good) { for (auto &b : d) b = r(256); st = r(4) + 1; racing[4]++; }
            else {
                bool newer = s >= O;
                if (c.op == 17) {
                    st = r(4) ? M : E;
                    if (newer && r(8) == 0) { st = O; p2[c.line].st = S; }
                    else if (!newer && r(12) == 0) { st = S; if (s) p2[c.line].st = S; }
                    else { if (newer && st == E) save(c.line, d); p2.erase(c.line); }
                } else if (s == I) st = share && r(2) ? S : E;
                else if (newer) switch (r(4)) {
                    case 0: st = M; p2.erase(c.line); break;                            // it moves
                    case 1: st = O; p2[c.line].st = S; break;
                    default: st = S; p2[c.line].st = O;
                } else { st = r(4) ? S : E; if (st == S) p2[c.line].st = S; else p2.erase(c.line); }
                stale.erase(c.line); k1[c.line] = st; racing[5] |= 1 << st;
            }
            int d1 = send(at, v, d, x, false, 0, good, true);
            static const unsigned code[] = {0, 0x18, 0x10, 0x1c, 0x14};
            order(data1(code[st] | x, 0, 0, c.id), p);
            if (good) { not_before[c.line] = d1 - 3; hot(c.line); }
        }
        if (!good) { pend[i].when = v[7] + 1 + r(20); pend[i].cancelled = true; return true; }
        acked(c); pend.erase(pend.begin() + i);
        return true;
    }
    void acked(Cmd &c) { (void)c; ack_at.push_back(n + (slow ? r(60) : 0)); }
    std::vector<int> ack_at;
    // The processor itself asks for these, tb_l1.sv prints them; Connect belongs to the bus
    void special(u32 y) {
        if (const char *e = emptied(y)) return fail("%s", e);
        if (y == 0x00020002) for (auto &k : k1) if (k.second == M || k.second == O) k.second = E;    // INVD tells nobody: each line is there or not
        for (u32 z : {0u, 1u, 0x00010002u, 0x00020002u, 0x00120002u}) if (y == z) return;
        if (y != 0x00040002) return fail("special cycle %08x", y);
        // Only as an answer to CONNECT low, or after a reconnection by the processor
        if (con == DIS_PEND) { t.connect = 1; cancels++; go(CONNECT); quiet_for = 0; }
        else if (!was_wake) fail("a Connect special cycle without a reason");
        else if (con == DIS_REQ) go(CONNECT);
        was_wake = false;
    }
    bool some(int at, const Probe *p) {                 // a data command for transfer `at`
        int first = r(3);
        for (int k = 0; k < 3; k++) switch ((first + k) % 3) {
            case 0: if (!pend.empty()) { size_t a = r(pend.size()); for (size_t i = 0; i < pend.size(); i++) if (serve((a + i) % pend.size(), at, p)) return true; } break;
            case 1: if (!move.empty()) {
                auto o = move[r(move.size())];
                auto v = pattern(at, false);
                if (!room(at, false, v)) break;
                unsigned x = r(4);
                order(data1(8 | x, 0, 1, o->id), p);
                move.erase(std::find(move.begin(), move.end(), o));
                fetch(at, v, x, true, [o](Line &d) { Copy c; c.d = d; c.st = 0; auto f = o->f; f(c); });
                return true;
            } break;
            default: if (!rel.empty() && (!slow || !r(4))) { Rel x = rel.front(); rel.erase(rel.begin());
                if (!x.early) locked_.erase(x.line);
                else for (auto &c : pend) if (c.op == x.op && c.id == (x.id & 7)) c.released = true;
                order(data1(7, x.v, x.p, x.id), p); return true; }
        }
        return false;
    }
    void tick() {                                       // one transfer
        if (!clocks) return;
        while (!words.empty() && words.front().when <= now) hear();
        for (size_t i = 0; i < ack_at.size(); i++) if (ack_at[i] <= n) { acks++; ack_at.erase(ack_at.begin() + i); break; }
        if (packet.empty() && (n & 1) == phase) {
            bool may = con == CONNECT || con == DIS_REQ || con == DIS_PEND;
            if (may) {
                if (!flush.empty() && ops.empty()) {
                    u64 l = flush.back(); flush.pop_back();
                    if (busy2(l)) flush.insert(flush.begin(), l);
                    else { give_up2(l); auto o = std::make_shared<Op>(); o->line = l; o->type = 0x15; o->write = false; o->dma = true; locked_.insert(l); ops.push_back(o); }
                }
                else if (!ending && con == CONNECT) { if (litmus == 3) adds(); else if (litmus) in_order(); else if (other && !recent.empty() && !r(slow ? 12 : 30)) act(); }
                bool sent = false;
                if (con != DIS_PEND && !ops.empty() && (int)out.size() < limit) {
                    auto o = ops.front(); auto nb = not_before.find(o->line);
                    if (nb == not_before.end() || nb->second <= n) {
                        // A fill can go in the same packet, but not before it
                        Probe p{o->type, o->line};
                        LOG("  probe %02x of %llx", o->type, o->line << 6)
                        ops.erase(ops.begin()); out.push_back(o); sent = true;
                        if (!(r(2) && some(n + 2, &p))) order(data1(0, 0, 0, 0), &p);
                    }
                }
                if (!sent && !some(n, nullptr) && acks) { u32 a = data1(0, 0, 0, 0); if (a) order(a, nullptr); }
            }
            if (packet.empty()) { packet.push_back(0); packet.push_back(0); }
        }
        u32 a = packet.front(); packet.pop_front();
        auto get = [&](std::map<int, bool> &m) { auto i = m.find(n); bool x = i == m.end() ? !gaps : i->second; if (i != m.end()) m.erase(i); return x; };
        if (get(fv)) a |= 1u << 13;
        if (get(iv)) a |= 1u << 14;
        if (get(ov)) a |= 1u << 15;
        u64 at = now + flight + 2 * r2;                 // the edge lies in the middle
        wire.insert({at + skew[0], {0, a, 0, 0}});
        D d{((u64)rng() << 32) | rng(), rng() & 255u};
        auto i = dout.find(n); bool mine = i != dout.end();
        if (mine) { d = i->second; dout.erase(i); }
        for (int g = 0; g < 4; g++) wire.insert({at + skew[g + 1], {g + 1, (u32)(d.d >> 16 * g & 0xffff), mine, d.c >> 2 * g & 3}});
        n++;
    }
    bool ending = false;
    int writes2 = 0;
    // 3: adds 1 to the words at X and at Y again and again, and counts that at COUNT; until port 9Ch is written
    static const u64 COUNT = 0x2f000;
    void adds() {
        if (under_way || pause-- > 0 || (enough && !turn3)) return;
        u64 a = turn3 == 0 ? lx : turn3 == 1 ? ly : COUNT;
        under_way = true;
        if (!access2(a >> 6, true, [this, a](Copy &c) {
            u32 v = 0; memcpy(&v, &c.d[a & 63], turn3 == 2 ? 4 : 2); v++; int n = turn3 == 2 ? 4 : 2;
            memcpy(&c.d[a & 63], &v, n); memcpy(ref.at(a), &v, n);
            turn3 = (turn3 + 1) % 3; under_way = false; pause = r(4) ? 0 : r(100);
        })) under_way = false;
    }
    int turn3 = 0; bool enough = false;
    // Order of memory: 1: writes X = k, then Y = k, for ever; 2: reads Y, then X, and X must not be older
    int litmus = 0; u64 lx = 0, ly = 0; u32 lk = 0, got_y = 0; bool step_ = false, under_way = false; int pause = 0;
    void in_order() {
        if (under_way || pause-- > 0) return;
        u64 a = (litmus == 1) == step_ ? ly : lx;       // 1: X, Y; 2: Y, X
        under_way = true;
        if (!access2(a >> 6, litmus == 1, [this, a](Copy &c) {
            u32 v = lk;
            if (litmus == 1) { memcpy(&c.d[a & 63], &v, 4); memcpy(ref.at(a), &v, 4); if (step_) lk++; }
            else {
                memcpy(&v, &c.d[a & 63], 4);
                if (!step_) got_y = v;
                else if (v < got_y) fail("order: Y is %u, X afterwards only %u", got_y, v);
                else if (v > lk) lk = v;
            }
            step_ = !step_; under_way = false; pause = r(3) ? 0 : r(40);
        })) under_way = false;
    }
    // Often a probe comes as close behind the data of its line as it may
    void hot(u64 l) { if (con == CONNECT && other && !litmus && !ending && ops.empty() && !r(4)) act(l, 2 + r(8)); }
    void act() { if (ops.size() <= 3) { u64 l = recent[r(recent.size())]; act(l, r(10)); } }
    void act(u64 l, int k) {                            // the second processor does something
        if (k == 0) give_up2_(l);
        else if (k == 1) dma(l);
        else access2(l, k < 5, own && k < 5 && l >= 0x400000 >> 6 ? [this, l](Copy &c) {      // its own bytes: the upper half of each quadword
            for (int i = 0; i < 8; i++) if (r(2)) { u32 x = rng(); memcpy(&c.d[8 * i + 4], &x, 4); memcpy(ref.at(l << 6) + 8 * i + 4, &x, 4); writes2++; }
        } : std::function<void(Copy &)>());
    }
    void give_up2_(u64 l) { if (!busy2(l)) give_up2(l); }
    void reset(unsigned ratio2) {
        r2 = ratio2; t.sysclk = 0; t.connect = 1; t.clkfwdrst = 1; idle_pins();
        flight = 5 + r(3 * r2); for (int &s : skew) s = (int)r(r2) - r2 / 2;
        next_edge = r(4 * r2);
    }
    bool done() { return flush.empty() && !busy(); }
    void finish() { while (!p2.empty()) give_up2(p2.begin()->first); }
    bool may_write(u64 l) {
        int k = K(l);
        if (k == S || k == O) for (auto &o : out) if (o->line == l && (o->type & 7) == 1) return true;     // E already; the answer is on its way
        return k == E || k == M || dev.count(l);
    }
};
