// Persistent Verilator C++ simulator for IBM System/360 Model 20 (16-bit 2020) with FST tracing.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>
#include <verilated.h>
#include <verilated_fst_c.h>
#include "Vibm_s360_model20.h"

static char ebcdic_to_ascii(uint8_t c) {
    static const char map_c1[] = "ABCDEFGHI";
    static const char map_d1[] = "JKLMNOPQR";
    static const char map_e2[] = "STUVWXYZ";
    if (c == 0x40) return ' ';
    if (c >= 0xC1 && c <= 0xC9) return map_c1[c - 0xC1];
    if (c >= 0xD1 && c <= 0xD9) return map_d1[c - 0xD1];
    if (c >= 0xE2 && c <= 0xE9) return map_e2[c - 0xE2];
    if (c >= 0xF0 && c <= 0xF9) return char('0' + (c - 0xF0));
    if (c == 0x4B) return '.';
    if (c == 0x5A) return '!';
    if (c == 0x60) return '-';
    if (c == 0x6B) return ',';
    if (c == 0x7A) return ':';
    return '.';
}

static std::string json_escape(const std::string &s) {
    std::string out;
    for (char ch : s) {
        if (ch == '"') out += "\\\"";
        else if (ch == '\\') out += "\\\\";
        else if (ch == '\n') out += "\\n";
        else if ((unsigned char)ch >= 0x20) out += ch;
    }
    return out;
}

struct Model20Sim {
    Vibm_s360_model20 *dut = nullptr;
    VerilatedFstC *tfp = nullptr;
    uint64_t sim_time = 0;
    uint64_t total_cycles = 0;
    uint32_t capture_version = 0;
    std::string prt_out;
    std::vector<uint8_t> mfcm_cards;
    size_t mfcm_pos = 0;

    Model20Sim() {
        dut = new Vibm_s360_model20;
        dut->clk = 0; dut->rst_n = 0;
        dut->panel_sys_reset_pulse = 0; dut->panel_start_pulse = 0; dut->panel_stop_pulse = 0;
        dut->panel_addr = 0; dut->panel_data_in = 0; dut->panel_store_btn = 0;
        dut->mfcm_online = 1; dut->mfcm_rx_data = 0x40; dut->prt2203_online = 1;
        for (int i = 0; i < 4; i++) tick();
        dut->rst_n = 1;
        tick();
    }
    ~Model20Sim() {
        if (tfp) { tfp->close(); delete tfp; }
        delete dut;
    }

    void tick() {
        dut->mfcm_rx_data = (mfcm_pos < mfcm_cards.size()) ? mfcm_cards[mfcm_pos] : 0x40;
        dut->clk = 0; dut->eval();
        if (tfp) tfp->dump(sim_time++);
        dut->clk = 1; dut->eval();
        if (tfp) tfp->dump(sim_time++);
        total_cycles++;
        if (dut->mfcm_rd_pulse && mfcm_pos < mfcm_cards.size()) mfcm_pos++;
        if (dut->prt2203_valid) prt_out.push_back(ebcdic_to_ascii(dut->prt2203_data));
    }

    void step(int n) {
        for (int i = 0; i < n; i++) tick();
    }

    void store_b(uint16_t a, uint8_t v) {
        dut->panel_addr = a; dut->panel_data_in = v; dut->panel_store_btn = 1;
        tick();
        dut->panel_store_btn = 0;
    }
    void store_h(uint16_t a, uint16_t v) { store_b(a, v >> 8); store_b(a + 1, v & 0xFF); }
    void store_w(uint16_t a, uint32_t v) {
        store_b(a, (v >> 24) & 0xFF); store_b(a + 1, (v >> 16) & 0xFF);
        store_b(a + 2, (v >> 8) & 0xFF); store_b(a + 3, v & 0xFF);
    }

    void load_demo() {
        dut->panel_sys_reset_pulse = 1; tick(); dut->panel_sys_reset_pulse = 0;
        prt_out.clear();
        mfcm_cards = {0xD4, 0xF2, 0xF0, 0x40};
        mfcm_pos = 0;
        store_w(0x0200, 0x00200000); // Wait PSW
        store_h(0x0210, 0x0019); store_h(0x0212, 0x0011);
        store_w(0x0000, 0x47F00030);
        store_w(0x0030, 0x41800210);
        store_w(0x0034, 0x48908000);
        store_w(0x0038, 0x4A908002);
        store_w(0x003C, 0x4DE00100);
        store_w(0x0040, 0x9CD4000E); // 'M'
        store_w(0x0044, 0x9CF2000E); // '2'
        store_w(0x0048, 0x9CF0000E); // '0'
        store_w(0x004C, 0x9C5A000E); // '!'
        store_w(0x0050, 0x9D00000C); // Read MFCM -> R8[7:0]
        store_w(0x0054, 0x82000200); // LPSW Wait
        store_h(0x0100, 0x18A9); store_h(0x0102, 0x1AA9); store_h(0x0104, 0x07FE);
    }

