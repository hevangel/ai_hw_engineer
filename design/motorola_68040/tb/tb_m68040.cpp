// Self-checking Verilator testbench for Motorola MC68040.
// Verifies MOVEC (TC, ITT0/1, DTT0/1, MMUSR, URP, SRP; CAAR removed),
// CINV*/CPUSH* cache control, PFLUSH*, MOVE16 (all forms), privilege
// violations, Line-F FPU trap, and MC68020/68030 backward compatibility.

#include "Vmotorola_68040.h"
#include "Vmotorola_68040___024root.h"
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

static void reset_cpu(Vmotorola_68040& dut, uint32_t pc, uint16_t sr, uint32_t isp = 0x0800) {
    auto* r = dut.rootp;
    dut.clk = 0; dut.rst_n = 0; dut.ipl_n = 7; dut.bus_data_i = 0;
    dut.eval(); dut.clk = 1; dut.eval(); dut.clk = 0; dut.rst_n = 1; dut.eval();
    for (int i = 0; i < 8; i++) r->motorola_68040__DOT__d_reg[i] = 0;
    for (int i = 0; i < 7; i++) r->motorola_68040__DOT__a_reg[i] = 0;
    r->motorola_68040__DOT__pc              = pc;
    r->motorola_68040__DOT__sr              = sr;
    r->motorola_68040__DOT__ssp             = isp;
    r->motorola_68040__DOT__msp             = 0x0c00;
    r->motorola_68040__DOT__usp             = 0x2000;
    r->motorola_68040__DOT__vbr             = 0;
    r->motorola_68040__DOT__icache_inv_cnt  = 0;
    r->motorola_68040__DOT__dcache_inv_cnt  = 0;
    r->motorola_68040__DOT__dcache_push_cnt = 0;
    r->motorola_68040__DOT__atc_flush_cnt   = 0;
    dut.eval();
}

