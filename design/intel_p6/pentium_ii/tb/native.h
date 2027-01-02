#pragma once
#include <cstdint>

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
