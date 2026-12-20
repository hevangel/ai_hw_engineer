// Am29517 verification driver. Expectations come from the external
// functional oracle (scripts/generate_oracle.py), which steps the same
// clock-state sequence. Vector fields (hex): x y xm ym rnd fa ft
// msp_sel oep oel clk enx_n eny_n enp_n exp_p exp_p_oe exp_y exp_y_oe.
// Each line applies one CLK level (a rising edge commits the registers
// whose active-LOW enables are LOW); outputs are checked after the
// edge settles, exactly like the model's post-edge view.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <stdexcept>

static Vtb_top dut;
static uint64_t checks = 0, cases = 0, failures = 0;
static const char* where = "startup";

static unsigned long long cur_x;

static void eq(unsigned long long got, unsigned long long want,
               const char* what, unsigned long long idx) {
  ++checks;
  if (got != want) {
    ++failures;
    if (failures <= 20)
      std::cout << "MISMATCH case " << idx << " x=" << std::hex
                << cur_x << " at " << where << ": " << what << " got "
                << got << " expected " << want << std::dec << "\n";
  }
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29517_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[18];
    unsigned f;
    dut.clk_i = 0;
    dut.eval();
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 18; ++i)
        if (!(in >> std::hex >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      where = "drive";
      cur_x = v[0];
      dut.x_i = v[0];
      dut.y_i = v[1];
      dut.xm_i = v[2];
      dut.ym_i = v[3];
      dut.rnd_i = v[4];
      dut.fa_i = v[5];
      dut.ft_i = v[6];
      dut.msp_sel_i = v[7];
      dut.oep_i = v[8];
      dut.oel_i = v[9];
      // settle the comb network with the new pins at the old clock
      // level, then edge the clock: the register commit samples the
      // pre-edge comb values, like the model's step()
      dut.eval();
      dut.clk_i = v[10];
      dut.enx_ni = v[11];
      dut.eny_ni = v[12];
      dut.enp_ni = v[13];
      dut.eval();
      where = "check";
      eq(dut.p_oe_o, v[15], "p_oe", cases);
      if (v[15]) eq(dut.p_o, v[14], "p", cases);
      eq(dut.y_oe_o, v[17], "y_oe", cases);
      if (v[17]) eq(dut.y_o, v[16], "y", cases);
    }
    std::cout << "cases=" << cases << " checks=" << checks << " failures="
              << failures << "\n";
    if (failures != 0) {
      std::cout << "TEST FAILED\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29517 lockstep vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what() << "\n";
    return 2;
  }
}
