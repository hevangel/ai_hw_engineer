// Self-checking Verilator testbench for Motorola MC68030.
// Verifies on-chip PMMU registers (TC, SRP, CRP, TT0, TT1, MMUSR) via PMOVE,
// PFLUSHA, privilege violations, Line-F traps for non-PMMU opcodes, CACR
// data-cache control bits, and MC68020/68010/68000 backward compatibility.

#include "Vmotorola_68030.h"
#include "Vmotorola_68030___024root.h"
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
static void wr64(uint32_t a, uint64_t v) { wr32(a, uint32_t(v >> 32)); wr32(a + 4, uint32_t(v & 0xFFFFFFFFu)); }
static uint16_t rd16(uint32_t a) { return (uint16_t(mem_rd8(a)) << 8) | uint16_t(mem_rd8(a + 1)); }
static uint32_t rd32(uint32_t a) { return (uint32_t(rd16(a)) << 16) | uint32_t(rd16(a + 2)); }
static uint64_t rd64(uint32_t a) { return (uint64_t(rd32(a)) << 32) | uint64_t(rd32(a + 4)); }

static int tests_run = 0;
static int tests_pass = 0;

static void check(bool cond, const char* name) {
    tests_run++;
    if (cond) { tests_pass++; std::printf("  PASS: %s\n", name); }
    else      { std::printf("  FAIL: %s\n", name); }
}

static void reset_cpu(Vmotorola_68030& dut, uint32_t pc, uint16_t sr, uint32_t isp = 0x0800) {
    auto* r = dut.rootp;
    dut.clk = 0; dut.rst_n = 0; dut.ipl_n = 7; dut.bus_data_i = 0;
    dut.eval(); dut.clk = 1; dut.eval(); dut.clk = 0; dut.rst_n = 1; dut.eval();
    for (int i = 0; i < 8; i++) r->motorola_68030__DOT__d_reg[i] = 0;
    for (int i = 0; i < 7; i++) r->motorola_68030__DOT__a_reg[i] = 0;
    r->motorola_68030__DOT__pc   = pc;
    r->motorola_68030__DOT__sr   = sr;
    r->motorola_68030__DOT__ssp  = isp;
    r->motorola_68030__DOT__msp  = 0x0c00;
    r->motorola_68030__DOT__usp  = 0x2000;
    r->motorola_68030__DOT__vbr  = 0;
    r->motorola_68030__DOT__cacr = 0;
    dut.eval();
}

