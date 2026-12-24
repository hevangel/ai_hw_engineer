// Bus and memory for the core with caches. Input, one program after another:
//   P FLAGS SEED EIP COUNT MODE WHCR CR3
//       FLAGS: 1 D, 2 B, 4 DF, 8 single, 20 trace of the bus, 40 ideal memory and prediction, 80 snoops,
//              100 keep caches, TLBs and memory of the program before, 200 leave them for the next,
//              400 INVD instead of a write back at the end, 800 print when units finish
//       MODE:  1 PG, 2 WP, 4 CD, 8 NW, 10 PSE, 20 TR12.CI, 40 CPL 3
//   R r0..r7 flags           S six bases, six selectors
//   M ADDRESS HEX            memory contents, besides the image argv[1] of 16 MB
//   K LOW HIGH               KEN# is high here;   T LOW HIGH: WB/WT# is low here
//   L ADDRESS                print the state of this line at the end
//   N ADDRESS VALUE          another bus master writes this just before the first locked read there
//   F;   I ADDRESS           before the start: flush the TLBs;  INVLPG
//   Q ADDRESS INV            snoop this line at the end (after L, before the caches are written back)
//   E                        run until a fault or an instruction for the ROM
// Output, all numbers hexadecimal:
//   c N IPC FLAGS r0..r7     after each commit
//   b KIND ADDRESS BE        a bus request: r read, B burst read, w write, W burst write, with c d L
//   x PC ADDRESS CODE        a page fault;   f ADDRESS CODE: one of a fetch
//   v PC                     the decoder stopped at an instruction for the ROM
//   l ADDRESS DATA CODE      state of a line
//   m ADDRESS HEX            32 bytes that differ from the start, after the caches were written back
//   q ADDRESS HIT HITM       answer to a snoop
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
typedef unsigned char u8;
static const unsigned SPACE = 1 << 24;
struct Beat { bool last, ken, wb; unsigned qw; unsigned long long d; int wait; };
static unsigned hex(char c) { return c > '9' ? c - 'a' + 10 : c - '0'; }
struct Range { unsigned lo, hi; };

