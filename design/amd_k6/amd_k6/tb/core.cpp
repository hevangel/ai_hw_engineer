// The core with caches, bus unit and pins on a board (board.h). Input, one program after another:
//   P FLAGS SEED EIP COUNT MODE WHCR CR3
//       FLAGS: 1 D, 2 B, 4 DF, 8 single, 20 trace of the bus, 40 no waits, ratio 2, fixed prediction,
//              80 other bus masters, 100 keep caches, TLBs and memory of the program before, 200 leave
//              them for the next, 400 INVD instead of a write back at the end, 800 print when units finish,
//              1000000 real mode, 2000000 go on after a fault, at its handler, 4000000 random signals
//              that something waits which ends the loops of string instructions,
//              1000 NA# in every clock, 2000 A20M#, 4000 EWBE# is high during each single write and for 40 clocks more, ff0000 waits (with 40)
//              8000000 every port reads FF
//              10000000 SMI#, FLUSH# and STPCLK# at random; at the base of SMM + 8000h is RSM. What happens in
//                       SMM is not printed. BASE must be outside of the 16 MB: there are 64 KB more, for SMM alone
//              40000000 INTR at random, until it is acknowledged
//              20000000 HLT does not end the program, a write to port FEh does
//       MODE:  1 PG, 2 WP, 4 CD, 8 NW, 10 PSE, 20 TR12.CI, 40 CPL 3, 80 CR0.EM
//   R r0..r7 flags           S six bases, six selectors
//   X EFLAGS BASE LIMIT      system flags instead of DF alone; table of interrupts
//   M ADDRESS HEX            memory contents, besides the image argv[1] of 16 MB
//   K LOW HIGH               KEN# is high here;   T LOW HIGH: WB/WT# is low here
//   L ADDRESS                print the state of this line at the end
//   N ADDRESS VALUE          another bus master writes this just before the first locked read there
//   J KIND ADDRESS LINE INV DELAY   AHOLD and an inquiry for LINE, DELAY clocks after ADS# of this cycle
//   H KIND ADDRESS DELAY     BOFF# for two clocks then
//   D dr0..dr3 dr7 CR4 BASE  debug registers, bits of CR4 besides PSE, base of SMM (default 30000)
//   A PIN KIND ADDRESS DELAY WIDTH   this pin is active for WIDTH clocks of CLK, DELAY after ADS# of this cycle.
//                            Names: smi flush init nmi intr stpclk ignne. INTR ends with its acknowledge cycle. KIND start: after the start of the program
//   Z HEX                    the program in SMM, instead of RSM alone
//   V VECTOR                 of interrupt acknowledge cycles
//   G EFER HIGH LOW          K6-2: EFER, and UWCCR
//   F                        before the start: flush the TLBs
//   Q ADDRESS INV            inquiry for this line at the end (after L, before the caches are written back)
//   E                        run until a fault or HLT
// Output, all numbers hexadecimal:
//   c N IPC FLAGS r0..r7     after each commit
//   k EFLAGS s0..s5          system flags and selectors, if they changed: before the line c
//   i PORT BE; o PORT BE DATA; z BE A    I/O read, write; special cycle
//   b KIND ADDRESS BE PCD PWT CLOCK    ADS#: r read, B burst read, w write, W burst write, with c d L, S SCYC
//   x PC ADDRESS CODE        a page fault;   f ADDRESS CODE: one of a fetch
//   y SMIACT                 this pin changed (1: low)
//   j FERR                   this pin changed (1: low)
//   v PC                     HLT;   d: shutdown
//   l ADDRESS DATA CODE      state of a line
//   m ADDRESS HEX            32 bytes that differ from the start, after the caches were written back
//   q ADDRESS HIT HITM       answer to an inquiry of Q or J
//   e                        the caches are written back now
//   g PAGE                   the A bits of this page may be set because code was fetched there
//   s                        a store wrote to the code of a younger group or the instruction buffer
//   u CLOCK KIND             with FLAGS 800: l load done, s store done, p load parked, m its data
//   . CLOCKS ALL FLAGS r0..r7     end; argv[2] gets the counts of events
#include "Vtb_core.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <random>
#include <set>
#include <string>
#include <vector>
#include "board.h"
typedef unsigned char u8;
static const unsigned SPACE = 1 << 24;
typedef Board<Vtb_core> Bus;
static const int EVENTS = 28;
// Something that happens some clocks after ADS# of a cycle
struct After { std::string kind; unsigned a, line; bool inv, boff; int delay; bool on; int pin, width; };
static const char* PINS[] = {"smi", "flush", "init", "nmi", "intr", "stpclk", "ignne"};
static unsigned hex(char c) { return c > '9' ? c - 'a' + 10 : c - '0'; }
struct Range { unsigned lo, hi; };

