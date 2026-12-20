// Am29027 verification driver. Expectations come from the external
// functional oracle (scripts/generate_oracle.py), which steps the same
// cycle sequence. Vector fields (hex): rw opt dt1 dt0 dreq binv slave
// oe rst rbus sbus ibus cda drdy derr excp mserr f_oe f. Each line is
// one clock cycle: the inputs are applied, the registered outputs are
// compared (they reflect the previous edge, exactly like the model's
// cycle view), then the rising edge commits the next state.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <vector>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, failures = 0;
static const char* where = "startup";
static std::vector<unsigned long long> failcases;

static void eq(unsigned long long got, unsigned long long want,
               const char* what, unsigned long long idx) {
  ++checks;
  if (got != want) {
    ++failures;
    if (failures <= 20)
      std::cout << "MISMATCH case " << idx << " at " << where << ": "
                << what << " got " << got << " expected " << want
                << "\n";
    if (failcases.empty() || failcases.back() != idx)
      failcases.push_back(idx);
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29027_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[19];
    unsigned f;

    // initial deasserted-reset eval so the first rst=0 line produces a
    // real falling edge on reset_n_i
    dut.clk_i = 0;
    dut.reset_n_i = 1;
    dut.rw_i = 0; dut.opt_i = 0;
    dut.dreqt1_i = 0; dut.dreqt0_i = 0; dut.dreq_i = 1; dut.binv_i = 0;
    dut.r_i = 0; dut.s_i = 0; dut.i_i = 0;
    dut.slave_i = 0; dut.oe_i = 0;
    dut.eval();

    std::string line;
    while (std::getline(in, line)) {
      if (line.empty() || line[0] == '#') continue;
      std::istringstream ls(line);
      if (!(ls >> std::dec >> f)) throw std::runtime_error("bad vector line");
      v[0] = f;
      for (unsigned i = 1; i < 19; ++i)
        if (!(ls >> std::dec >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      where = "drive";
      // inputs
      dut.rw_i = v[0]; dut.opt_i = v[1];
      dut.dreqt1_i = v[2]; dut.dreqt0_i = v[3];
      dut.dreq_i = v[4]; dut.binv_i = v[5];
      dut.slave_i = v[6]; dut.oe_i = v[7];
      dut.reset_n_i = v[8];
      dut.r_i = v[9]; dut.s_i = v[10]; dut.i_i = v[11];
      dut.eval();
      // rising edge commits the next state; the expected outputs are
      // the post-edge values (oracle convention)
      where = "clock";
      dut.clk_i = 1;
      dut.eval();
      dut.clk_i = 0;
      dut.eval();
      where = "outputs";
      eq(dut.cda_o, v[12], "cda", cases);
      eq(dut.cda_oe_o, 1, "cda_oe", cases);
      eq(dut.drdy_o, v[13], "drdy", cases);
      eq(dut.drdy_oe_o, 1, "drdy_oe", cases);
      eq(dut.derr_o, v[14], "derr", cases);
      eq(dut.derr_oe_o, 1, "derr_oe", cases);
      eq(dut.excp_o, v[15], "excp", cases);
      eq(dut.excp_oe_o, 1, "excp_oe", cases);
      eq(dut.mserr_o, v[16], "mserr", cases);
      eq(dut.f_oe_o, v[17], "f_oe", cases);
      if (v[17]) eq(dut.f_o, v[18], "f", cases);
    }
    std::cout << "cases=" << cases << " checks=" << checks
              << " failures=" << failures << "\n";
    if (!failcases.empty()) {
      std::cout << "failing cases:";
      for (unsigned long long c : failcases) std::cout << " " << c;
      std::cout << "\n";
    }
    if (failures || cases == 0) return 1;
    std::cout << "TEST PASSED: am29027 lockstep simulation\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR: " << e.what() << "\n";
    return 2;
  }
}
