// One line of input advances the running machine by a bounded clock budget.
// The host supplies storage and observes text RAM. All instructions run in RTL.
#include "Vsocket_pc.h"
#include "verilated.h"
#include <array>
#include <bitset>
#include <fstream>
#include <iostream>
#include <vector>

int main(int argc, char **argv) {
    if (argc != 5) return 2;
    Verilated::commandArgs(argc, argv);
    Vsocket_pc pc;
    std::array<uint8_t,65536> rom;
    std::ifstream file(argv[1], std::ios::binary);
    if (!file.read(reinterpret_cast<char*>(rom.data()), rom.size()) || file.peek() != EOF)
        return 2;
    std::vector<uint8_t> ram(std::stoul(argv[2]) << 20);
    pc.ppi_enabled = std::stoi(argv[3]);
    pc.adlib_enabled = std::stoi(argv[4]);
    pc.key = 0;
    pc.rst_n = 0;
    uint64_t clocks = 0, retired = 0, reads = 0, writes = 0;
    uint32_t last_read = 0;
    std::ofstream trace;
    // Sample the board interface immediately before each rising edge.
    auto tick = [&]() {
        pc.clk = 0;
        pc.eval();
        const uint32_t addr = pc.address;
        if (pc.valid && !pc.io && !pc.writing) {
            ++reads;
            last_read = addr;
            uint64_t data = 0;
            for (unsigned i=0; i<8; ++i) {
                if (!(pc.lanes & (1u << i))) continue;
                uint32_t a = addr + i;
                bool bios = a >= 0xffff0000 || (a >> 16) == 0xf;
                uint8_t byte = bios ? rom[a & 65535] : a < ram.size() ? ram[a] : 255;
                data |= uint64_t(byte) << (8*i);
            }
            pc.data_in = data;
            pc.eval();
        }
        if (pc.rst_n && pc.valid && !pc.io && pc.writing) {
            ++writes;
            for (unsigned i=0; i<8; ++i) {
                if (!(pc.lanes & (1u << i))) continue;
                uint32_t a = addr + i;
                if (a < ram.size() && (a >> 16) != 0xf)
                    ram[a] = pc.data_out >> (8*i);
            }
        }
        if (trace.is_open()) {
            trace << '#' << 2*clocks << "\n0c\n" << int(pc.valid) << "v\n"
                  << int(pc.io) << "i\n" << int(pc.writing) << "w\n"
                  << int(pc.retire) << "r\nb" << std::bitset<32>(addr)
                  << " a\nb" << std::bitset<8>(pc.lanes)
                  << " b\nb" << std::bitset<64>(pc.writing ? pc.data_out : pc.data_in)
                  << " d\nb" << std::bitset<16>(pc.port)
                  << " p\nb" << std::bitset<8>(pc.writing ? pc.io_out : pc.io_in)
                  << " x\n#" << 2*clocks+1 << "\n1c\n";
        }
        bool consumed = pc.key_read;
        retired += pc.retire;
        pc.clk = 1;
        pc.eval();
        if (consumed) pc.key = 0;
        ++clocks;
    };
    for (int i=0; i<12; ++i) tick();
    pc.rst_n = 1;
    unsigned key, count, capture;
    while (std::cin >> key >> count >> capture) {
        if (capture) {
            trace.open("bus.vcd");
            trace << "$timescale 1ns $end\n$scope module socket_pc $end\n"
                     "$var wire 1 c clk $end\n$var wire 1 v valid $end\n"
                     "$var wire 1 i io $end\n$var wire 1 w writing $end\n"
                     "$var wire 1 r retire $end\n$var wire 32 a address $end\n"
                     "$var wire 8 b lanes $end\n$var wire 64 d memory_data $end\n"
                     "$var wire 16 p port $end\n$var wire 8 x io_data $end\n"
                     "$upscope $end\n$enddefinitions $end\n";
        }
        if (key) pc.key = key;
        for (unsigned i=0; i<count && !Verilated::gotFinish(); ++i) {
            tick();
            if (pc.halted || pc.fault) break;
        }
        if (capture) trace.close();
        std::cout << clocks << ' ' << retired << ' ' << reads << ' ' << writes
                  << ' ' << last_read << ' ' << int(pc.halted) << ' ' << int(pc.fault)
                  << ' ' << int(pc.key) << ' ';
        for (int i=0; i<2000; ++i) {
            auto ch = ram[0xb8000 + 2*i];
            std::cout.put(ch >= 32 && ch < 127 ? ch : ' ');
        }
        std::cout << std::endl;
    }
    pc.final();
}
