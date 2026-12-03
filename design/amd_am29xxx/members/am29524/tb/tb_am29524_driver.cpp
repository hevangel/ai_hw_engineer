// Am29524/25 verification driver. Vector fields (hex):
// d i1 i0 s3 s2 s1 s0 oe clk exp_y exp_y_oe.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, failures = 0;

static void eq(unsigned long long got, unsigned long long want,
               const char* what, unsigned long long idx, unsigned long long d) {
  ++checks;
  if (got != want) {
    ++failures;
    if (failures <= 20)
      std::cout << "MISMATCH case " << idx << " d=" << std::hex << d
                << ": " << what << " got " << got << " expected " << want
                << std::dec << "\n";
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29524_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[11];
    unsigned f;
    dut.clk_i = 0;
    dut.eval();
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 11; ++i)
        if (!(in >> std::hex >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      dut.d_i  = v[0];
      dut.i1_i = v[1] & 1;
      dut.i0_i = v[2] & 1;
      dut.s3_i = v[3] & 1;
      dut.s2_i = v[4] & 1;
      dut.s1_i = v[5] & 1;
      dut.s0_i = v[6] & 1;
      dut.oe_i = v[7] & 1;
      dut.eval();
      dut.clk_i = v[8] & 1;
      dut.eval();
      eq(dut.y_oe_o, v[10], "y_oe", cases, v[0]);
      if (v[10]) eq(dut.y_o, v[9], "y", cases, v[0]);
    }
    std::cout << "cases=" << cases << " checks=" << checks << " failures="
              << failures << "\n";
    if (failures != 0) {
      std::cout << "TEST FAILED\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29524/25 lockstep vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what() << "\n";
    return 2;
  }
}
