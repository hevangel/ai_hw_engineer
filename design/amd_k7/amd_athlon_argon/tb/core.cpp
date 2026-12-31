// Fetch and load/store unit around the integer core. One program per input line:
//   FLAGS EIP SEED COUNT NPRED [AT TARGET]... BASE*6 HEXBYTES
// FLAGS: 1 CS.D and SS.B, 2 loads miss at random, 4 some pages fault, 8 trace, 16 holes in the fetch
// AT, TARGET: a predicted branch ends AT, offsets from the start. The program ends after COUNT instructions or at an exception.
// Prints
//   R n eip r0..r7 flags   n instructions have retired; state after them
//   W address size data    a store writes the cache
//   E exception eip        and the state after it as an R line
//   . clocks situations    the end
//
// The load/store unit has the stages of OPT table 6: S up to two in program order, in the clock of the address if nothing
// older waits; loaded data two clocks later; one more clock until hit, miss or fault is known. Memory has at every address
// the bytes of a fixed pattern; test_core.py makes the same.
#include "Vtb_core.h"
#include "verilated.h"
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <random>
#include <unordered_map>
#include <vector>
using std::vector;
typedef unsigned u32;

static Vtb_core t;
static const int SIZE = 8192;
static unsigned char mem[SIZE], S[SIZE], E[SIZE], F[SIZE], blob[65536];
static int N;
static std::unordered_map<u32, unsigned char> written;
static unsigned char byte_at(u32 a) {
    auto i = written.find(a);
    if (i != written.end()) return i->second;
    return blob[((a >> 12) * 0x1d3 & 15) << 12 | (a & 4095)];
}
static bool faults(u32 a) { return ((a >> 12) * 0x9e3779b1u >> 28) == 0; }

static void predecode(int from) {
    for (int a = from & ~7; a < N; a += 8) {
        t.p_en = 1; t.p_start = a == (from & ~7); t.p_pos = from & 7;
        memcpy(&t.p_b, mem + a, 8);
        t.pclk = 0; t.eval();
        for (int i = 0; i < 8; i++)
            if (a + i >= from) { S[a + i] = t.p_s >> i & 1; E[a + i] = t.p_e >> i & 1; F[a + i] = t.p_f >> i & 1; }
        t.pclk = 1; t.eval();
    }
    t.p_en = 0;
}

struct Access {
    unsigned tag, d, size;
    bool ld, st, own, av = false, dv = false, passed = false, told = false;
    u32 addr = 0, data = 0;
    int when = 0;                       // clock of $, or of the next attempt
};
static unsigned field(unsigned v, int k, int w) { return v >> (k * w) & ((1u << w) - 1); }

