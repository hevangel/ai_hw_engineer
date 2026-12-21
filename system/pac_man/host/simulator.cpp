// Persistent Pac-Man RTL simulator bridge. Drives the Verilated `pac_man`
// model and speaks a line-oriented JSON command protocol on stdin/stdout so
// the host web cabinet and regression scripts can control and inspect it.
//
// Commands (one per line):
//   RUN <n>        run n clock cycles, return state
//   RESET          assert the core reset
//   RUNSW          toggle run/stop
//   POLL           run a batch of cycles when running, then return state
//   IN0 <v> / IN1 <v> / DSW <v>   set an input port byte
//   STATE          return current state without running
//   CAPTURE <n>    run n cycles with FST tracing, then return updated state
//   QUIT           exit
//
// State includes CPU registers and board counters, the capture version, and
// both video RAM banks as hex strings.
#include <iostream>
#include <string>
#include <sstream>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include "Vpac_man.h"
#include "verilated.h"
#include "verilated_fst_c.h"

static Vpac_man *dut = nullptr;
static unsigned capture_version = 0;

static void tick(VerilatedFstC *trace = nullptr, uint64_t time = 0) {
    dut->clk = 1;
    dut->eval();
    if (trace) trace->dump(time);
    dut->clk = 0;
    dut->eval();
    if (trace) trace->dump(time + 1);
}

static void set_inputs() {
    dut->eval();  // settle combinational reads after input changes
}

static void print_state() {
    std::cout << "{"
              << "\"running\":" << (dut->running ? "true" : "false") << ","
              << "\"halted\":" << (dut->halted ? "true" : "false") << ","
              << "\"fault\":" << (dut->fault ? "true" : "false") << ","
              << "\"cycles\":" << dut->cycle_count << ","
              << "\"instructions\":" << dut->instruction_count << ","
              << "\"frames\":" << dut->frame_count << ","
              << "\"interrupts\":" << dut->interrupt_count << ","
              << "\"watchdogResets\":" << dut->watchdog_reset_count << ","
              << "\"pc\":" << dut->cpu_pc << ","
              << "\"sp\":" << dut->cpu_sp << ","
              << "\"in0\":" << (int)dut->in0 << ","
              << "\"in1\":" << (int)dut->in1 << ","
              << "\"audio\":" << (int)dut->audio_out << ","
              << "\"captureVersion\":" << capture_version << ","
              << "\"vram\":\"";
    for (int i = 0; i < 1024; ++i) {
        dut->host_vram_addr = i;
        set_inputs();
        unsigned v = dut->host_vram_rdata;
        char h[3];
        snprintf(h, 3, "%02x", v);
        std::cout << h;
    }
    std::cout << "\","
              << "\"colorram\":\"";
    for (int i = 0; i < 1024; ++i) {
        dut->host_color_addr = i;
        set_inputs();
        unsigned v = dut->host_color_rdata;
        char h[3];
        snprintf(h, 3, "%02x", v);
        std::cout << h;
    }
    std::cout << "\"}" << std::endl;
}

static unsigned peek16(unsigned addr) {
    dut->host_mem_addr = addr;
    set_inputs();
    return dut->host_mem_rdata;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Verilated::traceEverOn(true);
    dut = new Vpac_man;
    dut->rst_n = 0;
    dut->run_sw = 0;
    dut->step_sw = 0;
    dut->reset_sw = 0;
    dut->freeze = 0;
    dut->in0 = 0xff;
    dut->in1 = 0xff;
    dut->dsw = 0xc9;  // Upright Midway defaults: 1 coin, 3 lives, normal ghosts.
    tick();  // come out of reset
    dut->rst_n = 1;
    tick();

    std::string line;
    while (std::getline(std::cin, line)) {
        if (line.empty()) continue;
        std::istringstream iss(line);
        std::string cmd;
        iss >> cmd;
        if (cmd == "QUIT") break;
        else if (cmd == "STATE") print_state();
        else if (cmd == "RESET") {
            dut->reset_sw = 1;
            tick();
            dut->reset_sw = 0;
            for (int i = 0; i < 3; ++i) tick();
            print_state();
        } else if (cmd == "RUNSW") {
            dut->run_sw = !dut->run_sw; tick(); print_state();
        } else if (cmd == "IN0" || cmd == "IN1" || cmd == "DSW") {
            int v;
            iss >> v;
            if (cmd == "IN0") dut->in0 = (uint8_t)v;
            else if (cmd == "IN1") dut->in1 = (uint8_t)v;
            else dut->dsw = (uint8_t)v;
            tick(); print_state();
        } else if (cmd == "RUN" || cmd == "POLL") {
            long n = dut->run_sw ? 120000 : 0;
            if (cmd == "RUN") iss >> n;
            bool stopped = false;
            for (long i = 0; i < n && !stopped; ++i) {
                tick();
                if (dut->fault) { stopped = true; break; }
            }
            print_state();
        } else if (cmd == "CAPTURE") {
            unsigned cycles;
            if (!(iss >> cycles) || cycles == 0 || cycles > 65536) {
                std::cout << "{\"error\":\"invalid capture length\"}" << std::endl;
                continue;
            }
            const char *configured = std::getenv("PACMAN_FST_PATH");
            const std::string path = configured ? configured : "pacman-waveform.fst";
            const std::string temporary = path + ".tmp";
            VerilatedFstC trace;
            dut->trace(&trace, 2);
            trace.open(temporary.c_str());
            if (!trace.isOpen()) {
                std::cout << "{\"error\":\"could not open waveform capture\"}" << std::endl;
                continue;
            }
            trace.dump(0);
            const bool was_running = dut->run_sw;
            dut->run_sw = 1;
            for (unsigned i = 0; i < cycles; ++i)
                tick(&trace, 2 * i + 1);
            dut->run_sw = was_running;
            tick();
            trace.close();
            if (std::rename(temporary.c_str(), path.c_str()) != 0) {
                std::cout << "{\"error\":\"could not publish waveform capture\"}" << std::endl;
                continue;
            }
            ++capture_version;
            print_state();
        } else if (cmd == "PEEK") {
            unsigned addr;
            iss >> addr;
            std::cout << "{\"value\":" << peek16(addr) << "}" << std::endl;
        } else {
            std::cout << "{\"error\":\"unknown command\"}" << std::endl;
        }
    }
    delete dut;
    return 0;
}
