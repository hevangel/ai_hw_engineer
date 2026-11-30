// Am29C327 chip-level half-cycle lockstep driver against scripts/generate_oracle.py.
#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

static Vtb_top dut;

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29c327_driver vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("missing vectors file");

    uint64_t cases = 0, checks = 0;
    uint32_t ctrl, r_i, s_i, instr14, f_ext, flags_ext;
    uint32_t exp_f, exp_f_oe, exp_flags, exp_flags_oe, exp_mserr;

    while (in >> std::hex >> ctrl >> r_i >> s_i >> instr14 >> f_ext >> flags_ext >>
           exp_f >> exp_f_oe >> exp_flags >> exp_flags_oe >> exp_mserr) {
      ++cases;
      dut.clk_i = ctrl & 1u;
      dut.sdr_i = (ctrl >> 1) & 1u;
      dut.sds_i = (ctrl >> 2) & 1u;
      dut.enr_n_i = (ctrl >> 3) & 1u;
      dut.ens_n_i = (ctrl >> 4) & 1u;
      dut.psel_i = (ctrl >> 5) & 0xFu;
      dut.qsel_i = (ctrl >> 9) & 0xFu;
      dut.tsel_i = (ctrl >> 13) & 0xFu;
      dut.rm_i = (ctrl >> 17) & 0x7u;
      dut.sdf_i = (ctrl >> 20) & 1u;
      dut.eni_n_i = (ctrl >> 21) & 1u;
      dut.rfsel_i = (ctrl >> 22) & 0x7u;
      dut.enrf_n_i = (ctrl >> 25) & 1u;
      dut.enf_n_i = (ctrl >> 26) & 1u;
      dut.fsel_i = (ctrl >> 27) & 1u;
      dut.oef_n_i = (ctrl >> 28) & 1u;
      dut.oes_n_i = (ctrl >> 29) & 1u;
      dut.slave_n_i = (ctrl >> 30) & 1u;
      dut.r_i = r_i;
      dut.s_i = s_i;
      dut.instr_i = instr14;
      dut.f_ext_i = f_ext;
      dut.flags_ext_i = flags_ext;
      dut.eval();

      checks += 5;
      if (dut.f_o != exp_f || dut.f_oe_o != exp_f_oe ||
          dut.flags_o != exp_flags || dut.flags_oe_o != exp_flags_oe ||
          dut.mserr_o != exp_mserr) {
        std::cerr << "TEST FAILED at case " << cases << std::hex
                  << "\n  got: f=" << dut.f_o << " f_oe=" << (int)dut.f_oe_o
                  << " fl=" << (int)dut.flags_o << " fl_oe=" << (int)dut.flags_oe_o
                  << " mserr=" << (int)dut.mserr_o
                  << "\n  exp: f=" << exp_f << " f_oe=" << exp_f_oe
                  << " fl=" << exp_flags << " fl_oe=" << exp_flags_oe
                  << " mserr=" << exp_mserr << std::dec << "\n";
        return 1;
      }
    }
    if (cases == 0) throw std::runtime_error("empty vector stream");
    std::cout << "TEST PASSED: " << cases << " half-cycle cases, " << checks << " checks\n";
    dut.final();
    return 0;
  } catch (const std::exception& e) {
    std::cerr << "ERROR: " << e.what() << "\n";
    return 2;
  }
}
