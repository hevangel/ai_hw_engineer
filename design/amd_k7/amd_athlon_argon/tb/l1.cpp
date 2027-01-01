// Memory and the predictor around tb_l1.sv. Commands, one per line:
//   P flags eip seed count modes cr3 six-bases   a new program (REAL: selectors, limits of 64K, exceptions start handlers); FLAGS below; modes as in tb_l1.sv
//   B at target          a predicted branch: linear address of its last byte, target
//   H eip                where the next exception goes; without one the program ends
//   T register value      a memory type register
//   D from to kind       these lines (physical) are devices for 1: reads, 2: writes, 3: both
//   N kind x y           with BUS: the second processor writes X, then Y (1), or reads Y, then X (2)
//   Z page               a page of zeros (physical page number, hex)
//   M address bytes      contents of memory (physical, hex)
//   A pin kind port delay width    so many clocks after a write (w) or read (r) of this port the pin changes for `width` clocks; 0: for ever.
//                        Pins: 0 INTR (until it is acknowledged), 1 NMI, 2 SMI#, 3 INIT#, 4 STPCLK#, 5 A20M#
//   K vector             of INTR
//   X                    run
// Prints
//   R n eip r0..r7 flags   n instructions have retired; state after them
//   W address bytes data kind   a store writes; O address size data: the walker sets bits
//   U address bytes       an uncached read by a load that has to be in order; u address bytes data: such a write
//   E exception eip cr2 code
//   V cr3 | I linear       MOV CR3, INVLPG
//   S six-selectors eflags df    with REAL, behind each R
//   r r0..r7 flags         with REAL: some elements of a string are done, or (HALT) a handler begins
//   Z                      shutdown;   H: HLT, the end (flag HALT). Then also
//   z data                special cycle;   y 1 | y 0: SMM begins, ends
//   C vector eip...        these instructions have retired; E has two numbers more: 1: a limit or right of a segment, 2: a limit
//                          in the microcode, and what was behind it
//   . clocks situations situations-of-the-bus    the end
//
// Memory has a fixed pattern where nothing was written; test_l1.py makes the same. A second copy (`ref`) takes the writes in
// the order in which the D-cache gets them. In the end all lines come back and both must be equal.
#include "Vtb_l1.h"
#include "verilated.h"
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <random>
#include <set>
#include <unordered_map>
#include <unordered_set>
#include <cstdarg>
#include <memory>
#include <vector>
typedef unsigned u32;
typedef unsigned long long u64;
enum { M32 = 1, SLOW = 2, PROBES = 4, TRACE = 8, SHARED = 16, WARM = 32, CALM = 64, L2_OFF = 128, NO_CACHE = 1024, FLIPS = 2048, CLOSE = 4096,   // bits 9:8: clock of the L2
    DISCON = 8192, OWN = 16384, REAL = 32768,                         // with BUS: the bus is disconnected; the second processor writes its own bytes
    HALT = 65536,                                                     // with REAL: until HLT; empty memory is 0, and ports read as FFh
    STORM = 262144,                                                   // SMI# and STPCLK# at random, which no program sees
    EVENTS = 131072 };                                                // with HALT: until a write to port FEh, or until nothing happens any more

static Vtb_l1 t;
static unsigned char blob[65536];
// Ports: each byte has a value that depends on how often it has been read
static const u64 PORTS = 0x1fc000000ull;
static bool is_port(u64 a) { return a >> 17 == PORTS >> 17 || a >> 6 == 0x1f8000000ull >> 6; }
static std::map<u32, unsigned> port_reads;
static bool dead_ports;
static unsigned char port_byte(u32 p) { if (dead_ports) return 255; unsigned k = port_reads[p]++; return (p * 167 + k * 59 + (k >> 3) * 13) ^ 0x5a; }
static const u64 SPECIAL = 0x1f8000000ull;     // special cycles; a read acknowledges an interrupt
static int vector = 0x15;
static unsigned wires;
static u64 port_read(u64 a, unsigned be) { if (a >> 3 == SPECIAL >> 3) { wires &= ~1u; return vector; } u64 d = 0; for (int i = 0; i < 8; i++) if (be >> i & 1) d |= (u64)port_byte(a + i & 0xffffffffull) << 8 * i; return d; }
struct Mem {
    bool zero = false;
    std::unordered_map<u64, std::vector<unsigned char>> pages;
    unsigned char *at(u64 a) {
        auto &p = pages[a >> 12];
        if (p.empty()) { p.resize(4096); if (!zero) memcpy(p.data(), blob + (((a >> 12) * 0x1d3 & 15) << 12), 4096); }
        return &p[a & 4095];
    }
};
#ifdef BUS
#include "bus.h"
#endif
struct Req { int cmd; u64 line; bool v = false, refused = false; unsigned left = 0; int st = 0, when = 0; };

