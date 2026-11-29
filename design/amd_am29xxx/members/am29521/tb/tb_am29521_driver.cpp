// Am29521 verification driver. Expectations come from the external
// functional oracle (scripts/generate_oracle.py), which steps the same
// clock-state sequence. Vector fields (hex): d i1 i0 s1 s0 oe_n clk
// exp_y exp_y_oe. Each line applies one CLK level (a rising edge
// commits per the instruction); outputs are checked after the edge
// settles, exactly like the model's post-edge view.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, failures = 0;
static const char* where = "startup";

static unsigned long long cur_d;

static void eq(unsigned long long got, unsigned long long want,
               const char* what, unsigned long long idx) {
  ++checks;
  if (got != want) {
    ++failures;
    if (failures <= 20)
      std::cout << "MISMATCH case " << idx << " d=" << std::hex
                << cur_d << " at " << where << ": " << what << " got "
                << got << " expected " << want << std::dec << "\n";
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29521_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[9];
    unsigned f;
    dut.clk_i = 0;
    dut.eval();
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 9; ++i)
        if (!(in >> std::hex >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      where = "drive";
      cur_d = v[0];
      dut.d_i = v[0];
      dut.i1_i = v[1] & 1;
      dut.i0_i = v[2] & 1;
      dut.s1_i = v[3] & 1;
      dut.s0_i = v[4] & 1;
      dut.oe_i = v[5] & 1;
      dut.eval();
      dut.clk_i = v[6] & 1;
      dut.eval();
      where = "check";
      eq(dut.y_oe_o, v[8], "y_oe", cases);
      if (v[8]) eq(dut.y_o, v[7], "y", cases);
    }
    std::cout << "cases=" << cases << " checks=" << checks << " failures="
              << failures << "\n";
    if (failures != 0) {
      std::cout << "TEST FAILED\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29521 lockstep vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what() << "\n";
    return 2;
  }
}
