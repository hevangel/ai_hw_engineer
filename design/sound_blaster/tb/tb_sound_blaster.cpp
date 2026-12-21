#include "Vsound_blaster.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>

static void tick(Vsound_blaster* dut, bool osc_ce) {
    dut->osc_ce_i = osc_ce ? 1 : 0;
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void isa_write(Vsound_blaster* dut, uint32_t port, uint8_t val, bool aen = false) {
    dut->a_i     = port;
    dut->d_i     = val;
    dut->aen_i   = aen ? 1 : 0;
    dut->ior_n_i = 1;
    dut->iow_n_i = 0;
    tick(dut, false);
    tick(dut, false);
    dut->iow_n_i = 1;
    dut->aen_i   = 0;
    tick(dut, false);
}

static uint8_t isa_read(Vsound_blaster* dut, uint32_t port, bool expect_oe = true, bool aen = false) {
    dut->a_i     = port;
    dut->aen_i   = aen ? 1 : 0;
    dut->ior_n_i = 0;
    dut->iow_n_i = 1;
    dut->eval();
    bool oe = dut->d_oe_o != 0;
    if (oe != expect_oe) {
        std::fprintf(stderr, "FAIL: port 0x%03x aen=%d expected d_oe=%d got %d\n",
                     port, aen ? 1 : 0, expect_oe ? 1 : 0, oe ? 1 : 0);
        std::exit(1);
    }
    uint8_t val = dut->d_o;
    tick(dut, false);
    dut->ior_n_i = 1;
    dut->aen_i   = 0;
    tick(dut, false);
    return val;
}

static uint8_t dsp_read_byte(Vsound_blaster* dut) {
    uint8_t st = isa_read(dut, 0x22E);
    if ((st & 0x80) == 0) {
        std::fprintf(stderr, "FAIL: DSP read status 0x22E bit 7 not set (got 0x%02x)\n", st);
        std::exit(1);
    }
    return isa_read(dut, 0x22A);
}

static void dsp_write_byte(Vsound_blaster* dut, uint8_t val) {
    uint8_t st = isa_read(dut, 0x22C);
    if (st & 0x80) {
        std::fprintf(stderr, "FAIL: DSP write status 0x22C busy (0x%02x)\n", st);
        std::exit(1);
    }
    isa_write(dut, 0x22C, val);
}

static void reset_card(Vsound_blaster* dut) {
    dut->rst_n       = 0;
    dut->reset_drv_i = 0;
    dut->a_i         = 0;
    dut->d_i         = 0;
    dut->ior_n_i     = 1;
    dut->iow_n_i     = 1;
    dut->aen_i       = 0;
    dut->osc_ce_i    = 0;
    dut->dack8_n_i   = 1;
    dut->dma_wr_i    = 0;
    dut->dack16_n_i  = 1;
    dut->dma_d16_i   = 0;
    for (int i = 0; i < 4; ++i) tick(dut, false);
    dut->rst_n = 1;
    tick(dut, false);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    int mode = (argc > 1) ? std::atoi(argv[1]) : 3;
    auto* dut = new Vsound_blaster;
    reset_card(dut);

    // 1. ISA AEN suppression
    (void)isa_read(dut, 0x22E, false, true);
    (void)isa_read(dut, 0x388, false, true);

    // 2. DSP Reset sequence -> must return 0xAA
    isa_write(dut, 0x226, 0x01);
    isa_write(dut, 0x226, 0x00);
    uint8_t ack = dsp_read_byte(dut);
    if (ack != 0xAA) {
        std::fprintf(stderr, "FAIL [mode=%d]: DSP reset returned 0x%02x (expected 0xAA)\n", mode, ack);
        return 1;
    }

    // 3. DSP Version check (0xE1)
    dsp_write_byte(dut, 0xE1);
    uint8_t vmaj = dsp_read_byte(dut);
    uint8_t vmin = dsp_read_byte(dut);
    const uint8_t exp_maj[4] = {1, 2, 3, 4};
    const uint8_t exp_min[4] = {5, 1, 2, 5};
    if (vmaj != exp_maj[mode] || vmin != exp_min[mode]) {
        std::fprintf(stderr, "FAIL [mode=%d]: DSP version %u.%02u != expected %u.%02u\n",
                     mode, vmaj, vmin, exp_maj[mode], exp_min[mode]);
        return 1;
    }

    // 4. DSP ID (0xE0) & Test Register (0xE4 / 0xE8) & Speaker status (0xD1 / 0xD8)
    dsp_write_byte(dut, 0xE0);
    dsp_write_byte(dut, 0x5A);
    if (dsp_read_byte(dut) != 0xA5) {
        std::fprintf(stderr, "FAIL [mode=%d]: DSP ID 0xE0 mismatch\n", mode);
        return 1;
    }
    dsp_write_byte(dut, 0xE4);
    dsp_write_byte(dut, 0x3C);
    dsp_write_byte(dut, 0xE8);
    if (dsp_read_byte(dut) != 0x3C) {
        std::fprintf(stderr, "FAIL [mode=%d]: DSP test register mismatch\n", mode);
        return 1;
    }
    dsp_write_byte(dut, 0xD1); // speaker ON
    dsp_write_byte(dut, 0xD8);
    if (dsp_read_byte(dut) != 0xFF) {
        std::fprintf(stderr, "FAIL [mode=%d]: DSP speaker status != 0xFF\n", mode);
        return 1;
    }

    // 5. Direct DAC (0x10) produces nonzero audio
    dsp_write_byte(dut, 0x10);
    dsp_write_byte(dut, 0xF0);
    tick(dut, false);
    if (static_cast<int16_t>(dut->sample_l_o) <= 0) {
        std::fprintf(stderr, "FAIL [mode=%d]: Direct DAC 0xF0 did not produce positive PCM (%d)\n",
                     mode, static_cast<int16_t>(dut->sample_l_o));
        return 1;
    }

    // 6. 8-bit Single-Cycle DMA (0x14) with 4 bytes -> verify DREQ8 + IRQ8 + 0x22E Ack
    dsp_write_byte(dut, 0x40);
    dsp_write_byte(dut, 240); // fast time constant for simulation
    dsp_write_byte(dut, 0x14);
    dsp_write_byte(dut, 0x03); // length - 1 = 3 (4 bytes)
    dsp_write_byte(dut, 0x00);

    const uint8_t dma_bytes[4] = {0x90, 0xB0, 0xD0, 0xF0};
    int transferred = 0;
    for (int cyc = 0; cyc < 5000 && transferred < 4; ++cyc) {
        tick(dut, true);
        if (dut->dreq8_o) {
            dut->dack8_n_i = 0;
            dut->d_i       = dma_bytes[transferred];
            dut->dma_wr_i  = 1;
            tick(dut, false);
            dut->dack8_n_i = 1;
            dut->dma_wr_i  = 0;
            transferred++;
        }
    }
    if (transferred != 4 || !dut->irq_o) {
        std::fprintf(stderr, "FAIL [mode=%d]: 8-bit DMA transferred=%d irq=%d\n",
                     mode, transferred, dut->irq_o);
        return 1;
    }
    (void)isa_read(dut, 0x22E); // Acknowledge 8-bit IRQ
    if (dut->irq_o) {
        std::fprintf(stderr, "FAIL [mode=%d]: 0x22E read did not clear 8-bit IRQ\n", mode);
        return 1;
    }

    // 7. AdLib / OPL FM mirror at 388h/389h timer detection
    isa_write(dut, 0x388, 0x04); isa_write(dut, 0x389, 0x60);
    isa_write(dut, 0x388, 0x04); isa_write(dut, 0x389, 0x80);
    if ((isa_read(dut, 0x388) & 0xE0) != 0x00) {
        std::fprintf(stderr, "FAIL [mode=%d]: FM mirror pre-timer status != 0x00\n", mode);
        return 1;
    }
    isa_write(dut, 0x388, 0x02); isa_write(dut, 0x389, 0xFF);
    isa_write(dut, 0x388, 0x04); isa_write(dut, 0x389, 0x21);
    for (int i = 0; i < 1152; ++i) tick(dut, true);
    if ((isa_read(dut, 0x388) & 0xE0) != 0xC0) {
        std::fprintf(stderr, "FAIL [mode=%d]: FM mirror Timer 1 did not fire\n", mode);
        return 1;
    }

    // 8. Mode-specific tests
    if (mode == 0) {
        // SB 1.0 + C/MS: write SAA1099 #0 at 220h/221h (A0=1 addr, A0=0 data)
        isa_write(dut, 0x221, 0x1C); isa_write(dut, 0x220, 0x01); // sound_en=1
        isa_write(dut, 0x221, 0x00); isa_write(dut, 0x220, 0xFF);
        isa_write(dut, 0x221, 0x14); isa_write(dut, 0x220, 0x01);
        for (int i = 0; i < 400; ++i) tick(dut, true);
    }
    if (mode >= 2) {
        // SB Pro 2 / SB 16 Mixer at 224h/225h
        isa_write(dut, 0x224, 0x22); isa_write(dut, 0x225, 0xCC);
        if (isa_read(dut, 0x225) != 0xCC) {
            std::fprintf(stderr, "FAIL [mode=%d]: Mixer 0x22 readback mismatch\n", mode);
            return 1;
        }
    }
    if (mode == 3) {
        // SB 16: CT1745 IRQ/DMA setup (0x80/0x81) + 16-bit signed DMA (0xB0) + 0x22F Ack
        isa_write(dut, 0x224, 0x80);
        if (isa_read(dut, 0x225) != 0x02) {
            std::fprintf(stderr, "FAIL [mode=3]: CT1745 reg 0x80 default != 0x02\n");
            return 1;
        }
        dsp_write_byte(dut, 0x41);
        dsp_write_byte(dut, 0xAC); // 44100 Hz = 0xAC44
        dsp_write_byte(dut, 0x44);
        dsp_write_byte(dut, 0xB0); // 16-bit single-cycle DMA
        dsp_write_byte(dut, 0x10); // signed mono
        dsp_write_byte(dut, 0x01); // 2 samples (len-1 = 1)
        dsp_write_byte(dut, 0x00);

        int xfer16 = 0;
        const int16_t s16[2] = {12000, -12000};
        for (int cyc = 0; cyc < 5000 && xfer16 < 2; ++cyc) {
            tick(dut, true);
            if (dut->dreq16_o) {
                dut->dack16_n_i = 0;
                dut->dma_d16_i  = static_cast<uint16_t>(s16[xfer16]);
                dut->dma_wr_i   = 1;
                tick(dut, false);
                dut->dack16_n_i = 1;
                dut->dma_wr_i   = 0;
                xfer16++;
            }
        }
        if (xfer16 != 2 || !dut->irq_o) {
            std::fprintf(stderr, "FAIL [mode=3]: SB16 16-bit DMA xfer=%d irq=%d\n", xfer16, dut->irq_o);
            return 1;
        }
        isa_write(dut, 0x224, 0x82);
        if ((isa_read(dut, 0x225) & 0x02) == 0) {
            std::fprintf(stderr, "FAIL [mode=3]: CT1745 reg 0x82 bit 1 (16-bit IRQ) not set\n");
            return 1;
        }
        (void)isa_read(dut, 0x22F); // Acknowledge 16-bit IRQ
        if (dut->irq_o) {
            std::fprintf(stderr, "FAIL [mode=3]: 0x22F read did not clear 16-bit IRQ\n");
            return 1;
        }
    }

    std::printf("PASS: Sound Blaster CARD_MODE=%d (DSP v%u.%02u, DMA, IRQ, FM mirror, mixer/CMS)\n",
                mode, vmaj, vmin);
    delete dut;
    return 0;
}