static bool step_one(Vmotorola_68030& dut) {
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
    Vmotorola_68030 dut;
    auto* r = dut.rootp;

    std::printf("=== Motorola MC68030 verification ===\n");

    // 1. PMOVE (A0), TC and PMOVE TC, (A1)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__a_reg[0] = 0x3000;
    r->motorola_68030__DOT__a_reg[1] = 0x3100;
    wr32(0x3000, 0x80f04445u);
    wr16(0x1000, 0xf010); wr16(0x1002, 0x4000); // PMOVE (A0), TC
    wr16(0x1004, 0xf011); wr16(0x1006, 0x4200); // PMOVE TC, (A1)
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68030__DOT__mmu_tc == 0x80f04445u &&
          rd32(0x3100) == 0x80f04445u,
          "PMOVE write/read TC (32-bit)");

    // 2. PMOVE SRP (64-bit)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__a_reg[0] = 0x3000;
    r->motorola_68030__DOT__a_reg[1] = 0x3100;
    wr64(0x3000, 0x8000000200100000ULL);
    wr16(0x1000, 0xf010); wr16(0x1002, 0x4800); // PMOVE (A0), SRP
    wr16(0x1004, 0xf011); wr16(0x1006, 0x4a00); // PMOVE SRP, (A1)
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68030__DOT__mmu_srp == 0x8000000200100000ULL &&
          rd64(0x3100) == 0x8000000200100000ULL,
          "PMOVE write/read SRP (64-bit big-endian)");

    // 3. PMOVE CRP (64-bit)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__a_reg[0] = 0x3000;
    r->motorola_68030__DOT__a_reg[1] = 0x3100;
    wr64(0x3000, 0x8000000300200000ULL);
    wr16(0x1000, 0xf010); wr16(0x1002, 0x4c00); // PMOVE (A0), CRP
    wr16(0x1004, 0xf011); wr16(0x1006, 0x4e00); // PMOVE CRP, (A1)
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68030__DOT__mmu_crp == 0x8000000300200000ULL &&
          rd64(0x3100) == 0x8000000300200000ULL,
          "PMOVE write/read CRP (64-bit big-endian)");

    // 4. PMOVE TT0 and TT1 (32-bit)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__a_reg[0] = 0x3000;
    r->motorola_68030__DOT__a_reg[1] = 0x3010;
    r->motorola_68030__DOT__a_reg[2] = 0x3100;
    r->motorola_68030__DOT__a_reg[3] = 0x3110;
    wr32(0x3000, 0x403f8107u);
    wr32(0x3010, 0x807f8507u);
    wr16(0x1000, 0xf010); wr16(0x1002, 0x0800); // PMOVE (A0), TT0
    wr16(0x1004, 0xf011); wr16(0x1006, 0x0c00); // PMOVE (A1), TT1
    wr16(0x1008, 0xf012); wr16(0x100a, 0x0a00); // PMOVE TT0, (A2)
    wr16(0x100c, 0xf013); wr16(0x100e, 0x0e00); // PMOVE TT1, (A3)
    for (int i = 0; i < 4; i++) step_one(dut);
    check(r->motorola_68030__DOT__mmu_tt0 == 0x403f8107u &&
          r->motorola_68030__DOT__mmu_tt1 == 0x807f8507u &&
          rd32(0x3100) == 0x403f8107u &&
          rd32(0x3110) == 0x807f8507u,
          "PMOVE write/read TT0 and TT1 (32-bit)");

    // 5. PMOVE MMUSR (16-bit)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__a_reg[0] = 0x3000;
    r->motorola_68030__DOT__a_reg[1] = 0x3100;
    wr16(0x3000, 0x0c42);
    wr16(0x1000, 0xf010); wr16(0x1002, 0x6000); // PMOVE (A0), MMUSR
    wr16(0x1004, 0xf011); wr16(0x1006, 0x6200); // PMOVE MMUSR, (A1)
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68030__DOT__mmu_sr == 0x0c42 &&
          rd16(0x3100) == 0x0c42,
          "PMOVE write/read MMUSR (16-bit)");

    // 6. PFLUSHA increments atc_flush_cnt
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    wr16(0x1000, 0xf000); wr16(0x1002, 0x2400); // PFLUSHA
    wr16(0x1004, 0xf000); wr16(0x1006, 0x2400); // PFLUSHA
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68030__DOT__atc_flush_cnt == 2,
          "PFLUSHA increments ATC flush counter");

    // 7. PMOVE in user mode -> Privilege Violation (vec 8) via VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68030__DOT__vbr = 0x00010000;
    wr32(0x00010000 + 8 * 4, 0x00004000);
    wr16(0x1000, 0xf010); wr16(0x1002, 0x4000);
    check(step_one(dut) && r->motorola_68030__DOT__pc == 0x4000,
          "PMOVE user mode -> Privilege Violation (vec 8) via VBR");

    // 8. PFLUSHA in user mode -> Privilege Violation (vec 8) via VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68030__DOT__vbr = 0x00010000;
    wr32(0x00010000 + 8 * 4, 0x00004400);
    wr16(0x1000, 0xf000); wr16(0x1002, 0x2400);
    check(step_one(dut) && r->motorola_68030__DOT__pc == 0x4400,
          "PFLUSHA user mode -> Privilege Violation (vec 8) via VBR");

    // 9. Non-PMMU Line-F opcode (0xf200) -> Line-F trap (vec 11) via VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__vbr = 0x00020000;
    wr32(0x00020000 + 11 * 4, 0x00005000);
    wr16(0x1000, 0xf200);
    check(step_one(dut) && r->motorola_68030__DOT__pc == 0x5000,
          "Non-PMMU Line-F (0xf200) -> Line-F trap (vec 11) via VBR");

    // 10. MOVEC CACR with MC68030 data-cache control bits (ED, FD, WA, DBE)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__d_reg[0] = 0x00003111; // WA|DBE|ED|EI|IBE
    wr16(0x1000, 0x4e7b); wr16(0x1002, 0x0002); // MOVEC D0, CACR
    wr16(0x1004, 0x4e7a); wr16(0x1006, 0x1002); // MOVEC CACR, D1
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68030__DOT__cacr == 0x00003111 &&
          r->motorola_68030__DOT__d_reg[1] == 0x00003111,
          "MOVEC CACR retains MC68030 data-cache control bits");

    // 11. MC68020 backward compatibility: scaled index *8 + 32-bit addr + MULU.L
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68030__DOT__a_reg[0] = 0x14003000;
    r->motorola_68030__DOT__d_reg[1] = 3;
    r->motorola_68030__DOT__d_reg[2] = 0x00010000;
    r->motorola_68030__DOT__d_reg[3] = 0x00020003;
    wr16(0x1000, 0x45f0); wr16(0x1002, 0x1e04); // LEA (4, A0, D1.L*8), A2 -> 0x1400301c
    wr16(0x1004, 0x4c03); wr16(0x1006, 0x2404); // MULU.L D3, D4:D2 -> 0x2_00030000
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68030__DOT__a_reg[2] == 0x1400301c &&
          r->motorola_68030__DOT__d_reg[4] == 0x00000002 &&
          r->motorola_68030__DOT__d_reg[2] == 0x00030000,
          "MC68020 compat: scaled index (*8) + MULU.L 32x32->64");

    std::printf("\nTOTAL: %d / %d passed\n", tests_pass, tests_run);
    return (tests_pass == tests_run) ? 0 : 1;
}