static bool step_one(Vmotorola_68040& dut) {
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
    Vmotorola_68040 dut;
    auto* r = dut.rootp;

    std::printf("=== Motorola MC68040 verification ===\n");

    // 1. MOVEC write/read TC, ITT0, ITT1, DTT0, DTT1, MMUSR, URP, SRP
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68040__DOT__d_reg[0] = 0x0000c000u; // TC
    r->motorola_68040__DOT__d_reg[1] = 0x403fc060u; // ITT0
    r->motorola_68040__DOT__d_reg[2] = 0x803fc060u; // ITT1
    r->motorola_68040__DOT__d_reg[3] = 0x403fc040u; // DTT0
    r->motorola_68040__DOT__d_reg[4] = 0x803fc040u; // DTT1
    r->motorola_68040__DOT__d_reg[5] = 0x00000401u; // MMUSR
    r->motorola_68040__DOT__d_reg[6] = 0x00100000u; // URP
    r->motorola_68040__DOT__d_reg[7] = 0x00200000u; // SRP
    wr16(0x1000, 0x4e7b); wr16(0x1002, 0x0003); // TC
    wr16(0x1004, 0x4e7b); wr16(0x1006, 0x1004); // ITT0
    wr16(0x1008, 0x4e7b); wr16(0x100a, 0x2005); // ITT1
    wr16(0x100c, 0x4e7b); wr16(0x100e, 0x3006); // DTT0
    wr16(0x1010, 0x4e7b); wr16(0x1012, 0x4007); // DTT1
    wr16(0x1014, 0x4e7b); wr16(0x1016, 0x5805); // MMUSR
    wr16(0x1018, 0x4e7b); wr16(0x101a, 0x6806); // URP
    wr16(0x101c, 0x4e7b); wr16(0x101e, 0x7807); // SRP
    for (int i = 0; i < 8; i++) step_one(dut);
    check(r->motorola_68040__DOT__mmu_tc  == 0x0000c000u &&
          r->motorola_68040__DOT__itt0    == 0x403fc060u &&
          r->motorola_68040__DOT__itt1    == 0x803fc060u &&
          r->motorola_68040__DOT__dtt0    == 0x403fc040u &&
          r->motorola_68040__DOT__dtt1    == 0x803fc040u &&
          r->motorola_68040__DOT__mmusr40 == 0x00000401u &&
          r->motorola_68040__DOT__urp     == 0x00100000u &&
          r->motorola_68040__DOT__srp40   == 0x00200000u,
          "MOVEC write TC, ITT0/1, DTT0/1, MMUSR, URP, SRP");

    // 2. MOVEC CAAR (0x802) removed on MC68040 -> Illegal Instruction (vec 4)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68040__DOT__vbr = 0x00010000u;
    wr32(0x00010000u + 4 * 4, 0x00004000u);
    wr16(0x1000, 0x4e7b); wr16(0x1002, 0x0802); // MOVEC D0, CAAR
    check(step_one(dut) && r->motorola_68040__DOT__pc == 0x4000u,
          "MOVEC CAAR removed -> Illegal Instruction (vec 4) via VBR");

    // 3. CINVA (I), CINVA (D), CPUSHA (both)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    wr16(0x1000, 0xf498); // CINVA IC
    wr16(0x1002, 0xf458); // CINVA DC
    wr16(0x1004, 0xf4f8); // CPUSHA BC
    for (int i = 0; i < 3; i++) step_one(dut);
    check(r->motorola_68040__DOT__icache_inv_cnt  == 2 &&
          r->motorola_68040__DOT__dcache_inv_cnt  == 2 &&
          r->motorola_68040__DOT__dcache_push_cnt == 1,
          "CINVA/CPUSHA update I/D invalidate and push counters");

    // 4. CPUSHA in user mode -> Privilege Violation (vec 8)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68040__DOT__vbr = 0x00010000u;
    wr32(0x00010000u + 8 * 4, 0x00004400u);
    wr16(0x1000, 0xf4f8);
    check(step_one(dut) && r->motorola_68040__DOT__pc == 0x4400u,
          "CPUSHA user mode -> Privilege Violation (vec 8) via VBR");

    // 5. PFLUSHA and user-mode privilege trap
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    wr16(0x1000, 0xf518); // PFLUSHA
    wr16(0x1002, 0xf510); // PFLUSHAN
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68040__DOT__atc_flush_cnt == 2,
          "PFLUSHA/PFLUSHAN increment ATC flush counter");

    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68040__DOT__vbr = 0x00010000u;
    wr32(0x00010000u + 8 * 4, 0x00004800u);
    wr16(0x1000, 0xf518);
    check(step_one(dut) && r->motorola_68040__DOT__pc == 0x4800u,
          "PFLUSHA user mode -> Privilege Violation (vec 8) via VBR");

    // 6. MOVE16 (A0)+, (A1)+
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68040__DOT__a_reg[0] = 0x3000;
    r->motorola_68040__DOT__a_reg[1] = 0x4000;
    wr32(0x3000, 0x11223344u); wr32(0x3004, 0x55667788u);
    wr32(0x3008, 0x99aabbccu); wr32(0x300c, 0xddeeff00u);
    wr16(0x1000, 0xf620); wr16(0x1002, 0x1000); // MOVE16 (A0)+, (A1)+
    check(step_one(dut) &&
          r->motorola_68040__DOT__a_reg[0] == 0x3010 &&
          r->motorola_68040__DOT__a_reg[1] == 0x4010 &&
          rd32(0x4000) == 0x11223344u && rd32(0x4004) == 0x55667788u &&
          rd32(0x4008) == 0x99aabbccu && rd32(0x400c) == 0xddeeff00u,
          "MOVE16 (A0)+, (A1)+ copies 16 bytes and advances both regs");

    // 7. MOVE16 (A0)+, (xxx).L and MOVE16 (xxx).L, (A1)+
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68040__DOT__a_reg[0] = 0x3000;
    r->motorola_68040__DOT__a_reg[1] = 0x5000;
    wr32(0x3000, 0xdeadbeefu); wr32(0x3004, 0xcafebabeu);
    wr32(0x3008, 0x01020304u); wr32(0x300c, 0x05060708u);
    wr16(0x1000, 0xf600); wr32(0x1002, 0x12004000u); // MOVE16 (A0)+, ($12004000).L
    wr16(0x1006, 0xf609); wr32(0x1008, 0x12004000u); // MOVE16 ($12004000).L, (A1)+
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68040__DOT__a_reg[0] == 0x3010 &&
          r->motorola_68040__DOT__a_reg[1] == 0x5010 &&
          rd32(0x5000) == 0xdeadbeefu && rd32(0x5004) == 0xcafebabeu &&
          rd32(0x5008) == 0x01020304u && rd32(0x500c) == 0x05060708u,
          "MOVE16 (A0)+, (xxx).L and (xxx).L, (A1)+ over 32-bit addr");

    // 8. Unimplemented FPU Line-F (0xf200) -> Line-F trap (vec 11)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68040__DOT__vbr = 0x00020000u;
    wr32(0x00020000u + 11 * 4, 0x00005000u);
    wr16(0x1000, 0xf200);
    check(step_one(dut) && r->motorola_68040__DOT__pc == 0x5000u,
          "FPU Line-F (0xf200) -> Line-F trap (vec 11) via VBR");

    // 9. MC68020/68030 backward compatibility: scaled index *8 + MULU.L
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68040__DOT__a_reg[0] = 0x14003000u;
    r->motorola_68040__DOT__d_reg[1] = 3;
    r->motorola_68040__DOT__d_reg[2] = 0x00010000u;
    r->motorola_68040__DOT__d_reg[3] = 0x00020003u;
    wr16(0x1000, 0x45f0); wr16(0x1002, 0x1e04);
    wr16(0x1004, 0x4c03); wr16(0x1006, 0x2404);
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68040__DOT__a_reg[2] == 0x1400301cu &&
          r->motorola_68040__DOT__d_reg[4] == 0x00000002u &&
          r->motorola_68040__DOT__d_reg[2] == 0x00030000u,
          "MC68020/68030 compat: scaled index (*8) + MULU.L 32x32->64");

    std::printf("\nTOTAL: %d / %d passed\n", tests_pass, tests_run);
    return (tests_pass == tests_run) ? 0 : 1;
}
