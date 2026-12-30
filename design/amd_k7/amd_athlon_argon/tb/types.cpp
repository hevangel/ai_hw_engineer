// Drives tb_types.sv. Commands: R reset; T register value: write it, prints refused and what is read then; A address index flat
// four cd: prints type, RdMem, WrMem, whole; S kind device address bytes data: a store, prints the clock when it entered;
// N n: clocks; C: close; Y seed: the system is slow; E: until all is sent, then "."
#include "Vtb_types.h"
#include "verilated.h"
#include <cstdio>
#include <random>
typedef unsigned long long u64;
static Vtb_types t;
static int clocks = 0;
static bool slow = false;
static std::mt19937 rng;
static void step() {
    t.pw_ready = !slow || rng() % 3 == 0;
    t.clk = 0; t.eval();
    if (t.mg_done) t.mg_done = 0; else t.mg_done = t.mg_v && (!slow || rng() % 3 == 0);
    t.eval();
    if (t.pw_v && t.pw_ready)
        printf("P %d %d %llx %x %d %x %llx %d %d\n", clocks, t.pw_cmd, (u64)t.pw_a << 3, t.pw_mask, t.pw_n, t.pw_be, (u64)t.pw_d, t.pw_last, t.pw_io);
    t.clk = 1; t.eval(); clocks++;
}
int main() {
    char c[8];
    while (scanf("%7s", c) == 1) {
        if (*c == 'R') { t.rst_n = 0; t.we = t.w_v = t.close = t.cd = 0; slow = false; step(); step(); t.rst_n = 1; }
        if (*c == 'T') {
            if (scanf("%x %llx", &t.a, (u64 *)&t.d) != 2) return 1;
            t.we = 1; t.clk = 0; t.eval(); int bad = t.bad, known = t.known; step(); t.we = 0; t.eval();
            printf("T %d %d %llx\n", known, bad, (u64)t.q);
        }
        if (*c == 'A') {
            u64 a; int i, f, four, cd;
            if (scanf("%llx %d %d %d %d", &a, &i, &f, &four, &cd) != 5) return 1;
            t.page = a >> 12; t.pat = i; t.flat = f; t.four = four; t.cd = cd; t.clk = 0; t.eval();
            printf("A %d %d %d %d\n", t.mem >> 2, t.mem >> 1 & 1, t.mem & 1, t.whole);
        }
        if (*c == 'S') {
            int k, io; u64 a, d; unsigned be;
            if (scanf("%d %d %llx %x %llx", &k, &io, &a, &be, &d) != 5) return 1;
            t.w_v = 1; t.w_kind = k; t.w_io = io; t.w_a = a >> 3; t.w_be = be; t.w_d = d;
            for (;;) { t.clk = 0; t.eval(); bool ok = t.w_ok; if (ok) printf("S %d\n", clocks); step(); if (ok) break; }
            t.w_v = 0;
        }
        if (*c == 'X') {                            // check bits: all single and double errors of n random words
            int n, count = 0;
            if (scanf("%d", &n) != 1) return 1;
            while (n--) for (int i = -1; i < 72; i++) for (int j = i; j < 72; j++) {
                if (i < 0 && j >= 0) break;
                t.e_d = (u64)rng() << 32 | rng();
                t.e_x[0] = t.e_x[1] = t.e_x[2] = 0;
                if (i >= 0) { t.e_x[i / 32] ^= 1u << i % 32; if (j != i) t.e_x[j / 32] ^= 1u << j % 32; }
                t.eval(); count++;
                int bits = i < 0 ? 0 : i == j ? 1 : 2;
                if (t.e_one != (bits == 1) || t.e_two != (bits == 2) || (bits < 2 && t.e_q != t.e_d)) { printf("X %d %d wrong\n", i, j); return 0; }
            }
            printf("X %d\n", count);
        }
        if (*c == 'N') { int n; if (scanf("%d", &n) != 1) return 1; while (n--) step(); }
        if (*c == 'C') { t.close = 1; step(); t.close = 0; }
        if (*c == 'Y') { unsigned s; if (scanf("%u", &s) != 1) return 1; slow = true; rng.seed(s); }
        if (*c == 'E') { t.close = 1; do step(); while (!t.empty); t.close = 0; printf(".\n"); }
    }
}
