// Instruction T-state totals of zilog_z80_timed against the pinned
// superzazu/z80 emulator's cycle counter: every opcode of every prefix page
// with random register and flag values, plus NMI, IM 0, IM 1 and IM 2 entry.
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <random>
#include <vector>

#include "Vzilog_z80_timed.h"

extern "C" {
#include "z80.h"
}

namespace {

uint8_t g_rtl[0x10000], g_ref[0x10000];
uint8_t rd(void*, uint16_t a) { return g_ref[a]; }
void wr(void*, uint16_t a, uint8_t v) { g_ref[a] = v; }
uint8_t in_port(z80*, uint8_t) { return 0xFF; }
void out_port(z80*, uint8_t, uint8_t) {}

constexpr uint16_t TARGET = 0x0100;

struct Rtl {
  Vzilog_z80_timed d;
  uint64_t clocks = 0, ticks = 0;
  bool xfer = false, m1 = false;
  uint16_t addr = 0;

  void reset() {
    d.rst_n = 0; d.t_i = 0; d.int_i = 0; d.nmi_i = 0;
    for (int i = 0; i < 4; i++) { d.clk = 0; d.eval(); d.clk = 1; d.eval(); }
    d.rst_n = 1;
    clocks = ticks = 0;
  }

  // One clock; every third one is a T-state, as on a 3x master clock.
  void step() {
    d.clk = 0;
    d.t_i = (clocks % 3) == 2;
    d.eval();
    d.bus_rdata_i = d.bus_io_o ? 0xFF : g_rtl[d.bus_addr_o];
    d.eval();
    xfer = d.xfer_o; m1 = d.bus_m1_o; addr = d.bus_addr_o;
    if (xfer && d.bus_write_o && !d.bus_io_o) g_rtl[d.bus_addr_o] = d.bus_wdata_o;
    if (d.t_i) ticks++;
    d.clk = 1;
    d.eval();
    clocks++;
  }

  // Run to the completion of the next opcode fetch at `pc`; -1 on timeout.
  long until_fetch(uint16_t pc) {
    for (int i = 0; i < 6000; i++) {
      step();
      if (xfer && m1 && addr == pc) return (long)ticks;
      if (d.fault_o) return -1;
    }
    return -1;
  }
};

}  // namespace

