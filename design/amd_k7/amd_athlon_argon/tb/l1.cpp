// Memory and the little that is still missing (predictor, microcode) around tb_l1.sv. Commands, one per line:
//   P flags eip seed count modes cr3 six-bases   a new program; FLAGS below; modes as in tb_l1.sv
//   B at target          a predicted branch: linear address of its last byte, target
//   H eip                where the next exception goes; without one the program ends
//   Z page               a page of zeros (physical page number, hex)
//   M address bytes      contents of memory (physical, hex)
//   X                    run
// Prints
//   R n eip r0..r7 flags   n instructions have retired; state after them
//   W address size data    a store writes; O address size data: the walker sets bits
//   E exception eip cr2 code
//   V cr3 | I linear       MOV CR3, INVLPG
//   . clocks situations    the end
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
#include <vector>
typedef unsigned u32;
typedef unsigned long long u64;
enum { M32 = 1, SLOW = 2, PROBES = 4, TRACE = 8, SHARED = 16, WARM = 32, CALM = 64 };

static Vtb_l1 t;
static unsigned char blob[65536];
struct Mem {
    std::unordered_map<u64, std::vector<unsigned char>> pages;
    unsigned char *at(u64 a) {
        auto &p = pages[a >> 12];
        if (p.empty()) { p.resize(4096); memcpy(p.data(), blob + (((a >> 12) * 0x1d3 & 15) << 12), 4096); }
        return &p[a & 4095];
    }
};
struct Req { int cmd; u64 line; bool v = false, refused = false; unsigned left = 0; int st = 0, when = 0; };

