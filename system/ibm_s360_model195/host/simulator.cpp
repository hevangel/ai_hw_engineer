// Persistent Verilator C++ simulator for IBM System/360 Model 195 (2195) with FST tracing.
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
#include "Vibm_s360_model195.h"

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

struct ModelSim {
    Vibm_s360_model195 *dut = nullptr;
    VerilatedFstC *tfp = nullptr;
    uint64_t sim_time = 0;
    uint64_t total_cycles = 0;
    uint32_t capture_version = 0;
    uint8_t disk0[4096], disk1[4096], tape0[4096], tape1[4096];
    std::string prt_out, con_out, t2741_out;

    int tom_first_tag = 0;
    void run_tomasulo_demo() {
        auto load_flr = [&](int idx, uint64_t val) {
            dut->tom_load_we = 1; dut->tom_load_idx = idx; dut->tom_load_data = val; tick();
        };
        load_flr(0, 0x4160000000000000ULL);
        load_flr(1, 0x4120000000000000ULL);
        load_flr(2, 0x4140000000000000ULL);
        load_flr(3, 0x4110000000000000ULL);
        dut->tom_load_we = 0;
        // FPU_DIV=6, FPU_ADDN=0
        dut->tom_issue_valid = 1; dut->tom_issue_is_long = 1; dut->tom_issue_use_imm = 0;
        dut->tom_issue_op = 11; dut->tom_issue_dst = 0; dut->tom_issue_src1 = 0; dut->tom_issue_src2 = 1; tick();
        dut->tom_issue_op = 6; dut->tom_issue_dst = 2; dut->tom_issue_src1 = 2; dut->tom_issue_src2 = 3; tick();
        dut->tom_issue_op = 6; dut->tom_issue_dst = 3; dut->tom_issue_src1 = 3; dut->tom_issue_src2 = 0; tick();
        dut->tom_issue_valid = 0;
        tom_first_tag = 0;
        for (int k = 0; k < 200; k++) {
            tick();
            if (dut->tom_cdb_valid && tom_first_tag == 0) tom_first_tag = dut->tom_cdb_tag;
            if (dut->tom_all_idle && k > 4) break;
        }
    }

    uint64_t get_tom_flr(int idx) {
        uint64_t lo = dut->tom_flr_dbg[idx * 2];
        uint64_t hi = dut->tom_flr_dbg[idx * 2 + 1];
        return (hi << 32) | lo;
    }

    ModelSim() {
        dut = new Vibm_s360_model195;
        for (int i = 0; i < 4096; i++) { disk0[i] = disk1[i] = tape0[i] = tape1[i] = 0; }
        
        dut->clk = 0; dut->rst_n = 0;
        dut->panel_sys_reset_pulse = 0; dut->panel_load_pulse = 0; dut->panel_load_unit = 0x00C;
        dut->panel_start_pulse = 0; dut->panel_stop_pulse = 0; dut->panel_ext_int_pulse = 0;
        dut->panel_addr = 0; dut->panel_data_in = 0; dut->panel_store_btn = 0;
        dut->cr_online = 1; dut->cr_eof_key = 0; dut->cr_wr_en = 0; dut->cr_wr_data = 0; dut->cr_commit = 0;
        dut->cp_online = 1; dut->prt_online = 1; dut->con_online = 1;
        dut->con_rx_push = 0; dut->con_rx_data = 0; dut->con_rx_commit = 0;
        dut->disk0_online = 1; dut->disk1_online = 1;
        dut->tape0_online = 1; dut->tape0_write_ring = 1;
        dut->tape1_online = 1; dut->tape1_write_ring = 1;
        dut->t2741_online = 1; dut->t2741_rx_push = 0; dut->t2741_rx_data = 0; dut->t2741_rx_eob = 0; dut->t2741_attn_key = 0;
        dut->tom_issue_valid = 0; dut->tom_issue_op = 0; dut->tom_issue_is_long = 1; dut->tom_issue_dst = 0; dut->tom_issue_src1 = 0; dut->tom_issue_src2 = 0; dut->tom_issue_use_imm = 0; dut->tom_issue_imm_b = 0; dut->tom_load_we = 0; dut->tom_load_idx = 0; dut->tom_load_data = 0;
        for (int i = 0; i < 4; i++) tick();
        dut->rst_n = 1;
        tick();
    }
    ~ModelSim() {
        if (tfp) { tfp->close(); delete tfp; }
        delete dut;
    }

