// Self-checking Verilator testbench for Motorola MC68020.
// Verifies full 32-bit address bus, SR.M / MSP / ISP / USP banking,
// MOVEC (CACR, CAAR, MSP, ISP), scaled brief-extension indexing (*1/*2/*4/*8),
// BRA.L / BSR.L, EXTB.L, LINK.L, MULU.L / MULS.L (32 & 64-bit),
// DIVU.L / DIVS.L (32 & 64-bit, divide-by-zero via VBR), and MC68010 compat.

#include "Vmotorola_68020.h"
#include "Vmotorola_68020___024root.h"
#include "verilated.h"

#include <cstdint>
#include <cstdio>
#include <unordered_map>

static std::unordered_map<uint32_t, uint8_t> mem;

static uint8_t mem_rd8(uint32_t a) {
    auto it = mem.find(a);
    return (it == mem.end()) ? 0 : it->second;
}
static void mem_wr8(uint32_t a, uint8_t v) { mem[a] = v; }
static void wr16(uint32_t a, uint16_t v) { mem_wr8(a, uint8_t(v >> 8)); mem_wr8(a + 1, uint8_t(v & 0xFF)); }
static void wr32(uint32_t a, uint32_t v) { wr16(a, uint16_t(v >> 16)); wr16(a + 2, uint16_t(v & 0xFFFF)); }
static uint16_t rd16(uint32_t a) { return (uint16_t(mem_rd8(a)) << 8) | uint16_t(mem_rd8(a + 1)); }
static uint32_t rd32(uint32_t a) { return (uint32_t(rd16(a)) << 16) | uint32_t(rd16(a + 2)); }

static int tests_run = 0;
static int tests_pass = 0;

static void check(bool cond, const char* name) {
    tests_run++;
    if (cond) { tests_pass++; std::printf("  PASS: %s\n", name); }
    else      { std::printf("  FAIL: %s\n", name); }
}

static void reset_cpu(Vmotorola_68020& dut, uint32_t pc, uint16_t sr, uint32_t isp = 0x0800, uint32_t msp = 0x0c00, uint32_t usp = 0x2000) {
    auto* r = dut.rootp;
    dut.clk = 0; dut.rst_n = 0; dut.ipl_n = 7; dut.bus_data_i = 0;
    dut.eval(); dut.clk = 1; dut.eval(); dut.clk = 0; dut.rst_n = 1; dut.eval();
    for (int i = 0; i < 8; i++) r->motorola_68020__DOT__d_reg[i] = 0;
    for (int i = 0; i < 7; i++) r->motorola_68020__DOT__a_reg[i] = 0;
    r->motorola_68020__DOT__pc   = pc;
    r->motorola_68020__DOT__sr   = sr;
    r->motorola_68020__DOT__ssp  = isp;
    r->motorola_68020__DOT__msp  = msp;
    r->motorola_68020__DOT__usp  = usp;
    r->motorola_68020__DOT__vbr  = 0;
    r->motorola_68020__DOT__sfc  = 0;
    r->motorola_68020__DOT__dfc  = 0;
    r->motorola_68020__DOT__cacr = 0;
    r->motorola_68020__DOT__caar = 0;
    dut.eval();
}

