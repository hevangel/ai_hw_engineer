#include "Vscelbi_8b.h"
#include "verilated.h"
#include <algorithm>
#include <cstdint>
#include <iostream>
#include <sstream>
#include <string>
#include <deque>
#include <fstream>

// Private line protocol used only by web/server.py. All state is from RTL.
// The console is a byte pipe: queued bytes enter the board's receiver FIFO
// with backpressure (the board's tty_rx_full gates the push), and transmit
// strobes are logged for the panel.
// Clocks one instruction may need on the native 8008 (CALL: 3 cycles of T1-T3
// plus T4/T5, plus the tail of the previous instruction), with margin.
static const int STEP_CLOCKS = 64;

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vscelbi_8b board;
    board.clk = 0;
    board.rst_n = 0;
    board.cpu_enable = 0;
    board.tty_rx_push = 0;
    board.tty_rx_data = 0;
    board.host_mem_addr = 0;
    board.host_mem_data = 0;
    board.host_mem_write = 0;
    board.ptr_push = 0;
    board.ptr_data = 0;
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
    std::deque<uint8_t> tty_in;
    std::deque<uint8_t> tty_log;
    auto step_tick = [&]() {
        if (!tty_in.empty() && !board.tty_rx_full) {
            board.tty_rx_push = 1;
            board.tty_rx_data = tty_in.front();
            tty_in.pop_front();
        } else {
            board.tty_rx_push = 0;
        }
        tick();
        if (board.tty_tx_strobe) {
            tty_log.push_back(board.tty_tx_data);
            if (tty_log.size() > 4096) tty_log.erase(tty_log.begin(), tty_log.end() - 4096);
        }
    };
    auto read_mem = [&](uint16_t addr) -> int {
        board.host_mem_addr = addr & 0x3fff;
        board.eval();
        return board.host_mem_read;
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
            << ",\"pendingInput\":" << tty_in.size()
            << ",\"address\":" << board.bus_addr
            << ",\"data\":" << unsigned(board.bus_data)
            << ",\"memoryRead\":" << (lamp_mr ? "true" : "false")
            << ",\"memoryWrite\":" << (lamp_mw ? "true" : "false")
            << ",\"ioRead\":" << (lamp_ir ? "true" : "false")
            << ",\"ioWrite\":" << (lamp_iw ? "true" : "false")
            << ",\"memoryBytes\":" << board.memory_bytes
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
        } else if (command == "TRAP") {
            trap_on = x != 0; trap = y & 0x3fff;
        } else if (command == "TTYIN") {
            tty_in.push_back(x & 255);
        } else if (command == "TAPERUN") {
            // Load a tape image from a path, one byte per push.
            std::ifstream tape(line.c_str() + 8, std::ios::binary);
            if (!tape) { std::cout << "{\"error\":\"cannot open tape\"}" << std::endl; continue; }
            int loaded = 0;
            char byte;
            while (tape.get(byte) && loaded < 255) {
                while (board.ptr_full) tick();
                board.ptr_push = 1;
                board.ptr_data = (unsigned char)byte;
                tick();
                board.ptr_push = 0;
                board.eval();
                loaded++;
            }
            std::cout << "{\"loaded\":" << loaded << "}" << std::endl;
            continue;
        } else if (command == "TAPESTAT") {
            std::cout << "{\"reads\":" << board.ptr_read_count
                      << ",\"empty\":" << (board.ptr_empty ? "true" : "false")
                      << ",\"full\":" << (board.ptr_full ? "true" : "false")
                      << "}" << std::endl;
            continue;
        } else if (command == "LOAD") {
            // x = count of raw bytes following on... not used; the server
            // streams TTYIN commands instead. Kept for protocol room.
        } else if (command == "POKE") {
            running = false;
            park();
            board.host_mem_addr = x & 0x3fff;
            board.host_mem_data = y & 255;
            board.host_mem_write = 1; tick();
            board.host_mem_write = 0;
            tick();  // the board lands the held write on the next clock
        } else if (command == "RUN") {
            int count = std::clamp(x, 0, 200000);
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
