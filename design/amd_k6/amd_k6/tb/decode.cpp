// Runs programs through the decoder. One program per input line:
//   FLAGS EIP SEED OFFSET HEXBYTES     FLAGS: 1 D, 2 B, 4 DF, 8 single, 16 NA, 32 UD, 64 FP error,
//                                        128 vary the number of valid bytes, 256 fault at the end,
//                                        512 the segment ends with the program
// One output line per clock with a group or prefix, and "." after the program.
#include "Vtb_decode.h"
#include <cstdio>
#include <cstring>
#include <random>

int main() {
    Vtb_decode t;
    unsigned flags, eip, seed, off;
    char hex[300];
    t.rst_n = 0; t.ready = 1; t.clk = 0; t.eval(); t.clk = 1; t.eval();
    t.rst_n = 1;
    while (scanf("%u %x %u %u %299s", &flags, &eip, &seed, &off, hex) == 5) {
        std::mt19937 rng(seed);
        unsigned n = strlen(hex) / 2;
        auto* m = reinterpret_cast<unsigned char*>(&t.mem);
        memset(m, 0xCC, 128);
        for (unsigned i = 0; i < n; i++) { unsigned v; sscanf(hex + 2 * i, "%2x", &v); m[off + i] = v; }
        n += off;
        t.cs_d = flags & 1; t.ss_b = flags >> 1 & 1; t.df = flags >> 2 & 1; t.single = flags >> 3 & 1;
        t.na = flags >> 4 & 1; t.ud = flags >> 5 & 1; t.err = flags >> 6 & 1;
        t.flush = 1; t.clk = 0; t.eval(); t.clk = 1; t.eval(); t.flush = 0;
        t.at = off; t.pc = eip;
        t.limit = flags & 512 ? eip + n - off - 1 : 0xffffffff;
        for (int idle = 0; idle < 60;) {
            unsigned left = n - t.at, a = left < 16 ? left : 16;
            if (flags & 128) a = rng() % (a + 1);
            t.avail = a;
            t.fault = (flags & 256) && a == left && left < 16;
            t.ready = !(flags & 128) || rng() % 4;
            t.clk = 0; t.eval();
            bool take = t.valid ? t.ready : t.used != 0;
            if (take) {
                printf("%d %d %d %d %d %d %d %d %d %x %x %x", t.valid, t.vector, t.branch, t.is_call, t.used,
                       t.ilen0, t.second, t.count, t.exc, t.ipc, t.br_seq, t.br_target);
                for (int i = 0; i < 4; i++) {
                    unsigned long long v = 0;
                    for (int k = 0; k < 38; k++) {
                        int b = i * 38 + k;
                        v |= (unsigned long long)(t.op[b / 32] >> (b % 32) & 1) << k;
                    }
                    printf(" %llx:%x", v, t.val[i]);
                }
                printf("\n");
                idle = 0;
            } else idle++;
            unsigned used = take ? t.used : 0;
            bool stop = take && t.valid && (t.vector || t.branch);
            t.clk = 1; t.eval();
            t.at += used; t.pc += used;
            if (!(flags & 1)) t.pc &= 0xffff;
            if (stop || (t.at >= n && !(flags & 768))) break;
        }
        printf(".\n");
    }
}