int main(int, char** av) {
    Vtb_core t;
    Bus bus(t);
    std::vector<u8> image(SPACE), mem;
    FILE* f = fopen(av[1], "rb");
    if (!f || fread(image.data(), 1, SPACE, f) != SPACE) return 1;
    mem = image;
    unsigned dbg[7] = {0, 0, 0, 0, 0, 0, 0x30000}, vector = 0, more[3] = {};
    bool given = false;
    std::vector<u8> smram(65536);               // at the base of SMM, if that is beyond SPACE
    std::set<unsigned> touched;                 // lines that differ from the image
    std::vector<Range> ken, wt;
    std::vector<unsigned> looks;
    std::vector<std::pair<unsigned, unsigned>> snoops;
    std::pair<unsigned, unsigned> other = {0, 0};
    bool flush = false;
    std::vector<u8> old = image;                // the memory when the program started
    std::vector<After> later;
    std::vector<u8> handler = {0x0f, 0xaa};
    unsigned flags = 0;
    long bus_start = 0;
    bool started = false;                       // after RESET, the processor reads code on its own
    int answers = 0, boff = 0;
    bool down = false;                          // the cycle of shutdown has been on the bus
    long written = -40;                          // clock of the last single write
    int active[7] = {};                         // clocks that a pin stays active
    bool port_end = false;
    unsigned P[7] = {}, regs[8], fl = 0, seg[12], sys[3] = {}, was[7] = {};
    bool have = false;
    unsigned long long events[EVENTS] = {};
    static char line[1 << 20];
    auto poke = [&](unsigned a, u8 v) { mem[a & (SPACE - 1)] = v; touched.insert((a & (SPACE - 1)) >> 5); };
    auto special = [&](unsigned a) { return dbg[6] >= SPACE && a - dbg[6] < 0x10000; };
    auto in = [&](std::vector<Range>& v, unsigned a) { for (auto& r : v) if (a >= r.lo && a < r.hi) return true; return false; };
    auto kind = [](const Bus::Cycle& c) {
        return std::string(c.wr ? c.cache ? "W" : "w" : c.cache ? "B" : "r") + (c.dc || c.wr ? "" : "c") + (c.cache && !c.wr ? "C" : "") + (c.lock ? "L" : "") + (c.scyc ? "S" : "");
    };
    bus.ken = [&](uint32_t a) { return !in(ken, a); };
    bus.wb = [&](uint32_t a) { return !in(wt, a); };
    bus.read = [&](uint32_t a, const Bus::Cycle& c) {
        uint64_t d = 0;
        if (!c.mio && !c.dc) return uint64_t(c.be == 1 ? vector : 0xee);
        if (!c.mio && flags >> 27 & 1) return ~uint64_t(0);             // as without a device, for QEMU
        if (!c.mio) { for (int i = 0; i < 8; i++) d |= uint64_t(u8((a + i) * 37 + 11 ^ (a + i) >> 8)) << 8 * i; return d; }
        if (special(a)) { memcpy(&d, &smram[a - dbg[6] & ~7u], 8); return d; }
        memcpy(&d, &mem[a & (SPACE - 1) & ~7u], 8); return d; };
    bus.write = [&](uint32_t a, uint8_t be, uint64_t d) { for (int i = 0; i < 8; i++) if (be >> i & 1) {
        unsigned b = (a & ~7u) + i;
        if (special(b)) smram[b - dbg[6]] = d >> 8 * i; else poke(b, d >> 8 * i);
    } };
    bus.line = [&]() -> uint32_t {               // for inquiries: a line that is on the bus, or one that the program uses
        if (!bus.run.empty() && bus.below(2)) return bus.run[bus.below(bus.run.size())].a & ~31u;
        if (touched.empty()) return 0;
        auto it = touched.begin(); std::advance(it, bus.below(touched.size()));
        return *it << 5;
    };
    bus.started = [&](Bus::Cycle& c) {
        std::string k = kind(c);
        // Write-backs may come at any time. The handler of random events needs nothing but its own memory
        if (dbg[6] >= SPACE && started && c.mio && !(c.wr && c.cache) && special(c.a) != !t.smiact_n)
            printf("error: %s of %x with SMIACT# = %d\n", k.c_str(), c.a, t.smiact_n);
        if (flags & 0x20 && started && c.a != 0xfffffff0) printf("b %s %x %x %x %x %lx\n", k.c_str(), c.a, c.be, c.pcd, c.pwt, bus.mon.n - bus_start);
        if (c.lock && !c.wr && other.first && (other.first & ~7u) == (c.a & ~7u)) {
            for (int i = 0; i < 4; i++) poke(other.first + i, other.second >> 8 * i);
            other.first = 0;
        }
        for (auto& l : later) if (!l.on && l.delay >= 0 && l.kind == k && l.a == c.a) l.on = true;
    };
    bus.ended = [&](Bus::Cycle& c) {
        if (!c.mio && !c.dc && !c.wr) active[4] = 0;
        if (!c.mio && !c.wr) printf("%c %x %x\n", c.dc ? 'i' : 'a', c.a, c.be);
        else if (!c.mio && !c.dc) { printf("z %x %x\n", c.be, c.a); down |= c.be == 1 && !c.a; }
        else if (!c.mio) {
            printf("o %x %x %llx\n", c.a, c.be, (unsigned long long)c.d[0]);
            port_end |= c.a == 0xf8 && c.be >> 6 & 1;
        }
        if (c.wr && !c.cache) written = bus.mon.n; };
    bus.answered = [&](uint32_t a, bool, bool hit, bool hitm) {
        if (bus.told) { printf("q %x %x %x\n", a, hit, hitm); answers++; }
    };
    while (fgets(line, sizeof line, stdin)) {
        char* p = line + 1;
        auto num = [&] { return (unsigned)strtoul(p, &p, 16); };
        auto range = [&] { unsigned lo = num(); return Range{lo, num()}; };
        switch (*line) {
            case 'P': for (auto& v : P) v = num(); ken.clear(); wt.clear(); looks.clear(); have = false; snoops.clear(); later.clear(); flush = false; handler = {0x0f, 0xaa}; other = {0, 0};
                for (int i = 0; i < 6; i++) dbg[i] = 0;
                dbg[6] = 0x30000; vector = 0; given = false; continue;
            case 'R': for (auto& r : regs) r = num(); fl = num(); continue;
            case 'S': for (auto& s : seg) s = num(); continue;
            case 'K': ken.push_back(range()); continue;
            case 'T': wt.push_back(range()); continue;
            case 'N': { unsigned a = num(); other = {a, num()}; continue; }
            case 'F': flush = true; continue;
            case 'Z': handler.clear(); for (; p[0] > ' '; p += 2) handler.push_back(hex(p[0]) << 4 | hex(p[1])); continue;
            case 'D': for (auto& v : dbg) v = num(); continue;
            case 'V': vector = num(); continue;
            case 'G': for (auto& v : more) v = num(); given = true; continue;
            case 'X': for (auto& s : sys) s = num(); have = true; continue;
            case 'Q': { unsigned a = num(); snoops.push_back({a, num()}); continue; }
            case 'J': case 'H': {
                After l = {}; char k[8]; int n = 0;
                sscanf(p, "%7s%n", k, &n); p += n;
                l.kind = k; l.a = num(); l.boff = *line == 'H';
                if (!l.boff) { l.line = num(); l.inv = num(); }
                l.delay = num();
                later.push_back(l);
                continue;
            }
            case 'A': {
                After l = {}; char name[8], k[8]; int n = 0;
                sscanf(p, "%7s %7s%n", name, k, &n); p += n;
                l.kind = k; l.pin = 1;
                for (int i = 0; i < 7; i++) if (!strcmp(name, PINS[i])) l.pin = 1 + i;
                l.a = num(); l.delay = num(); l.width = num();
                later.push_back(l);
                continue;
            }
            case 'L': looks.push_back(num()); continue;
            case 'M': { unsigned a = num(); while (*p == ' ') p++; for (; p[0] > ' '; p += 2) poke(a++, hex(p[0]) << 4 | hex(p[1])); continue; }
            case 'E': break;
            default: return 1;
        }
        flags = P[0];
        unsigned mode = P[4], count = P[3];
        std::mt19937 rng(P[1]);
        bool ideal = flags & 0x40;
        bool keep = flags & 0x100, leave = flags & 0x200;
        if (!keep) for (unsigned a : touched) memcpy(&old[a << 5], &mem[a << 5], 32);     // to print what changed
        t.pg = mode & 1; t.wp = mode >> 1 & 1; t.cd = mode >> 2 & 1; t.nw = mode >> 3 & 1; t.pse = mode >> 4 & 1;
        t.ci = mode >> 5 & 1; t.user = mode >> 6 & 1; t.em = mode >> 7 & 1; t.whcr = P[5]; t.whcr2 = (P[5] >> 1 & 127) << 22 | (P[5] & 1) << 16; t.efer = more[0]; t.uwccr = more[2] | uint64_t(more[1]) << 32; t.more = given; t.calm = ideal; t.cr3 = P[6];
        t.cs_d = flags & 1; t.ss_b = flags >> 1 & 1; t.single = flags >> 3 & 1;
        t.real_mode = flags >> 24 & 1; t.efl = have ? sys[0] : flags & 4 ? 0x400 : 0; t.idtb = have ? sys[1] : 0; t.idtl = have ? sys[2] : 0xffff;
        was[0] = t.efl; for (int i = 0; i < 6; i++) was[1 + i] = seg[6 + i] & 0xffff;
        for (int i = 0; i < 16; i++) t.base[i] = i < 6 ? seg[i] : 0;
        for (int i = 0; i < 6; i++) t.sel[i] = seg[6 + i];
        for (int i = 0; i < 4; i++) t.dr[i] = dbg[i];
        t.dr7 = dbg[4]; t.cr4 = dbg[5]; t.smbase = dbg[6];
        bool random = flags >> 28 & 1, resuming = false;
        for (int& a : active) a = 0;
        int left = 1 + rng() % 6, pace = 1 + rng() % 6;     // so many events, about so often
        unsigned flips = rng() % 3 ? 0 : 1 + rng() % 8;     // of 16 predictions; else the predictor alone
        bool running = false;
        t.ignne_n = 1;
        for (int i = 0; i < 8; i++) t.set_regs[i] = regs[i];
        t.set_flags = fl; t.start_pc = P[2]; t.start = 1; t.set = 0; t.f_req = 0;
        t.f_wb = !(flags & 0x400); t.tlb_flush = 0; t.stop = 0; t.taken = 0;
        t.model7 = flags >> 31 & 1;
        unsigned stood = 0;                     // processor clocks in which the clock of the core stood
        // One processor clock; t.eval() comes before it, with clk = 0
        auto clock = [&] {
            t.ce = bus.edge();
            bool ce = t.ce;
            if (ce) bus.sample();
            t.clk = 1; t.eval(); t.clk = 0;
            if (!ce) return;
            bus.drive();
            for (auto& l : later) if (l.on && l.delay-- == 0) {
                l.on = false;
                if (l.pin) active[l.pin - 1] = l.width;
                else if (l.boff) boff = 3; else bus.asks.push_back({l.line, l.inv});
            }
            if (random && running) {
                int e = rng() % (100 * pace);
                if (e < 3 && left) {
                    left--;
                    if (e == 0) active[0] = 2 + rng() % 3;
                    if (e == 1) active[1] = 2 + rng() % 3;
                    if (e == 2) active[5] = 2 + rng() % 30;
                }
            }
            if (flags >> 30 & 1 && running && rng() % 400 == 0) active[4] = 1 << 30;
            t.smi_n = !active[0]; t.flush_n = !active[1]; t.init = active[2] > 0; t.nmi = active[3] > 0;
            t.intr = active[4] > 0; t.stpclk_n = !active[5]; t.ignne_n = !active[6];
            for (int& a : active) a -= a > 0;
            if (boff) t.boff_n = --boff == 0;
            t.a20m_n = !(flags & 0x2000);
            if (flags & 0x4000) t.ewbe_n = bus.mon.n < written + 40 || (!bus.run.empty() && bus.run.front().wr && !bus.run.front().cache);
        };
        t.clk = 0;
        bus.mon.count = true;
        bus.calm = ideal; bus.latency = flags >> 16 & 0xff; bus.rng.seed(P[1] + 1);
        bus.slow = 1 + rng() % 12;
        bus.na = ideal ? flags >> 12 & 1 : rng() % 4;
        bus.masters = flags & 0x80 ? 4 + rng() % 40 : 0;
        bus.ewbe = !ideal && rng() % 2 ? 2 + rng() % 6 : 0;
        answers = boff = 0;
        if (!keep) {
            started = false;
            bus.reset();
            t.reset = 1; t.bf = ideal ? 6 : rng() % 8; t.a20m_n = !(flags & 0x2000);
            for (int i = 0; i < 24; i++) { t.eval(); clock(); }
            t.reset = 0; t.set = 1;             // as soon as the microcode is ready
            for (int i = 0; i < 40 || (!t.booted && i < 2000); i++) { t.eval(); started = t.booted; clock(); }
            if (!t.booted) printf("error: no routine of RESET\n");
        }
        bus_start = bus.mon.n;
        down = false;
        started = true;
        t.set = 1; t.tlb_flush = flush;
        running = true;
        unsigned clocks = 0, done = 0, quiet = 0, alive = 0;
        unsigned hlt = 0;                       // address of the last HLT that was decoded
        bool stop = false, flushing = false, flushed = false;
        int expected = 0;
        for (auto& l : later) {
            expected += !l.boff && !l.pin;
            if (l.kind == "start") l.on = true;
        }
        port_end = false;
        bool smm = false, smiact = false, ferr = false;
        std::fill(smram.begin(), smram.end(), 0xcc);
        std::copy(handler.begin(), handler.end(), smram.begin() + 0x8000);
        unsigned settle = ideal ? 60 : 3;       // clocks until everything has come to rest
        bool asked = false;
        auto rest = [&] { return stop && quiet > settle && answers == expected; };
        for (;; clocks++) {
            // The first clocks set up the program
            bool setup = clocks == 0;
            t.start = setup || stop;
            t.set = clocks == 0;
            t.tlb_flush = clocks == 0 && flush;
            if (flags >> 26 & 1) t.stop = t.stop ? rng() % 8 != 0 : rng() % 60 == 0;
            if (rest() && !asked) {
                asked = true;
                for (auto& q : snoops) { bus.asks.push_back({q.first, bool(q.second)}); expected++; }
            }
            if (rest() && !leave) {
                if (!flushing) printf("e\n");
                flushing = true;
            }
            t.f_req = flushing && !flushed;
            t.taken = !ideal && rng() % 16 < flips;      // turns the prediction around
            t.eval();
            if (t.hlt_v) hlt = t.ipc;
            for (int i = 0; i < EVENTS; i++) events[i] += t.ev >> i & 1;
            stood += t.core_stopped;
            if (flags & 0x800) {
                if (t.u_lu) printf("u %x l\n", clocks);
                if (t.u_su) printf("u %x s\n", clocks);
                if (t.ev >> 1 & 1) printf("u %x p\n", clocks);
                if (t.u_lm) printf("u %x m\n", clocks);
            }
            if (t.both) printf("error: a line is in both caches\n");
            if (t.code_a) printf("g %x\n", t.code_page);
            bool commit = t.commit && !stop, ahead = t.from4, exc = t.exc_v && !stop, fd = t.f_done;
            unsigned cn = t.commit_n, cipc = t.commit_ipc, before8[8];
            for (int i = 0; i < 8; i++) before8[i] = t.regs[i];
            char text[80] = "";
            bool on = exc && flags >> 25 & 1;
            if (exc && t.fault) snprintf(text, sizeof text, "f %x %x\n", t.fault_a, t.fault_code);
            else if (exc) snprintf(text, sizeof text, "x %x %x %x\n", t.exc_pc, t.exc_info, t.exc_code);
            else if (!stop && !t.smm && t.hlt && clocks && !(flags >> 29 & 1)) snprintf(text, sizeof text, "v %x\n", hlt);
            else if (!stop && port_end && flags >> 29 & 1) snprintf(text, sizeof text, "v %x\n", hlt);
            else if (!stop && down && !(flags >> 29 & 1)) snprintf(text, sizeof text, "d\n");
            unsigned now[7] = {t.now_efl};
            for (int i = 0; i < 6; i++) now[1 + i] = t.now_sel[i];
            bool smc = t.ev >> 6 & 3;
            bool parked = t.mem_idle && t.empty && bus.run.empty() && t.hitm_n;
            quiet = stop && !t.busy ? quiet + 1 : 0;
            clock();
            resuming |= smm && !t.smm;          // RSM is not complete yet
            smm = t.smm;
            if (ferr != !t.ferr_n) printf("j %d\n", ferr = !t.ferr_n);
            if (smiact != !t.smiact_n) {
                smiact = !t.smiact_n;
                if (!random) printf("y %d\n", smiact);
            }
            bool hidden = random && (smm || resuming);
            if (commit && cn && resuming && !smm) resuming = false;
            if (commit && cn && !hidden) {
                done += cn;
                if (memcmp(now, was, sizeof now)) {
                    memcpy(was, now, sizeof now);
                    printf("k"); for (unsigned x : now) printf(" %x", x); printf("\n");
                }
                printf("c %x %x %x", cn, cipc, t.flags);
                for (int i = 0; i < 8; i++) printf(" %x", ahead ? before8[i] : t.regs[i]);
                printf("\n");
            }
            if (*text) { fputs(text, stdout); stop = !on || *text == 'v' || *text == 'd'; }
            if (smc && !stop) printf("s\n");
            if (flushed && !t.writing) break;
            flushed |= fd && flushing;
            if (leave && asked && rest() && parked && !bus.asking()) break;
            if (stop && quiet == settle) for (unsigned a : looks) { t.look = a; t.eval(); printf("l %x %x %x\n", a, t.look_d, t.look_i); }
            // The microcode that waits in Halt and shutdown completes no instruction
            // A stopped core shows nothing and waits for a pin: only the limit of the run ends that
            if (commit && (cn || !(t.hlt || down)) || !t.ads_n || t.exc_v || t.core_stopped) alive = clocks;
            if (clocks > alive + 20000 || clocks > (flags >> 29 & 1 ? 40 : 1000) * count + 100000) { printf("hang\n"); break; }
            if (done > count && !stop) { printf("limit\n"); break; }
        }
        if (!leave) for (unsigned a : touched) if (memcmp(&mem[a << 5], &old[a << 5], 32)) {
            printf("m %x ", a << 5);
            for (int i = 0; i < 32; i++) printf("%02x", mem[(a << 5) + i]);
            printf("\n");
        }
        if (flags >> 29 & 1 && stood) printf("k %x\n", stood);
        printf(". %x %x %x", clocks, done, t.flags);
        for (int i = 0; i < 8; i++) printf(" %x", t.regs[i]);
        printf("\n");
        if (leave) continue;
        for (unsigned a : touched) { memcpy(&mem[a << 5], &image[a << 5], 32); memcpy(&old[a << 5], &image[a << 5], 32); }
        touched.clear();
    }
    FILE* e = fopen(av[2], "a");
    for (auto v : events) fprintf(e, "%llu ", v);
    fprintf(e, "\n");
}
