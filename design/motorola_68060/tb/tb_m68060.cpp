// Self-checking Verilator testbench for Motorola MC68060.
// Verifies PCR (read-only ID/REV, writable EDP/DFP/ESS), BUSCR,
// removed MOVEC registers (CAAR, MSP, ISP, MMUSR -> Illegal vec 4),
// PLPAR/PLPAW (identity translation + privilege check), LPSTOP (SR update,
// M=0, lpstop_q, privilege check, bad ext word -> Illegal vec 4),
// MC68040 compatibility (CINVA/CPUSHA, PFLUSHA, MOVE16), and Line-F FPU trap.

#include "Vmotorola_68060.h"
#include "Vmotorola_68060___024root.h"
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
static uint32_t rd32(uint32_t a) {
    return (uint32_t(mem_rd8(a)) << 24) | (uint32_t(mem_rd8(a + 1)) << 16) |
           (uint32_t(mem_rd8(a + 2)) << 8) | uint32_t(mem_rd8(a + 3));
}

static int tests_run = 0;
static int tests_pass = 0;

static void check(bool cond, const char* name) {
    tests_run++;
    if (cond) { tests_pass++; std::printf("  PASS: %s\n", name); }
    else      { std::printf("  FAIL: %s\n", name); }
}

static void reset_cpu(Vmotorola_68060& dut, uint32_t pc, uint16_t sr, uint32_t ssp = 0x0800) {
    auto* r = dut.rootp;
    dut.clk = 0; dut.rst_n = 0; dut.ipl_n = 7; dut.bus_data_i = 0;
    dut.eval(); dut.clk = 1; dut.eval(); dut.clk = 0; dut.rst_n = 1; dut.eval();
    for (int i = 0; i < 8; i++) r->motorola_68060__DOT__d_reg[i] = 0;
    for (int i = 0; i < 7; i++) r->motorola_68060__DOT__a_reg[i] = 0;
    r->motorola_68060__DOT__pc              = pc;
    r->motorola_68060__DOT__sr              = sr;
    r->motorola_68060__DOT__ssp             = ssp;
    r->motorola_68060__DOT__usp             = 0x2000;
    r->motorola_68060__DOT__vbr             = 0;
    r->motorola_68060__DOT__icache_inv_cnt  = 0;
    r->motorola_68060__DOT__dcache_inv_cnt  = 0;
    r->motorola_68060__DOT__dcache_push_cnt = 0;
    r->motorola_68060__DOT__atc_flush_cnt   = 0;
    r->motorola_68060__DOT__plpa_cnt        = 0;
    r->motorola_68060__DOT__lpstop_q        = 0;
    dut.eval();
}