    void capture_fst(const std::string &path, int cycles) {
        if (tfp) { tfp->close(); delete tfp; tfp = nullptr; }
        Verilated::traceEverOn(true);
        tfp = new VerilatedFstC;
        dut->trace(tfp, 2);
        tfp->open(path.c_str());
        step(cycles);
        tfp->flush();
        tfp->close();
        delete tfp;
        tfp = nullptr;
        capture_version++;
    }

    std::string state_json() {
        std::ostringstream os;
        auto hex4 = [](uint16_t v) { std::ostringstream h; h << std::uppercase << std::hex << std::setw(4) << std::setfill('0') << v; return h.str(); };
        auto hex8 = [](uint32_t v) { std::ostringstream h; h << std::uppercase << std::hex << std::setw(8) << std::setfill('0') << v; return h.str(); };
        auto hex2 = [](uint8_t v) { std::ostringstream h; h << std::uppercase << std::hex << std::setw(2) << std::setfill('0') << (int)v; return h.str(); };
        os << "{\"model\":\"20\",\"cpu\":\"2020\",\"cycles\":" << total_cycles
           << ",\"insnCount\":" << dut->insn_count
           << ",\"psw\":\"" << hex8(dut->psw) << "\""
           << ",\"panelData\":\"" << hex2(dut->panel_data_out) << "\""
           << ",\"lamps\":{\"system\":" << (dut->lamp_system ? "true" : "false")
           << ",\"manual\":" << (dut->lamp_manual ? "true" : "false")
           << ",\"wait\":" << (dut->lamp_wait ? "true" : "false")
           << ",\"check\":" << (dut->lamp_check ? "true" : "false") << "}"
           << ",\"gprs\":{\"R8\":\"" << hex4(dut->gpr_r8) << "\",\"R9\":\"" << hex4(dut->gpr_r9)
           << "\",\"R10\":\"" << hex4(dut->gpr_r10) << "\",\"R11\":\"" << hex4(dut->gpr_r11)
           << "\",\"R12\":\"" << hex4(dut->gpr_r12) << "\",\"R13\":\"" << hex4(dut->gpr_r13)
           << "\",\"R14\":\"" << hex4(dut->gpr_r14) << "\",\"R15\":\"" << hex4(dut->gpr_r15) << "\"}"
           << ",\"printer\":\"" << json_escape(prt_out) << "\""
           << ",\"captureVersion\":" << capture_version << "}";
        return os.str();
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Model20Sim sim;
    std::string line;
    while (std::getline(std::cin, line)) {
        std::istringstream iss(line);
        std::string cmd;
        iss >> cmd;
        if (cmd == "STATE") {
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "SYSRESET") {
            sim.dut->panel_sys_reset_pulse = 1; sim.tick(); sim.dut->panel_sys_reset_pulse = 0; sim.tick();
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "START") {
            sim.dut->panel_start_pulse = 1; sim.tick(); sim.dut->panel_start_pulse = 0;
            sim.step(2000);
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "STOP") {
            sim.dut->panel_stop_pulse = 1; sim.tick(); sim.dut->panel_stop_pulse = 0; sim.tick();
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "ALTER") {
            std::string ah, dh; iss >> ah >> dh;
            sim.store_b((uint16_t)std::stoul(ah, nullptr, 16), (uint8_t)std::stoul(dh, nullptr, 16));
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "DISPLAY") {
            std::string ah; iss >> ah;
            sim.dut->panel_addr = (uint16_t)std::stoul(ah, nullptr, 16);
            sim.dut->eval();
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "DEMO") {
            sim.load_demo();
            sim.dut->panel_start_pulse = 1; sim.tick(); sim.dut->panel_start_pulse = 0;
            sim.step(2500);
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "CAPTURE") {
            std::string path; int cyc = 200; iss >> path >> cyc;
            sim.capture_fst(path, cyc);
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "QUIT") {
            break;
        } else {
            std::cout << "{\"error\":\"unknown command\"}\n" << std::flush;
        }
    }
    return 0;
}
