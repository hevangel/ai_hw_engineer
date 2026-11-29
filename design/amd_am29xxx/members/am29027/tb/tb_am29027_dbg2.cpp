// Debug driver #2: replays the vector stream and prints the pipeline
// slot state (public-flat build) plus F per cycle (debug-only artifact).
#include "Vtb_top.h"
#include "Vtb_top___024root.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  std::ifstream in(argv[1]);
  std::string line;
  Vtb_top* dut = new Vtb_top;
  auto* r = dut->rootp;
  dut->clk_i = 0;
  dut->reset_n_i = 1;
  dut->rw_i = 0;
  dut->opt_i = 0;
  dut->dreqt1_i = 0;
  dut->dreqt0_i = 0;
  dut->dreq_i = 1;
  dut->binv_i = 0;
  dut->r_i = 0;
  dut->s_i = 0;
  dut->i_i = 0;
  dut->slave_i = 0;
  dut->oe_i = 0;
  dut->eval();
  int c = 0;
  while (std::getline(in, line)) {
    if (line.empty() || line[0] == '#') continue;
    std::istringstream ls(line);
    unsigned long long v[19];
    unsigned f;
    if (!(ls >> std::dec >> f)) continue;
    v[0] = f;
    for (unsigned i = 1; i < 19; ++i) ls >> std::dec >> v[i];
    dut->rw_i = v[0];
    dut->opt_i = (uint32_t)v[1];
    dut->dreqt1_i = v[2];
    dut->dreqt0_i = v[3];
    dut->dreq_i = v[4];
    dut->binv_i = v[5];
    dut->slave_i = v[6];
    dut->oe_i = v[7];
    dut->reset_n_i = v[8];
    dut->r_i = (uint32_t)v[9];
    dut->s_i = (uint32_t)v[10];
    dut->i_i = (uint32_t)v[11];
    dut->eval();
    if (c >= 1876 && c <= 1952) {
      std::cout << "p" << c
                << " oa=" << (unsigned)r->tb_top__DOT__dut__DOT__op_active_q
                << " md=" << std::hex
                << ((unsigned long long)r->tb_top__DOT__dut__DOT__mode_q)
                << std::dec
                << " cyc=" << (unsigned)r->tb_top__DOT__dut__DOT__op_cycles_q
                << " e6=" << ((r->tb_top__DOT__dut__DOT__status_q >> 6) & 1)
                << " rdh=" << (unsigned)r->tb_top__DOT__dut__DOT__rd_hold
                << " rov=" << (unsigned)r->tb_top__DOT__dut__DOT__read_out_valid_q
                << " derr=" << (unsigned)dut->derr_o
                << " drdy=" << (unsigned)dut->drdy_o
                << " cdaq=" << (unsigned)r->tb_top__DOT__dut__DOT__cda_q
                << " acc=" << (unsigned)r->tb_top__DOT__dut__DOT__accept
                << " sn=" << (unsigned)r->tb_top__DOT__dut__DOT__start_now
                << " pls=" << (unsigned)r->tb_top__DOT__dut__DOT__pl_starting_c
                << " adv=" << (unsigned)r->tb_top__DOT__dut__DOT__pl_advance
                << " fire=" << (unsigned)r->tb_top__DOT__dut__DOT__dlv_fire
                << "\n";
    }
    dut->clk_i = 1;
    dut->eval();
    if (c >= 1876 && c <= 1952) {
      std::cout << "c" << c << " F=" << std::hex << dut->f_F
                << " R=" << r->tb_top__DOT__dut__DOT__R_q
                << " RT=" << r->tb_top__DOT__dut__DOT__RT_q
                << " IT=" << r->tb_top__DOT__dut__DOT__IT_q
                << " st=" << (unsigned)r->tb_top__DOT__dut__DOT__status_q
                << " cda=" << (unsigned)dut->cda_o
                << " adv=" << (unsigned)r->tb_top__DOT__dut__DOT__pl_advance
                << " fire=" << (unsigned)r->tb_top__DOT__dut__DOT__dlv_fire
                << " act=" << (unsigned)dut->f_op_active
                << " slots:";
      for (int j = 2; j >= 0; --j) {
        std::cout << " [" << j << "]"
                  << " i=" << std::hex
                  << r->tb_top__DOT__dut__DOT__pipe_instr_q[j]
                  << " v=" << (unsigned)r->tb_top__DOT__dut__DOT__pipe_valid_q[j]
                  << " o=" << (unsigned)r->tb_top__DOT__dut__DOT__pipe_occ_q[j]
                  << " a=" << (unsigned)r->tb_top__DOT__dut__DOT__pipe_age_q[j];
      }
      std::cout << std::hex << " R=" << ((unsigned long long)dut->f_R)
                << std::dec << "\n";
    }
    dut->clk_i = 0;
    dut->eval();
    c++;
  }
  return 0;
}
