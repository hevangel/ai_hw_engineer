// Private line protocol used only by host/server.py.
//
// The simulator is a thin driver around the Mark-8 RTL: every visible value
// (LEDs, address, memory data, output latches, counters) comes from the
// Verilated model. The host only sets switch positions and pulses momentary
// controls, exactly like an operator at the front panel.
#include "Vmark8.h"
#include "verilated.h"
#include <algorithm>
#include <cstdint>
#include <deque>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vmark8 top;

    // Panel switch state held by the host.
    bool jam_mode = true;   // INTERRUPT/JAM: true = JAM
    bool run_mode = false;  // RUN/SINGLE STEP: true = RUN
    uint8_t sr = 0;
    uint8_t in_port0 = 0, in_port1 = 0;
    bool running = false;

    top.clk = 0;
    top.rst_n = 0;
    top.sr = 0;
    top.run = 0;
    top.jam = 1;
    top.lah = top.lal = top.deposit = top.examine = 0;
    top.int_btn = top.step = top.init = 0;
    top.in_port0 = top.in_port1 = 0;
    top.host_mem_addr = 0;
    top.host_mem_data = 0;
    top.host_mem_write = 0;
    top.eval();

    auto tick = [&]() {
        top.clk = 0;
        top.eval();
        top.clk = 1;
        top.eval();
    };

    for (int i = 0; i < 4; ++i) tick();
    top.rst_n = 1;
    tick();
    tick();

    // Stop the CPU at the next safe boundary so the panel can own the
    // address latches and memory.
    auto park = [&]() {
        top.run = 0;
        top.step = 0;
        for (int i = 0; i < 64 && !top.parked; ++i) tick();
    };

    auto pulse = [&](auto set, auto clear) {
        set();
        tick();
        clear();
        tick();
    };

    auto memory_window = [&](uint16_t start, int count) {
        std::ostringstream out;
        out << "[";
        for (int i = 0; i < count; ++i) {
            if (i) out << ",";
            top.host_mem_addr = (start + i) & 0x3fff;
            top.eval();
            out << unsigned(top.host_mem_read);
        }
        out << "]";
        return out.str();
    };

    auto state = [&]() {
        const uint16_t address = (uint16_t(top.led_hi & 0x3f) << 8) | top.led_lo;
        std::ostringstream out;
        out << "{\"sr\":" << unsigned(sr)
            << ",\"hi\":" << unsigned(top.led_hi)
            << ",\"lo\":" << unsigned(top.led_lo)
            << ",\"address\":" << address
            << ",\"memoryData\":" << unsigned(top.led_mem)
            << ",\"out0\":" << unsigned(top.led_out0)
            << ",\"out\":[" << unsigned(top.out_latch0) << ","
            << unsigned(top.out_latch1) << "," << unsigned(top.out_latch2) << ","
            << unsigned(top.out_latch3) << "," << unsigned(top.out_latch4) << ","
            << unsigned(top.out_latch5) << "," << unsigned(top.out_latch6) << "]"
            << ",\"lastOutPort\":" << unsigned(top.last_output_port)
            << ",\"lastOutData\":" << unsigned(top.last_output_data)
            << ",\"pc\":" << unsigned(top.pc)
            << ",\"a\":" << unsigned(top.accumulator)
            << ",\"flags\":" << unsigned(top.flags)
            << ",\"halted\":" << (top.halted ? "true" : "false")
            << ",\"parked\":" << (top.parked ? "true" : "false")
            << ",\"jam\":" << (jam_mode ? "true" : "false")
            << ",\"runMode\":" << (run_mode ? "true" : "false")
            << ",\"running\":" << (running ? "true" : "false")
            << ",\"cycles\":" << top.cycle_count
            << ",\"instructions\":" << top.instruction_count
            << ",\"inport0\":" << unsigned(in_port0)
            << ",\"inport1\":" << unsigned(in_port1)
            << ",\"memory\":" << memory_window(address, 16)
            << "}";
        return out.str();
    };

    std::string line;
    while (std::getline(std::cin, line)) {
        std::istringstream in(line);
        std::string command;
        long x = 0, y = 0;
        in >> command >> x >> y;

        if (command == "QUIT") break;
        if (command == "STATE") {
            /* nothing */
        } else if (command == "RESET") {
            running = false;
            top.run = 0;
            top.rst_n = 0;
            tick();
            tick();
            top.rst_n = 1;
            tick();
        } else if (command == "MODE") {
            // MODE <jam 0|1> <run 0|1>
            jam_mode = x != 0;
            run_mode = y != 0;
            top.jam = jam_mode;
            if (!run_mode) { running = false; park(); }
        } else if (command == "SR") {
            sr = uint8_t(x & 0xff);
            top.sr = sr;
        } else if (command == "INPORT") {
            if (x == 0) { in_port0 = uint8_t(y & 0xff); top.in_port0 = in_port0; }
            else if (x == 1) { in_port1 = uint8_t(y & 0xff); top.in_port1 = in_port1; }
            else { std::cout << "{\"error\":\"no such input port\"}" << std::endl; continue; }
        } else if (command == "LAH" || command == "LAL" ||
                   command == "DEPOSIT" || command == "EXAMINE") {
            if (!jam_mode || run_mode) {
                std::cout << "{\"error\":\"set INTERRUPT/JAM to JAM and RUN/SINGLE STEP to STEP\"}"
                          << std::endl;
                continue;
            }
            park();
            if (command == "LAH") pulse([&] { top.lah = 1; }, [&] { top.lah = 0; });
            if (command == "LAL") pulse([&] { top.lal = 1; }, [&] { top.lal = 0; });
            if (command == "DEPOSIT") pulse([&] { top.deposit = 1; }, [&] { top.deposit = 0; });
            if (command == "EXAMINE") pulse([&] { top.examine = 1; }, [&] { top.examine = 0; });
        } else if (command == "INTERRUPT") {
            jam_mode = false;
            top.jam = 0;
            top.int_btn = 1;
            tick();
            top.int_btn = 0;
            tick();
            // A halted CPU wakes into T1I. Keep READY high long enough for
            // that transition so the next RUN/STEP can make progress.
            if (run_mode) {
                top.run = 1;
                for (int i = 0; i < 64 && top.halted; ++i) tick();
                top.run = 0;
            }
        } else if (command == "STEP") {
            if (run_mode) {
                std::cout << "{\"error\":\"set RUN/SINGLE STEP to STEP\"}" << std::endl;
                continue;
            }
            uint32_t before = top.cycle_count;
            top.step = 1;
            tick();
            top.step = 0;
            for (int i = 0; i < 40 && top.cycle_count == before; ++i) tick();
        } else if (command == "RUN") {
            int count = int(std::clamp<long>(x, 0, 200000));
            running = run_mode;
            top.run = run_mode ? 1 : 0;
            for (int i = 0; i < count && run_mode && !top.halted; ++i) tick();
            top.run = 0;
            top.eval();
        } else if (command == "PAUSE") {
            running = false;
            run_mode = false;
            park();
        } else if (command == "POKE") {
            park();
            top.host_mem_addr = uint16_t(x & 0x3fff);
            top.host_mem_data = uint8_t(y & 0xff);
            top.host_mem_write = 1;
            tick();
            top.host_mem_write = 0;
            tick();
        } else if (command == "PEEK") {
            int start = int(std::clamp<long>(x, 0, 0x3fff));
            int count = int(std::clamp<long>(y, 0, 256));
            std::cout << "{\"start\":" << start << ",\"memory\":"
                      << memory_window(uint16_t(start), count) << "}" << std::endl;
            continue;
        } else {
            std::cout << "{\"error\":\"unknown command\"}" << std::endl;
            continue;
        }
        std::cout << state() << std::endl;
    }
    top.final();
    return 0;
}