static bool step_one(Vmotorola_68020& dut) {
    for (int cyc = 0; cyc < 300; cyc++) {
        uint32_t ba = dut.bus_addr;
        dut.bus_data_i = (uint16_t(mem_rd8(ba)) << 8) | uint16_t(mem_rd8(ba + 1));
        dut.eval();
        dut.clk = 1;
        dut.eval();
        if (dut.bus_we) {
            uint32_t wa = dut.bus_addr;
            mem_wr8(wa, uint8_t(dut.bus_data_o >> 8));
            mem_wr8(wa + 1, uint8_t(dut.bus_data_o & 0xFF));
        } else if (dut.bus_bwe) {
            mem_wr8(dut.bus_addr, uint8_t(dut.bus_data_o & 0xFF));
        }
        bool done = dut.done_o != 0;
        dut.clk = 0;
        dut.eval();
        if (done) return true;
    }
    return false;
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vmotorola_68020 dut;
    auto* r = dut.rootp;

    std::printf("=== Motorola MC68020 verification ===\n");

    // 1. MOVEC write/read CACR, CAAR, MSP, ISP
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68020__DOT__d_reg[0] = 0x00000105; // CACR
    r->motorola_68020__DOT__d_reg[1] = 0x12345678; // CAAR
    r->motorola_68020__DOT__d_reg[2] = 0x00004000; // MSP
    r->motorola_68020__DOT__d_reg[3] = 0x00005000; // ISP
    wr16(0x1000, 0x4e7b); wr16(0x1002, 0x0002); // MOVEC D0, CACR
    wr16(0x1004, 0x4e7b); wr16(0x1006, 0x1802); // MOVEC D1, CAAR
    wr16(0x1008, 0x4e7b); wr16(0x100a, 0x2803); // MOVEC D2, MSP
    wr16(0x100c, 0x4e7b); wr16(0x100e, 0x3804); // MOVEC D3, ISP
    wr16(0x1010, 0x4e7a); wr16(0x1012, 0x4002); // MOVEC CACR, D4
    wr16(0x1014, 0x4e7a); wr16(0x1016, 0x5802); // MOVEC CAAR, D5
    wr16(0x1018, 0x4e7a); wr16(0x101a, 0x6803); // MOVEC MSP, D6
    wr16(0x101c, 0x4e7a); wr16(0x101e, 0x7804); // MOVEC ISP, D7
    for (int i = 0; i < 8; i++) step_one(dut);
    check(r->motorola_68020__DOT__d_reg[4] == 0x00000105 &&
          r->motorola_68020__DOT__d_reg[5] == 0x12345678 &&
          r->motorola_68020__DOT__d_reg[6] == 0x00004000 &&
          r->motorola_68020__DOT__d_reg[7] == 0x00005000,
          "MOVEC write/read CACR, CAAR, MSP, ISP");

    // 2. SR.M stack pointer banking (MSP when S=1, M=1)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x3700, 0x0800, 0x0c00, 0x2000); // S=1, M=1
    r->motorola_68020__DOT__d_reg[0] = 0xcafebabe;
    wr16(0x1000, 0x2f00); // MOVE.L D0, -(A7) -> pushes onto MSP
    check(step_one(dut) &&
          r->motorola_68020__DOT__msp == 0x0bfc &&
          r->motorola_68020__DOT__ssp == 0x0800 &&
          rd32(0x0bfc) == 0xcafebabe,
          "SR.M=1 banks A7 to MSP without touching ISP");

    // 3. Scaled index addressing (*8) in LEA + 32-bit address bus
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68020__DOT__a_reg[0] = 0x12003000;
    r->motorola_68020__DOT__d_reg[1] = 0x00000005;
    wr16(0x1000, 0x45f0); wr16(0x1002, 0x1e04); // LEA (4, A0, D1.L*8), A2
    wr16(0x1004, 0x765a);                       // MOVEQ #$5a, D3
    wr16(0x1006, 0x2483);                       // MOVE.L D3, (A2) -> 32-bit addr 0x1200302c
    for (int i = 0; i < 3; i++) step_one(dut);
    check(r->motorola_68020__DOT__a_reg[2] == 0x1200302c &&
          rd32(0x1200302c) == 0x0000005a,
          "Scaled index (*8) + full 32-bit address bus access (0x1200302c)");

    // 4. BRA.L and BSR.L (32-bit displacement)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    wr16(0x1000, 0x60ff); wr32(0x1002, 0x00020000); // BRA.L +0x20000 -> 0x21002
    wr16(0x21002, 0x61ff); wr32(0x21004, 0xfffdfffe); // BSR.L -> 0x21004 - 0x20002 = 0x1002
    check(step_one(dut) &&
          r->motorola_68020__DOT__pc == 0x21002 &&
          step_one(dut) &&
          r->motorola_68020__DOT__pc == 0x1002 &&
          r->motorola_68020__DOT__ssp == 0x07fc &&
          rd32(0x07fc) == 0x21008,
          "BRA.L and BSR.L 32-bit displacements");

    // 5. EXTB.L Dn
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68020__DOT__d_reg[0] = 0x123456f0;
    r->motorola_68020__DOT__d_reg[1] = 0x12345605;
    wr16(0x1000, 0x49c0); // EXTB.L D0 -> 0xfffffff0, N=1
    wr16(0x1002, 0x49c1); // EXTB.L D1 -> 0x00000005, N=0
    check(step_one(dut) && r->motorola_68020__DOT__d_reg[0] == 0xfffffff0 &&
          (r->motorola_68020__DOT__sr & 0x0f) == 0x08 &&
          step_one(dut) && r->motorola_68020__DOT__d_reg[1] == 0x00000005 &&
          (r->motorola_68020__DOT__sr & 0x0f) == 0x00,
          "EXTB.L negative and positive sign-extension");

    // 6. LINK.L An, #d32 + UNLK
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    r->motorola_68020__DOT__a_reg[6] = 0x11223344;
    wr16(0x1000, 0x480e); wr32(0x1002, 0xffffff00); // LINK.L A6, #-256
    wr16(0x1006, 0x4e5e);                           // UNLK A6
    check(step_one(dut) &&
          r->motorola_68020__DOT__a_reg[6] == 0x07fc &&
          r->motorola_68020__DOT__ssp == 0x06fc &&
          rd32(0x07fc) == 0x11223344 &&
          step_one(dut) &&
          r->motorola_68020__DOT__a_reg[6] == 0x11223344 &&
          r->motorola_68020__DOT__ssp == 0x0800,
          "LINK.L #-256 and UNLK round-trip");

    // 7. MULU.L 32x32 -> 32 and 32x32 -> 64
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68020__DOT__d_reg[0] = 0x00010000;
    r->motorola_68020__DOT__d_reg[1] = 0x00020003;
    wr16(0x1000, 0x4c01); wr16(0x1002, 0x0402); // MULU.L D1, D2:D0 -> 0x00000002_00030000
    check(step_one(dut) &&
          r->motorola_68020__DOT__d_reg[2] == 0x00000002 &&
          r->motorola_68020__DOT__d_reg[0] == 0x00030000 &&
          (r->motorola_68020__DOT__sr & 0x0f) == 0x00,
          "MULU.L 32x32 -> 64-bit Dh:Dl");

    // 8. MULS.L 32x32 -> 32 with overflow flag
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68020__DOT__d_reg[0] = 0x40000000;
    r->motorola_68020__DOT__d_reg[1] = 0x00000004;
    wr16(0x1000, 0x4c01); wr16(0x1002, 0x0800); // MULS.L D1, D0 (overflow -> V=1)
    check(step_one(dut) &&
          r->motorola_68020__DOT__d_reg[0] == 0x00000000 &&
          (r->motorola_68020__DOT__sr & 0x0f) == 0x06, // Z=1, V=1
          "MULS.L 32x32 -> 32-bit overflow sets V");

    // 9. DIVU.L 64/32 -> Dq, Dr
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68020__DOT__d_reg[2] = 0x00000001; // high
    r->motorola_68020__DOT__d_reg[0] = 0x00000005; // low (0x1_0000_0005)
    r->motorola_68020__DOT__d_reg[1] = 0x00010000; // divisor
    wr16(0x1000, 0x4c41); wr16(0x1002, 0x0402); // DIVU.L D1, D2:D0 -> q=0x10000, r=5
    check(step_one(dut) &&
          r->motorola_68020__DOT__d_reg[0] == 0x00010000 &&
          r->motorola_68020__DOT__d_reg[2] == 0x00000005,
          "DIVU.L 64/32 -> Dq, Dr");

    // 10. DIVS.L 32/32 signed + divide-by-zero via VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68020__DOT__d_reg[0] = uint32_t(-100);
    r->motorola_68020__DOT__d_reg[1] = 7;
    wr16(0x1000, 0x4c41); wr16(0x1002, 0x0802); // DIVS.L D1, D2:D0 -> q=-14, r=-2
    check(step_one(dut) &&
          r->motorola_68020__DOT__d_reg[0] == uint32_t(-14) &&
          r->motorola_68020__DOT__d_reg[2] == uint32_t(-2),
          "DIVS.L 32/32 signed quotient and remainder");

    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    r->motorola_68020__DOT__vbr = 0x00030000;
    wr32(0x00030000 + 5 * 4, 0x00009000);
    r->motorola_68020__DOT__d_reg[0] = 42;
    r->motorola_68020__DOT__d_reg[1] = 0;
    wr16(0x1000, 0x4c41); wr16(0x1002, 0x0800); // DIVS.L D1, D0 (div by zero)
    check(step_one(dut) && r->motorola_68020__DOT__pc == 0x9000,
          "DIVS.L divide-by-zero traps to vector 5 via VBR");

    // 11. MC68010/68000 compatibility: RTD #-4
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000, 0x0800, 0x0c00, 0x2000);
    wr32(0x2000, 0x00003330);
    wr16(0x1000, 0x4e74); wr16(0x1002, 0xfffc);
    check(step_one(dut) &&
          r->motorola_68020__DOT__pc == 0x3330 &&
          r->motorola_68020__DOT__usp == 0x2000,
          "MC68010 compat: RTD #-4");

    std::printf("\nTOTAL: %d / %d passed\n", tests_pass, tests_run);
    return (tests_pass == tests_run) ? 0 : 1;
}
