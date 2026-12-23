#include "Vphilips_saa1099.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

static void tick(Vphilips_saa1099* dut, bool osc_ce) {
    dut->osc_ce_i = osc_ce ? 1 : 0;
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void write_reg(Vphilips_saa1099* dut, uint8_t addr, uint8_t val) {
    // SAA1099: A0=1 is Address write, A0=0 is Data write!
    dut->cs_n_i = 0;
    dut->wr_n_i = 0;
    dut->a0_i   = 1;
    dut->d_i    = addr;
    dut->eval();
    if (dut->dtack_n_o != 0) {
        std::fprintf(stderr, "FAIL: dtack_n_o not asserted on address write\n");
        std::exit(1);
    }
    tick(dut, false);
    dut->cs_n_i = 1;
    dut->wr_n_i = 1;
    tick(dut, false);

    dut->cs_n_i = 0;
    dut->wr_n_i = 0;
    dut->a0_i   = 0;
    dut->d_i    = val;
    tick(dut, false);
    dut->cs_n_i = 1;
    dut->wr_n_i = 1;
    tick(dut, false);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) {
        std::fprintf(stderr, "Usage: %s <oracle_vectors.txt>\n", argv[0]);
        return 1;
    }

    auto* dut = new Vphilips_saa1099;
    dut->rst_n = 0;
    dut->cs_n_i = 1;
    dut->wr_n_i = 1;
    dut->a0_i = 0;
    dut->d_i = 0;
    dut->osc_ce_i = 0;
    for (int i = 0; i < 4; ++i) tick(dut, false);
    dut->rst_n = 1;
    tick(dut, false);

    std::ifstream fin(argv[1]);
    if (!fin) {
        std::fprintf(stderr, "FAIL: cannot open %s\n", argv[1]);
        return 1;
    }

    int checked = 0, nonzero_l = 0, nonzero_r = 0, stereo_diff = 0;
    std::string line;
    while (std::getline(fin, line)) {
        if (line.empty()) continue;
        std::istringstream iss(line);
        char kind = 0;
        iss >> kind;
        if (kind == 'W') {
            int s = 0;
            unsigned int a = 0, v = 0;
            iss >> s >> std::hex >> a >> v;
            write_reg(dut, static_cast<uint8_t>(a), static_cast<uint8_t>(v));
        } else if (kind == 'S') {
            int s = 0, exp_l = 0, exp_r = 0;
            iss >> s >> exp_l >> exp_r;
            int pulses = 0;
            int16_t got_l = 0, got_r = 0;
            for (int c = 0; c < 144; ++c) {
                tick(dut, true);
                if (dut->sample_valid_o) {
                    pulses++;
                    got_l = static_cast<int16_t>(dut->sample_l_o);
                    got_r = static_cast<int16_t>(dut->sample_r_o);
                }
            }
            if (pulses != 1 || got_l != exp_l || got_r != exp_r) {
                std::fprintf(stderr, "FAIL: sample %d pulses=%d RTL=(%d,%d) oracle=(%d,%d)\n",
                             s, pulses, got_l, got_r, exp_l, exp_r);
                return 1;
            }
            if (got_l != 0) nonzero_l++;
            if (got_r != 0) nonzero_r++;
            if (got_l != got_r) stereo_diff++;
            checked++;
        }
    }

    if (checked < 1000 || nonzero_l < 500 || stereo_diff < 500) {
        std::fprintf(stderr, "FAIL: low audio coverage checked=%d nzL=%d stereo=%d\n",
                     checked, nonzero_l, stereo_diff);
        return 1;
    }

    std::printf("PASS: %d/%d stereo SAA1099 samples matched oracle exactly (nzL=%d, nzR=%d, stereo_diff=%d)\n",
                checked, checked, nonzero_l, nonzero_r, stereo_diff);
    std::printf("TEST PASSED: philips_saa1099\n");
    delete dut;
    return 0;
}
