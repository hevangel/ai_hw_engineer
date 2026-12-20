// Am29510 verification driver. Expectations come from the external
// functional oracle (scripts/generate_oracle.py), which steps the same
// clock-state sequence. Vector fields (hex): x y tc rnd acc sub prel
// le_x le_m le_l p_xtp p_msp p_lsp clkx clky clkp exp_xtp exp_xtp_oe
// exp_msp exp_msp_oe exp_lsp exp_lsp_oe. Each line applies one
// clock-state tuple (every 0->1 transition on any clock commits its
// register); outputs are checked after the transitions settle, exactly
// like the model's post-edge view.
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
    if (argc != 2) throw std::runtime_error("usage: tb_am29510_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing oracle vectors");
    unsigned long long v[22];
    unsigned f;
    dut.clkx_i = 0; dut.clky_i = 0; dut.clkp_i = 0;
    dut.eval();
    while (in >> std::hex >> f) {
      v[0] = f;
      for (unsigned i = 1; i < 22; ++i)
        if (!(in >> std::hex >> v[i])) throw std::runtime_error("short vector");
      ++cases;
      where = "drive";
      cur_x = v[0];
      dut.x_i = v[0];
      dut.y_i = v[1];
      dut.tc_i = v[2] & 1;
      dut.rnd_i = v[3] & 1;
      dut.acc_i = v[4] & 1;
      dut.sub_i = v[5] & 1;
      dut.prel_i = v[6] & 1;
      dut.le_x_i = v[7] & 1;
      dut.le_m_i = v[8] & 1;
      dut.le_l_i = v[9] & 1;
      dut.p_xtp_i = v[10] & 7;
      dut.p_msp_i = v[11] & 0xFFFF;
      dut.p_lsp_i = v[12] & 0xFFFF;
      // settle the comb network with the new pins at the old clock
      // levels, then apply the new clock tuple: every rising edge
      // samples the pre-edge comb values, like the model's step()
      dut.eval();
      dut.clkx_i = v[13];
      dut.clky_i = v[14];
      dut.clkp_i = v[15];
      dut.eval();
      where = "check";
      eq(dut.p_xtp_oe_o, v[17], "xtp_oe", cases);
      if (v[17]) eq(dut.p_xtp_o, v[16], "xtp", cases);
      eq(dut.p_msp_oe_o, v[19], "msp_oe", cases);
      if (v[19]) eq(dut.p_msp_o, v[18], "msp", cases);
      eq(dut.p_lsp_oe_o, v[21], "lsp_oe", cases);
      if (v[21]) eq(dut.p_lsp_o, v[20], "lsp", cases);
    }
    std::cout << "cases=" << cases << " checks=" << checks << " failures="
              << failures << "\n";
    if (failures != 0) {
      std::cout << "TEST FAILED\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29510 lockstep vectors\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR after " << cases << " cases: " << e.what() << "\n";
    return 2;
  }
}