int main(int, char** av) {
    Vtb_core t;
    std::vector<u8> image(SPACE), mem;
    FILE* f = fopen(av[1], "rb");
    if (!f || fread(image.data(), 1, SPACE, f) != SPACE) return 1;
    mem = image;
    std::set<unsigned> touched;                 // lines that differ from the image
    std::vector<Range> ken, wt;
    std::vector<unsigned> looks, invs;
    std::vector<std::pair<unsigned, unsigned>> snoops;
    std::pair<unsigned, unsigned> other = {0, 0};
    bool flush = false;
    std::vector<u8> old;
    std::deque<Beat> q;
    bool locked = false;
    unsigned P[7] = {}, regs[8], fl = 0, seg[12];
    unsigned long long events[16] = {};
    static char line[1 << 20];
    auto poke = [&](unsigned a, u8 v) { mem[a & (SPACE - 1)] = v; touched.insert((a & (SPACE - 1)) >> 5); };
    while (fgets(line, sizeof line, stdin)) {
        char* p = line + 1;
        auto num = [&] { return (unsigned)strtoul(p, &p, 16); };
        auto range = [&] { unsigned lo = num(); return Range{lo, num()}; };
        switch (*line) {
            case 'P': for (auto& v : P) v = num(); ken.clear(); wt.clear(); looks.clear(); invs.clear(); snoops.clear(); flush = false; other = {0, 0}; continue;
            case 'R': for (auto& r : regs) r = num(); fl = num(); continue;
            case 'S': for (auto& s : seg) s = num(); continue;
            case 'K': ken.push_back(range()); continue;
            case 'T': wt.push_back(range()); continue;
            case 'N': { unsigned a = num(); other = {a, num()}; continue; }
            case 'F': flush = true; continue;
            case 'I': invs.push_back(num() >> 12); continue;
            case 'Q': { unsigned a = num(); snoops.push_back({a, num()}); continue; }
            case 'L': looks.push_back(num()); continue;
            case 'M': { unsigned a = num(); while (*p == ' ') p++; for (; p[0] > ' '; p += 2) poke(a++, hex(p[0]) << 4 | hex(p[1])); continue; }
            case 'E': break;
            default: return 1;
        }
        unsigned flags = P[0], mode = P[4], count = P[3];
        std::mt19937 rng(P[1]);
        bool ideal = flags & 0x40;
        bool keep = flags & 0x100, leave = flags & 0x200;
        if (!keep) old = mem;                   // to print what changed
        auto in = [&](std::vector<Range>& v, unsigned a) { for (auto& r : v) if (a >= r.lo && a < r.hi) return true; return false; };
        t.pg = mode & 1; t.wp = mode >> 1 & 1; t.cd = mode >> 2 & 1; t.nw = mode >> 3 & 1; t.pse = mode >> 4 & 1;
        t.ci = mode >> 5 & 1; t.user = mode >> 6 & 1; t.whcr = P[5]; t.cr3 = P[6];
        t.cs_d = flags & 1; t.ss_b = flags >> 1 & 1; t.df = flags >> 2 & 1; t.single = flags >> 3 & 1;
        for (int i = 0; i < 16; i++) t.base[i] = i < 6 ? seg[i] : 0;
        for (int i = 0; i < 6; i++) t.sel[i] = seg[6 + i];
        for (int i = 0; i < 8; i++) t.set_regs[i] = regs[i];
        t.set_flags = fl; t.start_pc = P[2]; t.start = 1; t.set = 0; t.p_ready = 0; t.r_v = 0; t.q_req = 0; t.f_req = 0;
        t.f_wb = !(flags & 0x400); t.tlb_flush = 0; t.tlb_inv = 0; t.taken = 0;
        auto clock = [&] { t.clk = 1; t.eval(); t.clk = 0; t.eval(); };
        t.clk = 0;
        if (!keep) { t.rst_n = 0; t.eval(); clock(); q.clear(); locked = false; }
        t.rst_n = 1; t.set = 1; t.tlb_flush = flush;
        unsigned clocks = 0, done = 0, quiet = 0, alive = 0;
        bool stop = false, flushing = false;
        size_t inv = 0, snoop = 0;
        unsigned settle = ideal ? 60 : 3;       // clocks until everything has come to rest
        unsigned slow = ideal ? 1 : 1 + rng() % 12;
        for (;; clocks++) {
            // The first clocks set up the program
            bool setup = clocks == 0 || inv < invs.size();
            t.start = setup || stop;
            t.set = clocks == 0;
            t.tlb_flush = clocks == 0 && flush;
            t.tlb_inv = clocks && inv < invs.size();
            if (t.tlb_inv) t.tlb_la = invs[inv++];
            if (stop && quiet > settle && snoop == snoops.size() && !leave) {
                if (!flushing) printf("e\n");
                flushing = true;
            }
            t.f_req = flushing;
            t.taken = ideal ? 0 : rng() & 1;
            // Answers
            t.r_v = 0; t.r_last = rng() & 1; t.r_ken = rng() & 1; t.r_wb = rng() & 1; t.r_qw = rng() & 3;
            t.r_data = (unsigned long long)rng() << 32 | rng();
            if (!q.empty() && q.front().wait-- <= 0) {
                Beat b = q.front(); q.pop_front();
                t.r_v = 1; t.r_last = b.last; t.r_ken = b.ken; t.r_wb = b.wb; t.r_qw = b.qw; t.r_data = b.d;
            }
            t.p_ready = ideal || rng() % 4 != 0;
            if (stop && quiet > settle && snoop < snoops.size()) {
                t.q_a = snoops[snoop].first >> 5; t.q_inv = snoops[snoop].second; t.q_req = 1;
            }
            // Snoops of lines that the program uses
            if (t.q_req == 0 && (flags & 0x80) && !stop && rng() % 32 == 0 && !touched.empty()) {
                auto it = touched.begin(); std::advance(it, rng() % touched.size());
                t.q_a = *it; t.q_inv = rng() & 1; t.q_req = 1;
            }
            t.eval();
            for (int i = 0; i < 16; i++) events[i] += t.ev >> i & 1;
            if (flags & 0x800) {
                if (t.u_lu) printf("u %x l\n", clocks);
                if (t.u_su) printf("u %x s\n", clocks);
                if (t.ev >> 1 & 1) printf("u %x p\n", clocks);
                if (t.u_lm) printf("u %x m\n", clocks);
            }
            if (t.both) printf("error: a line is in both caches\n");
            if (t.q_done && t.q_hitm && !t.q_hit) printf("error: HITM# without HIT#\n");
            if (t.p_v && t.p_ready) {
                unsigned a = t.p_addr;
                u8* m = &mem[a & (SPACE - 1) & ~31u];
                if (flags & 0x20) printf("b %c%s%s%s %x %x\n", t.p_wr ? t.p_burst ? 'W' : 'w' : t.p_burst ? 'B' : 'r',
                    t.p_code ? "c" : "", t.p_cache && !t.p_wr ? "C" : "", t.p_lock ? "L" : "", a, t.p_be);
                if (locked && !(t.p_lock && t.p_wr)) printf("error: a locked read without its write\n");
                locked = t.p_lock && !t.p_wr;
                if (locked && other.first && (other.first & ~7u) == (a & ~7u)) {
                    for (int i = 0; i < 4; i++) poke(other.first + i, other.second >> 8 * i);
                    other.first = 0;
                }
                int wait = ideal ? 0 : rng() % slow;
                bool wb = !in(wt, a);
                if (t.p_wr) {
                    if (t.p_burst) { if (a & 31) printf("error: burst write to %x\n", a); memcpy(m, &t.p_data, 32); }
                    else for (int i = 0; i < 8; i++) if (t.p_be >> i & 1) m[(a & 24) + i] = ((u8*)&t.p_data)[i];
                    touched.insert((a & (SPACE - 1)) >> 5);
                    if (t.p_ack) q.push_back({true, false, wb, 0, 0, wait});
                } else {
                    bool k = t.p_cache && !in(ken, a);
                    int n = t.p_burst && k ? 4 : 1;
                    for (int i = 0; i < n; i++) {
                        unsigned qw = (a >> 3 & 3) ^ i;
                        unsigned long long d; memcpy(&d, m + 8 * qw, 8);
                        q.push_back({i == n - 1, k, wb, qw, d, i ? ideal ? 0 : int(rng() % slow / 4) : wait});
                    }
                }
            }
            if (t.code_a) printf("g %x\n", t.code_page);
            bool commit = t.commit && !stop, ahead = t.from4, exc = t.exc_v && !stop, qd = t.q_done, fd = t.f_done;
            unsigned cn = t.commit_n, cipc = t.commit_ipc, before8[8];
            for (int i = 0; i < 8; i++) before8[i] = t.regs[i];
            char text[80] = "";
            if (exc) snprintf(text, sizeof text, "x %x %x %x\n", t.exc_pc, t.exc_info, t.exc_code);
            else if (!stop && t.vector && !t.restart && !t.busy && clocks) {
                if (t.vexc == 1) snprintf(text, sizeof text, "f %x %x\n", t.fault_a, t.fault_code);
                else snprintf(text, sizeof text, "v %x\n", t.vpc);
            }
            if (qd && stop && snoop < snoops.size()) printf("q %x %x %x\n", snoops[snoop++].first, t.q_hit, t.q_hitm);
            bool smc = t.ev >> 6 & 3;
            bool parked = t.mem_idle && q.empty();
            quiet = stop && !t.busy ? quiet + 1 : 0;
            clock();
            if (qd) t.q_req = 0;
            if (commit) {
                done += cn;
                printf("c %x %x %x", cn, cipc, t.flags);
                for (int i = 0; i < 8; i++) printf(" %x", ahead ? before8[i] : t.regs[i]);
                printf("\n");
            }
            if (*text) { fputs(text, stdout); stop = true; }
            if (smc && !stop) printf("s\n");
            if (fd) break;
            if (leave && quiet > settle && snoop == snoops.size() && parked) break;
            if (stop && quiet == settle) for (unsigned a : looks) { t.look = a; t.eval(); printf("l %x %x %x\n", a, t.look_d, t.look_i); }
            if (commit || t.p_v || t.exc_v) alive = clocks;
            if (clocks > alive + 3000 || clocks > 100 * count + 20000) { printf("hang\n"); break; }
            if (done > count && !stop) { printf("limit\n"); break; }
        }
        if (!leave) for (unsigned a : touched) if (memcmp(&mem[a << 5], &old[a << 5], 32)) {
            printf("m %x ", a << 5);
            for (int i = 0; i < 32; i++) printf("%02x", mem[(a << 5) + i]);
            printf("\n");
        }
        printf(". %x %x %x", clocks, done, t.flags);
        for (int i = 0; i < 8; i++) printf(" %x", t.regs[i]);
        printf("\n");
        if (leave) continue;
        for (unsigned a : touched) memcpy(&mem[a << 5], &image[a << 5], 32);
        touched.clear();
    }
    FILE* e = fopen(av[2], "a");
    for (auto v : events) fprintf(e, "%llu ", v);
    fprintf(e, "\n");
}
