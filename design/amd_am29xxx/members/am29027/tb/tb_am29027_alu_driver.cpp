// Am29027 ALU-level differential driver. Expectations come from the
// external exact-arithmetic reference model (scripts/generate_oracle.py
// via scripts/generate_alu_vectors.py). Each vector line is one ALU
// operation, all fields hex except the single-bit precision/override
// fields:
//   instr mode pw qw tw pp qp tp tov tov_w tov_p word single flags exc
// instr/mode follow the packed instr_t / modealu_t member order.
#include "Vamd_am29027_alu.h"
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
    if (tok.empty() || tok.size() > 16) throw std::runtime_error("bad field");
    v.push_back(std::stoull(tok, nullptr, 16));
  }
  return v;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  try {
    unsigned long long show = 25;
    std::string path;
    for (int i = 1; i < argc; ++i) {
      if (std::string(argv[i]) == "--show" && i + 1 < argc) {
        show = std::stoull(argv[++i], nullptr, 0);
      } else if (path.empty()) {
        path = argv[i];
      } else {
        throw std::runtime_error("usage: tb_am29027_alu_driver [--show N] vectors");
      }
    }
    if (path.empty()) throw std::runtime_error("missing ALU vectors");
    std::ifstream in(path);
    if (!in) throw std::runtime_error("cannot open ALU vectors");

    Vamd_am29027_alu dut;
    unsigned long long cases = 0, failures = 0;
    unsigned long long by_field[4] = {0, 0, 0, 0};
    // triage: cases / failing cases per {IF, CO, PFF}
    unsigned long long n_op[2][32][4] = {}, bad_op[2][32][4] = {};
    std::string line;
    while (std::getline(in, line)) {
      if (line.empty() || line[0] == '#') continue;
      const std::vector<unsigned long long> v = parse(line);
      if (v.size() != 15) throw std::runtime_error("short ALU vector");
      ++cases;
      const unsigned ifield = (v[0] >> 26) & 1u, co = (v[0] >> 27) & 0x1fu;
      const unsigned pff = v[1] & 3u;
      ++n_op[ifield][co][pff];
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
      // alres_t = {word[63:0], single, flags[6:0], exc[5:0]} (78 bits)
      const unsigned long long word =
          ((static_cast<unsigned long long>(dut.res[2] & 0x3fffu) << 50) |
           (static_cast<unsigned long long>(dut.res[1]) << 18) |
           (dut.res[0] >> 14));
      const unsigned single = (dut.res[0] >> 13) & 1u;
      const unsigned flags = (dut.res[0] >> 6) & 0x7fu;
      const unsigned exc = dut.res[0] & 0x3fu;
      bool bad = false;
      if (word != v[11]) { ++failures; ++by_field[0]; bad = true; }
      if (single != v[12]) { ++failures; ++by_field[1]; bad = true; }
      if (flags != v[13]) { ++failures; ++by_field[2]; bad = true; }
      if (exc != v[14]) { ++failures; ++by_field[3]; bad = true; }
      if (bad) ++bad_op[ifield][co][pff];
      if (bad && failures <= show) {
        std::cout << "MISMATCH case " << cases
                  << std::hex << std::setfill('0')
                  << "\n  in : instr=" << std::setw(8) << v[0]
                  << " mode=" << std::setw(4) << v[1]
                  << " pw=" << std::setw(16) << v[2] << " pp=" << v[5]
                  << " qw=" << std::setw(16) << v[3] << " qp=" << v[6]
                  << " tw=" << std::setw(16) << v[4] << " tp=" << v[7]
                  << " tov=" << v[8] << std::setw(16) << v[9] << " tp=" << v[10]
                  << "\n  got: word=" << std::setw(16) << word << " single=" << single
                  << " flags=" << std::setw(2) << flags << " exc=" << std::setw(2) << exc
                  << "\n  exp: word=" << std::setw(16) << v[11] << " single=" << v[12]
                  << " flags=" << std::setw(2) << v[13] << " exc=" << std::setw(2) << v[14]
                  << std::dec << "\n";
      }
    }
    std::cout << "cases=" << cases << " failures=" << failures
              << " (word " << by_field[0] << ", single " << by_field[1]
              << ", flags " << by_field[2] << ", status " << by_field[3] << ")\n";
    // triage table: failing/cases per operation and PFF code
    // (IEEE, DEC D, DEC G, IBM)
    for (unsigned f = 0; f < 2; ++f) {
      for (unsigned c = 0; c < 32; ++c) {
        bool any = false;
        for (unsigned p = 0; p < 4; ++p) any = any || n_op[f][c][p];
        if (!any) continue;
        std::cout << "  IF=" << f << " CO=" << std::setw(2) << c << "  ";
        for (unsigned p = 0; p < 4; ++p)
          std::cout << bad_op[f][c][p] << "/" << n_op[f][c][p] << "  ";
        std::cout << "\n";
      }
    }
    if (failures || cases == 0) return 1;
    std::cout << "TEST PASSED: am29027 ALU differential (" << cases << " cases)\n";
    return 0;
  } catch (const std::exception& e) {
    std::cout << "ERROR: " << e.what() << "\n";
    return 2;
  }
}
