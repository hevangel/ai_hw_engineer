// Run the existing reset ROM on the transaction-facing i486DX.
#include "Vi486_reference.h"

#include <array>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <string_view>
#include <vector>

struct Transfer {
    uint32_t clock, address, data;
    unsigned lanes;
    std::string_view kind;
    bool locked;
};

class Machine {
public:
    std::array<uint8_t, 256> rom{};
    std::array<uint8_t, 512> ram{};
    Vi486_reference cpu;
    std::vector<Transfer> transfers;
    uint32_t clocks = 0;

    void reset() {
        cpu.rst_n = 0;
        cpu.intr = 0;
        cpu.nmi = 0;
        cpu.ignne_n = 1;
        cpu.a20m_n = 1;
        cpu.flush = 0;
        cpu.snoop_valid = 0;
        cpu.snoop_addr = 0;
        cpu.mem_ready = 0;
        cpu.mem_rdata = 0;
        cpu.mem_cacheable = 0;
        cpu.clk = 0;
        cpu.eval();
        cpu.clk = 1;
        cpu.eval();
        cpu.clk = 0;
        cpu.eval();
        cpu.rst_n = 1;
    }

    uint32_t read(uint32_t address) const {
        switch (address) {
            case 0xfffffff0: return 0x000000ea;
            case 0xfffffff4: return 0x000000f0;
            case 0x00100180: return 0xaabbccdd;
            default: break;
        }
        if (address < ram.size()) return word(ram.data() + address);
        if (address >= 0xf0000 && address < 0xf0000 + rom.size())
            return word(rom.data() + (address - 0xf0000));
        return 0;
    }

    void tick() {
        cpu.clk = 0;
        cpu.eval();
        const uint32_t address = cpu.mem_addr << 2;
        cpu.mem_ready = cpu.mem_valid;
        cpu.mem_cacheable = !cpu.mem_io && !cpu.mem_inta && !cpu.mem_special;
        cpu.mem_rdata = read(address);
        cpu.eval();
        ++clocks;
        if (cpu.mem_valid) {
            const std::string_view kind = cpu.mem_special ? "SPECIAL" :
                cpu.mem_fetch ? "FETCH" : cpu.mem_write ? "WRITE" :
                cpu.mem_fill_follow || cpu.mem_fill_first ? "FILL" : "READ";
            transfers.push_back({clocks, address,
                cpu.mem_write ? cpu.mem_wdata : cpu.mem_rdata, cpu.mem_be, kind,
                static_cast<bool>(cpu.mem_locked)});
            if (cpu.mem_write && !cpu.mem_io && address < ram.size())
                for (unsigned lane = 0; lane < 4; ++lane)
                    if (cpu.mem_be & (1u << lane))
                        ram[address + lane] = static_cast<uint8_t>(cpu.mem_wdata >> (lane * 8));
        }
        cpu.clk = 1;
        cpu.eval();
    }

    void snapshot(unsigned step, uint32_t previousIp, bool final) {
        static constexpr unsigned registers[] = {0, 3, 1, 2, 6, 7, 5, 4, 8, 9, 11, 34};
        std::cout << (step ? ",\n" : "") << "{\"step\":" << step
                  << ",\"clock\":" << clocks << ",\"previousIp\":" << previousIp
                  << ",\"halted\":" << (final ? "true" : "false") << ",\"registers\":[";
        for (unsigned i = 0; i < std::size(registers); ++i)
            std::cout << (i ? "," : "") << cpu.debug_state[registers[i]];
        std::cout << "],\"memory\":{\"unaligned\":" << word(ram.data() + 0x103)
                  << ",\"a20\":" << word(ram.data() + 0x180)
                  << ",\"x87Low\":" << word(ram.data() + 0x10b)
                  << ",\"x87High\":" << word(ram.data() + 0x10f)
                  << "},\"bus\":[";
        for (unsigned i = 0; i < transfers.size(); ++i) {
            const auto& event = transfers[i];
            std::cout << (i ? "," : "") << "{\"clock\":" << event.clock
                      << ",\"address\":" << event.address << ",\"data\":" << event.data
                      << ",\"lanes\":" << event.lanes << ",\"kind\":\"" << event.kind
                      << "\",\"locked\":" << (event.locked ? "true" : "false") << "}";
        }
        std::cout << "]}";
        transfers.clear();
    }

private:
    static uint32_t word(const uint8_t* bytes) {
        return uint32_t(bytes[0]) | (uint32_t(bytes[1]) << 8) |
               (uint32_t(bytes[2]) << 16) | (uint32_t(bytes[3]) << 24);
    }
};

int main(int argc, char** argv) {
    if (argc != 2) return 2;

    Machine machine;
    std::ifstream rom(argv[1], std::ios::binary);
    rom.read(reinterpret_cast<char*>(machine.rom.data()), machine.rom.size());
    if (!rom.eof() || rom.gcount() == 0) return 2;
    machine.reset();

    unsigned retired = 0, waitClocks = 0;
    uint32_t previousIp = machine.cpu.debug_state[8];
    std::cout << "[\n";
    machine.snapshot(0, previousIp, false);
    for (unsigned i = 0; i < 3000; ++i) {
        machine.tick();
        const uint32_t ip = machine.cpu.debug_state[8];
        if (ip == 0x64 && !machine.cpu.ferr_n && machine.cpu.ignne_n && ++waitClocks == 16)
            machine.cpu.ignne_n = 0;
        if (machine.cpu.shutdown) break;
        if (machine.cpu.retire) {
            ++retired;
            if (ip == 0x7f) machine.cpu.a20m_n = 0;
            // Include the external HLT cycle in the last instruction's trace.
            if (ip != 0x89) {
                machine.snapshot(retired, previousIp, false);
                previousIp = ip;
            }
        }
        if (machine.cpu.halted) {
            if (retired != 41 || ip != 0x89 || machine.cpu.debug_state[3] != 0x443322aa)
                break;
            machine.snapshot(retired, previousIp, true);
            std::cout << "\n]\n";
            return 0;
        }
    }
    std::cerr << "Reset diagnostics failed after " << retired
              << " retirements at EIP " << std::hex << machine.cpu.debug_state[8] << '\n';
    return 1;
}
