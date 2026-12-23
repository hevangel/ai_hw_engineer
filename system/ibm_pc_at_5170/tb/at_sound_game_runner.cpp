#include "Vat_sound_game_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <vector>

static void write_wav_stereo_16(const char* path, uint32_t sample_rate,
                                const std::vector<int16_t>& interleaved) {
    std::ofstream f(path, std::ios::binary);
    if (!f) {
        std::fprintf(stderr, "FAIL: cannot open %s for writing\n", path);
        std::exit(1);
    }
    uint32_t data_bytes = static_cast<uint32_t>(interleaved.size() * sizeof(int16_t));
    uint32_t riff_size  = 36 + data_bytes;
    uint16_t audio_fmt  = 1; // PCM
    uint16_t num_ch     = 2; // Stereo
    uint16_t bits       = 16;
    uint32_t byte_rate  = sample_rate * num_ch * (bits / 8);
    uint16_t block_algn = num_ch * (bits / 8);
    uint32_t fmt_size   = 16;

    f.write("RIFF", 4);
    f.write(reinterpret_cast<const char*>(&riff_size), 4);
    f.write("WAVE", 4);
    f.write("fmt ", 4);
    f.write(reinterpret_cast<const char*>(&fmt_size), 4);
    f.write(reinterpret_cast<const char*>(&audio_fmt), 2);
    f.write(reinterpret_cast<const char*>(&num_ch), 2);
    f.write(reinterpret_cast<const char*>(&sample_rate), 4);
    f.write(reinterpret_cast<const char*>(&byte_rate), 4);
    f.write(reinterpret_cast<const char*>(&block_algn), 2);
    f.write(reinterpret_cast<const char*>(&bits), 2);
    f.write("data", 4);
    f.write(reinterpret_cast<const char*>(&data_bytes), 4);
    f.write(reinterpret_cast<const char*>(interleaved.data()), data_bytes);
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 3) {
        std::fprintf(stderr, "Usage: %s <rom.bin> <out.wav> [max_samples]\n", argv[0]);
        return 1;
    }

    // 1 MB RAM + 64 KB ROM mapped at 0x0F0000..0x0FFFFF and 0xFF0000..0xFFFFFF
    std::vector<uint8_t> ram(1024 * 1024, 0);
    std::vector<uint8_t> rom(65536, 0x90);
    {
        std::ifstream rf(argv[1], std::ios::binary);
        if (!rf) {
            std::fprintf(stderr, "FAIL: cannot open ROM %s\n", argv[1]);
            return 1;
        }
        rf.read(reinterpret_cast<char*>(rom.data()), 65536);
    }

    uint64_t max_samples = (argc > 3) ? std::strtoull(argv[3], nullptr, 10) : 400000;
    std::vector<int16_t> pcm;
    pcm.reserve(max_samples * 2);

    auto* dut = new Vat_sound_game_top;
    dut->rst_n = 0;
    dut->mem_rdata_i = 0;
    for (int i = 0; i < 8; ++i) {
        dut->clk = 0; dut->eval();
        dut->clk = 1; dut->eval();
    }
    dut->rst_n = 1;

    uint64_t cycles = 0;
    uint64_t retired = 0;
    uint64_t samples = 0;
    int32_t peak = 0;

    while (!dut->halted_o && !dut->fault_o && samples < max_samples) {
        // Combinational memory read before rising edge
        dut->clk = 0;
        dut->eval();

        if (dut->mem_req_o) {
            uint32_t a = dut->mem_addr_o & 0xFFFFFFu;
            uint32_t a_lo = a & 0xFFFFFu;
            if (dut->mem_wr_o) {
                if (a_lo < 0xF0000u) {
                    ram[a_lo] = dut->mem_wdata_o & 0xFF;
                }
            } else {
                uint8_t b0 = 0;
                if (a >= 0xFF0000u || a_lo >= 0xF0000u) {
                    b0 = rom[a & 0xFFFFu];
                } else {
                    b0 = ram[a_lo];
                }
                dut->mem_rdata_i = b0;
            }
        }

        dut->clk = 1;
        dut->eval();
        cycles++;
        if (dut->retire_o) retired++;
        if (dut->audio_valid_o) {
            int16_t l = static_cast<int16_t>(dut->audio_l_o);
            int16_t r = static_cast<int16_t>(dut->audio_r_o);
            pcm.push_back(l);
            pcm.push_back(r);
            int32_t al = l < 0 ? -l : l;
            int32_t ar = r < 0 ? -r : r;
            if (al > peak) peak = al;
            if (ar > peak) peak = ar;
            samples++;
        }
    }

    if (dut->fault_o) {
        std::fprintf(stderr, "FAIL: 80286 CPU faulted at PC=0x%06x after %llu instrs\n",
                     dut->retire_pc_o, static_cast<unsigned long long>(retired));
        return 1;
    }

    write_wav_stereo_16(argv[2], 49716, pcm);
    std::printf("PASS: 80286 executed %llu instructions over %llu cycles -> recorded %llu stereo samples (%.2f s, peak=%d) to %s\n",
                static_cast<unsigned long long>(retired),
                static_cast<unsigned long long>(cycles),
                static_cast<unsigned long long>(samples),
                static_cast<double>(samples) / 49716.0,
                peak, argv[2]);
    delete dut;
    return 0;
}