    void tick() {
        dut->disk0_rdata = disk0[dut->disk0_addr & 0xFFF];
        dut->disk1_rdata = disk1[dut->disk1_addr & 0xFFF];
        dut->tape0_rdata = tape0[dut->tape0_addr & 0xFFF];
        dut->tape1_rdata = tape1[dut->tape1_addr & 0xFFF];
        dut->clk = 0; dut->eval();
        if (tfp) tfp->dump(sim_time++);
        dut->clk = 1; dut->eval();
        if (tfp) tfp->dump(sim_time++);
        total_cycles++;
        if (dut->disk0_we) disk0[dut->disk0_addr & 0xFFF] = dut->disk0_wdata;
        if (dut->disk1_we) disk1[dut->disk1_addr & 0xFFF] = dut->disk1_wdata;
        if (dut->tape0_we) tape0[dut->tape0_addr & 0xFFF] = dut->tape0_wdata;
        if (dut->tape1_we) tape1[dut->tape1_addr & 0xFFF] = dut->tape1_wdata;
        if (dut->prt_valid) prt_out.push_back(ebcdic_to_ascii(dut->prt_data));
        if (dut->con_tx_valid) con_out.push_back(ebcdic_to_ascii(dut->con_tx_data));
        if (dut->t2741_tx_valid) t2741_out.push_back(ebcdic_to_ascii(dut->t2741_tx_data));
    }

    void step(int n) { for (int i = 0; i < n; i++) tick(); }

    void store_w(uint32_t a, uint32_t v) {
        dut->panel_addr = a; dut->panel_data_in = v; dut->panel_store_btn = 1;
        tick();
        dut->panel_store_btn = 0;
    }

    void load_demo_card() {
        dut->panel_sys_reset_pulse = 1; tick(); dut->panel_sys_reset_pulse = 0; tick();
        prt_out.clear(); con_out.clear(); t2741_out.clear();
        store_w(0x0500, 0x00020000); store_w(0x0504, 0x00000400);
        store_w(0x0510, 0x41180000); store_w(0x0514, 0x00000000);
        store_w(0x0518, 0x41280000); store_w(0x051C, 0x00000000);
        store_w(0x0520, 0xE2F3F6F0); // "S360"
        store_w(0x0524, 0xD6D2C8C9); // "OKHI"
        store_w(0x0540, 0x09000520); store_w(0x0544, 0x20000004);
        store_w(0x0548, 0x01000524); store_w(0x054C, 0x20000002);
        store_w(0x0400, 0x41100020); store_w(0x0404, 0x41200010);
        store_w(0x0408, 0x1A126800); store_w(0x040C, 0x05106820);
        store_w(0x0410, 0x05182A02); store_w(0x0414, 0x41300540);
        store_w(0x0418, 0x50300048); store_w(0x041C, 0x9C00000E);
        store_w(0x0420, 0x9D00000E); store_w(0x0424, 0x47400420);
        store_w(0x0428, 0x47200420); store_w(0x042C, 0x41300548);
        store_w(0x0430, 0x50300048); store_w(0x0434, 0x9C00001F);
        store_w(0x0438, 0x9D00001F); store_w(0x043C, 0x47200438);
        store_w(0x0550, 0x27000000); store_w(0x0554, 0x60000001);
        store_w(0x0558, 0x01000526); store_w(0x055C, 0x20000002);
        store_w(0x0440, 0x41300550); store_w(0x0444, 0x50300048); store_w(0x0448, 0x9C000040);
        store_w(0x044C, 0x9D000040); store_w(0x0450, 0x4720044C); store_w(0x0454, 0x82000500);
        uint8_t card[80] = {0};
        card[6] = 0x04; card[7] = 0x00; card[8] = 0x03; card[12] = 0x20; card[15] = 0x01;
        for (int i = 0; i < 80; i++) { dut->cr_wr_en = 1; dut->cr_wr_data = card[i]; tick(); }
        dut->cr_wr_en = 0; dut->cr_commit = 1; tick(); dut->cr_commit = 0;
        dut->panel_load_unit = 0x00C; dut->panel_load_pulse = 1; tick(); dut->panel_load_pulse = 0;
        for (int c = 0; c < 12000; c++) { tick(); if (dut->lamp_wait) break; }
    }

