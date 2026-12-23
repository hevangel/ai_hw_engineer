// Transaction-bus bench shared by the directed Z80 tests.
//
// Memory answers after a chosen number of stalled clocks. The data bus carries
// 0xA5 whenever no read completes, and a request that changes or disappears
// while it is stalled is an error. Every completed transfer is logged.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <string>
#include <vector>

#include "Vzilog_z80.h"
#include "verilated.h"

struct Transfer {
  char kind;  // 'f' opcode fetch, 'r' read, 'w' write, 'i' port in, 'o' port out, 'a' acknowledge
  uint16_t addr;
  uint8_t data;
};

struct Bench {
  VerilatedContext context;
  Vzilog_z80 d{&context};
  std::vector<uint8_t> mem = std::vector<uint8_t>(65536, 0);
  std::vector<Transfer> log;
  uint8_t port = 0xFF;    // what every port returns
  uint8_t device = 0x00;  // byte supplied in an acknowledge cycle
  int waits, stalled = 0, unstable = 0, retired = 0;
  uint64_t held = 0;

  explicit Bench(int w, uint16_t at, const std::vector<uint8_t>& code) : waits(w) {
    put(at, code);
    d.ce_i = 1; d.rst_n = 0; d.int_i = 0; d.nmi_i = 0; d.bus_ready_i = 0;
    for (int i = 0; i < 4; i++) { d.clk = 0; d.eval(); d.clk = 1; d.eval(); }
    d.rst_n = 1;
  }
  void put(uint16_t at, const std::vector<uint8_t>& bytes) {
    for (size_t i = 0; i < bytes.size(); i++) mem[(uint16_t)(at + i)] = bytes[i];
  }
  void step() {
    d.clk = 0;
    d.bus_ready_i = 0;
    d.bus_rdata_i = 0xA5;
    d.eval();
    if (d.bus_req_o) {
      const uint64_t now = 1ull << 40 | (uint64_t)d.bus_wdata_o << 24 | (uint64_t)d.bus_addr_o << 8 |
                           d.bus_write_o << 3 | d.bus_io_o << 2 | d.bus_intack_o << 1 | d.bus_m1_o;
      if (stalled && now != held) unstable++;
      held = now;
      if (stalled == waits) {
        const uint16_t a = d.bus_addr_o;
        uint8_t v = d.bus_intack_o ? device : d.bus_io_o ? port : mem[a];
        if (d.bus_write_o) { v = d.bus_wdata_o; if (!d.bus_io_o) mem[a] = v; }
        else d.bus_rdata_i = v;
        log.push_back({d.bus_intack_o ? 'a' : d.bus_io_o ? (d.bus_write_o ? 'o' : 'i')
                                      : d.bus_write_o ? 'w' : d.bus_m1_o ? 'f' : 'r', a, v});
        d.bus_ready_i = 1;
        stalled = 0;
      } else {
        stalled++;
      }
    } else if (stalled) {
      unstable++;
      stalled = 0;
    }
    d.eval();
    d.clk = 1;
    d.eval();
    if (d.retire_o) retired++;
  }
  void run(int clocks) { for (int i = 0; i < clocks; i++) step(); }
  // Runs until HALT is reached.
  bool to_halt(int cap = 4000) {
    for (int i = 0; i < cap && !d.halt_o; i++) step();
    return d.halt_o;
  }
  uint8_t reg(int i) const { return (uint8_t)(d.regs_o >> (56 - 8 * i)); }  // A F B C D E H L
  uint8_t a() const { return reg(0); }
  uint8_t f() const { return reg(1); }
  uint16_t word(uint16_t at) const { return (uint16_t)(mem[at] | mem[(uint16_t)(at + 1)] << 8); }
  int count(char kind) const { int n = 0; for (auto& t : log) n += t.kind == kind; return n; }
};

inline int g_failures = 0;
inline void check(int waits, const char* what, long got, long want) {
  const bool ok = got == want;
  if (!ok) g_failures++;
  std::printf("%s  waits=%d  %-58s got %04lx want %04lx\n", ok ? "PASS" : "FAIL", waits, what, got, want);
}
