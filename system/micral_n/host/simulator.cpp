#include "Vmicral_n.h"
#include "verilated.h"
#include "verilated_fst_c.h"
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <iostream>
#include <memory>
#include <sstream>
#include <string>

// Private line protocol used only by host/server.py and direct CLI/TUI tools.
// All machine state is from RTL; the ASR-33 teletype is modeled as a byte
// pipe: TTYIN queues bytes offered to the board's receiver FIFO (respecting
// tty_rx_full backpressure), and transmitter strobes are logged.
// Clocks one instruction may need on the native 8008 (CALL: 3 cycles of T1-T3
// plus T4/T5, plus the tail of the previous instruction), with margin.
static const int STEP_CLOCKS = 64;

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Verilated::traceEverOn(true);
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
    board.eval();

    bool running = false, trap_on = false;
    uint16_t trap = 0;
    int capture_version = 0;
    uint64_t capture_cycles = 0;
    uint64_t capture_start_cycle = 0;
    std::deque<uint8_t> tty_in;
    std::deque<uint8_t> tty_log;

    auto read_mem = [&](uint16_t addr) -> int {
        board.host_mem_addr = addr & 0x3fff;
        board.eval();
        return board.host_mem_read;
    };

    auto push_tty_log = [&](uint8_t byte) {
        tty_log.push_back(byte);
        if (tty_log.size() > 1024) tty_log.pop_front();
    };

    auto feed_rx = [&]() {
        if (!tty_in.empty() && !board.tty_rx_full) {
            board.tty_rx_push = 1;
            board.tty_rx_data = tty_in.front();
            tty_in.pop_front();
        } else {
            board.tty_rx_push = 0;
            board.tty_rx_data = 0;
        }
    };
    auto clear_rx = [&]() {
        board.tty_rx_push = 0;
        board.tty_rx_data = 0;
    };

    auto step_tick = [&]() {
        feed_rx();
        tick();
        clear_rx();
        if (board.tty_tx_strobe) push_tty_log(board.tty_tx_data);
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

    auto capture = [&](int ticks) {
        const char *configured = std::getenv("MICRAL_FST_PATH");
        std::string path = (configured && *configured) ? configured : "micral-waveform.fst";
        std::string temporary = path + ".tmp";
        auto waveform = std::make_unique<VerilatedFstC>();
        board.trace(waveform.get(), 2);
        waveform->open(temporary.c_str());
        if (!waveform->isOpen()) {
            std::cerr << "cannot open waveform capture: " << temporary << std::endl;
            return;
        }
        uint64_t t = 0;
        board.clk = 0;
        board.cpu_enable = 1;
        clear_rx();
        board.eval();
        waveform->dump(t);
        capture_start_cycle = board.cycle_count;
        int count = std::clamp(ticks, 1, 65536);
        int executed = 0;
        for (int i = 0; i < count; ++i) {
            feed_rx();
            board.clk = 1;
            board.eval();
            waveform->dump(++t);
            if (board.tty_tx_strobe) push_tty_log(board.tty_tx_data);
            board.clk = 0;
            board.eval();
            waveform->dump(++t);
            ++executed;
            if (board.halted) {
                running = false;
                break;
            }
            if (trap_on && board.retired && board.pc == trap) {
                running = false;
                break;
            }
        }
        clear_rx();
        board.cpu_enable = 0;
        board.eval();
        waveform->close();
        waveform.reset();
        if (std::rename(temporary.c_str(), path.c_str()) != 0) {
            std::remove(path.c_str());
            if (std::rename(temporary.c_str(), path.c_str()) != 0) {
                std::cerr << "cannot publish waveform capture: " << path << std::endl;
                return;
            }
        }
        capture_cycles = static_cast<uint64_t>(executed);
        ++capture_version;
    };
    auto state = [&]() {
        std::ostringstream out;
        uint16_t mem_base = board.pc & 0x3ff0;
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
            << ",\"pendingTty\":" << tty_in.size()
            << ",\"captureVersion\":" << capture_version
            << ",\"captureCycles\":" << capture_cycles
            << ",\"captureStartCycle\":" << capture_start_cycle
            << ",\"memoryBase\":" << mem_base
            << ",\"tty\":\"";
        char hex[3];
        for (uint8_t byte : tty_log) {
            snprintf(hex, sizeof hex, "%02x", byte);
            out << hex;
        }
        out << "\",\"memory\":[";
        for (int i = 0; i < 16; ++i) {
            if (i) out << ',';
            out << read_mem((mem_base + i) & 0x3fff);
        }
        out << "],\"ram\":[";
        for (int i = 0; i < 16; ++i) {
            if (i) out << ',';
            out << read_mem(0x1000 + i);
        }
        out << "],\"outputs\":[";
        for (int i = 8; i < 32; ++i) {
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
        if (command == "PEEK") {
            uint16_t base = static_cast<uint16_t>(x & 0x3fff);
            int len = std::clamp(y > 0 ? y : 16, 1, 256);
            std::ostringstream out;
            out << "{\"address\":" << base << ",\"bytes\":[";
            for (int i = 0; i < len; ++i) {
                if (i) out << ',';
                out << read_mem((base + i) & 0x3fff);
            }
            out << "]}";
            std::cout << out.str() << std::endl;
            continue;
        }
        if (command == "RESET") {
            running = false;
            board.cpu_enable = 0;
            clear_rx();
            tty_in.clear();
            tty_log.clear();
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
            tty_in.push_back(static_cast<uint8_t>(x & 255));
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
            for (int i = 0; i < count && running; ++i) {
                board.cpu_enable = 1;
                step_tick();
                if (board.halted || (trap_on && board.retired && board.pc == trap))
                    running = false;
            }
            board.cpu_enable = 0; board.eval();
        } else if (command == "BURST") {
            int count = std::clamp(x > 0 ? x : 1200, 1, 100000);
            for (int i = 0; i < count; ++i) {
                board.cpu_enable = 1;
                step_tick();
                if (board.halted || (trap_on && board.retired && board.pc == trap)) {
                    running = false;
                    break;
                }
            }
            board.cpu_enable = 0; board.eval();
        } else if (command == "CAPTURE") {
            capture(x > 0 ? x : 512);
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
