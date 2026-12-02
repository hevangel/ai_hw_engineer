// Am29526/27/28/29 exhaustive verification driver.
// Vector fields (hex): a e1_n e2 e3 exp_f exp_f_oe.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, failures = 0;

static void eq(unsigned long long got, unsigned long long want,
               const char* what, unsigned long long idx, unsigned long long a) {
  ++checks;
  if (got != want) {
    ++failures;
    if (failures <= 20)
      std::cout << "MISMATCH case " << idx << " a=" << std::hex << a
                << ": " << what << " got " << got << " expected " << want
                << std::dec << "\n";
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29526_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[6];
    unsigned f;
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 6; ++i)
        if (!(in >> std::hex >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      dut.a_i    = v[0] & 0x7FF;
      dut.e1_n_i = v[1] & 1;
      dut.e2_i   = v[2] & 1;
      dut.e3_i   = v[3] & 1;
      dut.eval();
      eq(dut.f_oe_o, v[5], "f_oe", cases, v[0]);
      if (v[5]) eq(dut.f_o, v[4], "f", cases, v[0]);
    }
    std::cout << "cases=" << cases << " checks=" << checks << " failures="
              << failures << "\n";
    if (failures != 0) {
      std::cout << "TEST FAILED\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29526-29 exhaustive LUT + OE vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what() << "\n";
    return 2;
  }
}