    void capture_fst(const std::string &path, int cycles) {
        if (tfp) { tfp->close(); delete tfp; tfp = nullptr; }
        Verilated::traceEverOn(true);
        tfp = new VerilatedFstC;
        dut->trace(tfp, 2);
        tfp->open(path.c_str());
        step(cycles);
        tfp->flush(); tfp->close(); delete tfp; tfp = nullptr;
        capture_version++;
    }

    std::string state_json() {
        auto hex8 = [](uint32_t v) { std::ostringstream h; h << std::uppercase << std::hex << std::setw(8) << std::setfill('0') << v; return h.str(); };
        auto hex16 = [](uint64_t v) { std::ostringstream h; h << std::uppercase << std::hex << std::setw(16) << std::setfill('0') << v; return h.str(); };
        std::ostringstream os;
        os << "{\"model\":\"195\",\"cpu\":\"2195\",\"cycles\":" << total_cycles
           << ",\"psw\":\"" << hex16(dut->psw) << "\""
           << ",\"panelData\":\"" << hex8(dut->panel_data_out) << "\""
           << ",\"lamps\":{\"system\":" << (dut->lamp_system ? "true" : "false")
           << ",\"manual\":" << (dut->lamp_manual ? "true" : "false")
           << ",\"wait\":" << (dut->lamp_wait ? "true" : "false")
           << ",\"load\":" << (dut->lamp_load ? "true" : "false") << "}"
           << ",\"gprs\":[";
        for (int i = 0; i < 16; i++) os << (i ? "," : "") << "\"" << hex8(dut->gpr_dbg[i]) << "\"";
        os << "],\"fprs\":[";
        for (int i = 0; i < 4; i++) {
            uint64_t f = ((uint64_t)dut->fpr_dbg[i*2+1] << 32) | dut->fpr_dbg[i*2];
            os << (i ? "," : "") << "\"" << hex16(f) << "\"";
        }
        os << "],\"printer\":\"" << json_escape(prt_out)
           << "\",\"console\":\"" << json_escape(con_out)
           << "\",\"t2741\":\"" << json_escape(t2741_out) << "\""
           << ",\"cache\":{\"hits\":" << dut->cache_hit_count << ",\"misses\":" << dut->cache_miss_count << "}"<< ",\"tomasulo\":{\"firstTag\":" << tom_first_tag << ",\"f0\":\"" << hex16(get_tom_flr(0)) << "\",\"f4\":\"" << hex16(get_tom_flr(2)) << "\",\"f6\":\"" << hex16(get_tom_flr(3)) << "\"}"
           << ",\"captureVersion\":" << capture_version << "}";
        return os.str();
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    ModelSim sim;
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
            sim.step(1000);
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "STOP") {
            sim.dut->panel_stop_pulse = 1; sim.tick(); sim.dut->panel_stop_pulse = 0; sim.tick();
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "INTERRUPT") {
            sim.dut->panel_ext_int_pulse = 1; sim.tick(); sim.dut->panel_ext_int_pulse = 0; sim.step(200);
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "ALTER") {
            std::string ah, dh; iss >> ah >> dh;
            sim.store_w((uint32_t)std::stoul(ah, nullptr, 16), (uint32_t)std::stoul(dh, nullptr, 16));
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "DISPLAY") {
            std::string ah; iss >> ah;
            sim.dut->panel_addr = (uint32_t)std::stoul(ah, nullptr, 16);
            sim.dut->eval();
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "DEMO_CARD") {
            sim.load_demo_card();
            std::cout << sim.state_json() << "\n" << std::flush;
        } else if (cmd == "TOMASULO_DEMO") {
            sim.run_tomasulo_demo();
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