int main() {
  static Rtl rtl;
  std::mt19937 rng(0x71u);
  auto byte = [&rng]() { return (uint8_t)(rng() & 0xFF); };

  const std::vector<std::vector<uint8_t>> pages = {
      {}, {0xCB}, {0xED}, {0xDD}, {0xFD}, {0xDD, 0xCB}, {0xFD, 0xCB}};
  int compared = 0, mismatches = 0, skipped = 0;

  for (const auto& page : pages) {
    for (int op = 0; op < 256; op++) {
      if (page.empty() && (op == 0xCB || op == 0xED || op == 0xDD || op == 0xFD))
        continue;
      if (page.size() == 1 && page[0] >= 0xDD &&
          (op == 0xCB || op == 0xDD || op == 0xED || op == 0xFD))
        continue;
      if (page.size() == 1 && page[0] == 0xCB && (op >> 6) != 1 && (op & 7) == 8)
        continue;
      for (int trial = 0; trial < 6; trial++) {
        // Prologue: flags and registers from random data, then jump.
        std::memset(g_rtl, 0, sizeof g_rtl);
        std::vector<uint8_t> boot = {0x31, 0x00, 0x80, 0x21, byte(), byte(),
                                     0xE5, 0xF1,             // POP AF
                                     0x01, (uint8_t)(1 + (trial & 1)),
                                     (uint8_t)((trial >> 1) & 1),
                                     0x11, byte(), 0x90, 0x21, byte(), 0xA0,
                                     0xDD, 0x21, 0x00, 0xB0, 0xFD, 0x21, 0x00, 0xC0,
                                     0xC3, (uint8_t)TARGET, (uint8_t)(TARGET >> 8)};
        std::memcpy(g_rtl, boot.data(), boot.size());
        std::vector<uint8_t> t = page;
        if (page.size() == 2) t.push_back(5);   // displacement
        t.push_back((uint8_t)op);
        t.push_back(0x04); t.push_back(0x02); t.push_back(0x00);
        std::memcpy(g_rtl + TARGET, t.data(), t.size());
        std::memcpy(g_ref, g_rtl, sizeof g_ref);

        z80 ref;
        z80_init(&ref);
        ref.read_byte = rd; ref.write_byte = wr;
        ref.port_in = in_port; ref.port_out = out_port;
        for (int i = 0; i < 64 && ref.pc != TARGET; i++) z80_step(&ref);
        const unsigned long before = ref.cyc;
        z80_step(&ref);
        long want = (long)(ref.cyc - before);
        const uint16_t next = ref.pc;
        // The pinned emulator omits OTDR's 5 repeat states (it adds them for
        // OTIR, INIR and INDR); Zilog UM0080 lists 21 T while B != 0.
        if (page.size() == 1 && page[0] == 0xED && op == 0xBB && next == TARGET)
          want += 5;

        rtl.reset();
        const long start = rtl.until_fetch(TARGET);
        if (start < 0) { std::printf("no target fetch\n"); return 1; }
        // HALT has no next fetch; a jump to itself refetches TARGET.
        if (ref.halted) { skipped++; continue; }
        const long end = rtl.until_fetch(next);
        if (end < 0) {
          std::printf("page %zu op %02X: no next fetch at %04X\n",
                      page.size(), op, next);
          mismatches++;
          continue;
        }
        compared++;
        if (end - start != want) {
          if (mismatches < 30)
            std::printf("page %s%02X op %02X: rtl %ld T, oracle %ld T\n", "",
                        page.empty() ? 0 : page[0], op, end - start, want);
          mismatches++;
        }
      }
    }
  }

  // Interrupt entry after instructions with and without internal T-states:
  // the previous instruction plus the entry, up to the handler's first fetch.
  struct Prior { const char* name; uint8_t opcode; long t; };
  const Prior priors[] = {{"NOP", 0x00, 4}, {"ADD HL,BC", 0x09, 11},
                          {"PUSH BC", 0xC5, 11}, {"HALT", 0x76, 4}};
  struct Entry { const char* name; int im; long t; uint16_t vector; };
  const Entry entries[] = {{"NMI", -1, 11, 0x0066}, {"IM0 RST", 0, 13, 0x0038},
                           {"IM1", 1, 13, 0x0038}, {"IM2", 2, 19, 0x0200}};
  for (const Entry& entry : entries) {
    for (const Prior& prior : priors) {
      std::memset(g_rtl, 0, sizeof g_rtl);
      const uint8_t mode = entry.im == 2 ? 0x5E : entry.im == 1 ? 0x56 : 0x46;
      const uint8_t boot[] = {0x31, 0x00, 0x80, 0x3E, 0x40, 0xED, 0x47,  // SP, I=40
                              0xED, mode, 0xFB, 0x00};                   // IM n, EI
      std::memcpy(g_rtl, boot, sizeof boot);
      g_rtl[0x0020] = prior.opcode;
      g_rtl[0x40FF] = 0x00; g_rtl[0x4100] = 0x02;       // IM 2 vector (bus FF)
      rtl.reset();
      const long start = rtl.until_fetch(0x0020);
      if (entry.im < 0) rtl.d.nmi_i = 1; else rtl.d.int_i = 1;
      const long end = rtl.until_fetch(entry.vector);
      const long got = end - start, want = prior.t + entry.t;
      compared++;
      if (start < 0 || end < 0 || got != want) {
        std::printf("%s after %s: rtl %ld T, expected %ld T\n", entry.name,
                    prior.name, got, want);
        mismatches++;
      }
    }
  }

  std::printf("instruction timing: %d compared, %d HALT skipped, %d mismatches\n",
              compared, skipped, mismatches);
  return mismatches ? 1 : 0;
}