static bool step_one(Vmotorola_68060& dut) {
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
    Vmotorola_68060 dut;
    auto* r = dut.rootp;

    std::printf("=== Motorola MC68060 verification ===\n");

    // 1. PCR default ID/REV, read/write masking (EDP=7, DFP=1, ESS=0)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68060__DOT__d_reg[1] = 0xffffffffu;
    wr16(0x1000, 0x4e7a); wr16(0x1002, 0x0808); // MOVEC PCR, D0
    wr16(0x1004, 0x4e7b); wr16(0x1006, 0x1808); // MOVEC D1, PCR
    wr16(0x1008, 0x4e7a); wr16(0x100a, 0x2808); // MOVEC PCR, D2
    check(step_one(dut) && step_one(dut) && step_one(dut) &&
          r->motorola_68060__DOT__d_reg[0] == 0x04300100u &&
          r->motorola_68060__DOT__pcr      == 0x04300183u &&
          r->motorola_68060__DOT__d_reg[2] == 0x04300183u,
          "MOVEC PCR read default 0x04300100 and write mask 0x83");

    // 2. BUSCR (0x008) write and read
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68060__DOT__d_reg[0] = 0xa0000000u;
    wr16(0x1000, 0x4e7b); wr16(0x1002, 0x0008); // MOVEC D0, BUSCR
    wr16(0x1004, 0x4e7a); wr16(0x1006, 0x3008); // MOVEC BUSCR, D3
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68060__DOT__buscr    == 0xa0000000u &&
          r->motorola_68060__DOT__d_reg[3] == 0xa0000000u,
          "MOVEC write/read BUSCR (0x008)");

    // 3. Removed MOVEC registers (CAAR 0x802, MSP 0x803, ISP 0x804, MMUSR 0x805) -> Illegal (vec 4)
    {
        uint16_t removed[4] = {0x0802, 0x0803, 0x0804, 0x0805};
        bool all_ok = true;
        for (int i = 0; i < 4; i++) {
            mem.clear();
            reset_cpu(dut, 0x1000, 0x2700);
            r->motorola_68060__DOT__vbr = 0x00010000u;
            wr32(0x00010000u + 4 * 4, 0x00004000u + uint32_t(i * 0x100));
            wr16(0x1000, 0x4e7b); wr16(0x1002, removed[i]);
            if (!step_one(dut) || r->motorola_68060__DOT__pc != 0x4000u + uint32_t(i * 0x100)) {
                all_ok = false;
            }
        }
        check(all_ok, "MOVEC removed CAAR/MSP/ISP/MMUSR -> Illegal Instruction (vec 4)");
    }

    // 4. PLPAR (A0) and PLPAW (A1) in supervisor mode
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68060__DOT__a_reg[0] = 0x12345000u;
    r->motorola_68060__DOT__a_reg[1] = 0x6789a000u;
    wr16(0x1000, 0xf5c8); // PLPAR (A0)
    wr16(0x1002, 0xf589); // PLPAW (A1)
    check(step_one(dut) && step_one(dut) &&
          r->motorola_68060__DOT__plpa_cnt == 2 &&
          r->motorola_68060__DOT__a_reg[0] == 0x12345000u &&
          r->motorola_68060__DOT__a_reg[1] == 0x6789a000u,
          "PLPAR/PLPAW increment counter and keep identity PA");

    // 5. PLPAR in user mode -> Privilege Violation (vec 8)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68060__DOT__vbr = 0x00010000u;
    wr32(0x00010000u + 8 * 4, 0x00004400u);
    wr16(0x1000, 0xf5c8);
    check(step_one(dut) && r->motorola_68060__DOT__pc == 0x4400u,
          "PLPAR user mode -> Privilege Violation (vec 8) via VBR");

    // 6. LPSTOP #$3300 sets lpstop_q=1 and SR=0x2300 (M bit forced 0)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    wr16(0x1000, 0xf800); wr16(0x1002, 0x01c0); wr16(0x1004, 0x3300);
    check(step_one(dut) &&
          r->motorola_68060__DOT__lpstop_q == 1 &&
          r->motorola_68060__DOT__sr       == 0x2300u,
          "LPSTOP #$3300 latches lpstop_q and loads SR=0x2300 (M=0)");

    // 7. LPSTOP in user mode -> Privilege Violation (vec 8)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x0000);
    r->motorola_68060__DOT__vbr = 0x00010000u;
    wr32(0x00010000u + 8 * 4, 0x00004800u);
    wr16(0x1000, 0xf800); wr16(0x1002, 0x01c0); wr16(0x1004, 0x2000);
    check(step_one(dut) && r->motorola_68060__DOT__pc == 0x4800u,
          "LPSTOP user mode -> Privilege Violation (vec 8) via VBR");

    // 8. LPSTOP with invalid extension word -> Illegal Instruction (vec 4)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68060__DOT__vbr = 0x00010000u;
    wr32(0x00010000u + 4 * 4, 0x00004c00u);
    wr16(0x1000, 0xf800); wr16(0x1002, 0x0000);
    check(step_one(dut) && r->motorola_68060__DOT__pc == 0x4c00u,
          "LPSTOP bad extension word -> Illegal Instruction (vec 4)");

    // 9. MC68040 compat: CINVA/CPUSHA, PFLUSHA, MOVE16 (A0)+, (A1)+
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68060__DOT__a_reg[0] = 0x3000;
    r->motorola_68060__DOT__a_reg[1] = 0x4000;
    wr32(0x3000, 0x11223344u); wr32(0x3004, 0x55667788u);
    wr32(0x3008, 0x99aabbccu); wr32(0x300c, 0xddeeff00u);
    wr16(0x1000, 0xf4f8); // CPUSHA BC
    wr16(0x1002, 0xf518); // PFLUSHA
    wr16(0x1004, 0xf620); wr16(0x1006, 0x1000); // MOVE16 (A0)+, (A1)+
    check(step_one(dut) && step_one(dut) && step_one(dut) &&
          r->motorola_68060__DOT__icache_inv_cnt  == 1 &&
          r->motorola_68060__DOT__dcache_inv_cnt  == 1 &&
          r->motorola_68060__DOT__dcache_push_cnt == 1 &&
          r->motorola_68060__DOT__atc_flush_cnt   == 1 &&
          r->motorola_68060__DOT__a_reg[0]        == 0x3010 &&
          r->motorola_68060__DOT__a_reg[1]        == 0x4010 &&
          rd32(0x4000) == 0x11223344u && rd32(0x400c) == 0xddeeff00u,
          "MC68040 compat: CPUSHA BC, PFLUSHA, MOVE16 (A0)+,(A1)+");

    // 10. Unimplemented FPU Line-F (0xf200) -> Line-F trap (vec 11)
    mem.clear();
    reset_cpu(dut, 0x1000, 0x2700);
    r->motorola_68060__DOT__vbr = 0x00020000u;
    wr32(0x00020000u + 11 * 4, 0x00005000u);
    wr16(0x1000, 0xf200);
    check(step_one(dut) && r->motorola_68060__DOT__pc == 0x5000u,
          "FPU Line-F (0xf200) -> Line-F trap (vec 11) via VBR");

    std::printf("\nTOTAL: %d / %d passed\n", tests_pass, tests_run);
    return (tests_pass == tests_run) ? 0 : 1;
}
