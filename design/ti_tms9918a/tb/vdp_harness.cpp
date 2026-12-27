// TMS9918A CPU-port, status and frame-timing checks from the TI data manual.
// Rendering is checked against MAME at system level (system/sega_sg_1000).
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <random>

#include "Vti_tms9918a.h"

namespace {
Vti_tms9918a d;
uint8_t vram[16384];
int failures = 0, checks = 0;
long clocks = 0;

void clock() {
  d.clk = 0; d.eval();
  const uint16_t a = d.vram_addr_o;
  const bool we = d.vram_we_o;
  const uint8_t w = d.vram_wdata_o;
  d.clk = 1; d.eval();
  if (we) vram[a] = w;
  d.vram_rdata_i = vram[a];
  d.cpu_rd_i = 0; d.cpu_wr_i = 0;
  clocks++;
}
void idle(int n = 12) { for (int i = 0; i < n; i++) clock(); }
void write(int mode, uint8_t v) {
  d.mode_i = mode; d.cpu_wdata_i = v; d.cpu_wr_i = 1; clock(); idle();
}
uint8_t read(int mode) {
  d.mode_i = mode; d.cpu_rd_i = 1; d.eval();
  const uint8_t v = d.cpu_rdata_o;
  clock(); idle();
  return v;
}
void reg(int r, uint8_t v) { write(1, v); write(1, 0x80 | r); }
void set_write(uint16_t a) { write(1, a & 255); write(1, 0x40 | (a >> 8)); }
void set_read(uint16_t a) { write(1, a & 255); write(1, a >> 8); }
void check(bool ok, const char* what) {
  checks++;
  if (!ok) { if (failures < 20) std::printf("FAIL %s\n", what); failures++; }
}
void reset() {
  d.rst_n = 0; d.cpu_rd_i = 0; d.cpu_wr_i = 0;
  idle(4);
  d.rst_n = 1;
  clocks = 0;
}
void run_to(int line, int x) {
  for (long i = 0; i < 400000 && !(d.vpos_o == line && d.hpos_o == x); i++) clock();
}
}  // namespace

int main() {
  std::mt19937 rng(9918);
  std::memset(vram, 0, sizeof vram);
  reset();

  // Auto-increment writes and read-ahead reads, including the address wrap.
  uint8_t data[300];
  set_write(0x3F80);
  for (int i = 0; i < 300; i++) { data[i] = rng() & 255; write(0, data[i]); }
  for (int i = 0; i < 300; i++)
    check(vram[(0x3F80 + i) & 0x3FFF] == data[i], "write auto-increment");
  set_read(0x3F80);
  for (int i = 0; i < 300; i++) check(read(0) == data[i], "read-ahead");

  // A status read and a data access both reset the two-byte latch.
  write(1, 0x55); read(1); reg(7, 0x0A); set_write(0x0100); write(0, 0x77);
  check(vram[0x0100] == 0x77, "status read resets the latch");
  write(1, 0x55); write(0, 0x00); set_write(0x0101); write(0, 0x78);
  check(vram[0x0101] == 0x78, "data access resets the latch");

  // Frame flag and interrupt: set at the end of line 191, once per 262 lines.
  reset();
  reg(1, 0x80);
  run_to(191, 340);
  check(d.int_n_o == 1, "no interrupt with IE clear");
  check((read(1) & 0x80) == 0, "F clear during the picture");
  run_to(192, 4);
  check(d.int_n_o == 1, "INT stays high while IE clear");
  reg(1, 0xA0);
  check(d.int_n_o == 0, "enabling IE raises a pending interrupt");
  check((read(1) & 0x80) != 0, "F set");
  check(d.int_n_o == 1, "status read clears the interrupt");
  check((read(1) & 0x80) == 0, "F cleared by the read");
  run_to(0, 0); run_to(192, 4);
  long first = clocks;
  read(1); run_to(0, 0); run_to(192, 4);
  check(clocks - first == 262L * 342 * 2, "frame is 262 x 342 pixels");

  // Sprites: five on a line set 5S and its number; two overlapping set C.
  reset();
  std::memset(vram, 0, sizeof vram);
  for (int i = 0; i < 8; i++) vram[0x0800 + i] = 0xFF;   // pattern 0 solid
  auto sprite = [](int n, int y, int x, int color) {
    uint8_t* s = vram + 0x1000 + 4 * n;
    s[0] = y; s[1] = x; s[2] = 0; s[3] = color;
  };
  reg(1, 0xC0); reg(5, 0x20); reg(6, 0x01);
  for (int n = 0; n < 5; n++) sprite(n, 40, 30 * n, 5);
  sprite(5, 0xD0, 0, 0);
  run_to(100, 0);
  uint8_t s = read(1);
  check((s & 0x40) && (s & 0x1F) == 4 && !(s & 0x20), "fifth sprite");
  sprite(4, 100, 0, 5);
  run_to(0, 0); read(1); run_to(100, 0);
  check((read(1) & 0x60) == 0, "four sprites: no flags");
  sprite(1, 40, 4, 0);                  // transparent, overlaps sprite 0
  run_to(0, 0); read(1); run_to(100, 0);
  check((read(1) & 0x20) != 0, "coincidence with a transparent sprite");
  sprite(1, 40, 8, 5);                  // adjacent, not overlapping
  run_to(0, 0); read(1); run_to(100, 0);
  check((read(1) & 0x20) == 0, "adjacent sprites do not collide");

  std::printf("TMS9918A: %d checks, %d failures\n", checks, failures);
  return failures ? 1 : 0;
}
