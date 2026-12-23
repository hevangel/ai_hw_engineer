#include "Vadlib_msc.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <sstream>
#include <string>

static void tick(Vadlib_msc* dut, bool osc_ce) {
    dut->osc_ce_i = osc_ce ? 1 : 0;
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void isa_write(Vadlib_msc* dut, uint32_t port, uint8_t val, bool aen = false) {
    dut->a_i     = port;
    dut->d_i     = val;
    dut->aen_i   = aen ? 1 : 0;
    dut->ior_n_i = 1;
    dut->iow_n_i = 0;
    // Hold IOW# low for 3 cycles to verify edge-qualified single write commit
    tick(dut, false);
    tick(dut, false);
    tick(dut, false);
    dut->iow_n_i = 1;
    dut->aen_i   = 0;
    tick(dut, false);
}

static uint8_t isa_read(Vadlib_msc* dut, uint32_t port, bool expect_oe, bool aen = false) {
    dut->a_i     = port;
    dut->aen_i   = aen ? 1 : 0;
    dut->ior_n_i = 0;
    dut->iow_n_i = 1;
    dut->eval();
    bool oe = dut->d_oe_o != 0;
    if (oe != expect_oe) {
        std::fprintf(stderr, "FAIL: ISA read port 0x%03x aen=%d expected d_oe_o=%d got %d\n",
                     port, aen ? 1 : 0, expect_oe ? 1 : 0, oe ? 1 : 0);
        std::exit(1);
    }
    uint8_t val = dut->d_o;
    dut->ior_n_i = 1;
    dut->aen_i   = 0;
    dut->eval();
    return val;
}

static void adlib_write(Vadlib_msc* dut, uint8_t reg, uint8_t val) {
    isa_write(dut, 0x388, reg);
    isa_write(dut, 0x389, val);
}

static void reset_card(Vadlib_msc* dut) {
    dut->rst_n       = 0;
    dut->reset_drv_i = 0;
    dut->a_i         = 0;
    dut->d_i         = 0;
    dut->ior_n_i     = 1;
    dut->iow_n_i     = 1;
    dut->aen_i       = 0;
    dut->osc_ce_i    = 0;
    for (int i = 0; i < 4; ++i) tick(dut, false);
    dut->rst_n = 1;
    tick(dut, false);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) {
        std::fprintf(stderr, "Usage: %s <oracle_vectors.txt>\n", argv[0]);
        return 1;
    }

    auto* dut = new Vadlib_msc;
    reset_card(dut);

    // 1. ISA address decode isolation & DMA (AEN=1) suppression
    const uint32_t non_adlib_ports[] = {0x220, 0x380, 0x387, 0x38A, 0x38C, 0x3D4, 0x3C0};
    for (uint32_t p : non_adlib_ports) {
        (void)isa_read(dut, p, false, false);
        isa_write(dut, p, 0xFF, false);
    }
    (void)isa_read(dut, 0x388, false, true);  // AEN=1 suppresses decode
    (void)isa_read(dut, 0x389, false, true);
    isa_write(dut, 0x388, 0x04, true);        // AEN=1 suppresses write
    isa_write(dut, 0x389, 0x21, true);
    std::printf("PASS: ISA address decode isolation & AEN=1 suppression\n");

    // 2. Canonical DOS AdLib detection routine over 388h/389h
    adlib_write(dut, 0x04, 0x60);
    adlib_write(dut, 0x04, 0x80);
    uint8_t st1 = isa_read(dut, 0x388, true);
    if ((st1 & 0xE0) != 0x00) {
        std::fprintf(stderr, "FAIL: DOS AdLib detect st1=0x%02x\n", st1);
        return 1;
    }
    adlib_write(dut, 0x02, 0xFF);
    adlib_write(dut, 0x04, 0x21);
    // 288 PhiM cycles * 4 (OSC/4) = 1152 OSC ticks
    for (int i = 0; i < 1152; ++i) tick(dut, true);
    uint8_t st2 = isa_read(dut, 0x388, true);
    if ((st2 & 0xE0) != 0xC0 || dut->ym_irq_n_o != 0) {
        std::fprintf(stderr, "FAIL: DOS AdLib detect st2=0x%02x ym_irq_n=%d\n", st2, dut->ym_irq_n_o);
        return 1;
    }
    std::printf("PASS: DOS AdLib detection over ISA 388h/389h (0x00 -> 0xC0)\n");

    // 3. RESET DRV clears card state
    dut->reset_drv_i = 1;
    tick(dut, true);
    tick(dut, true);
    dut->reset_drv_i = 0;
    tick(dut, false);
    if (isa_read(dut, 0x388, true) != 0x00 || dut->ym_irq_n_o != 1) {
        std::fprintf(stderr, "FAIL: RESET DRV did not clear YM3812\n");
        return 1;
    }
    std::printf("PASS: ISA RESET DRV propagation\n");

    // 4. End-to-end polyphonic AdLib playback over ISA 388h/389h with 14.31818 MHz OSC
    std::ifstream fin(argv[1]);
    if (!fin) {
        std::fprintf(stderr, "FAIL: cannot open %s\n", argv[1]);
        return 1;
    }

    int samples_checked = 0;
    int nonzero_samples = 0;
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
            adlib_write(dut, static_cast<uint8_t>(addr), static_cast<uint8_t>(val));
        } else if (kind == 'S') {
            int s_idx = 0, exp_sample = 0, exp_mant = 0, exp_exp = 0;
            iss >> s_idx >> exp_sample >> exp_mant >> exp_exp;

            // 72 PhiM cycles * 4 (OSC/4) = 288 ISA OSC ticks per sample
            int valid_pulses = 0;
            int16_t got_sample = 0;
            for (int c = 0; c < 288; ++c) {
                tick(dut, true);
                if (dut->sample_valid_o) {
                    valid_pulses++;
                    got_sample = static_cast<int16_t>(dut->sample_o);
                }
            }
            if (valid_pulses != 1) {
                std::fprintf(stderr, "FAIL: ISA sample %d expected 1 pulse per 288 OSC ticks, got %d\n",
                             s_idx, valid_pulses);
                return 1;
            }
            if (got_sample != exp_sample) {
                std::fprintf(stderr, "FAIL: ISA sample %d mismatch: RTL=%d oracle=%d\n",
                             s_idx, got_sample, exp_sample);
                return 1;
            }
            if (got_sample != 0) nonzero_samples++;
            samples_checked++;
        }
    }

    std::printf("PASS: %d/%d ISA AdLib samples matched independent YM3812 oracle exactly (nonzero=%d)\n",
                samples_checked, samples_checked, nonzero_samples);
    std::printf("TEST PASSED: adlib_msc\n");
    delete dut;
    return 0;
}
