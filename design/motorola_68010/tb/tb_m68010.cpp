// Self-checking Verilator testbench for Motorola MC68010.
// Verifies all MC68010 additions over MC68000 (VBR, SFC, DFC, MOVEC, MOVES,
// RTD, unprivileged MOVE from CCR, privileged MOVE from SR, BKPT -> illegal,
// Format $0 exception stack frame, RTE format checking -> vector 14) plus
// core ISA sanity checks.

#include "Vmotorola_68010.h"
#include "Vmotorola_68010___024root.h"
#include "verilated.h"

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <unordered_map>

static std::unordered_map<uint32_t, uint8_t> mem;
static uint8_t last_fc_wr = 0xff;
static uint8_t last_fc_rd = 0xff;
static uint32_t last_fc_wr_addr = 0;
static uint32_t last_fc_rd_addr = 0;

static uint8_t mem_rd8(uint32_t a) {
    auto it = mem.find(a & 0xFFFFFFu);
    return (it == mem.end()) ? 0 : it->second;
}

static void mem_wr8(uint32_t a, uint8_t v) {
    mem[a & 0xFFFFFFu] = v;
}

static void wr16(uint32_t a, uint16_t v) {
    mem_wr8(a, uint8_t(v >> 8));
    mem_wr8(a + 1, uint8_t(v & 0xFF));
}

static void wr32(uint32_t a, uint32_t v) {
    wr16(a, uint16_t(v >> 16));
    wr16(a + 2, uint16_t(v & 0xFFFF));
}

static uint16_t rd16(uint32_t a) {
    return (uint16_t(mem_rd8(a)) << 8) | uint16_t(mem_rd8(a + 1));
}

static uint32_t rd32(uint32_t a) {
    return (uint32_t(rd16(a)) << 16) | uint32_t(rd16(a + 2));
}

static int tests_run = 0;
static int tests_pass = 0;

static void check(bool cond, const char* name, const char* detail = "") {
    tests_run++;
    if (cond) {
        tests_pass++;
        std::printf("  PASS: %s\n", name);
    } else {
        std::printf("  FAIL: %s %s\n", name, detail);
    }
}

static void reset_cpu(Vmotorola_68010& dut, uint32_t pc, uint16_t sr, uint32_t ssp, uint32_t usp = 0x00002000) {
    auto* r = dut.rootp;
    dut.clk = 0;
    dut.rst_n = 0;
    dut.ipl_n = 7;
    dut.bus_data_i = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.rst_n = 1;
    dut.eval();

    for (int i = 0; i < 8; i++) r->motorola_68010__DOT__d_reg[i] = 0;
    for (int i = 0; i < 7; i++) r->motorola_68010__DOT__a_reg[i] = 0;
    r->motorola_68010__DOT__pc  = pc;
    r->motorola_68010__DOT__sr  = sr;
    r->motorola_68010__DOT__ssp = ssp;
    r->motorola_68010__DOT__usp = usp;
    r->motorola_68010__DOT__vbr = 0;
    r->motorola_68010__DOT__sfc = 0;
    r->motorola_68010__DOT__dfc = 0;
    dut.eval();
}

