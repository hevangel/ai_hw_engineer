// Am29C327 ALU-level differential driver against external exact-rational oracle.
#include "Vamd_am29c327_alu.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

static std::vector<unsigned long long> parse(const std::string& line) {
  std::vector<unsigned long long> v;
  std::istringstream ls(line);
  std::string tok;
  while (ls >> tok) {
    v.push_back(std::stoull(tok, nullptr, 16));
  }
  return v;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    if (argc != 2) throw std::runtime_error("usage: tb_am29c327_alu vectors");
    std::ifstream in(argv[1]);
    if (!in) throw std::runtime_error("cannot open ALU vectors");

    Vamd_am29c327_alu dut;
    unsigned long long cases = 0, failures = 0;
    std::string line;
    while (std::getline(in, line)) {
      if (line.empty()) continue;
      auto v = parse(line);
      if (v.size() != 14) throw std::runtime_error("short ALU vector");
      ++cases;
      dut.instr = static_cast<uint32_t>(v[0]);
      dut.mode_i = static_cast<uint16_t>(v[1]);
      dut.pw = v[2];
      dut.qw = v[3];
      dut.tw = v[4];
      dut.pp = static_cast<unsigned char>(v[5]);
      dut.qp = static_cast<unsigned char>(v[6]);
      dut.tp = static_cast<unsigned char>(v[7]);
      dut.t_ov_valid = static_cast<unsigned char>(v[8]);
      dut.t_ov_word = v[9];
      dut.t_ov_prec = static_cast<unsigned char>(v[10]);
      dut.eval();

      // alres_t = {word[63:0], single, flags[6:0]} = 72 bits (3x uint32)
      const uint64_t word =
          ((static_cast<uint64_t>(dut.res[2] & 0xFFu) << 56) |
           (static_cast<uint64_t>(dut.res[1]) << 24) |
           (static_cast<uint64_t>(dut.res[0]) >> 8));
      const unsigned single = (dut.res[0] >> 7) & 1u;
      const unsigned flags = dut.res[0] & 0x7Fu;
      if (word != v[11] || single != v[12] || flags != v[13]) {
        if (failures < 20) {
          std::cout << "MISMATCH case " << cases << std::hex
                    << " instr=" << v[0] << " mode=" << v[1]
                    << " pw=" << v[2] << " pp=" << v[5]
                    << " qw=" << v[3] << " qp=" << v[6]
                    << " tw=" << v[4] << " tp=" << v[7]
                    << " tov=" << v[8] << ":" << v[9] << "," << v[10]
                    << "\n  got: w=" << word << " s=" << single << " fl=" << flags
                    << "\n  exp: w=" << v[11] << " s=" << v[12] << " fl=" << v[13]
                    << std::dec << "\n";
        }
        ++failures;
      }
    }
    if (failures || cases == 0) {
      std::cerr << "TEST FAILED: failures=" << failures << " / " << cases << "\n";
      return 1;
    }
    std::cout << "TEST PASSED: am29c327 ALU differential (" << cases << " cases)\n";
    return 0;
  } catch (const std::exception& e) {
    std::cerr << "ERROR: " << e.what() << "\n";
    return 2;
  }
}
