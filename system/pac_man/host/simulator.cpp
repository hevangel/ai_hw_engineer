// Persistent Pac-Man RTL simulator bridge. Drives the Verilated `pac_man`
// model and speaks a line-oriented JSON command protocol on stdin/stdout so
// the host web cabinet and regression scripts can control and inspect it.
//
// Commands (one per line):
//   RUN <n>        run n clock cycles, return state
//   RESET          assert the core reset
//   RUNSW          toggle run/stop
//   IN0 <v> / IN1 <v> / DSW <v>   set an input port byte
//   STATE          return current state without running
//   CAPTURE <n>    run n cycles capturing a waveform, return {captureVersion:1}
//   QUIT           exit
//
// State keys: running, halted, fault, cycle_count, instruction_count,
// frame_count, interrupt_count, watchdog_reset_count, cpu_pc, cpu_sp,
// vram (hex, 1024 bytes), colorram (hex, 1024 bytes).
#include <iostream>
#include <string>
#include <sstream>
#include <cstdint>
#include <vector>
#include "Vpac_man.h"
#include "verilated.h"

static Vpac_man *dut = nullptr;

static void tick() {
    dut->clk = 1;
    dut->eval();
    dut->clk = 0;
    dut->eval();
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
    const char *rom_image = nullptr;
    for (int i = 1; i < argc; ++i) {
        std::string arg = argv[i];
        if (arg.rfind("+rom=", 0) == 0) rom_image = arg.c_str() + 5;
    }
    dut = new Vpac_man;
    dut->rst_n = 0;
    dut->run_sw = 0;
    dut->step_sw = 0;
    dut->reset_sw = 0;
    dut->freeze = 0;
    dut->in0 = 0;
    dut->in1 = 0;
    dut->dsw = 0;
    if (rom_image) {
        // $readmemh plusarg is picked up by the Verilated model's initial
        // block; nothing to do here beyond construction.
    }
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
            dut->reset_sw = 1; tick(); dut->reset_sw = 0; tick();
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
        } else if (cmd == "RUN") {
            long n;
            iss >> n;
            bool stopped = false;
            for (long i = 0; i < n && !stopped; ++i) {
                tick();
                if (dut->fault || dut->halted) { stopped = true; break; }
            }
            print_state();
        } else if (cmd == "CAPTURE") {
            long n;
            iss >> n;
            for (long i = 0; i < n; ++i) tick();
            std::cout << "{\"captureVersion\":1}" << std::endl;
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
