// SIM8-01 web host simulator backend.
//
// Runs the Verilator model of the SIM8-01 board and exposes a line
// protocol to web/server.py (JSON state responses). The ASR-33 tape
// reader is modeled as a paced byte source: bytes are released onto the
// serial receive line one frame at a time only while the board's READER
// CONTROL (output port 3 bit 0) is asserted, matching the paper tape
// transport.
#include "Vsim8_01.h"
#include "verilated.h"
#include <algorithm>
#include <cstdint>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

static const int STEP_CLOCKS = 96;

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Vsim8_01 board;
    board.clk = 0;
    board.rst_n = 0;
    board.ready_single_step = 1;
    board.ext_interrupt = 0;
    board.int_jam = 0;
    board.switch_data = 0;
    board.tty_rx_push = 0;
    board.tty_rx_data = 0;
    board.host_mem_addr = 0;
    board.host_mem_data = 0;
    board.host_mem_write = 0;
    board.eval();

    bool running = false;
    bool jam_pulse = false;
    std::vector<uint8_t> tape;
    size_t tape_pos = 0;
    bool tape_pace = true;
    std::vector<uint8_t> tty_log;
    uint8_t probe = 0;
    uint64_t halt_phase = 0;
    bool prev_halted = false;
    // transmit reconstruction: bits arrive as output-port 2 writes at
    // the software bit rate; gather them into 8-bit frames.
    int tx_bits = 0;
    uint8_t tx_byte = 0;
    uint8_t prev_tx = 1;

    auto tick = [&]() {
        board.clk = 0; board.eval();
        board.clk = 1; board.eval();
        board.clk = 0; board.eval();
    };

    auto step_tick = [&]() {
        // paced tape / keyboard feed
        bool reader_on = board.tape_reader_ctl;
        if (tape_pace && reader_on && !board.tty_rx_busy && tape_pos < tape.size()) {
            board.tty_rx_push = 1;
            board.tty_rx_data = tape[tape_pos++];
        } else {
            board.tty_rx_push = 0;
        }
        tick();
        if (!prev_halted && board.halted) halt_phase = board.dbg_phases;
        prev_halted = board.halted;
        // Reconstruct transmitted TTY bytes from output port 2 writes.
        // The program drives the serial line directly: start bit (0),
        // eight data bits LSB first, then mark (1). The complementing
        // output latch would invert these levels; the net line effect is
        // the written value (spec/spec.md), so we use the written value.
        if (board.bus_io_write && board.last_output_port == 10) {
            uint8_t v = board.last_output_data & 1;
            if (tx_bits == 0) {
                if (v == 0) tx_bits = 1;   // start bit
                prev_tx = v;
            } else {
                tx_byte = (tx_byte >> 1) | (uint8_t)(v << 7);
                ++tx_bits;
                if (tx_bits == 9) {
                    tty_log.push_back(tx_byte);
                    if (tty_log.size() > 4096) tty_log.erase(tty_log.begin());
                    tx_bits = 0;
                }
                prev_tx = v;
            }
        }
        if (board.tty_tx_valid) {
            // RTL transmit scanner kept but not used for logging; the
            // host-side reconstruction above is authoritative.
        }
        board.tty_rx_push = 0;
    };

    auto park = [&]() {
        board.ready_single_step = 1;
        board.ext_interrupt = 0;
        for (int i = 0; i < 64 && !board.cpu_parked; ++i) step_tick();
        board.eval();
    };

    auto state = [&]() {
        std::ostringstream out;
        out << "{\"pc\":" << board.pc
            << ",\"a\":" << unsigned(board.accumulator)
            << ",\"flags\":" << unsigned(board.flags)
            << ",\"halted\":" << (board.halted ? "true" : "false")
            << ",\"parked\":" << (board.cpu_parked ? "true" : "false")
            << ",\"running\":" << (running ? "true" : "false")
            << ",\"cycles\":" << board.cycle_count
            << ",\"instructions\":" << board.instruction_count
            << ",\"busAddr\":" << board.bus_addr
            << ",\"busData\":" << unsigned(board.bus_data)
            << ",\"memRead\":" << (board.bus_mem_read ? "true" : "false")
            << ",\"memWrite\":" << (board.bus_mem_write ? "true" : "false")
            << ",\"ioRead\":" << (board.bus_io_read ? "true" : "false")
            << ",\"ioWrite\":" << (board.bus_io_write ? "true" : "false")
            << ",\"lastPort\":" << unsigned(board.last_output_port)
            << ",\"lastData\":" << unsigned(board.last_output_data)
            << ",\"tapPos\":" << unsigned(tape_pos)
            << ",\"tapLen\":" << unsigned(tape.size())
            << ",\"tapReader\":" << (board.tape_reader_ctl ? "true" : "false")
            << ",\"ttyRxBusy\":" << (board.tty_rx_busy ? "true" : "false")
            << ",\"dbgS\":" << unsigned(board.dbg_s)
            << ",\"dbgIrq\":" << (board.dbg_irq ? "true" : "false")
            << ",\"dbgT1i\":" << (board.dbg_t1i ? "true" : "false")
            << ",\"dbgDi\":" << unsigned(board.dbg_di)
            << ",\"memByte\":" << unsigned(probe)
            << ",\"dbgPhases\":" << board.dbg_phases
            << ",\"haltPhase\":" << halt_phase
            << ",\"tty\":\"";
        char hex[3];
        for (uint8_t byte : tty_log) {
            snprintf(hex, sizeof hex, "%02x", byte);
            out << hex;
        }
        out << "\",\"outputs\":[";
        for (int i = 0; i < 4; ++i) {
            if (i) out << ',';
            out << unsigned(board.out_port[i]);
        }
        out << "],\"ram\":[";
        board.host_mem_addr = 0x800;
        for (int i = 0; i < 32; ++i) {
            if (i) out << ',';
            board.host_mem_addr = 0x800 + i;
            board.eval();
            out << unsigned(board.host_mem_read);
        }
        out << "]}";
        return out.str();
    };

    std::string line;
    while (std::getline(std::cin, line)) {
        std::istringstream in(line);
        std::string command;
        int x = 0, y = 0;
        std::string s;
        in >> command;
        if (command == "QUIT") break;
        if (command == "RESET") {
            running = false;
            board.rst_n = 0; tick(); board.rst_n = 1; board.eval();
            tty_log.clear();
            halt_phase = 0;
            prev_halted = false;
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "JAM") {
            in >> std::hex >> x;
            int pulse = 1;
            in >> pulse;
            board.int_jam = x & 255;
            board.ready_single_step = 1;
            if (pulse) {
                board.ext_interrupt = 1;
                for (int i = 0; i < 12; ++i) step_tick();
                board.ext_interrupt = 0;
            }
            board.eval();
            running = false;
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "AUTO") {
            running = true;
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "PAUSE") {
            running = false;
            park();
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "STEP") {
            running = false;
            for (int i = 0; i < STEP_CLOCKS; ++i) {
                board.ready_single_step = 1;
                step_tick();
                if (board.retired || board.halted) break;
            }
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "CYCLE") {
            running = false;
            board.ready_single_step = 1;
            uint32_t before = board.cycle_count;
            for (int i = 0; i < 96; ++i) {
                step_tick();
                if (board.cycle_count != before) break;
            }
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "RUN") {
            int count = 1000;
            in >> count;
            count = std::clamp(count, 0, 10000000);
            running = true;
            // Keep ticking even while the CPU is in STOPPED: the serial
            // line and tape reader must progress while the CPU waits for
            // the next start character (the machine is a closed system).
            for (int i = 0; i < count; ++i) {
                step_tick();
            }
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "TTYIN") {
            in >> x;
            // keyboard byte: push a single frame (not paced by reader)
            board.tty_rx_push = 1;
            board.tty_rx_data = x & 255;
            for (int i = 0; i < 6; ++i) tick();
            board.tty_rx_push = 0;
            tick();
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "TAPEFILE") {
            in >> s;
            std::ifstream f(s, std::ios::binary);
            tape.assign(std::istreambuf_iterator<char>(f), std::istreambuf_iterator<char>());
            tape_pos = 0;
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "TAPEPACE") {
            in >> x;
            tape_pace = x != 0;
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "POKE") {
            in >> std::hex >> x >> y;
            running = false;
            park();
            board.host_mem_addr = x & 0x3fff;
            board.host_mem_data = y & 255;
            board.host_mem_write = 1; tick();
            board.host_mem_write = 0;
            tick();
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "EXT") {
            in >> x;
            board.ext_interrupt = x != 0;
            board.eval();
            std::cout << state() << std::endl;
            continue;
        }
        if (command == "MEM") {
            in >> std::hex >> x;
            running = false;
            park();
            board.host_mem_addr = x & 0x3fff;
            board.eval();
            probe = board.host_mem_read;
            std::cout << state() << std::endl;
            continue;
        }
        std::cout << state() << std::endl;
    }
    board.final();
    return 0;
}
