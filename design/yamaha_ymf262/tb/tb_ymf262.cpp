#include "Vyamaha_ymf262.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

static void tick(Vyamaha_ymf262* dut, bool osc_ce) {
    dut->osc_ce_i = osc_ce ? 1 : 0;
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void write_reg(Vyamaha_ymf262* dut, uint8_t bank, uint8_t addr, uint8_t val) {
    dut->cs_n_i = 0;
    dut->rd_n_i = 1;
    dut->wr_n_i = 0;
    dut->a_i    = bank ? 2 : 0;
    dut->d_i    = addr;
    tick(dut, false);
    dut->cs_n_i = 1;
    dut->wr_n_i = 1;
    tick(dut, false);

    dut->cs_n_i = 0;
    dut->rd_n_i = 1;
    dut->wr_n_i = 0;
    dut->a_i    = bank ? 3 : 1;
    dut->d_i    = val;
    tick(dut, false);
    dut->cs_n_i = 1;
    dut->wr_n_i = 1;
    tick(dut, false);
}

static uint8_t read_status(Vyamaha_ymf262* dut) {
    dut->cs_n_i = 0;
    dut->rd_n_i = 0;
    dut->wr_n_i = 1;
    dut->a_i    = 0;
    dut->eval();
    uint8_t val = dut->d_o;
    dut->cs_n_i = 1;
    dut->rd_n_i = 1;
    dut->eval();
    return val;
}

static void reset_chip(Vyamaha_ymf262* dut) {
    dut->rst_n    = 0;
    dut->ic_n_i   = 0;
    dut->cs_n_i   = 1;
    dut->rd_n_i   = 1;
    dut->wr_n_i   = 1;
    dut->a_i      = 0;
    dut->d_i      = 0;
    dut->osc_ce_i = 0;
    for (int i = 0; i < 4; ++i) tick(dut, false);
    dut->rst_n  = 1;
    dut->ic_n_i = 1;
    tick(dut, false);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) {
        std::fprintf(stderr, "Usage: %s <oracle_vectors.txt>\n", argv[0]);
        return 1;
    }

    auto* dut = new Vyamaha_ymf262;
    reset_chip(dut);

    // 1. OPL2-compatible AdLib timer detection at 14.31818 MHz (T1 = 1152 PhiM)
    write_reg(dut, 0, 0x04, 0x60);
    write_reg(dut, 0, 0x04, 0x80);
    if (read_status(dut) != 0x00) {
        std::fprintf(stderr, "FAIL: OPL3 pre-timer status != 0x00\n");
        return 1;
    }
    write_reg(dut, 0, 0x02, 0xFF);
    write_reg(dut, 0, 0x04, 0x21);
    for (int i = 0; i < 1152; ++i) tick(dut, true);
    if (read_status(dut) != 0xC0 || dut->irq_n_o != 0) {
        std::fprintf(stderr, "FAIL: OPL3 Timer 1 overflow failed (status=0x%02x)\n", read_status(dut));
        return 1;
    }
    std::printf("PASS: OPL3 Timer 1 (1152 PhiM @ 14.31818 MHz) & OPL2 detection\n");

    // 2. Sample-exact lockstep vs independent OPL3 oracle (4-op, 8 waveforms, stereo, OPL2 fallback)
    reset_chip(dut);
    std::ifstream fin(argv[1]);
    if (!fin) {
        std::fprintf(stderr, "FAIL: cannot open %s\n", argv[1]);
        return 1;
    }

    int checked = 0, stereo_diff = 0, mono_after_fallback = 0;
    std::string line;
    while (std::getline(fin, line)) {
        if (line.empty()) continue;
        std::istringstream iss(line);
        char kind = 0;
        iss >> kind;
        if (kind == 'W') {
            int s = 0, bank = 0;
            unsigned int addr = 0, val = 0;
            iss >> s >> bank >> std::hex >> addr >> val;
            write_reg(dut, static_cast<uint8_t>(bank), static_cast<uint8_t>(addr), static_cast<uint8_t>(val));
        } else if (kind == 'S') {
            int s = 0, exp_l = 0, exp_r = 0;
            iss >> s >> exp_l >> exp_r;
            int pulses = 0;
            int16_t got_l = 0, got_r = 0;
            for (int c = 0; c < 288; ++c) {
                tick(dut, true);
                if (dut->sample_valid_o) {
                    pulses++;
                    got_l = static_cast<int16_t>(dut->sample_l_o);
                    got_r = static_cast<int16_t>(dut->sample_r_o);
                }
            }
            if (pulses != 1 || got_l != exp_l || got_r != exp_r) {
                std::fprintf(stderr, "FAIL: OPL3 sample %d pulses=%d RTL=(%d,%d) oracle=(%d,%d)\n",
                             s, pulses, got_l, got_r, exp_l, exp_r);
                return 1;
            }
            if (got_l != got_r) stereo_diff++;
            if (s >= 1260 && got_l == got_r && got_l != 0) mono_after_fallback++;
            checked++;
        }
    }

    if (checked < 1400 || stereo_diff < 500 || mono_after_fallback < 50) {
        std::fprintf(stderr, "FAIL: OPL3 coverage insufficient (checked=%d stereo=%d mono_fb=%d)\n",
                     checked, stereo_diff, mono_after_fallback);
        return 1;
    }

    std::printf("PASS: %d/%d OPL3 stereo/4-op/8-wave samples matched oracle exactly (stereo_diff=%d, opl2_mono=%d)\n",
                checked, checked, stereo_diff, mono_after_fallback);
    std::printf("TEST PASSED: yamaha_ymf262\n");
    delete dut;
    return 0;
}
