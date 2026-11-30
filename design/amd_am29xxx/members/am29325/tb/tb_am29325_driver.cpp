// Am29325 verification driver. Expectations come from the external
// functional oracle (scripts/generate_oracle.py), which steps the same
// half-cycle sequence. Vector fields (hex): clk r_bus s_bus op i3 i4
// rnd proj ieee onebus s1632 ft0 ft1 enr ens enf oe exp_f exp_foe
// exp_flags. Each line applies one CLK level (an edge happens whenever
// the level changes from the previous line); outputs are checked after
// the edge settles, exactly like the model's step().
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, failures = 0;
static const char* where = "startup";

static unsigned long long cur_op;

static void eq(unsigned long long got, unsigned long long want,
               const char* what, unsigned long long idx) {
  ++checks;
  if (got != want) {
    ++failures;
    if (failures <= 20)
      std::cout << "MISMATCH case " << idx << " op=" << std::hex
                << cur_op << " at " << where << ": " << what << " got "
                << got << " expected " << want << std::dec << "\n";
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29325_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[20];
    unsigned f;
    dut.clk = 0;
    dut.eval();
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 20; ++i)
        if (!(in >> std::hex >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      where = "drive";
      cur_op = v[3];
      dut.r_bus_i = v[1];
      dut.s_bus_i = v[2];
      dut.op_i = v[3];
      dut.i3_i = v[4];
      dut.i4_i = v[5];
      dut.rnd_i = v[6];
      dut.proj_i = v[7];
      dut.ieee_i = v[8];
      dut.onebus_i = v[9];
      dut.s1632_i = v[10];
      dut.ft0_i = v[11];
      dut.ft1_i = v[12];
      dut.enr_ni = v[13];
      dut.ens_ni = v[14];
      dut.enf_ni = v[15];
      dut.oe_i = v[16];
      // settle the comb network with the new pins at the old level,
      // then edge the clock to the vector's level: the register commit
      // samples the ALU output computed from the pre-edge registers
      // and the new pins, exactly like the model's step()
      dut.eval();
      dut.clk = v[0];
      dut.eval();
      where = "check";
      eq(dut.f_oe_o, v[18], "f_oe", cases);
      if (v[18]) eq(dut.f_o, v[17], "f", cases);
      eq(dut.flag_o, v[19], "flags", cases);
    }
    std::cout << "cases=" << cases << " checks=" << checks << " failures="
              << failures << "\n";
    if (failures != 0) {
      std::cout << "TEST FAILED\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29325 lockstep vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what() << "\n";
    return 2;
  }
}