static bool step_one(Vmotorola_68010& dut, uint32_t track_addr = 0xFFFFFFFFu) {
    last_fc_wr = 0xff;
    last_fc_rd = 0xff;
    for (int cyc = 0; cyc < 200; cyc++) {
        uint32_t ba = dut.bus_addr & 0xFFFFFFu;
        dut.bus_data_i = (uint16_t(mem_rd8(ba)) << 8) | uint16_t(mem_rd8(ba + 1));
        dut.eval();
        if (ba == track_addr && !dut.bus_we && !dut.bus_bwe) {
            last_fc_rd = dut.fc_o;
            last_fc_rd_addr = ba;
        }
        dut.clk = 1;
        dut.eval();
        if (dut.bus_we) {
            uint32_t wa = dut.bus_addr & 0xFFFFFFu;
            mem_wr8(wa, uint8_t(dut.bus_data_o >> 8));
            mem_wr8(wa + 1, uint8_t(dut.bus_data_o & 0xFF));
            if (wa == track_addr) { last_fc_wr = dut.fc_o; last_fc_wr_addr = wa; }
        } else if (dut.bus_bwe) {
            uint32_t wa = dut.bus_addr & 0xFFFFFFu;
            mem_wr8(wa, uint8_t(dut.bus_data_o & 0xFF));
            if (wa == track_addr) { last_fc_wr = dut.fc_o; last_fc_wr_addr = wa; }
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
    Vmotorola_68010 dut;
    auto* r = dut.rootp;

    std::printf("=== Motorola MC68010 verification ===\n");

    // 1. MOVEC write/read VBR, SFC, DFC, USP (supervisor)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    r->motorola_68010__DOT__d_reg[0] = 0x00010000;
    r->motorola_68010__DOT__d_reg[1] = 0x00000005;
    r->motorola_68010__DOT__d_reg[2] = 0x00000002;
    wr16(0x1000, 0x4e7b); wr16(0x1002, 0x0801); // MOVEC D0, VBR
    wr16(0x1004, 0x4e7b); wr16(0x1006, 0x1000); // MOVEC D1, SFC
    wr16(0x1008, 0x4e7b); wr16(0x100a, 0x2001); // MOVEC D2, DFC
    wr16(0x100c, 0x4e7a); wr16(0x100e, 0x3801); // MOVEC VBR, D3
    wr16(0x1010, 0x4e7a); wr16(0x1012, 0x4000); // MOVEC SFC, D4
    wr16(0x1014, 0x4e7a); wr16(0x1016, 0x5001); // MOVEC DFC, D5
    for (int i = 0; i < 6; i++) step_one(dut);
    check(r->motorola_68010__DOT__vbr == 0x00010000 &&
          r->motorola_68010__DOT__sfc == 5 &&
          r->motorola_68010__DOT__dfc == 2 &&
          r->motorola_68010__DOT__d_reg[3] == 0x00010000 &&
          r->motorola_68010__DOT__d_reg[4] == 5 &&
          r->motorola_68010__DOT__d_reg[5] == 2,
          "MOVEC write/read VBR, SFC, DFC");

    // 2. MOVEC in user mode -> Privilege Violation (vector 8) through VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000, 0x0800);
    r->motorola_68010__DOT__vbr = 0x00010000;
    wr32(0x00010000 + 8 * 4, 0x00004000);
    wr16(0x1000, 0x4e7a); wr16(0x1002, 0x0801);
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x4000 &&
          r->motorola_68010__DOT__ssp == 0x07f8 &&
          rd16(0x07fe) == 0x0020 &&
          rd32(0x07fa) == 0x1000 &&
          rd16(0x07f8) == 0x0000,
          "MOVEC user mode -> Privilege Violation (vec 8) via VBR + Format $0 frame");

    // 3. MOVEC invalid control register -> Illegal Instruction (vector 4) via VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    r->motorola_68010__DOT__vbr = 0x00020000;
    wr32(0x00020000 + 4 * 4, 0x00005000);
    wr16(0x1000, 0x4e7b); wr16(0x1002, 0x07ff);
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x5000 &&
          rd16(0x07fe) == 0x0010,
          "MOVEC invalid Rc -> Illegal Instruction (vec 4) via VBR");

    // 4. MOVE from SR in user mode -> Privilege Violation (vec 8)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0015, 0x0800);
    r->motorola_68010__DOT__vbr = 0x00010000;
    wr32(0x00010000 + 8 * 4, 0x00004400);
    wr16(0x1000, 0x40c0); // MOVE SR, D0
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x4400 &&
          rd16(0x07fe) == 0x0020 &&
          rd16(0x07f8) == 0x0015,
          "MOVE from SR privileged in user mode (vec 8)");

    // 5. MOVE from SR in supervisor mode succeeds
    mem.clear();
    reset_cpu(dut, 0x1000, 0x270a, 0x0800);
    wr16(0x1000, 0x40c0); // MOVE SR, D0
    check(step_one(dut) && (r->motorola_68010__DOT__d_reg[0] & 0xFFFF) == 0x270a,
          "MOVE from SR succeeds in supervisor mode");

    // 6. MOVE from CCR in user mode succeeds (clears upper byte)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x001a, 0x0800);
    r->motorola_68010__DOT__d_reg[0] = 0xFFFFFFFF;
    wr16(0x1000, 0x42c0); // MOVE CCR, D0
    check(step_one(dut) && r->motorola_68010__DOT__d_reg[0] == 0xFFFF001a,
          "MOVE from CCR unprivileged in user mode");

    // 7. RTD #d16 (positive and negative)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000, 0x0800, 0x2000);
    wr32(0x2000, 0x00003000);
    wr16(0x1000, 0x4e74); wr16(0x1002, 0x0008); // RTD #8
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x3000 &&
          r->motorola_68010__DOT__usp == 0x200c,
          "RTD #+8 pops PC and adjusts SP");

    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000, 0x0800, 0x2000);
    wr32(0x2000, 0x00003400);
    wr16(0x1000, 0x4e74); wr16(0x1002, 0xfffc); // RTD #-4
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x3400 &&
          r->motorola_68010__DOT__usp == 0x2000,
          "RTD #-4 sign-extends negative displacement");

    // 8. BKPT #3 -> Illegal Instruction (vec 4) via VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    r->motorola_68010__DOT__vbr = 0x00010000;
    wr32(0x00010000 + 4 * 4, 0x00006000);
    wr16(0x1000, 0x484b); // BKPT #3
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x6000 &&
          rd16(0x07fe) == 0x0010,
          "BKPT #3 -> Illegal Instruction (vec 4) via VBR");

    // 9. MOVES.L write (DFC) and read (SFC) + user mode privilege trap
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    r->motorola_68010__DOT__sfc = 1;
    r->motorola_68010__DOT__dfc = 2;
    r->motorola_68010__DOT__a_reg[0] = 0x00003000;
    r->motorola_68010__DOT__d_reg[1] = 0xdeadbeef;
    wr16(0x1000, 0x0e90); wr16(0x1002, 0x1800); // MOVES.L D1, (A0)
    wr16(0x1004, 0x0e90); wr16(0x1006, 0x2000); // MOVES.L (A0), D2
    bool ok_w = step_one(dut, 0x3000);
    uint8_t fc_w = last_fc_wr;
    bool ok_r = step_one(dut, 0x3000);
    uint8_t fc_r = last_fc_rd;
    check(ok_w && ok_r &&
          rd32(0x3000) == 0xdeadbeef &&
          r->motorola_68010__DOT__d_reg[2] == 0xdeadbeef &&
          fc_w == 2 && fc_r == 1,
          "MOVES.L drives DFC on write and SFC on read");

    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000, 0x0800);
    wr32(8 * 4, 0x00007000);
    wr16(0x1000, 0x0e90); wr16(0x1002, 0x1800);
    check(step_one(dut) && r->motorola_68010__DOT__pc == 0x7000,
          "MOVES in user mode -> Privilege Violation (vec 8)");

    // 10. Format $0 TRAP #3 + RTE round-trip via VBR
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0005, 0x0800);
    r->motorola_68010__DOT__vbr = 0x00010000;
    wr32(0x00010000 + 35 * 4, 0x00008000);
    wr16(0x1000, 0x4e43); // TRAP #3
    wr16(0x8000, 0x4e73); // RTE
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x8000 &&
          r->motorola_68010__DOT__ssp == 0x07f8 &&
          rd16(0x07fe) == (35 << 2) &&
          rd32(0x07fa) == 0x1002 &&
          rd16(0x07f8) == 0x0005 &&
          step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x1002 &&
          r->motorola_68010__DOT__sr == 0x0005 &&
          r->motorola_68010__DOT__ssp == 0x0800,
          "TRAP #3 Format $0 frame + RTE round-trip via VBR");

    // 11. RTE with invalid format nibble -> Format Error (vec 14)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x07f8);
    r->motorola_68010__DOT__vbr = 0x00010000;
    wr32(0x00010000 + 14 * 4, 0x00009000);
    wr16(0x07f8, 0x0000);
    wr32(0x07fa, 0x00002222);
    wr16(0x07fe, 0x8000); // invalid format nibble 8
    wr16(0x1000, 0x4e73); // RTE
    check(step_one(dut) &&
          r->motorola_68010__DOT__pc == 0x9000 &&
          r->motorola_68010__DOT__ssp == 0x07f0 &&
          rd16(0x07f6) == (14 << 2),
          "RTE invalid format -> Format Error (vec 14) via VBR");

    // 12. Core ISA sanity: MOVEQ, MULU, iterative DIVU
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700, 0x0800);
    wr16(0x1000, 0x7064); // MOVEQ #100, D0
    wr16(0x1002, 0x7207); // MOVEQ #7, D1
    wr16(0x1004, 0xc0c1); // MULU D1, D0 -> 700
    wr16(0x1006, 0x80c1); // DIVU D1, D0 -> 100 rem 0
    for (int i = 0; i < 4; i++) step_one(dut);
    check(r->motorola_68010__DOT__d_reg[0] == 100,
          "Core ISA sanity: MOVEQ + MULU + iterative DIVU");

    std::printf("\nTOTAL: %d / %d passed\n", tests_pass, tests_run);
    return (tests_pass == tests_run) ? 0 : 1;
}
