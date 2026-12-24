// One instruction at a time on the repository's 8008 RTL, for compare_8008.py.
// In:  a b c d e h l flags(C1 Z2 S4 P8) pc retaddr op b2 b3 memvalue io
// Out: a b c d e h l flags pc pushed(0/1) popped(0/1) halted wrote value states
#include <cstdio>
#include "Vintel_8008.h"
#include "Vintel_8008___024root.h"
int main() {
  Vintel_8008 t;
  auto* r = t.rootp;
  int in[15];
  t.ready = 1; t.interrupt_i = 0; t.interrupt_opcode = 0;
  t.rst_n = 0;
  for (int i = 0; i < 4; i++) { t.clk = i & 1; t.eval(); }
  t.rst_n = 1;
  for (;;) {
    for (int& v : in) if (std::scanf("%d", &v) != 1) return 0;
    t.clk = 0; t.eval();
    for (int i = 0; i < 7; i++) r->intel_8008__DOT__r[i] = CData(in[i]);
    r->intel_8008__DOT__carry = in[7] & 1; r->intel_8008__DOT__zero = in[7] >> 1 & 1;
    r->intel_8008__DOT__sign = in[7] >> 2 & 1; r->intel_8008__DOT__parity = in[7] >> 3 & 1;
    r->intel_8008__DOT__sp = 3;
    r->intel_8008__DOT__ring[3] = SData(in[8]); r->intel_8008__DOT__ring[2] = SData(in[9]);
    r->intel_8008__DOT__state = 0;
    int wrote = 0, value = 0, states = 0;
    for (int n = 0; n < 6; n++) {
      t.eval();
      int at = (t.mem_addr - in[8]) & 0x3fff;
      t.mem_data_i = CData(at < 3 ? in[10 + at] : in[13]);
      t.io_data_i = CData(in[14]);
      t.eval();
      states += 3 + t.exec_n;
      if (t.mem_write) { wrote = 1; value = t.mem_data_o; }
      t.clk = 1; t.eval(); t.clk = 0; t.eval();
      if (t.retire) break;
    }
    for (int i = 0; i < 7; i++) std::printf("%d ", r->intel_8008__DOT__r[i]);
    int sp = r->intel_8008__DOT__sp;
    std::printf("%d %d %d %d %d %d %d %d\n", r->intel_8008__DOT__carry | r->intel_8008__DOT__zero << 1
                | r->intel_8008__DOT__sign << 2 | r->intel_8008__DOT__parity << 3, t.pc_debug, sp == 4, sp == 2,
                t.halted, wrote, value, states);
    std::fflush(stdout);
  }
}