int main() {
    u32 x = 1;
    for (int i = 0; i < 65536; i++) { x = x * 1664525u + 1013904223u; blob[i] = x >> 24; }
    char cmd[8];
    Mem mem, ref;
    std::map<u32, u32> pred;
    std::vector<std::pair<u32, u64>> types;
    struct Dev { u64 from, to; int kind; };
    std::vector<Dev> devs;
    auto device = [&](u64 line, int kind) { if (is_port(line << 6)) return 1; for (auto &d : devs) if (line >= d.from && line < d.to && d.kind & kind) return 1; return 0; };
    std::deque<u32> handlers;
    struct Change { int pin; bool read; u32 port; int delay, width; };
    std::vector<Change> changes;
    int litmus = 0; u64 lx = 0, ly = 0;
    unsigned flags = 0, eip = 0, seed = 0, count = 0, modes = 0, cr3 = 0;
    static char hex[70000];
    int number = 0;
    while (scanf("%7s", cmd) == 1) {
        if (*cmd == 'P') {
            if (scanf("%u %x %u %u %u %x", &flags, &eip, &seed, &count, &modes, &cr3) != 6) return 1;
            mem.zero = dead_ports = flags & HALT;
            for (int i = 0; i < 6; i++) { u32 b; if (scanf("%u", &b) != 1) return 1; t.seg_base[i] = b; }
            t.seg_base[6] = t.seg_base[7] = 0;
            mem.pages.clear(); pred.clear(); handlers.clear(); types.clear(); devs.clear(); changes.clear(); litmus = 0; vector = 0x15;
        } else if (*cmd == 'B') { u32 a, b; if (scanf("%x %x", &a, &b) != 2) return 1; pred[a] = b; }
        else if (*cmd == 'H') { u32 a; if (scanf("%x", &a) != 1) return 1; handlers.push_back(a); }
        else if (*cmd == 'T') { u32 a; u64 b; if (scanf("%x %llx", &a, &b) != 2) return 1; types.push_back({a, b}); }
        else if (*cmd == 'D') { Dev d; if (scanf("%llx %llx %d", &d.from, &d.to, &d.kind) != 3) return 1; devs.push_back(d); }
        else if (*cmd == 'A') { Change a; char k; if (scanf("%d %c %x %d %d", &a.pin, &k, &a.port, &a.delay, &a.width) != 5) return 1; a.read = k == 'r'; changes.push_back(a); }
        else if (*cmd == 'K') { if (scanf("%d", &vector) != 1) return 1; }
        else if (*cmd == 'N') { if (scanf("%d %llx %llx", &litmus, &lx, &ly) != 3) return 1; }
        else if (*cmd == 'Z') { u64 a; if (scanf("%llx", &a) != 1) return 1; memset(mem.at(a << 12), 0, 4096); }
        else if (*cmd == 'M') {
            u64 a; if (scanf("%llx %69999s", &a, hex) != 2) return 1;
            for (int i = 0; hex[2 * i]; i++) { unsigned b; sscanf(hex + 2 * i, "%2x", &b); *mem.at(a + i) = b; }
        }
        if (*cmd != 'X') continue;

        const u64 SMBASE = 0x7e330000;
        if (flags & STORM) {                            // a handler that changes what it can, and RSM
            static const unsigned char code[] = {0x66, 0xb8, 0x78, 0x56, 0x34, 0x12, 0x8e, 0xd8, 0x8e, 0xc0, 0x8e, 0xd0, 0x8e, 0xe0, 0x8e, 0xe8, 0x66, 0x89, 0xc3, 0x66, 0x89, 0xc1,
                0x66, 0x89, 0xc2, 0x66, 0x89, 0xc4, 0x66, 0x89, 0xc5, 0x66, 0x89, 0xc6, 0x66, 0x89, 0xc7, 0xfd, 0x0f, 0xaa};
            for (size_t i = 0; i < sizeof code; i++) *mem.at(SMBASE + 0x8000 + i) = code[i];
        }
        ref.pages = mem.pages; ref.zero = mem.zero;
        std::mt19937 rng(seed);
        Req q[8];
        std::unordered_set<u64> lines;                  // that the processor has asked for
        std::vector<u64> recent;
        std::unordered_set<u64> owned;                  // lines that it may have changed
        port_reads.clear();
        struct Edge { int at, pin; bool on; };
        std::vector<Edge> edges;
        const int PORT_TIME = 10; int port_wait = 0;
#ifdef BUS
        Sys *sys_ = nullptr;
#endif
        // WBINVD and INVD before their special cycle: memory has everything; what was not written is forgotten
        auto emptied = [&](u32 y) -> const char * {
            if (y == 0x00010002) for (auto &p : ref.pages) if (memcmp(p.second.data(), mem.at(p.first << 12), 4096)) return "WBINVD is ready, but memory is not";
            if (y == 0x00020002) { ref.pages = mem.pages; owned.clear(); }
            return nullptr;
        };
        auto port = [&](u32 p, bool read, int c) {          // each change happens once
#ifdef BUS
            if (p == 0x9c && !read) sys_->enough = true;
#endif
            // A device that no cache sees writes 64 bytes of each line from 20000h to 20FFFh
            if ((p == 0x9a || p == 0x9b) && !read) for (u64 a = 0x20000; a < 0x21000; a++) { *mem.at(a) = 0xa5; if (p == 0x9a) *ref.at(a) = 0xa5; }     // 9Bh: the caches have all of them, changed
            for (size_t i = 0; i < changes.size(); i++) if (changes[i].port == p && changes[i].read == read) {
                auto &a = changes[i]; edges.push_back({c + 1 + a.delay, a.pin, true});
                if (a.width) edges.push_back({c + 1 + a.delay + a.width, a.pin, false});
                changes[i].port = ~0u;
            }
        };
        bool injected = false;
        bool hush = false, in_smm = false; int storms = 0, stops = 0, stop_for = 0, every = 500 << rng() % 4; t.storm = !!(flags & STORM);
        wires = 0; t.pins = 0; int still = 0; bool was_smm = false, over = false;
        t.deliver = !!(flags & REAL); t.limit = flags & REAL ? 0xffff : 0xffffffff;
        for (int i = 0; i < 6; i++) ((unsigned short *)&t.sels)[i] = flags & REAL ? t.seg_base[i] >> 4 : 0;
        t.d32 = flags & 1; t.modes = modes; t.tell = 0; t.stop = 0; t.rst_n = 0; t.go = 0; t.go_eip = eip; t.bp_taken = 0;
        t.wc_close = 0; t.ty_we = 0; t.flip = t.flip_two = 0;
        t.l2_on = !(flags & L2_OFF); t.l2_ratio = flags >> 8 & 3; t.cd = flags & NO_CACHE ? 1 : 0;
        auto load_cr3 = [&](u32 v) {
            cr3 = v; t.pdpte_v = 0; t.pdpte_t = 0;
            for (int i = 0; i < 3; i++) t.pdpte[i] = 0;
            if (modes >> 2 & 1) for (int i = 0; i < 4; i++) {
                u64 e; memcpy(&e, ref.at((v & ~31u) + 8 * i), 8);
                t.pdpte_v |= (e & 1) << i; t.pdpte_t |= (e >> 3 & 3) << 2 * i;
                for (int b = 0; b < 24; b++) if (e >> (12 + b) & 1) t.pdpte[(24 * i + b) / 32] |= 1u << (24 * i + b) % 32;
            }
        };
        load_cr3(cr3); t.cr3 = cr3;
#ifdef BUS
        Sys sys(t, mem, ref, seed);
        sys.slow = sys.gaps = flags & SLOW; sys.share = flags & SHARED; sys.other = flags & PROBES; sys.flips = flags & FLIPS;
        sys.discon = flags & DISCON; sys.own = flags & OWN; sys.litmus = litmus; sys.lx = lx; sys.ly = ly;
        sys.emptied = emptied; sys_ = &sys;
        sys.log = flags & TRACE; sys.wt = flags & L2_OFF && types.size();
        sys.reset(10 + seed % 11);                      // the core clock is 5 to 10 times SYSCLK
        t.wake = 0;
        int errors = 0, after_end = 0; size_t left = 0; u64 seen2 = 0;
        for (int i = 0; i < 40; i++) { t.clk = 0; t.eval(); t.clk = 1; t.eval(); sys.clock(); }
#else
        t.sr_ready = 1; t.sa_v = 0; t.sw_ready = 1; t.sp_v = 0; t.ur_ready = 1; t.ua_v = 0; t.pw_ready = 1;
        const u64 seen2 = 0;
        for (int i = 0; i < 3; i++) { t.clk = 0; t.eval(); t.clk = 1; t.eval(); }
#endif
        t.rst_n = 1;
        for (auto &x : types) {
            t.ty_we = 1; t.ty_a = x.first; t.ty_d = x.second; t.clk = 0; t.eval();
            if (t.ty_bad) printf("! type register %x does not take %llx\n", x.first, x.second);
            t.clk = 1; t.eval();
        }
        t.ty_we = 0;
        struct Part { u64 a; unsigned be; u64 d; };
        std::deque<Part> single;                        // stores that nothing may be combined with
        int ua = 0;                           // the uncached read is answered in so many clocks
        u64 ua_a = 0; unsigned ua_be = 0;
        bool cmd_on = false; u64 cmd_a = 0; unsigned cmd_mask = 0;
        t.tell = flags & TRACE ? 1 : 0; t.calm = flags & CALM ? 1 : 0;
        int c = 1, idle = 0, probing = 0, ending = 0, calm = 0;
        u64 seen = 0;
        unsigned done = 0, after = 0;
        bool state = false, partial = false, fresh = false, quit = false, bad = false;
        u32 next = eip;
        std::vector<u32> pcs; int pcs_vec = 0;
        u64 mw_got = 0; unsigned char mw_buf[64];
        std::vector<u64> flush;                         // at the end
        int mb = -1;                                    // the answer that is being sent
        int waiting = 1;                                // go in so many clocks
        #define FAIL(...) { printf("! "); printf(__VA_ARGS__); printf(" in clock %d\n", c); bad = true; break; }
        for (;; c++) {
            t.clock = c;
            t.go = 0;
            for (auto &e : edges) if (e.at == c) wires = e.on ? wires | 1u << e.pin : wires & ~(1u << e.pin);
            if (flags & STORM) {
                if (!ending && !t.shutdown && rng() % every == 0) wires |= 4; else if (rng() % 4 == 0) wires &= ~4u;
                if (stop_for) { if (!--stop_for) wires &= ~16u; } else if (!ending && rng() % every == 0) { wires |= 16; stop_for = 1 + rng() % 150; }
                if (ending) wires = 0;
            }
            t.pins = (wires & 1) << 5 | (wires & 2) << 3 | (wires & 4) << 1 | (wires & 8) >> 1 | (wires & 16) >> 3 | (wires & 32) >> 5;
            if (waiting && --waiting == 0) { t.go = 1; t.go_eip = next; }
            t.wc_close = ending || (flags & CLOSE && rng() % 200 == 0);
            t.flip = flags & FLIPS && rng() % 8 == 0; t.flip_n = rng() % 72;
            // Wires 6 and 7: one wrong bit and two wrong bits, in the L2 and on the bus
            if (wires & 0xc0) { t.flip = wires >> 6 & 1; t.flip_two = wires >> 7 & 1; injected = true; }
            else t.flip_two = 0;
#ifdef BUS
            sys.wrong = wires >> 6 & 3;
#endif
#ifdef BUS
            t.wake = flags & DISCON && rng() % 500 == 0;
#else
            // ---- Memory: past the caches ----
            t.ur_ready = !(flags & SLOW) || rng() % 3; t.pw_ready = !(flags & SLOW) || rng() % 3;
#ifndef BUS
            // Ports answer late enough for an SMI# that an access causes: it comes with the first clock of the access (ASSUMPTION A112)
            if (flags & EVENTS && t.pw_v && (u64)t.pw_a << 3 >= PORTS) {
                if (!port_wait) { port_wait = PORT_TIME; port((t.pw_a << 3 & 0xffc0) | t.pw_n << 3 | __builtin_ctz(t.pw_be), false, c); }
                t.pw_ready = --port_wait == 0;
            }
#endif
            t.ua_v = 0;
            if (ua && --ua == 0) { t.ua_v = 1; u64 d; if (is_port(ua_a)) d = port_read(ua_a, ua_be); else memcpy(&d, mem.at(ua_a), 8); t.ua_d = d; }
            // ---- Memory: lines ----
            t.sa_v = 0;
            if (mb < 0 || (flags & SLOW && rng() % 3 == 0)) {       // answers in any order, also mixed
                std::vector<int> can;
                for (int i = 0; i < 8; i++) if (q[i].v && c >= q[i].when && !(t.sp_v && q[i].line == t.sp_line && !q[i].st)) can.push_back(i);
                mb = can.empty() ? -1 : can[rng() % can.size()];
            }
            if (mb >= 0 && t.sp_v && q[mb].line == t.sp_line && !q[mb].st) mb = -1;
            if (mb >= 0 && !(flags & SLOW && rng() % 4 == 0)) {
                Req &r = q[mb];
                bool first = !r.st;
                if (first) {
                    switch (r.cmd) {
                        case 0: r.st = flags & SHARED && rng() % 2 ? 1 : 2; break;
                        case 1: r.st = 4; break;
                        case 2: r.st = r.refused ? 0 : 4; break;
                        default: r.st = 1;                  // code, shared, uncached
                    }
                    if (r.st >= 2) owned.insert(r.line);
                }
                unsigned n;
                do n = rng() % 8; while (!(r.left >> n & 1));
                t.sa_v = 1; t.sa_id = mb; t.sa_n = n; t.sa_st = r.st;
                memcpy(&t.sa_d, mem.at(r.line << 6 | n << 3), 8);
                r.left &= ~(1u << n);
                if (flags & TRACE && first) printf("q %d %d %d\n", c, mb, r.st);
                if (r.cmd == 2 || !r.left) { r.v = false; mb = -1; }
            }
            t.sr_ready = !(flags & SLOW) || rng() % 4;
            t.sw_ready = !(flags & SLOW) || rng() % 3;
            if (!t.sp_v && !probing) {
                u64 l = 0; bool p = false, inv = false;
                if (ending == 2) {
                    if (!flush.empty()) { l = flush.back(); flush.pop_back(); p = inv = true; }
                    else ending = 3;
                } else if (flags & PROBES && !recent.empty() && rng() % 40 == 0) { l = recent[rng() % recent.size()]; p = true; inv = rng() % 2; }
                for (auto &r : q) if (r.v && r.line == l && r.st) p = false;
                if (p) { t.sp_v = 1; t.sp_line = l; t.sp_inv = inv; }
            }
#endif
            t.stop = ending != 0;
            // ---- Prediction ----
            t.clk = 0; t.eval();
            u32 pc = t.bp_eip + t.cs_now;
            auto p = pred.lower_bound(pc);
            bool taken = p != pred.end() && (p->first ^ pc) < 16;
            // Nothing to settle if these pins stay as they are
            if (taken != (bool)t.bp_taken || (taken && (t.bp_last != (p->first & 15) || t.bp_target != p->second))) {
                t.bp_taken = taken;
                if (taken) { t.bp_last = p->first & 15; t.bp_target = p->second; }
                t.eval();
            }
            seen |= t.seen;
#ifdef BUS
            seen2 |= t.seen2; errors += t.bus_err;
            if (sys.undefined) FAIL("undefined");
            if (!sys.error.empty()) FAIL("bus: %s", sys.error.c_str());
            if ((t.bus_two && !injected) || t.bus_late || (t.bus_one && !(flags & FLIPS) && !injected)) FAIL("bus: two wrong bits, or too late");
#endif
            if (t.bad) FAIL("rule broken %x", t.bad);
            if (!injected && (t.l2_two || (t.l2_one && !(flags & FLIPS)))) FAIL("wrong bits in the L2");

            // ---- What the core did ----
            if (t.l2_two
#ifdef BUS
                || t.bus_two
#endif
                ) wires &= ~0x80u;                                // once is enough
            if (flags & TRACE && (t.l2_one || t.l2_two)) printf("e %d %d %d\n", c, t.l2_one, t.l2_two);
            if (flags & EVENTS && !ending) {
                if (t.smm != was_smm) { was_smm = t.smm; printf("y %d\n", was_smm); }
                bool more = false; for (auto &e : edges) more = more || (e.at >= c && e.pin < 6);
                still = t.halted && t.quiet && !more ? still + 1 : 0;
                if (over || still > 300) { ending = 1; t.calm = 1; }
                if (t.halted) idle = 0;
            } else if (flags & HALT && t.halted && t.quiet && !state && !ending && !t.smm && !t.stopped && !hush) { printf("H\n"); ending = 1; t.calm = 1; }    // the line of HLT has retired
            if (t.shutdown && !state && !ending && !(flags & EVENTS)) { printf("Z\n"); ending = 1; t.calm = 1; }
            if (state) {
                bool quiet_ = hush;
                if (t.smm) in_smm = true;
                if (hush && fresh && in_smm && !t.smm) { hush = false; storms++; }     // that was RSM
                if (quiet_) pcs.clear();
                else if (!ending && fresh) {
                    if (flags & HALT) { printf("C %d", pcs_vec); for (u32 a : pcs) printf(" %u", a); printf("\n"); }
                    pcs.clear();
                    printf("R %u %u", done, after);
                    for (int i = 0; i < 8; i++) printf(" %u", (u32)t.arch[i]);
                    printf(" %u\n", t.arch_f);
                    if (flags & REAL) {
                        printf("S");
                        for (int i = 0; i < 6; i++) printf(" %u", ((unsigned short *)&t.arch_s)[i]);
                        printf(" %u %u\n", (u32)t.arch_ef, (u32)t.arch_df);
                    }
                }
                if (!quiet_ && !ending && partial && !fresh) {
                    printf("r"); for (int i = 0; i < 8; i++) printf(" %u", (u32)t.arch[i]);
                    printf(" %u\n", t.arch_f);
                }
                partial = false;
                state = fresh = false;
                if (!ending && (quit || done >= count)) { ending = 1; t.calm = 1; }
            }
#ifdef BUS
            if (ending == 1 && t.quiet) {
                sys.ending = true;
                if (t.wc_empty && t.bus_idle && sys.done()) calm++; else calm = 0;
                if (calm > 200) { ending = 2; calm = 0; sys.flush.assign(lines.begin(), lines.end()); std::sort(sys.flush.begin(), sys.flush.end()); }
            } else if (ending == 2) {
                if (t.bus_idle && sys.done()) calm++; else calm = 0;
                if (calm > 200) {
                    ending = 3; sys.finish();
                    if (errors != sys.errors) FAIL("%d answers were errors, %d reported", sys.errors, errors);
                    if (t.bus_sip != sys.sip) FAIL("SIP bits %x", t.bus_sip);
                }
            }
#else
            if (ending == 1 && t.quiet) {
                bool busy = t.sr_v || t.sw_v || t.ur_v || t.pw_v || ua || !t.wc_empty;
                for (auto &r : q) busy = busy || r.v;
                if (!busy && !probing && !t.sp_v && ++calm > 40) { ending = 2; flush.assign(lines.begin(), lines.end()); std::sort(flush.begin(), flush.end()); }
                else if (busy) calm = 0;
            }
#endif
            if (ending == 3 && !t.sp_v && !t.sw_v) {
                for (auto &m : ref.pages) if (memcmp(m.second.data(), mem.at(m.first << 12), 4096)) {
                    for (int i = 0; i < 4096; i++) if (m.second[i] != *mem.at(m.first << 12 | i)) {
                        printf("! memory at %llx is %02x, not %02x\n", m.first << 12 | i, *mem.at(m.first << 12 | i), m.second[i]); break; }
                    bad = true; break;
                }
                break;
            }
            for (int n = 0; n < 2; n++) if (t.w_v >> n & 1) {
                u64 a = n ? (u64)(t.w_a[2] & 0xff) << 28 | t.w_a[1] >> 4 : (u64)(t.w_a[1] & 0xf) << 32 | t.w_a[0];
                unsigned be = t.w_be >> 8 * n & 255;
                u64 d = (u64)t.w_d[2 * n + 1] << 32 | t.w_d[2 * n];
                if (t.w_walk >> n & 1) {
                    u64 o; memcpy(&o, ref.at(a), 8);
                    if ((o | d) != o && !ending) { printf("O %llu %llu\n", a, d & ~o); idle = 0; }
                    o |= d; memcpy(ref.at(a), &o, 8);
                } else {
                    if (flags & TRACE) printf("w %d\n", c);
                    if (a == SPECIAL) { if (!ending && !(flags & STORM)) printf("z %x\n", (u32)d); single.push_back({a, be, d}); continue; }
                    if (flags & EVENTS && a >= PORTS) { int b = __builtin_ctz(be); if (a + b == PORTS + 0xfe) over = true; }
                    if (!(flags & STORM && a >> 17 == SMBASE >> 17)) printf("W %llu %u %llu %d\n", a, be, d, t.w_kind >> 2 * n & 3);
                    for (int i = 0; i < 8; i++) if (be >> i & 1) *ref.at(a + i) = d >> 8 * i;
                    if ((t.w_kind >> 2 * n & 3) == 3) single.push_back({a, be, d});
#ifdef BUS
                    if (t.w_kind >> 2 * n & 3) sys.past.insert(a >> 6);
                    if (t.w_wp >> n & 1) sys.wp.insert(a >> 6);
#endif
                }
#ifdef BUS
                bool may = sys.may_write(a >> 6);
#else
                bool may = owned.count(a >> 6);
#endif
                if (!(t.w_kind >> 2 * n & 3) && !may) { printf("! write without the right at %llx\n", a); bad = true; }
            }
            if (bad) break;
            // Past the caches
            static const char *names[] = {"Bytes", "LWs", "QWs"};
            auto bytes = [](unsigned c, u64 a, unsigned mask, int q) -> unsigned {      // of quadword q of the line
                if (c == 2) return mask >> q & 1 ? 255 : 0;
                if (c == 1) return (int)(a >> 5 & 1) != q >> 2 ? 0 : (mask >> 2 * (q & 3) & 1 ? 15 : 0) | (mask >> 2 * (q & 3) & 2 ? 240 : 0);
                return (int)(a >> 3 & 7) == q ? mask : 0;
            };
            if (t.ur_v && t.ur_ready) {
                u64 a = t.ur_a << 3; int q = -1; unsigned be = 0;
                for (int i = 0; i < 8; i++) if (unsigned x = bytes(t.ur_cmd, a, t.ur_mask, i)) { if (q >= 0) FAIL("read of two quadwords"); q = i; be = x; }
                if (q < 0) FAIL("bad uncached read");
                ua_a = (a & ~63ull) | q << 3; ua_be = be;
#ifndef BUS
                if (ua) FAIL("two uncached reads");
                ua = flags & SLOW ? 2 + rng() % 30 : 6;
                if (flags & EVENTS && ua_a >= PORTS && ua < PORT_TIME) ua = PORT_TIME;
#endif
                if (t.ur_io != device(a >> 6, 1)) FAIL("uncached read at %llx: device %d", ua_a, t.ur_io);
                if (flags & EVENTS && ua_a >= PORTS) port((ua_a + __builtin_ctz(be)) & 0xffff, true, c);
                if (t.ur_strict) printf("U %llu %u %s\n", ua_a, be, names[t.ur_cmd]);
            }
            if (t.pw_v && t.pw_ready) {
                u64 a = t.pw_a << 3; int q = t.pw_n;
                if (!cmd_on) { cmd_on = true; cmd_a = a; cmd_mask = 0; }
                if (a != cmd_a || cmd_mask >> q || t.pw_be != bytes(t.pw_cmd, a, t.pw_mask, q)) FAIL("write command at %llx", a);
                cmd_mask |= 1u << q;
                if (t.pw_last) {
                    for (int i = 0; i < 8; i++) if (!(cmd_mask >> i & 1) && bytes(t.pw_cmd, a, t.pw_mask, i)) FAIL("quadword %d of a write is missing", i);
                    cmd_on = false;
                }
                a = (a & ~63ull) | q << 3;
                if (t.pw_io != device(a >> 6, 2)) FAIL("write at %llx: device %d", a, t.pw_io);
                u64 d = t.pw_d, o;
                if (t.pw_walk) {
                    memcpy(&o, ref.at(a), 8);
                    for (int i = 0; i < 8; i++) if (!(t.pw_be >> i & 1)) d &= ~(255ull << 8 * i);
                    if ((o | d) != o && !ending) { printf("O %llu %llu\n", a, d & ~o); idle = 0; }
                    o |= d; memcpy(ref.at(a), &o, 8);
                }
                if (t.pw_one) {
                    if (single.empty() || single[0].a != a || single[0].be != t.pw_be) FAIL("store at %llx is not the next one", a);
                    printf("u %llu %u %llu %s\n", a, t.pw_be, d & [&] { u64 m = 0; for (int i = 0; i < 8; i++) if (t.pw_be >> i & 1) m |= 255ull << 8 * i; return m; }(), names[t.pw_cmd]);
                    single.pop_front();
                }
#ifdef BUS
                if (t.pw_walk) sys.past.insert(a >> 6);
#else
                if (a == SPECIAL) { if (const char *e = emptied(t.pw_d)) FAIL("%s", e); }
                else for (int i = 0; i < 8; i++) if (t.pw_be >> i & 1) *mem.at(a + i) = d >> 8 * i;
#endif
#ifdef BUS
                if (flags & EVENTS && a >= PORTS) port((a + __builtin_ctz(t.pw_be)) & 0xffff, false, c);
#endif
                if (flags & TRACE) printf("b %d %llu %d %d %d\n", c, a, t.pw_cmd, t.pw_mask, t.pw_last);
            }
            if (bad) break;
            if (t.sr_io != (t.sr_v ? device(t.sr_line, 1) : t.sr_io)) FAIL("line %x: device %d", t.sr_line, t.sr_io);
#ifdef BUS
            if (t.sr_v && t.sr_ready) {
                lines.insert(t.sr_line);
                if (flags & TRACE) printf("Y %d %d %d %llu\n", c, t.sr_id, t.sr_cmd, (u64)t.sr_line << 6);
            }
#else
            if (t.sr_v && t.sr_ready) {
                Req &r = q[t.sr_id];
                if (r.v) FAIL("request %d twice", t.sr_id);
                r = Req(); r.v = true; r.cmd = t.sr_cmd; r.line = t.sr_line; r.left = 255;
                r.when = c + (flags & SLOW ? 2 + rng() % (rng() % 8 ? 20 : 150) : 6);
                if (r.cmd != 2) for (auto &o : q) if (&o != &r && o.v && o.line == r.line) FAIL("line %llx twice", r.line);
                lines.insert(r.line);
                if (flags & TRACE) printf("Y %d %d %d %llu\n", c, t.sr_id, t.sr_cmd, r.line << 6);
                recent.push_back(r.line); if (recent.size() > 12) recent.erase(recent.begin());
            }
            if (t.sw_v && t.sw_ready) {
                u64 d = t.sw_d, l = t.sw_line; memcpy(mw_buf + 8 * t.sw_n, &d, 8); mw_got |= 1u << t.sw_n;
                if (mw_got == 255) {
                    if (flags & TRACE) printf("m %d %llu %d\n", c, l << 6, t.sw_probe);
                    mw_got = 0;
                    if (!owned.count(l)) FAIL("line %llx is written without the right", l);
                    // A probe that shares leaves the owner with the line; the other processor has a copy
                    if (memcmp(mw_buf, ref.at(l << 6), 64)) {
                        // It can have changed since then, but then only by writes after the line has left
                        if (t.sw_probe ? ending == 2 : 1) FAIL("line %llx is written with old data", l);
                    }
                    if (!t.sw_probe) { memcpy(mem.at(l << 6), mw_buf, 64); owned.erase(l); }
                    else if (probing == 2) { memcpy(mem.at(l << 6), mw_buf, 64); owned.erase(l); }
                    if (t.sw_probe) probing = 0;
                }
            }
            if (flags & TRACE && t.sp_done) printf("B %d %llu inv %d hit %d data %d\n", c, (u64)t.sp_line << 6, t.sp_inv, t.sp_hit, t.sp_data);
            if (t.sp_done) {
                if (!t.sp_v) FAIL("probe done twice");
                t.sp_v = 0;
                if (t.sp_inv) {
                    for (auto &r : q) if (r.v && r.line == t.sp_line && r.cmd == 2) r.refused = true;
                    if (!t.sp_data) owned.erase(t.sp_line);
                } else if (t.sp_hit) owned.erase(t.sp_line);        // it has to ask before it writes
                if (t.sp_data) { probing = t.sp_inv ? 2 : 1; owned.insert(t.sp_line); }
            }
#endif
            if (t.part) { idle = 0; if (flags & REAL) state = partial = true; }
            if (t.began && flags & HALT) state = partial = true;
            if (t.ret_v && t.instructions && flags & HALT) { pcs_vec = t.end_vec; for (int k = 0; k < 3; k++) if (t.end_v >> k & 1) pcs.push_back(t.end_eip[k]); }
            if (t.ret_v && t.instructions) { if (!hush) done += t.instructions; state = fresh = true; after = t.ret_eip; idle = 0; }
            if (t.inv_w && !ending && !hush) printf("I %u\n", (u32)t.temp);
            if (t.cr3_w) { load_cr3(t.temp); if (!ending && !hush) printf("V %u\n", (u32)t.temp); }
            if (t.exc_v && !ending) {
                u32 e = t.trap_eip;
                static const int X_SMI = 19, X_STOP = 21, X_SYNC = 7, X_HALT = 23;
                bool event = flags & STORM && (t.exc == X_SMI || t.exc == X_STOP || t.exc == X_SYNC || t.exc == X_HALT);
                if (event) { idle = 0; if (t.exc == X_SMI) hush = true, in_smm = false; if (t.exc == X_STOP) stops++; }
                else {
                    state = true;
                    printf("E %u %u %u %u", t.exc, e, (u32)t.exc_cr2, t.exc_code);
                    if (flags & HALT) printf(" %d %u", t.exc_by, (u32)t.exc_what);
                    printf("\n");
                    if (flags & REAL) idle = 0;
                    else if (t.exc == 1 || handlers.empty()) quit = true;
                    else { next = handlers.front(); handlers.pop_front(); waiting = 1 + rng() % 4; }
                }
            }
            if (t.redo) {
                u32 a = t.redo_eip + t.cs_now;
                pred.erase(pred.lower_bound(a), pred.lower_bound(a + 15));
            }
            t.clk = 1; t.eval();
#ifdef BUS
            sys.clock();
            const int patience = flags & HALT ? 400000 : 40000;       // WBINVD looks at each line of the L2
#else
            const int patience = flags & HALT ? 100000 : 6000;
#endif
#ifdef BUS
            if (t.part) after_end = 0;                          // a long string goes on
            if (sys.flush.size() != left) { left = sys.flush.size(); after_end = 0; }      // up to 9,000 lines are fetched from the caches
            if (ending && ++after_end > 60000)
                FAIL("does not come to an end: %d quiet %d buffers empty %d bus idle %d; %zu commands, %zu + %zu probes, %zu buffers with data, %d acknowledges, %zu + %zu transfers", ending,
                    t.quiet, t.wc_empty, t.bus_idle, sys.pend.size(), sys.ops.size(), sys.out.size(), sys.move.size() + sys.rel.size(), sys.acks, sys.dout.size(), sys.expect.size());
#endif
            if (ending) idle = 0;
            if (++idle > patience) FAIL("nothing retires");
            if (flags & HALT ? c > 200000 + (int)count * 20 : c > 3000000 && c > (int)count * 40) FAIL("no end");
        }
        fflush(stdout);
        if (flags & STORM) printf("G %d %d\n", storms, stops);      // how often that happened
        printf(". %d %llu %llu\n", c, seen, seen2);
        number++;
    }
}