int main() {
    u32 x = 1;
    for (int i = 0; i < 65536; i++) { x = x * 1664525u + 1013904223u; blob[i] = x >> 24; }
    char cmd[8];
    Mem mem, ref;
    std::map<u32, u32> pred;
    std::deque<u32> handlers;
    unsigned flags = 0, eip = 0, seed = 0, count = 0, modes = 0, cr3 = 0;
    static char hex[70000];
    int number = 0;
    while (scanf("%7s", cmd) == 1) {
        if (*cmd == 'P') {
            if (scanf("%u %x %u %u %u %x", &flags, &eip, &seed, &count, &modes, &cr3) != 6) return 1;
            for (int i = 0; i < 6; i++) { u32 b; if (scanf("%u", &b) != 1) return 1; t.seg_base[i] = b; }
            t.seg_base[6] = t.seg_base[7] = 0;
            mem.pages.clear(); pred.clear(); handlers.clear();
        } else if (*cmd == 'B') { u32 a, b; if (scanf("%x %x", &a, &b) != 2) return 1; pred[a] = b; }
        else if (*cmd == 'H') { u32 a; if (scanf("%x", &a) != 1) return 1; handlers.push_back(a); }
        else if (*cmd == 'Z') { u64 a; if (scanf("%llx", &a) != 1) return 1; memset(mem.at(a << 12), 0, 4096); }
        else if (*cmd == 'M') {
            u64 a; if (scanf("%llx %69999s", &a, hex) != 2) return 1;
            for (int i = 0; hex[2 * i]; i++) { unsigned b; sscanf(hex + 2 * i, "%2x", &b); *mem.at(a + i) = b; }
        }
        if (*cmd != 'X') continue;

        ref.pages = mem.pages;
        std::mt19937 rng(seed);
        Req q[8];
        std::unordered_set<u64> lines;                  // that the processor has asked for
        std::vector<u64> recent;
        std::unordered_set<u64> owned;                  // lines that it may have changed
        t.d32 = flags & 1; t.modes = modes; t.tell = 0; t.stop = 0; t.rst_n = 0; t.go = 0; t.go_eip = eip; t.bp_taken = 0;
        t.mr_ready = 1; t.ma_v = 0; t.mw_ready = 1; t.pb_v = 0; t.tlb_flush = t.tlb_inv = 0;
        auto load_cr3 = [&](u32 v) {
            cr3 = v; t.cr3 = v >> 5; t.pdpte_v = 0;
            for (int i = 0; i < 3; i++) t.pdpte[i] = 0;
            if (modes >> 2 & 1) for (int i = 0; i < 4; i++) {
                u64 e; memcpy(&e, ref.at((v & ~31u) + 8 * i), 8);
                t.pdpte_v |= (e & 1) << i;
                for (int b = 0; b < 24; b++) if (e >> (12 + b) & 1) t.pdpte[(24 * i + b) / 32] |= 1u << (24 * i + b) % 32;
            }
        };
        load_cr3(cr3);
        for (int i = 0; i < 3; i++) { t.clk = 0; t.eval(); t.clk = 1; t.eval(); }
        t.rst_n = 1;
        t.tell = flags & TRACE ? 1 : 0; t.calm = flags & CALM ? 1 : 0;
        int c = 1, idle = 0, micro = 0, probing = 0, ending = 0, calm = 0;
        u64 seen = 0;
        unsigned done = 0, after = 0;
        bool state = false, fresh = false, quit = false, bad = false;
        u32 next = eip;
        u64 mw_got = 0; unsigned char mw_buf[64];
        std::vector<u64> flush;                         // at the end
        int mb = -1;                                    // the answer that is being sent
        int waiting = 1;                                // go in so many clocks
        #define FAIL(...) { printf("! "); printf(__VA_ARGS__); printf(" in clock %d\n", c); bad = true; break; }
        for (;; c++) {
            t.clock = c;
            t.go = 0; t.tlb_flush = t.tlb_inv = 0;
            if (waiting && --waiting == 0) { t.go = 1; t.go_eip = next; }
            // ---- Microcode of MOV CR3 and INVLPG: when everything before is written ----
            if (micro && t.quiet) {
                if (micro == 1) { t.tlb_inv = 1; t.tlb_lin = (u32)t.temp >> 12; printf("I %u\n", (u32)t.temp); }
                else { load_cr3(t.temp); t.tlb_flush = 1; printf("V %u\n", (u32)t.temp); }
                micro = 0; waiting = 1;
            }
            // ---- Memory ----
            t.ma_v = 0;
            if (mb < 0 || (flags & SLOW && rng() % 3 == 0)) {       // answers in any order, also mixed
                std::vector<int> can;
                for (int i = 0; i < 8; i++) if (q[i].v && c >= q[i].when && !(t.pb_v && q[i].line == t.pb_line && !q[i].st)) can.push_back(i);
                mb = can.empty() ? -1 : can[rng() % can.size()];
            }
            if (mb >= 0 && t.pb_v && q[mb].line == t.pb_line && !q[mb].st) mb = -1;
            if (mb >= 0 && !(flags & SLOW && rng() % 4 == 0)) {
                Req &r = q[mb];
                bool first = !r.st;
                if (first) {
                    switch (r.cmd) {
                        case 0: r.st = flags & SHARED && rng() % 2 ? 1 : 2; break;
                        case 1: r.st = 4; break;
                        case 2: r.st = r.refused ? 0 : 4; break;
                        default: r.st = 1;
                    }
                    if (r.st >= 2) owned.insert(r.line);
                }
                unsigned n;
                do n = rng() % 8; while (!(r.left >> n & 1));
                t.ma_v = 1; t.ma_id = mb; t.ma_n = n; t.ma_st = r.st;
                memcpy(&t.ma_d, mem.at(r.line << 6 | n << 3), 8);
                r.left &= ~(1u << n);
                if (flags & TRACE && first) printf("q %d %d %d\n", c, mb, r.st);
                if (r.cmd == 2 || !r.left) { r.v = false; mb = -1; }
            }
            t.mr_ready = !(flags & SLOW) || rng() % 4;
            t.mw_ready = !(flags & SLOW) || rng() % 3;
            if (!t.pb_v && !probing) {
                u64 l = 0; bool p = false, inv = false;
                if (ending == 2) {
                    if (!flush.empty()) { l = flush.back(); flush.pop_back(); p = inv = true; }
                    else ending = 3;
                } else if (flags & PROBES && !recent.empty() && rng() % 40 == 0) { l = recent[rng() % recent.size()]; p = true; inv = rng() % 2; }
                for (auto &r : q) if (r.v && r.line == l && r.st) p = false;
                if (p) { t.pb_v = 1; t.pb_line = l; t.pb_inv = inv; }
            }
            t.stop = ending != 0;
            // ---- Prediction ----
            t.clk = 0; t.eval();
            u32 pc = t.bp_eip + t.seg_base[1];
            auto p = pred.lower_bound(pc);
            t.bp_taken = p != pred.end() && (p->first ^ pc) < 16;
            if (t.bp_taken) { t.bp_last = p->first & 15; t.bp_target = p->second; }
            t.eval();
            seen |= t.seen;
            if (t.bad) FAIL("rule broken %x", t.bad);

            // ---- What the core did ----
            if (state) {
                if (!ending && fresh) {
                    printf("R %u %u", done, after);
                    for (int i = 0; i < 8; i++) printf(" %u", (u32)t.arch[i]);
                    printf(" %u\n", t.arch_f);
                }
                state = fresh = false;
                if (!ending && (quit || done >= count)) { ending = 1; t.calm = 1; }
            }
            if (ending == 1 && t.quiet) {
                bool busy = t.mr_v || t.mw_v;
                for (auto &r : q) busy = busy || r.v;
                if (!busy && !probing && !t.pb_v && ++calm > 40) { ending = 2; flush.assign(lines.begin(), lines.end()); std::sort(flush.begin(), flush.end()); }
                else if (busy) calm = 0;
            }
            if (ending == 3 && !t.pb_v && !t.mw_v) {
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
                    printf("W %llu %u %llu\n", a, be, d);
                    for (int i = 0; i < 8; i++) if (be >> i & 1) *ref.at(a + i) = d >> 8 * i;
                }
                if (!owned.count(a >> 6)) { printf("! write without the right at %llx\n", a); bad = true; }
            }
            if (bad) break;
            if (t.mr_v && t.mr_ready) {
                Req &r = q[t.mr_id];
                if (r.v) FAIL("request %d twice", t.mr_id);
                r = Req(); r.v = true; r.cmd = t.mr_cmd; r.line = t.mr_line; r.left = 255;
                r.when = c + (flags & SLOW ? 2 + rng() % (rng() % 8 ? 20 : 150) : 6);
                if (r.cmd != 2) for (auto &o : q) if (&o != &r && o.v && o.line == r.line) FAIL("line %llx twice", r.line);
                lines.insert(r.line);
                if (flags & TRACE) printf("Q %d %d %d %llu\n", c, t.mr_id, t.mr_cmd, r.line << 6);
                recent.push_back(r.line); if (recent.size() > 12) recent.erase(recent.begin());
            }
            if (t.mw_v && t.mw_ready) {
                u64 d = t.mw_d, l = t.mw_line; memcpy(mw_buf + 8 * t.mw_n, &d, 8); mw_got |= 1u << t.mw_n;
                if (mw_got == 255) {
                    if (flags & TRACE) printf("m %d %llu %d\n", c, l << 6, t.mw_probe);
                    mw_got = 0;
                    if (!owned.count(l)) FAIL("line %llx is written without the right", l);
                    // A probe that shares leaves the owner with the line; the other processor has a copy
                    if (memcmp(mw_buf, ref.at(l << 6), 64)) {
                        // It can have changed since then, but then only by writes after the line has left
                        if (t.mw_probe ? ending == 2 : 1) FAIL("line %llx is written with old data", l);
                    }
                    if (!t.mw_probe) { memcpy(mem.at(l << 6), mw_buf, 64); owned.erase(l); }
                    else if (probing == 2) { memcpy(mem.at(l << 6), mw_buf, 64); owned.erase(l); }
                    if (t.mw_probe) probing = 0;
                }
            }
            if (flags & TRACE && t.pb_done) printf("B %d %llu inv %d hit %d data %d\n", c, (u64)t.pb_line << 6, t.pb_inv, t.pb_hit, t.pb_data);
            if (t.pb_done) {
                if (!t.pb_v) FAIL("probe done twice");
                t.pb_v = 0;
                if (t.pb_inv) {
                    for (auto &r : q) if (r.v && r.line == t.pb_line && r.cmd == 2) r.refused = true;
                    if (!t.pb_data) owned.erase(t.pb_line);
                } else if (t.pb_hit) owned.erase(t.pb_line);        // it has to ask before it writes
                if (t.pb_data) { probing = t.pb_inv ? 2 : 1; owned.insert(t.pb_line); }
            }
            if (t.ret_v && t.instructions) { done += t.instructions; state = fresh = true; after = t.ret_eip; idle = 0; }
            if (t.exc_v && !ending) {
                u32 e = t.trap_eip;
                state = true;
                if (t.exc == 2 || t.exc == 3) { micro = t.exc == 2 ? 1 : 2; next = e; }
                else {
                    printf("E %u %u %u %u\n", t.exc, e, (u32)t.exc_cr2, t.exc_code);
                    if (t.exc == 1 || handlers.empty()) quit = true;
                    else { next = handlers.front(); handlers.pop_front(); waiting = 1 + rng() % 4; }
                }
            }
            if (t.redo) {
                u32 a = t.redo_eip + t.seg_base[1];
                pred.erase(pred.lower_bound(a), pred.lower_bound(a + 15));
            }
            t.clk = 1; t.eval();
            if (ending) idle = 0;
            if (++idle > 6000) FAIL("nothing retires");
            if (c > 3000000) FAIL("no end");
        }
        fflush(stdout);
        printf(". %d %llu\n", c, seen);
        number++;
    }
}
