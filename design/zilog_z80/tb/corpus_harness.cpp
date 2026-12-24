// SingleStepTests/z80 corpus against the Z80 core.
//
// Each case gives the full state before and after one instruction, including
// MEMPTR (WZ) and the Q latch, and the pins at every T-state. The bench loads
// the state through Verilator's public signals, runs one instruction, and
// compares the final state, memory, and the order, address and data of every
// bus transfer. Port transfers are part of that order.
//
// Usage: corpus_harness <v1 directory> [shard shards]
#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

#include "Vzilog_z80.h"
#include "Vzilog_z80___024root.h"

namespace {

// ---------------------------------------------------------------- JSON
struct Parser {
  const char* p;
  void ws() { while (*p == ' ' || *p == '\n' || *p == '\r' || *p == '\t' || *p == ',' || *p == ':') p++; }
  bool take(char c) { ws(); if (*p != c) return false; p++; return true; }
  std::string str() {
    ws();
    if (*p != '"') { std::printf("parse error near %.40s\n", p); std::exit(2); }
    const char* s = ++p;
    while (*p != '"') p++;
    return std::string(s, p++);
  }
  int num() {  // null gives -1
    ws();
    if (!std::strncmp(p, "null", 4)) { p += 4; return -1; }
    char* e;
    const long v = std::strtol(p, &e, 10);
    if (e == p) { std::printf("parse error near %.40s\n", p); std::exit(2); }
    p = e;
    return (int)v;
  }
};

const char* const kKeys[] = {"a", "b", "c", "d", "e", "f", "h", "l", "i", "r", "af_", "bc_", "de_",
                             "hl_", "ix", "iy", "pc", "sp", "wz", "iff1", "iff2", "im", "ei", "p", "q"};
enum { A, B, C, D, E, F, H, L, I, R, AF_, BC_, DE_, HL_, IX, IY, PC, SP, WZ, IFF1, IFF2, IM, EI, P, Q, NKEY };

struct State { int v[NKEY] = {}; std::vector<std::pair<int, int>> ram; };
struct Xfer {
  char kind; int addr, data;  // 'r' memory read, 'w' memory write, 'i' port read, 'o' port write
  bool operator==(const Xfer& o) const { return kind == o.kind && addr == o.addr && data == o.data; }
};

State state(Parser& j) {
  State s;
  j.take('{');
  while (!j.take('}')) {
    const std::string k = j.str();
    if (k == "ram") {
      j.take('[');
      while (!j.take(']')) { j.take('['); const int a = j.num(); const int d = j.num(); j.take(']'); s.ram.push_back({a, d}); }
      continue;
    }
    const int v = j.num();
    for (int i = 0; i < NKEY; i++) if (k == kKeys[i]) s.v[i] = v;
  }
  return s;
}

uint8_t mem[65536];

}  // namespace

