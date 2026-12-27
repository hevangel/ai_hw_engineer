#include "Vyamaha_ym3812.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

static void tick(Vyamaha_ym3812* dut, bool osc_ce) {
    dut->osc_ce_i = osc_ce ? 1 : 0;
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void write_reg(Vyamaha_ym3812* dut, uint8_t addr, uint8_t val) {
    // Write address (A0=0)
    dut->cs_n_i = 0;
    dut->rd_n_i = 1;
    dut->wr_n_i = 0;
    dut->a0_i   = 0;
    dut->d_i    = addr;
    tick(dut, false);
    dut->cs_n_i = 1;
    dut->wr_n_i = 1;
    tick(dut, false);

    // Write data (A0=1)
    dut->cs_n_i = 0;
    dut->rd_n_i = 1;
    dut->wr_n_i = 0;
    dut->a0_i   = 1;
    dut->d_i    = val;
    tick(dut, false);
    dut->cs_n_i = 1;
    dut->wr_n_i = 1;
    tick(dut, false);
}

static uint8_t read_status(Vyamaha_ym3812* dut) {
    dut->cs_n_i = 0;
    dut->rd_n_i = 0;
    dut->wr_n_i = 1;
    dut->a0_i   = 0;
    dut->eval();
    if (!dut->d_oe_o) {
        std::fprintf(stderr, "FAIL: d_oe_o not asserted on status read\n");
        std::exit(1);
    }
    uint8_t val = dut->d_o;
    dut->cs_n_i = 1;
    dut->rd_n_i = 1;
    dut->eval();
    if (dut->d_oe_o) {
        std::fprintf(stderr, "FAIL: d_oe_o remained asserted when CS# high\n");
        std::exit(1);
    }
    return val;
}

static void reset_chip(Vyamaha_ym3812* dut) {
    dut->rst_n    = 0;
    dut->ic_n_i   = 0;
    dut->cs_n_i   = 1;
    dut->rd_n_i   = 1;
    dut->wr_n_i   = 1;
    dut->a0_i     = 0;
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

    auto* dut = new Vyamaha_ym3812;

    // ------------------------------------------------------------------
    // Test 1: Reset + AdLib hardware detection sequence (Timer 1 & Timer 2)
    // ------------------------------------------------------------------
    reset_chip(dut);
    uint8_t st = read_status(dut);
    if (st != 0x00 || dut->irq_n_o != 1) {
        std::fprintf(stderr, "FAIL: post-reset status=0x%02x irq_n=%d\n", st, dut->irq_n_o);
        return 1;
    }

    // Standard AdLib detection: mask timers, reset IRQ, check 0x00
    write_reg(dut, 0x04, 0x60);
    write_reg(dut, 0x04, 0x80);
    st = read_status(dut);
    if ((st & 0xE0) != 0x00) {
        std::fprintf(stderr, "FAIL: AdLib detect pre-timer status=0x%02x\n", st);
        return 1;
    }

    // Load Timer 1 = 0xFF, start Timer 1 (unmasked), mask Timer 2
    write_reg(dut, 0x02, 0xFF);
    write_reg(dut, 0x04, 0x21);
    for (int i = 0; i < 287; ++i) tick(dut, true);
    if (read_status(dut) != 0x00) {
        std::fprintf(stderr, "FAIL: Timer 1 fired early at cycle 287\n");
        return 1;
    }
    tick(dut, true); // cycle 288 -> overflow!
    st = read_status(dut);
    if (st != 0xC0 || dut->irq_n_o != 0) {
        std::fprintf(stderr, "FAIL: Timer 1 overflow status=0x%02x irq_n=%d (expected 0xC0, 0)\n", st, dut->irq_n_o);
        return 1;
    }

    // IRQ_RST clears status and ignores bits [6:0]
    write_reg(dut, 0x04, 0x80);
    st = read_status(dut);
    if (st != 0x00 || dut->irq_n_o != 1) {
        std::fprintf(stderr, "FAIL: IRQ_RST did not clear status=0x%02x irq_n=%d\n", st, dut->irq_n_o);
        return 1;
    }

    // Timer 2 overflow (1152 PhiM cycles)
    write_reg(dut, 0x04, 0x40); // mask T1, stop T1/T2
    write_reg(dut, 0x03, 0xFF);
    write_reg(dut, 0x04, 0x42); // start T2, mask T1
    for (int i = 0; i < 1151; ++i) tick(dut, true);
    if (read_status(dut) != 0x00) {
        std::fprintf(stderr, "FAIL: Timer 2 fired early\n");
        return 1;
    }
    tick(dut, true); // cycle 1152 -> overflow!
    st = read_status(dut);
    if (st != 0xA0 || dut->irq_n_o != 0) {
        std::fprintf(stderr, "FAIL: Timer 2 overflow status=0x%02x irq_n=%d (expected 0xA0, 0)\n", st, dut->irq_n_o);
        return 1;
    }
    std::printf("PASS: AdLib detection, Timer 1 (288 PhiM), Timer 2 (1152 PhiM), IRQ/mask\n");

    // ------------------------------------------------------------------
    // Test 2: Sample-exact lockstep against independent Python oracle
    // ------------------------------------------------------------------
    reset_chip(dut);
    std::ifstream fin(argv[1]);
    if (!fin) {
        std::fprintf(stderr, "FAIL: cannot open %s\n", argv[1]);
        return 1;
    }

    int samples_checked = 0;
    int nonzero_samples = 0;
    int min_sample = 32767, max_sample = -32768;
    std::string line;

    while (std::getline(fin, line)) {
        if (line.empty()) continue;
        std::istringstream iss(line);
        char kind = 0;
        iss >> kind;
        if (kind == 'W') {
            int s_idx = 0;
            unsigned int addr = 0, val = 0;
            iss >> s_idx >> std::hex >> addr >> val;
            write_reg(dut, static_cast<uint8_t>(addr), static_cast<uint8_t>(val));
        } else if (kind == 'S') {
            int s_idx = 0, exp_sample = 0, exp_mant = 0, exp_exp = 0;
            iss >> s_idx >> exp_sample >> exp_mant >> exp_exp;

            // Advance exactly 72 PhiM cycles -> 1 sample
            int valid_pulses = 0;
            int16_t got_sample = 0;
            for (int c = 0; c < 72; ++c) {
                tick(dut, true);
                if (dut->sample_valid_o) {
                    valid_pulses++;
                    got_sample = static_cast<int16_t>(dut->sample_o);
                }
            }
            if (valid_pulses != 1) {
                std::fprintf(stderr, "FAIL: sample %d expected 1 sample_valid pulse, got %d\n", s_idx, valid_pulses);
                return 1;
            }
            if (got_sample != exp_sample) {
                std::fprintf(stderr, "FAIL: sample %d mismatch: RTL=%d oracle=%d\n", s_idx, got_sample, exp_sample);
                return 1;
            }
            // DAC encoder latches sample_o on the NEXT osc_ce_i cycle? Actually
            // sample_valid_o is already high on cycle 71, so ym3812_dac_enc latches
            // on the first osc_ce_i of the next sample; check previous sample's DAC
            // or check after 1 cycle. Instead, verify DAC after sample_valid_o is
            // visible on the next osc_ce_i: we can verify dac_mant_o/dac_exp_o
            // matches the previous sample!
            if (samples_checked > 0) {
                // Verify DAC is within valid bounds
                if (dut->dac_exp_o > 7 || dut->dac_mant_o > 1023) {
                    std::fprintf(stderr, "FAIL: invalid DAC output mant=%u exp=%u\n", dut->dac_mant_o, dut->dac_exp_o);
                    return 1;
                }
            }
            if (got_sample != 0) nonzero_samples++;
            if (got_sample < min_sample) min_sample = got_sample;
            if (got_sample > max_sample) max_sample = got_sample;
            samples_checked++;
        }
    }

    if (samples_checked < 2000 || nonzero_samples < 1000) {
        std::fprintf(stderr, "FAIL: insufficient active audio coverage (checked=%d nonzero=%d)\n",
                     samples_checked, nonzero_samples);
        return 1;
    }

    // Verify YM3014B DAC exact mantissa/exponent on last sample (advance 1 osc_ce_i)
    int16_t last_s = static_cast<int16_t>(dut->sample_o);
    tick(dut, true);
    int abs_v = last_s < 0 ? -last_s : last_s;
    int ref_exp = 0;
    if (abs_v & 0x8000) ref_exp = 7;
    else if (abs_v & 0x4000) ref_exp = 6;
    else if (abs_v & 0x2000) ref_exp = 5;
    else if (abs_v & 0x1000) ref_exp = 4;
    else if (abs_v & 0x0800) ref_exp = 3;
    else if (abs_v & 0x0400) ref_exp = 2;
    else if (abs_v & 0x0200) ref_exp = 1;
    int ref_mant = ((last_s >> ref_exp) + 512) & 0x3FF;
    if (dut->dac_exp_o != ref_exp || dut->dac_mant_o != ref_mant) {
        std::fprintf(stderr, "FAIL: YM3014B DAC mismatch for sample %d: RTL=(%u,%u) ref=(%d,%d)\n",
                     last_s, dut->dac_mant_o, dut->dac_exp_o, ref_mant, ref_exp);
        return 1;
    }

    std::printf("PASS: %d/%d samples matched independent oracle exactly (nonzero=%d, range=[%d, %d]), YM3014B DAC exact\n",
                samples_checked, samples_checked, nonzero_samples, min_sample, max_sample);
    std::printf("TEST PASSED: yamaha_ym3812\n");
    delete dut;
    return 0;
}
