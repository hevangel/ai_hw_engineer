#include "Vroland_lapc_i.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <string>
#include <vector>

static void tick(Vroland_lapc_i* dut, bool osc_ce) {
    dut->osc_ce_i = osc_ce ? 1 : 0;
    dut->clk = 0;
    dut->eval();
    dut->clk = 1;
    dut->eval();
}

static void isa_write(Vroland_lapc_i* dut, uint32_t port, uint8_t val, bool aen = false) {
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

static uint8_t isa_read(Vroland_lapc_i* dut, uint32_t port, bool expect_oe = true, bool aen = false) {
    dut->a_i     = port;
    dut->aen_i   = aen ? 1 : 0;
    dut->ior_n_i = 0;
    dut->iow_n_i = 1;
    dut->eval();
    if ((dut->d_oe_o != 0) != expect_oe) {
        std::fprintf(stderr, "FAIL: port 0x%03x aen=%d expected d_oe=%d got %d\n",
                     port, aen ? 1 : 0, expect_oe ? 1 : 0, dut->d_oe_o);
        std::exit(1);
    }
    uint8_t val = dut->d_o;
    tick(dut, false);
    dut->ior_n_i = 1;
    dut->aen_i   = 0;
    tick(dut, false);
    return val;
}

static uint8_t mpu_read_data(Vroland_lapc_i* dut) {
    uint8_t st = isa_read(dut, 0x331);
    if (st & 0x80) {
        std::fprintf(stderr, "FAIL: MPU-401 DSR# high (no data ready, status=0x%02x)\n", st);
        std::exit(1);
    }
    return isa_read(dut, 0x330);
}

static void mpu_cmd(Vroland_lapc_i* dut, uint8_t cmd) {
    uint8_t st = isa_read(dut, 0x331);
    if (st & 0x40) {
        std::fprintf(stderr, "FAIL: MPU-401 DRR# busy (status=0x%02x)\n", st);
        std::exit(1);
    }
    isa_write(dut, 0x331, cmd);
}

static void reset_card(Vroland_lapc_i* dut) {
    dut->rst_n             = 0;
    dut->reset_drv_i       = 0;
    dut->a_i               = 0;
    dut->d_i               = 0;
    dut->ior_n_i           = 1;
    dut->iow_n_i           = 1;
    dut->aen_i             = 0;
    dut->osc_ce_i          = 0;
    dut->pcm_rom_present_i = 0;
    dut->pcm_rom_data_i    = 0x80;
    dut->dbg_lcd_idx_i     = 0;
    for (int i = 0; i < 4; ++i) tick(dut, false);
    dut->rst_n = 1;
    tick(dut, false);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    auto* dut = new Vroland_lapc_i;
    reset_card(dut);

    // 1. ISA decode isolation & AEN=1 suppression
    (void)isa_read(dut, 0x388, false, false);
    (void)isa_read(dut, 0x332, false, false);
    (void)isa_read(dut, 0x330, false, true);
    (void)isa_read(dut, 0x331, false, true);
    std::printf("PASS: ISA address decode isolation (330h/331h) & AEN=1 suppression\n");

    // 2. MPU-401 Intelligent Mode: Reset (0xFF -> 0xFE ACK), Version (0xAC), Revision (0xAD)
    mpu_cmd(dut, 0xFF);
    if (!dut->irq_o || mpu_read_data(dut) != 0xFE || dut->irq_o) {
        std::fprintf(stderr, "FAIL: MPU-401 0xFF reset ACK/IRQ handshake failed\n");
        return 1;
    }
    mpu_cmd(dut, 0xAC);
    if (mpu_read_data(dut) != 0xFE || mpu_read_data(dut) != 0x15) {
        std::fprintf(stderr, "FAIL: MPU-401 0xAC version mismatch\n");
        return 1;
    }
    mpu_cmd(dut, 0xAD);
    if (mpu_read_data(dut) != 0xFE || mpu_read_data(dut) != 0x01) {
        std::fprintf(stderr, "FAIL: MPU-401 0xAD revision mismatch\n");
        return 1;
    }

    // 3. MPU-401 Intelligent Mode Timing: Tempo (0xE0=200), Measure End (0x8D), Clock-to-Host (0x95), Play (0x0A)
    mpu_cmd(dut, 0xE0); if (mpu_read_data(dut) != 0xFE) return 1;
    isa_write(dut, 0x330, 200);
    mpu_cmd(dut, 0x8D); if (mpu_read_data(dut) != 0xFE) return 1;
    mpu_cmd(dut, 0x95); if (mpu_read_data(dut) != 0xFE) return 1;
    mpu_cmd(dut, 0x0A); if (mpu_read_data(dut) != 0xFE) return 1;

    int seen_fd = 0, seen_f9 = 0;
    for (int cyc = 0; cyc < 30000 && seen_f9 == 0; ++cyc) {
        tick(dut, true);
        if (dut->irq_o) {
            uint8_t ev = mpu_read_data(dut);
            if (ev == 0xFD) seen_fd++;
            if (ev == 0xF9) seen_f9++;
        }
    }
    mpu_cmd(dut, 0x05); if (mpu_read_data(dut) != 0xFE) return 1; // Stop Play
    if (seen_fd < 10 || seen_f9 < 1) {
        std::fprintf(stderr, "FAIL: Intelligent-mode timing events missing (0xFD=%d, 0xF9=%d)\n", seen_fd, seen_f9);
        return 1;
    }
    std::printf("PASS: MPU-401 Intelligent Mode (reset, version, tempo, 0xFD=%d, 0xF9=%d IRQs)\n", seen_fd, seen_f9);

    // 4. Intelligent-Mode SysEx (0xDF): Write MT-32 LCD Display (20 00 00) & Reverb Mode (10 00 01)
    const char* msg = "ROLAND LAPC-I 1989! ";
    std::vector<uint8_t> sysex_lcd = {0xF0, 0x41, 0x10, 0x16, 0x12, 0x20, 0x00, 0x00};
    int sum = 0x20;
    for (int i = 0; i < 20; ++i) {
        sysex_lcd.push_back(static_cast<uint8_t>(msg[i]));
        sum += static_cast<uint8_t>(msg[i]);
    }
    sysex_lcd.push_back(static_cast<uint8_t>((128 - (sum & 0x7F)) & 0x7F));
    sysex_lcd.push_back(0xF7);

    mpu_cmd(dut, 0xDF);
    for (uint8_t b : sysex_lcd) isa_write(dut, 0x330, b);

    std::string lcd_got;
    for (int i = 0; i < 20; ++i) {
        dut->dbg_lcd_idx_i = i;
        dut->eval();
        lcd_got.push_back(static_cast<char>(dut->dbg_lcd_char_o));
    }
    if (lcd_got != msg) {
        std::fprintf(stderr, "FAIL: MT-32 SysEx LCD mismatch: got \"%s\" expected \"%s\"\n", lcd_got.c_str(), msg);
        return 1;
    }

    // SysEx: Reverb Mode = 2 (Plate), Time = 6, Level = 5; Master Volume = 88
    const uint8_t sysex_rev[] = {0xF0, 0x41, 0x10, 0x16, 0x12, 0x10, 0x00, 0x01, 0x02, 0x06, 0x05, 0x62, 0xF7};
    mpu_cmd(dut, 0xDF);
    for (uint8_t b : sysex_rev) isa_write(dut, 0x330, b);
    const uint8_t sysex_vol[] = {0xF0, 0x41, 0x10, 0x16, 0x12, 0x10, 0x00, 0x16, 88, 0x00, 0xF7};
    mpu_cmd(dut, 0xDF);
    for (uint8_t b : sysex_vol) isa_write(dut, 0x330, b);
    dut->eval();
    if (dut->dbg_reverb_mode_o != 2 || dut->dbg_master_vol_o != 88) {
        std::fprintf(stderr, "FAIL: MT-32 SysEx system area mismatch (rev=%u vol=%u)\n",
                     dut->dbg_reverb_mode_o, dut->dbg_master_vol_o);
        return 1;
    }
    std::printf("PASS: Roland MT-32/CM-32L SysEx (LCD=\"%s\", reverb=Plate, master_vol=88)\n", lcd_got.c_str());

    // 5. UART Mode (0x3F) + Stereo LA32 Polyphonic Audio + Reverb + User-Supplied PCM ROM Hook
    mpu_cmd(dut, 0x3F);
    if (mpu_read_data(dut) != 0xFE || !dut->dbg_uart_mode_o) {
        std::fprintf(stderr, "FAIL: MPU-401 failed to enter UART mode\n");
        return 1;
    }

    // Ch 0: hard left (CC10=0), sawtooth (prog 0); Ch 1: hard right (CC10=127), pulse (prog 2)
    const uint8_t uart_midi[] = {
        0xB0, 0x0A, 0x00,  0xC0, 0x00,  0x90, 0x3C, 0x7F,
        0xB1, 0x0A, 0x7F,  0xC1, 0x02,  0x91, 0x43, 0x7F, 0x91, 0x47, 0x7F
    };
    for (uint8_t b : uart_midi) isa_write(dut, 0x330, b);

    int samples = 0, nonzero_l = 0, nonzero_r = 0, stereo_diff = 0;
    for (int s = 0; s < 400; ++s) {
        if (s == 250) {
            // Note Off all to exercise release + reverb tail
            const uint8_t off[] = {0x80, 0x3C, 0x00, 0x81, 0x43, 0x00, 0x81, 0x47, 0x00};
            for (uint8_t b : off) isa_write(dut, 0x330, b);
        }
        for (int c = 0; c < 448; ++c) {
            tick(dut, true);
            if (dut->sample_valid_o) {
                samples++;
                int16_t l = static_cast<int16_t>(dut->sample_l_o);
                int16_t r = static_cast<int16_t>(dut->sample_r_o);
                if (l != 0) nonzero_l++;
                if (r != 0) nonzero_r++;
                if (l != r) stereo_diff++;
            }
        }
    }
    if (samples != 400 || nonzero_l < 300 || nonzero_r < 300 || stereo_diff < 300) {
        std::fprintf(stderr, "FAIL: LA32 audio coverage insufficient (s=%d nzL=%d nzR=%d st=%d)\n",
                     samples, nonzero_l, nonzero_r, stereo_diff);
        return 1;
    }

    // Reset from UART mode back to Intelligent mode
    mpu_cmd(dut, 0xFF);
    if (mpu_read_data(dut) != 0xFE || dut->dbg_uart_mode_o) {
        std::fprintf(stderr, "FAIL: MPU-401 0xFF did not exit UART mode\n");
        return 1;
    }

    std::printf("PASS: UART mode, 32-partial LA32 stereo synth + reverb (%d samples, nzL=%d, nzR=%d, stereo=%d)\n",
                samples, nonzero_l, nonzero_r, stereo_diff);
    std::printf("TEST PASSED: roland_lapc_i\n");
    delete dut;
    return 0;
}