int main(int argc, char** argv) {
  if (argc < 2) { std::printf("usage: corpus_harness <v1 directory> [shard shards]\n"); return 2; }
  const int shard = argc > 3 ? std::atoi(argv[2]) : 0, shards = argc > 3 ? std::atoi(argv[3]) : 1;
  std::vector<std::filesystem::path> files;
  for (const auto& e : std::filesystem::directory_iterator(argv[1]))
    if (e.path().extension() == ".json") files.push_back(e.path());
  std::sort(files.begin(), files.end());

  Vzilog_z80 dut;
  auto* r = dut.rootp;
  dut.ce_i = 1; dut.int_i = 0; dut.nmi_i = 0; dut.bus_ready_i = 0; dut.rst_n = 0;
  auto clock = [&] { dut.clk = 0; dut.eval(); dut.clk = 1; dut.eval(); };
  clock(); clock();
  dut.rst_n = 1;

  long cases = 0, bad = 0, transfers = 0;
  int nfiles = 0, badfiles = 0;
  for (size_t n = shard; n < files.size(); n += shards) {
    std::ifstream in(files[n], std::ios::binary);
    const std::string text((std::istreambuf_iterator<char>(in)), {});
    Parser j{text.c_str()};
    long filebad = 0;
    nfiles++;
    j.take('[');
    while (!j.take(']')) {
      std::string name;
      State s, want;
      std::vector<Xfer> bus;
      j.take('{');
      while (!j.take('}')) {
        const std::string k = j.str();
        if (k == "name") name = j.str();
        else if (k == "initial") s = state(j);
        else if (k == "final") want = state(j);
        else if (k == "ports") { j.take('['); while (!j.take(']')) { j.take('['); j.num(); j.num(); j.str(); j.take(']'); } }
        else {
          // The data of a read shows up in the T-state after the strobes.
          int pending = -1;
          j.take('[');
          while (!j.take(']')) {
            j.take('[');
            const int a = j.num(), d = j.num();
            const std::string pins = j.str();
            j.take(']');
            if (pending >= 0 && d >= 0) { bus[pending].data = d; pending = -1; }
            if (pins[0] == 'r') { bus.push_back({pins[3] == 'i' ? 'i' : 'r', a, d}); pending = d < 0 ? (int)bus.size() - 1 : -1; }
            if (pins[1] == 'w') bus.push_back({pins[3] == 'i' ? 'o' : 'w', a, d});
          }
        }
      }

      for (auto& [a, d] : s.ram) mem[a] = d;
#define REG(x) r->zilog_z80__DOT__##x
      const auto& v = s.v;
      REG(a) = v[A]; REG(b) = v[B]; REG(c) = v[C]; REG(d) = v[D]; REG(e) = v[E]; REG(f) = v[F]; REG(h) = v[H]; REG(l) = v[L];
      REG(i_reg) = v[I]; REG(r_reg) = v[R]; REG(ix) = v[IX]; REG(iy) = v[IY]; REG(pc) = v[PC]; REG(sp) = v[SP]; REG(wz) = v[WZ];
      REG(a_alt) = v[AF_] >> 8; REG(f_alt) = v[AF_] & 255; REG(b_alt) = v[BC_] >> 8; REG(c_alt) = v[BC_] & 255;
      REG(d_alt) = v[DE_] >> 8; REG(e_alt) = v[DE_] & 255; REG(h_alt) = v[HL_] >> 8; REG(l_alt) = v[HL_] & 255;
      REG(iff1) = v[IFF1]; REG(iff2) = v[IFF2]; REG(im) = v[IM]; REG(halted) = 0; REG(state) = 0;
      dut.retire_o = 0;
#ifdef HAS_Q
      REG(q_valid) = v[Q] != 0; REG(ei_block) = 0; REG(fetch_busy) = 0;
#endif

      std::vector<Xfer> got;
      bool done = false;
      for (int t = 0; t < 100 && !done; t++) {
        dut.clk = 0; dut.bus_ready_i = 1; dut.eval();
        if (dut.bus_req_o) {
          const int a = dut.bus_addr_o;
          int d;
          if (dut.bus_write_o) { d = dut.bus_wdata_o; if (!dut.bus_io_o) mem[a] = d; }
          else if (dut.bus_io_o) d = got.size() < bus.size() ? bus[got.size()].data : 0;
          else d = mem[a];
          dut.bus_rdata_i = d;
          got.push_back({dut.bus_io_o ? (dut.bus_write_o ? 'o' : 'i') : (dut.bus_write_o ? 'w' : 'r'), a, d});
        }
        // Garbage on the data bus whenever no read is in progress.
        if (!dut.bus_req_o || dut.bus_write_o) dut.bus_rdata_i = std::rand();
        dut.eval(); dut.clk = 1; dut.eval();
        done = dut.retire_o;
      }
#ifdef HAS_Q
      // One stalled clock settles the state that follows the retire pulse.
      dut.clk = 0; dut.bus_ready_i = 0; dut.eval(); dut.clk = 1; dut.eval();
#endif

      std::string why;
      int g[NKEY];
      std::copy(want.v, want.v + NKEY, g);
      g[A] = REG(a); g[B] = REG(b); g[C] = REG(c); g[D] = REG(d); g[E] = REG(e); g[F] = REG(f); g[H] = REG(h); g[L] = REG(l);
      g[I] = REG(i_reg); g[R] = REG(r_reg); g[IX] = REG(ix); g[IY] = REG(iy); g[PC] = REG(pc); g[SP] = REG(sp); g[WZ] = REG(wz);
      g[AF_] = REG(a_alt) << 8 | REG(f_alt); g[BC_] = REG(b_alt) << 8 | REG(c_alt);
      g[DE_] = REG(d_alt) << 8 | REG(e_alt); g[HL_] = REG(h_alt) << 8 | REG(l_alt);
      g[IFF1] = REG(iff1); g[IFF2] = REG(iff2); g[IM] = REG(im);
#ifdef HAS_Q
      g[EI] = REG(ei_block); g[Q] = REG(q_valid) ? REG(f) : 0;
#endif
      if (!done) why = " no retirement";
      char buf[80];
      for (int k = 0; k < NKEY; k++)
        if (g[k] != want.v[k]) { std::snprintf(buf, sizeof buf, " %s=%x want %x", kKeys[k], g[k], want.v[k]); why += buf; }
      for (auto& [a, d] : want.ram)
        if (mem[a] != d) { std::snprintf(buf, sizeof buf, " [%04x]=%02x want %02x", a, mem[a], d); why += buf; }
      if (got != bus) {
        why += " bus:";
        for (auto& x : got) { std::snprintf(buf, sizeof buf, " %c%04x=%02x", x.kind, x.addr, x.data); why += buf; }
        why += " want";
        for (auto& x : bus) { std::snprintf(buf, sizeof buf, " %c%04x=%02x", x.kind, x.addr, x.data); why += buf; }
      }
      for (auto& x : got) if (x.kind == 'r' || x.kind == 'w') mem[x.addr] = 0;
      for (auto& [a, d] : s.ram) mem[a] = 0;
      cases++; transfers += bus.size();
      if (!why.empty()) { if (!filebad++) std::printf("FAIL %s:%s\n", name.c_str(), why.c_str()); bad++; }
    }
    if (filebad) { badfiles++; std::printf("     %s: %ld cases differ\n", files[n].stem().c_str(), filebad); }
  }
  std::printf("%s: corpus shard %d of %d: %d encodings, %ld cases, %ld bus transfers, %ld differ in %d encodings\n",
              bad || !cases ? "FAIL" : "PASS", shard, shards, nfiles, cases, transfers, bad, badfiles);
  dut.final();
  return bad || !cases;
}
