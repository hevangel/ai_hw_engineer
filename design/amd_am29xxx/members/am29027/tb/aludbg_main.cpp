// Minimal main for the instrumented ALU debug build (debug-only).
#include "Vamd_am29027_alu.h"
#include "verilated.h"
#include <cstdio>
int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Vamd_am29027_alu* dut = new Vamd_am29027_alu;
  dut->mode_i = 0;
  dut->pw = 0x0000000006511b5dULL;  // R = 0x06511b5d
  dut->qw = 0x0000000006511b5dULL;
  dut->tw = 0x0000000006511b5dULL;
  dut->pp = 0; dut->qp = 0; dut->tp = 0;
  dut->t_ov_valid = 0;
  dut->t_ov_word = 0;
  dut->t_ov_prec = 0;
  dut->instr = 0xAC300000ULL;  // struct order: co=21 if=1 sit=3
  dut->eval();
  unsigned long long w0 = ((unsigned long long)(dut->res[2] & 0x3fff) << 50)
                          | ((unsigned long long)dut->res[1] << 18)
                          | (dut->res[0] >> 14);
  unsigned flags = (dut->res[0] >> 6) & 0x7f;
  std::printf("mac res=%016llx flags=%x\n", w0, flags);
  delete dut;
  return 0;
}
