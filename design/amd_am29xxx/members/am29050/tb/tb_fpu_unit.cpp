#include "Vamd_am29050_fpu.h"
#include "verilated.h"
#include <cstdio>
#include <cstdint>
#include <fstream>
#include <iostream>

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  auto* dut = new Vamd_am29050_fpu;
  auto tick = [&]() { dut->clk = 0; dut->eval(); dut->clk = 1; dut->eval(); };
  dut->rst_n = 0; dut->start_i = 0; dut->rnd_i = 0;
  tick(); tick(); dut->rst_n = 1; tick();

  std::ifstream fin(argv[1]);
  unsigned op, rc, dp;
  uint64_t a, b, exp;
  int total = 0, fails = 0;
  while (fin >> std::hex >> op >> rc >> a >> b >> std::dec >> dp >> std::hex >> exp) {
    dut->start_i = 1; dut->op_i = op; dut->rc_f_i = rc;
    dut->a_i = a; dut->b_i = b; dut->rnd_i = 0;
    dut->eval();
    int cyc = 0;
    while (!dut->done_o && cyc < 100) {
      tick();
      dut->start_i = 0;
      dut->eval();
      cyc++;
    }
    uint64_t got = dut->res_o;
    bool ok = (got == exp) && ((unsigned)dut->is_dp_res_o == dp);
    if (!ok) {
      if (fails < 10)
        printf("FAIL #%d op=%02x a=%016llx b=%016llx got=%016llx(dp=%d) exp=%016llx(dp=%u)\n",
               total, op, (unsigned long long)a, (unsigned long long)b,
               (unsigned long long)got, (int)dut->is_dp_res_o, (unsigned long long)exp, dp);
      fails++;
    }
    dut->start_i = 0;
    tick();
    total++;
  }
  printf("FPU_UNIT: total=%d failures=%d\n", total, fails);
  delete dut;
  return fails ? 1 : 0;
}
