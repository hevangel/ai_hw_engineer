// Am29501A verification driver. Expectations come from the external
// functional oracle (scripts/generate_oracle.py), which steps the same
// half-cycle sequence and returns the post-edge pin view. Vector
// fields (hex): cp i cin sein mi dio_in mio_in exp_dio exp_dio_oe
// exp_mio exp_mio_oe exp_cout exp_gbar exp_pbar exp_ovr exp_zero
// exp_seout. Each line applies one CP level (an edge happens whenever
// the level changes from the previous line); outputs are checked
// after the edge settles, exactly like the model's step().
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, failures = 0;
static const char* where = "startup";

static unsigned long long cur_i;

static void eq(unsigned long long got, unsigned long long want,
               const char* what, unsigned long long idx) {
  ++checks;
  if (got != want) {
    ++failures;
    if (failures <= 20)
      std::cout << "MISMATCH case " << idx << " i=" << std::hex
                << cur_i << " at " << where << ": " << what << " got "
                << got << " expected " << want << std::dec << "\n";
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29501_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[17];
    unsigned f;
    dut.cp = 0;
    dut.eval();
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 17; ++i)
        if (!(in >> std::hex >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      where = "drive";
      cur_i = v[1];
      dut.i_i = v[1];
      dut.cin_i = v[2];
      dut.sein_i = v[3];
      dut.mi_i = v[4];
      dut.dio_i = v[5];
      dut.mio_i = v[6];
      // settle the comb network with the new pins at the old level,
      // then edge the clock to the vector's level: the register commit
      // samples the pre-edge register state, exactly like the model's
      // step()
      dut.eval();
      dut.cp = v[0];
      dut.eval();
      where = "check";
      eq(dut.dio_oe_o, v[8], "dio_oe", cases);
      if (v[8]) eq(dut.dio_o, v[7], "dio", cases);
      eq(dut.mio_oe_o, v[10], "mio_oe", cases);
      if (v[10]) eq(dut.mio_o, v[9], "mio", cases);
      eq(dut.cout_o, v[11], "cout", cases);
      eq(dut.g_o, v[12], "gbar", cases);
      eq(dut.p_o, v[13], "pbar", cases);
      eq(dut.ovr_o, v[14], "ovr", cases);
      eq(dut.zero_o, v[15], "zero", cases);
      eq(dut.seout_o, v[16], "seout", cases);
    }
    std::cout << "cases=" << cases << " checks=" << checks << " failures="
              << failures << "\n";
    if (failures != 0) {
      std::cout << "TEST FAILED\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29501 lockstep vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what() << "\n";
    return 2;
  }
}
