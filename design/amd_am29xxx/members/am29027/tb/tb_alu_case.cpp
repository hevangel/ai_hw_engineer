// Single-case ALU replay with debug: takes an ALU vector file and a
// 1-based case number, drives that case, and prints the result fields.
// Build with -DALUDBG in the RTL to also see the internal debug prints.
#include "Vamd_am29027_alu.h"
#include "verilated.h"
#include <cstdint>
#include <fstream>
#include <iostream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

static std::vector<unsigned long long> parse(const std::string& line) {
  std::vector<unsigned long long> v;
  std::istringstream ls(line);
  std::string tok;
  while (ls >> tok) v.push_back(std::stoull(tok, nullptr, 16));
  return v;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  if (argc != 3) throw std::runtime_error("usage: tb_alu_case vectors case#");
  std::ifstream in(argv[1]);
  if (!in) throw std::runtime_error("cannot open vectors");
  const unsigned long long want = std::stoull(argv[2], nullptr, 0);
  Vamd_am29027_alu dut;
  unsigned long long n = 0;
  std::string line;
  while (std::getline(in, line)) {
    if (line.empty() || line[0] == '#') continue;
    ++n;
    if (n != want) continue;
    const std::vector<unsigned long long> v = parse(line);
    if (v.size() != 15) throw std::runtime_error("short vector");
    std::cout << "in : instr=" << std::hex << v[0] << " mode=" << v[1]
              << " pw=" << v[2] << " qw=" << v[3] << " tw=" << v[4]
              << " pp=" << v[5] << " qp=" << v[6] << " tp=" << v[7]
              << " tov=" << v[8] << std::dec << "\n";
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
    const unsigned long long word =
        ((static_cast<unsigned long long>(dut.res[2] & 0x3fffu) << 50) |
         (static_cast<unsigned long long>(dut.res[1]) << 18) |
         (dut.res[0] >> 14));
    std::cout << "got: word=" << std::hex << word << " single="
              << ((dut.res[0] >> 13) & 1u) << " flags="
              << ((dut.res[0] >> 6) & 0x7fu) << " exc=" << (dut.res[0] & 0x3fu)
              << "\nexp: word=" << v[11] << " single=" << v[12]
              << " flags=" << v[13] << " exc=" << v[14] << std::dec << "\n";
    return 0;
  }
  throw std::runtime_error("case not found");
}
