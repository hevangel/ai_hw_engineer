// Debug driver: replays the vector stream and prints the DUT's formal
// observation state per cycle (build with -DFORMAL).
#include "Vtb_top.h"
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
    std::cout << "c" << c << " exp(cda=" << v[12] << " drdy=" << v[13]
              << " foe=" << v[17] << " f=" << std::hex << v[18]
              << ") got(cda=" << dut->cda_o << " drdy=" << dut->drdy_o
              << " op=" << (unsigned)dut->f_op_active
              << " F=" << dut->f_F
              << " R=" << dut->f_R
              << " status=" << dut->f_status
              << " foe=" << dut->f_oe_o
              << " fo=" << dut->f_o
              << " cyc=" << std::dec << (unsigned)dut->f_op_cycles << ")\n";
    dut->clk_i = 0;
    dut->eval();
    c++;
  }
  return 0;
}
