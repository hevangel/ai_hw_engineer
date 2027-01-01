#include "Vp2_mmx_alu.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>

// Assemble Intel mnemonics independently of the RTL opcode dispatch.
static bool native(unsigned op, uint64_t a, uint64_t b, uint64_t &out) {
#define MM(code, mnemonic) case code: \
    asm volatile("movq %1, %%mm0\n\tmovq %2, %%mm1\n\t" #mnemonic \
                 " %%mm1, %%mm0\n\tmovq %%mm0, %0\n\temms" \
                 : "=m"(out) : "m"(a), "m"(b) : "mm0", "mm1"); return true
    switch (op) {
        MM(0x60,punpcklbw); MM(0x61,punpcklwd); MM(0x62,punpckldq);
        MM(0x63,packsswb); MM(0x64,pcmpgtb); MM(0x65,pcmpgtw);
        MM(0x66,pcmpgtd); MM(0x67,packuswb); MM(0x68,punpckhbw);
        MM(0x69,punpckhwd); MM(0x6a,punpckhdq); MM(0x6b,packssdw);
        MM(0x74,pcmpeqb); MM(0x75,pcmpeqw); MM(0x76,pcmpeqd);
        MM(0xd1,psrlw); MM(0xd2,psrld); MM(0xd3,psrlq); MM(0xd5,pmullw);
        MM(0xd8,psubusb); MM(0xd9,psubusw); MM(0xdb,pand);
        MM(0xdc,paddusb); MM(0xdd,paddusw); MM(0xdf,pandn);
        MM(0xe1,psraw); MM(0xe2,psrad); MM(0xe5,pmulhw);
        MM(0xe8,psubsb); MM(0xe9,psubsw); MM(0xeb,por);
        MM(0xec,paddsb); MM(0xed,paddsw); MM(0xef,pxor);
        MM(0xf1,psllw); MM(0xf2,pslld); MM(0xf3,psllq); MM(0xf5,pmaddwd);
        MM(0xf8,psubb); MM(0xf9,psubw); MM(0xfa,psubd);
        MM(0xfc,paddb); MM(0xfd,paddw); MM(0xfe,paddd);
        default: out = 0; return false;
    }
#undef MM
}

int main(int argc, char **) {
    Vp2_mmx_alu dut;
    std::mt19937_64 rng(423);
    unsigned ops = 0, vectors = 0;
    auto check = [&](unsigned op, uint64_t a, uint64_t b) {
        uint64_t expected;
        bool valid = native(op, a, b, expected);
        dut.opcode = op;
        dut.a = a;
        dut.b = b;
        dut.eval();
        if (dut.valid != valid || dut.result != expected) {
            std::fprintf(stderr, "0f %02x a=%016lx b=%016lx got %u/%016lx expected %u/%016lx\n",
                         op, a, b, unsigned(dut.valid), uint64_t(dut.result), unsigned(valid), expected);
            std::exit(1);
        }
        vectors += valid;
        return valid;
    };
    const uint64_t edge[] = {0,1,7,8,15,16,17,31,32,33,63,64,65,256,1ULL<<48,
        ~0ULL,0x7f7f7f7f7f7f7f7f,0x8080808080808080,0x8000800080008000,
        0x7fff7fff7fff7fff,0x800000007fffffff,0x0123456789abcdef};
    for (unsigned op = 0; op < 256; ++op) {
        if (!check(op, ~0ULL, 1)) continue;
        ++ops;
        for (auto a : edge) for (auto b : edge) check(op, a, b);
        for (unsigned i = 0; i < 4096; ++i) {
            uint64_t a = rng(), b = rng();
            check(op, a, i % 4 ? b : b & 127);
        }
    }
    // Exercise every byte pair in every lane, with neighboring lanes
    // offset so a carry from a lower lane is independently observable.
    if (argc > 1) {
        for (unsigned op : {0x64,0x74,0xfc,0xf8,0xdc,0xd8,0xec,0xe8}) {
            for (unsigned x = 0; x < 256; ++x) for (unsigned y = 0; y < 256; ++y) {
                uint64_t a = 0, b = 0;
                for (unsigned i = 0; i < 8; ++i) {
                    a |= uint64_t((x+17*i)&255) << (8*i);
                    b |= uint64_t((y+31*i)&255) << (8*i);
                }
                check(op, a, b);
            }
        }
    }
    if (ops != 44) return 1;
    std::printf("PASS %u native MMX vectors, %u operations, %u rejected bytes\n",
                vectors, ops, 256-ops);
}
