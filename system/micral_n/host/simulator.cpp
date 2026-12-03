#include "Vmicral_n.h"
#include "verilated.h"
#include <algorithm>
#include <cstdint>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

// Private line protocol used only by web/server.py. All state is from RTL;
// the ASR-33 teletype is modeled as a byte pipe: TTYIN offers one byte per
// tick to the board's receiver FIFO, and transmitter strobes are logged.
// Clocks one instruction may need on the native 8008 (CALL: 3 cycles of T1-T3
// plus T4/T5, plus the tail of the previous instruction), with margin.
static const int STEP_CLOCKS = 64;

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vmicral_n board;
    board.clk = 0;
    board.rst_n = 0;
    board.cpu_enable = 0;
    board.substitute = 0;
    board.switch_data = 0;
    board.panel_input = 0;
    board.rom_protect = 1;
    board.tty_rx_push = 0;
    board.tty_rx_data = 0;
    board.host_mem_addr = 0;
    board.host_mem_data = 0;
    board.host_mem_write = 0;
    board.host_io_addr = 8;
    board.eval();
    // The board's bus strobes are one-clock pulses at the end of T3, so the
    // panel lamps hold the type of the last completed machine cycle.
    bool lamp_mr = false, lamp_mw = false, lamp_ir = false, lamp_iw = false;
    auto tick = [&]() {
        board.clk = 0; board.eval();
        if (board.bus_mem_read || board.bus_write || board.bus_io_read || board.bus_io_write) {
            lamp_mr = board.bus_mem_read; lamp_mw = board.bus_write;
            lamp_ir = board.bus_io_read; lamp_iw = board.bus_io_write;
        }
        board.clk = 1; board.eval();
        board.clk = 0; board.eval();
    };
    tick();
    board.rst_n = 1;
    bool running = false, trap_on = false;
    uint16_t trap = 0;
    int pending_tty = -1;
    std::vector<uint8_t> tty_log;
    auto read_mem = [&](uint16_t addr) -> int {
        board.host_mem_addr = addr & 0x3fff;
        board.eval();
        return board.host_mem_read;
    };
    auto step_tick = [&]() {
        board.tty_rx_push = pending_tty >= 0 ? 1 : 0;
        board.tty_rx_data = pending_tty >= 0 ? pending_tty & 255 : 0;
        pending_tty = -1;
        tick();
        if (board.tty_tx_strobe) {
            tty_log.push_back(board.tty_tx_data);
            if (tty_log.size() > 512) tty_log.erase(tty_log.begin());
        }
    };
    // PAUSE and POKE: READY only stops the native 8008 at the next T2, so
    // finish any machine cycle in flight before touching memory or state.
    auto park = [&]() {
        board.cpu_enable = 0;
        for (int i=0; i<32 && !board.cpu_parked; ++i) {
            step_tick();
            if (board.halted || (trap_on && board.retired && board.pc == trap)) running = false;
        }
        board.eval();
    };
    auto state = [&]() {
        std::ostringstream out;
        out << "{\"pc\":" << board.pc
            << ",\"a\":" << unsigned(board.accumulator)
            << ",\"flags\":" << unsigned(board.flags)
            << ",\"halted\":" << (board.halted ? "true" : "false")
            << ",\"running\":" << (running ? "true" : "false")
            << ",\"trapEnabled\":" << (trap_on ? "true" : "false")
            << ",\"trapAddress\":" << trap
            << ",\"substitution\":" << (board.substitute ? "true" : "false")
            << ",\"switchData\":" << unsigned(board.switch_data)
            << ",\"panelInput\":" << unsigned(board.panel_input)
            << ",\"address\":" << board.bus_addr
            << ",\"data\":" << unsigned(board.bus_data)
            << ",\"memoryRead\":" << (lamp_mr ? "true" : "false")
            << ",\"memoryWrite\":" << (lamp_mw ? "true" : "false")
            << ",\"ioRead\":" << (lamp_ir ? "true" : "false")
            << ",\"ioWrite\":" << (lamp_iw ? "true" : "false")
            << ",\"lastOutputPort\":" << unsigned(board.last_output_port)
            << ",\"lastOutputData\":" << unsigned(board.last_output_data)
            << ",\"cycles\":" << board.cycle_count
            << ",\"instructions\":" << board.instruction_count
            << ",\"tty\":\"";
        char hex[3];
        for (uint8_t byte : tty_log) {
            snprintf(hex, sizeof hex, "%02x", byte);
            out << hex;
        }
        out << "\",\"memory\":[";
        uint16_t start = board.pc & 0x3ff0;
        for (int i=0; i<16; ++i) {
            if (i) out << ',';
            out << read_mem((start + i) & 0x3fff);
        }
        out << "],\"ram\":[";
        for (int i=0; i<16; ++i) {
            if (i) out << ',';
            out << read_mem(0x1000 + i);
        }
        out << "],\"outputs\":[";
        for (int i=8; i<32; ++i) {
            if (i != 8) out << ',';
            board.host_io_addr = i;
            board.eval();
            out << unsigned(board.host_io_read);
        }
        out << "]}";
        return out.str();
    };
    std::string line;
    while (std::getline(std::cin, line)) {
        std::istringstream in(line);
        std::string command;
        int x = 0, y = 0;
        in >> command >> x >> y;
        if (command == "QUIT") break;
        if (command == "RESET") {
            running = false;
            board.cpu_enable = 0;
            board.rst_n = 0; tick(); board.rst_n = 1; board.eval();
            lamp_mr = lamp_mw = lamp_ir = lamp_iw = false;
        } else if (command == "AUTO") {
            running = true;
        } else if (command == "PAUSE") {
            running = false;
            park();
        } else if (command == "INPUT") {
            board.panel_input = x & 255; board.eval();
        } else if (command == "SUB") {
            board.substitute = x != 0;
            board.switch_data = y & 255;
            board.eval();
        } else if (command == "TRAP") {
            trap_on = x != 0; trap = y & 0x3fff;
        } else if (command == "TTYIN") {
            pending_tty = x & 255;
        } else if (command == "POKE") {
            running = false;
            park();
            board.host_mem_addr = x & 0x3fff;
            board.host_mem_data = y & 255;
            board.host_mem_write = 1; tick();
            board.host_mem_write = 0;
            tick();  // the board lands the held write on the next clock
        } else if (command == "RUN") {
            int count = std::clamp(x, 0, 100000);
            for (int i=0; i<count && running; ++i) {
                board.cpu_enable = 1;
                step_tick();
                if (board.halted || (trap_on && board.retired && board.pc == trap))
                    running = false;
            }
            board.cpu_enable = 0; board.eval();
        } else if (command == "CYCLE") {
            // One machine cycle: clock until the board's cycle counter moves
            // (end of T3). The native 8008 needs at most T4/T5 of the previous
            // instruction plus T1-T3, so 32 clocks is a hard bound.
            running = false;
            board.cpu_enable = 1;
            uint32_t before = board.cycle_count;
            for (int i=0; i<32; ++i) {
                step_tick();
                if (board.cycle_count != before) break;
            }
            board.cpu_enable = 0; board.eval();
        } else if (command == "STEP") {
            running = false;
            // Bound: STEP_CLOCKS covers the longest instruction (see tb_panel).
            for (int i=0; i<STEP_CLOCKS; ++i) {
                board.cpu_enable = 1; step_tick();
                if (board.retired || board.halted) break;
            }
            board.cpu_enable = 0; board.eval();
        }
        std::cout << state() << std::endl;
    }
    board.final();
    return 0;
}
