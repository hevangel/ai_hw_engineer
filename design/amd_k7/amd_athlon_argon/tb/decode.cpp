// The fetch in front of the decode pipeline. One program per input line:
//   FLAGS EIP SEED OFFSET LINES NPRED [AT TARGET]... HEXBYTES
// FLAGS: 1 CS.D, 2 SS.B, 4 EM, 8 TS, 16 MP, 32 holes in the fetch, stalls and late flushes, 64 random predecode bits,
//        128 predecode bits from another entry point, 256 page fault behind the program, 512 limit there,
//        1024 no end bit in the first 19 bytes, 2048 one instruction of 15 bytes without a prefix, whatever is there
// The program lies at OFFSET in memory and starts there. AT, TARGET: a predicted branch ends AT, offsets from the start.
// Prints the lines (tb_decode.sv), at most LINES, then "." and the number of redos.
#include "Vtb_decode.h"
#include "verilated.h"
#include <cstdio>
#include <cstring>
#include <map>
#include <random>

static Vtb_decode t;
static const int SIZE = 4096;
static int N = SIZE;                    // bytes in use
static unsigned char mem[SIZE], S[SIZE], E[SIZE], F[SIZE];

static void clock_() { t.clk = 0; t.eval(); t.clk = 1; t.eval(); }

static void predecode(int from) {
    for (int a = from & ~7; a < N; a += 8) {
        t.p_en = 1; t.p_start = a == (from & ~7); t.p_pos = from & 7;
        memcpy(&t.p_b, mem + a, 8);
        t.clk = 0; t.eval();
        for (int i = 0; i < 8; i++)
            if (a + i >= from) { S[a + i] = t.p_s >> i & 1; E[a + i] = t.p_e >> i & 1; F[a + i] = t.p_f >> i & 1; }
        t.clk = 1; t.eval();
    }
    t.p_en = 0;
}

int main() {
    unsigned flags, eip, seed, off, lines, npred;
    static char hex[2 * SIZE];
    t.rst_n = 0; t.print = 0; clock_(); t.rst_n = 1;
    while (scanf("%u %x %u %u %u %u", &flags, &eip, &seed, &off, &lines, &npred) == 6) {
        std::mt19937 rng(seed);
        std::map<int, int> pred;
        for (unsigned i = 0; i < npred; i++) { int a, b; scanf("%d %d", &a, &b); pred[a + off] = b + off; }
        scanf("%8191s", hex);
        int n = strlen(hex) / 2;
        N = (off + n + 80 + 7) & ~7;
        memset(mem, 0x90, N);
        for (int i = 0; i < n; i++) { unsigned v; sscanf(hex + 2 * i, "%2x", &v); mem[off + i] = v; }
        n += off;
        bool fault = flags & 768;
        if (fault) for (int i = n; i < N; i++) mem[i] = rng();
        t.d32 = flags & 1; t.ss32 = flags >> 1 & 1; t.em = flags >> 2 & 1; t.ts = flags >> 3 & 1; t.mp = flags >> 4 & 1;
        t.flush = 1; t.in_v = 0; t.out_ready = 0; clock_(); t.flush = 0;
        memset(S, 0, N); memset(E, 0, N); memset(F, 0, N);
        if (flags & 128) predecode(off + rng() % 8 + 1); else predecode(off);
        if (flags & 64) {
            int kind = rng() % 3;
            for (int i = 0; i < N; i++)
                if (kind == 0) { S[i] = rng() & 1; E[i] = rng() & 1; F[i] = rng() & 1; }
                else if (rng() % 12 == 0) { if (kind == 1 || rng() & 1) S[i] ^= 1; if (rng() & 1) E[i] ^= 1; else F[i] ^= 1; }
        }
        if (flags & 2048) for (unsigned i = off; i < off + 15 && i < unsigned(N); i++) { S[i] = i == off; E[i] = i == off + 14; F[i] = 0; }
        if (flags & 1024) for (unsigned i = off; i < off + 19 && i < unsigned(N); i++) E[i] = 0;
        t.flush = 1; clock_(); t.flush = 0;
        int at = off, redos = 0, redo_at = -1, wait = 0;    // a redo that has not been obeyed yet
        unsigned base = eip - off, got = 0;
        bool stop = false;
        t.print = 1;
        for (int idle = 0; !stop && got < lines && idle < 200; idle++) {
            // The window at `at`
            int next = at;
            t.in_v = 0;
            if (at >= 0 && at < N - 32 && !((flags & 32) && rng() % 4 == 0)) {
                int w = at & ~15, last = w + 15;
                t.in_v = 1; t.in_exc = 0; t.in_taken = 0; t.in_target = rng();
                if (fault && last >= n) { t.in_exc = flags & 256 ? 5 : 4; last = n; next = -1; }
                else {
                    next = last + 1;
                    auto p = pred.lower_bound(at);
                    if (p != pred.end() && p->first <= last) {
                        last = p->first; t.in_taken = 1; t.in_target = base + p->second; next = p->second;
                    }
                }
                t.in_eip = base + w; t.in_first = at & 15; t.in_last = last & 15;
                unsigned s = 0, e = 0, f = 0;
                for (int i = 0; i < 16; i++) { s |= S[w + i] << i; e |= E[w + i] << i; f |= F[w + i] << i; }
                memcpy(&t.in_b, mem + w, 16);
                t.in_s = s; t.in_e = e; t.in_f = f;
            }
            t.out_ready = !(flags & 32) || rng() % 4 != 0;
            t.clk = 0; t.eval();
            bool took = t.in_v && t.in_ready, line = t.out_v && t.out_ready;
            if (line) { idle = 0; got++; }
            // The flush may come some clocks after the redo. Until then no line may leave: it would be printed
            if (line && t.redo) { redo_at = int(t.redo_eip - base); wait = flags & 32 ? rng() % 6 : 0; }
            int again = wait-- > 0 ? -1 : redo_at;
            if (line && redo_at < 0 && (t.fault || (!fault && int(t.next_eip - base) >= n))) stop = true;
            t.flush = again >= 0;
            t.clk = 1; t.eval();
            t.flush = 0;
            if (took) at = next;
            if (again >= 0) {
                redos++;
                t.in_v = 0; t.out_ready = 0;
                pred.erase(pred.lower_bound(again), pred.lower_bound(again + 15));
                predecode(again);
                t.flush = 1; clock_(); t.flush = 0;
                at = again;
                redo_at = -1;
            }
        }
        t.print = 0;
        fflush(stdout);
        printf(". %d\n", redos);
    }
}