int main() {
    u32 x = 1;
    for (int i = 0; i < 65536; i++) { x = x * 1664525u + 1013904223u; blob[i] = x >> 24; }
    unsigned flags, eip, seed, count; int npred;
    while (scanf("%u %x %u %u %d", &flags, &eip, &seed, &count, &npred) == 5) {
        std::map<int, int> pred;
        for (int i = 0, a, b; i < npred; i++) { if (scanf("%d %d", &a, &b) != 2) return 1; pred[a] = b; }
        u32 bases[6];
        for (int i = 0; i < 6; i++) if (scanf("%u", &bases[i]) != 1) return 1;
        static char hex[2 * SIZE]; if (scanf("%s", hex) != 1) return 1;
        int n = strlen(hex) / 2, off = eip & 15;
        std::mt19937 rng(seed);
        N = (off + n + 80) & ~15;
        memset(mem, 0x90, sizeof mem);
        for (int i = 0; i < n; i++) { unsigned b; sscanf(hex + 2 * i, "%2x", &b); mem[off + i] = b; }
        written.clear();
        std::deque<Access> q;
        t.d32 = flags & 1; t.tell = 0; t.rst_n = 0; t.flush = 1; t.in_v = 0; t.ld_v = 0; t.ld_miss = 0; t.st_v = 0; t.ls_free = 12;
        for (int i = 0; i < 6; i++) t.seg_base[i] = bases[i];
        t.seg_base[6] = t.seg_base[7] = 0;
        for (int i = 0; i < 2; i++) { t.pclk = 0; t.clk = 0; t.eval(); t.clk = 1; t.pclk = 1; t.eval(); }
        t.rst_n = 1;
        predecode(off);
        t.flush = 0;
        int at = off;
        unsigned base = eip - off, done = 0, resp_tag[2] = {0, 0};
        bool resp[2] = {false, false}, resp_miss[2] = {false, false}, state = false, trapped = false;
        unsigned resp_exc[2] = {0, 0}, after = 0;
        t.tell = flags >> 3 & 1;
        int c = 1, idle = 0;
        unsigned seen = 0;
        for (;; c++) {
            t.clock = c;
            // ---- Fetch ----
            int next = at;
            t.in_v = 0;
            if (at >= 0 && at < N - 32 && !((flags & 16) && rng() % 4 == 0)) {
                int w = at & ~15, last = w + 15;
                t.in_v = 1; t.in_taken = 0;
                next = last + 1;
                auto p = pred.lower_bound(at - off);
                if (p != pred.end() && p->first + off <= last) {
                    last = p->first + off; t.in_taken = 1; t.in_target = eip + p->second; next = p->second + off;
                }
                t.in_eip = base + w; t.in_first = at & 15; t.in_last = last & 15;
                unsigned s = 0, e = 0, f = 0;
                for (int i = 0; i < 16; i++) { s |= S[w + i] << i; e |= E[w + i] << i; f |= F[w + i] << i; }
                memcpy(&t.in_b, mem + w, 16);
                t.in_s = s; t.in_e = e; t.in_f = f;
            }
            // ---- Load/store unit: what it says in this clock ----
            t.ld_miss = 0; t.ld_exc = 0;
            for (int p = 0; p < 2; p++) if (resp[p]) {
                if (resp_miss[p]) t.ld_miss |= 1 << p;
                t.ld_exc |= resp_exc[p] << 4 * p;
                for (size_t i = 0; i < q.size(); i++) if (q[i].tag == resp_tag[p] && q[i].ld) {
                    if (resp_miss[p]) q[i].when = c + (rng() % 8 ? rng() % 12 : rng() % 100);
                    else { q[i].ld = false; q[i].when = c; if (!q[i].st) q.erase(q.begin() + i); }
                    break;
                }
                resp[p] = false;
            }
            t.ld_v = 0; t.st_v = 0; t.st_exc = 0; t.st_tag = 0; t.ld_tag = 0; t.ld_own = 0; t.ld_d = 0;
            int port = 0, sport = 0;
            for (size_t i = 0; i < q.size(); i++) {
                Access &a = q[i];
                if (!a.passed || c < a.when) continue;
                bool bad = false;
                for (unsigned b = 0; b < a.size; b++) bad = bad || ((flags & 4) && faults(a.addr + b));
                if (a.ld && port < 2) {
                    bool wait = (flags & 2) && rng() % 4 == 0;
                    u32 v = 0;
                    for (unsigned b = 0; b < a.size && b < 4; b++) {
                        u32 z = byte_at(a.addr + b);
                        for (size_t j = 0; j < i; j++)
                            if (q[j].st && a.addr + b - q[j].addr < q[j].size) {
                                if (q[j].dv) z = q[j].data >> 8 * (a.addr + b - q[j].addr) & 255; else wait = true;
                            }
                        v |= z << 8 * b;
                    }
                    t.ld_v |= 1 << port; t.ld_own |= a.own << port; t.ld_tag |= a.tag << 7 * port; t.ld_d |= a.d << 5 * port;
                    ((u32 *)&t.ld_data)[port] = (wait || bad) && !(flags & 8) ? rng() : v;
                    resp[port] = true; resp_tag[port] = a.tag; resp_miss[port] = wait; resp_exc[port] = !wait && bad ? 5 : 0;
                    a.when = 1 << 30;
                    port++;
                } else if (!a.ld && (!a.st || a.dv) && !a.told && sport < 2 && a.when != 1 << 30 && !((flags & 2) && rng() % 4 == 0)) {
                    t.st_v |= 1 << sport; t.st_tag |= a.tag << 7 * sport; t.st_exc |= (a.st && bad ? 5 : 0) << 4 * sport;
                    a.told = true;
                    sport++;
                }
            }
            unsigned waiting = 0;
            for (auto &a : q) waiting += !a.passed;
            t.ls_free = 12 - waiting;
            t.flush = 0;
            t.clk = 0; t.eval();
            seen |= t.seen;
            if (t.rst_n && t.bad) { printf("! rule broken %d\n", c); break; }
            // ---- What the core did ----
            if (state) {
                printf("R %u %u", done, after);
                for (int i = 0; i < 8; i++) printf(" %u", (u32)t.arch[i]);
                printf(" %u\n", t.arch_f);
                state = false;
                if (trapped || done >= count) break;
            }
            for (int k = 0; k < 3; k++) {
                if (t.la_v >> k & 1) for (auto &a : q) if (a.tag == (t.la_tag >> 7 * k & 127)) { a.av = true; a.addr = t.la_lin[k]; }
                if (t.sd_v >> k & 1) for (auto &a : q) if (a.tag == (t.sd_tag >> 7 * k & 127)) { a.dv = true; a.data = t.sd_data[k]; }
            }
            int sent = 0;
            for (auto &a : q) if (!a.passed) {
                if (!a.av || sent == 2) break;
                a.passed = true; a.when = c + 2; sent++;
                if (flags & 8) printf("S %d %u\n", c, a.tag);
            }
            for (int k = 0; k < 3; k++) if (t.ls_v >> k & 1) {
                Access a;
                a.tag = t.ls_tag >> 7 * k & 127; a.d = t.ls_d >> 5 * k & 31; a.size = 1 << field(t.ls_msz, k, 3);
                a.ld = t.ls_ld >> k & 1; a.st = t.ls_st >> k & 1; a.own = t.ls_own >> k & 1;
                q.push_back(a);
            }
            if (t.ret_v) {
                done += t.instructions;
                for (int k = 0; k < 3; k++) if (t.ret >> k & 1) {
                    if (t.ret_st >> k & 1) {
                        bool ok = false;
                        for (size_t i = 0; i < q.size(); i++) if (q[i].tag == (unsigned(t.ret_line) << 2 | k) && q[i].st) {
                            Access &a = q[i];
                            ok = a.told && i == 0;
                            for (unsigned b = 0; b < a.size; b++) written[a.addr + b] = a.data >> 8 * b;
                            u32 v = a.size == 4 ? a.data : a.data & ((1u << 8 * a.size) - 1);
                            printf("W %u %u %u\n", a.addr, a.size, v);
                            q.erase(q.begin() + i);
                            break;
                        }
                        if (!ok) printf("! store %d %d\n", c, t.ret_line << 2 | k);
                    }
                    for (size_t i = 0; i < q.size(); i++)       // prefetches
                        if (q[i].tag == (unsigned(t.ret_line) << 2 | k)) { q.erase(q.begin() + i); break; }
                }
                if (t.instructions) { state = true; after = t.ret_eip; idle = 0; }
            }
            if (t.trap) { printf("E %u %u\n", t.trap_exc, (u32)t.trap_eip); trapped = true; state = true; }
            if (t.kill_v) {
                auto age = [&](unsigned g) { return (((g >> 2) + 24 - t.head) % 24) << 2 | (g & 3); };
                for (size_t i = q.size(); i-- > 0;)
                    if (t.kill_all || age(q[i].tag) > age(t.kill_tag)) q.erase(q.begin() + i);
            }
            bool took = t.in_v && t.in_ready;
            int again = -1;
            if (t.redirect) again = int(t.redirect_eip - base);
            else if (t.redo) {
                again = int(t.redo_eip - base);
                pred.erase(pred.lower_bound(again - off), pred.lower_bound(again - off + 15));
            }
            bool go = t.redirect || t.redo || t.trap;
            t.flush = go; t.eval();
            bool redo = t.redo && !t.redirect;
            t.clk = 1; t.eval();
            if (took) at = next;
            if (go) {
                at = again >= 0 && again < N ? again : -1;
                if (redo && at >= 0) predecode(at);
            }
            if (++idle > 2000) { printf("! nothing retires\n"); break; }
        }
        fflush(stdout);
        printf(". %d %u\n", c, seen);
    }
}
