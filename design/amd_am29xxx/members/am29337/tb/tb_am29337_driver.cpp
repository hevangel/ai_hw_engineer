// Am29337 verification driver over the external oracle vectors
// (scripts/generate_oracle.py). Vector fields (hex): d enl enu signed
// cil ciu edge exp_col exp_cou exp_oob. Outputs are checked with the
// pre-edge limit registers (the model computes them the same way);
// the driver then pulses CP when the edge bit is set, committing the
// active-HIGH enabled limit loads.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, edges = 0;
static unsigned long long cur_d;

static void eq(unsigned long long got, unsigned long long want,
               const char* what) {
  ++checks;
  if (got != want) {
    std::cerr << "MISMATCH d=" << std::hex << cur_d << std::dec
              << " " << what << " got " << got << " expected "
              << want << " case " << cases << "\n";
    throw std::runtime_error(std::string(what) + " mismatch");
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2)
      throw std::runtime_error("usage: tb_am29337_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[10];
    unsigned f;
    dut.cp = 0;
    dut.eval();
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 10; ++i)
        if (!(in >> std::hex >> v[i]))
          throw std::runtime_error("short vector");
      ++cases;
      cur_d = v[0];
      dut.d_i = v[0];
      dut.enl_i = v[1];
      dut.enu_i = v[2];
      dut.signed_i = v[3];
      dut.cil_i = v[4];
      dut.ciu_i = v[5];
      dut.eval();
      eq(dut.col_o, v[7], "COL");
      eq(dut.cou_o, v[8], "COU");
      eq(dut.oob_o, v[9], "OOB");
      if (v[6]) {
        dut.cp = 1;
        dut.eval();
        dut.cp = 0;
        dut.eval();
        ++edges;
      }
    }
    std::cout << "cases=" << cases << " checks=" << checks << " edges="
              << edges << " failures=0\n";
    std::cout << "TEST PASSED: am29337 lockstep vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what()
              << "\n";
    return 2;
  }
}
