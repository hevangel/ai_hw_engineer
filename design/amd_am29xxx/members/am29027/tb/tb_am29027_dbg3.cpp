// Debug driver #3: dump post-edge pipeline state for the case window
// around lockstep case 2047, in the oracle tracer's exact format
// (debug-only artifact, built with --public-flat).
#include "Vtb_top.h"
#include "Vtb_top___024root.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>

#define LO 2035
#define HI 2050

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
    dut->clk_i = 1;
    dut->eval();
    dut->clk_i = 0;
    dut->eval();
    ++c;
    if (c >= LO && c <= HI) {
      uint32_t oiw = (uint32_t)r->tb_top__DOT__dut__DOT__op_instr_q;
      uint64_t rq = r->tb_top__DOT__dut__DOT__R_q;
      uint64_t rtq = r->tb_top__DOT__dut__DOT__RT_q;
      uint64_t fq = r->tb_top__DOT__dut__DOT__Freg_q;
      uint32_t iq = (uint32_t)r->tb_top__DOT__dut__DOT__I_q;
      uint32_t itq = (uint32_t)r->tb_top__DOT__dut__DOT__IT_q;
      unsigned stq = (unsigned)r->tb_top__DOT__dut__DOT__status_q;
      printf("c%04d rw=%d opt=%d dt1=%d dt0=%d | R=%016llx RT=%016llx "
             "I=%08x IT=%08x st=%03x oa=%d dm=%d fl=%02x oi=%08x "
             "F=%016llx f=%08x foe=%d drdy=%d cda=%d\n",
             c, (int)v[0], (int)v[1], (int)v[2], (int)v[3],
             (unsigned long long)rq, (unsigned long long)rtq, iq, itq,
             stq, (int)r->tb_top__DOT__dut__DOT__op_active_q,
             (int)r->tb_top__DOT__dut__DOT__dummy_q,
             (unsigned)r->tb_top__DOT__dut__DOT__flags_q, oiw,
             (unsigned long long)fq, (unsigned)dut->f_o,
             (int)dut->f_oe_o, (int)dut->drdy_o, (int)dut->cda_o);
    }
  }
  return 0;
}
