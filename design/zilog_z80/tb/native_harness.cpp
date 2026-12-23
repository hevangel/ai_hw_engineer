// Native-engine timing and bus-cycle checks.
//
// Memory and I/O drive the data bus only while their strobes are low, and the
// bus carries 0xA5 otherwise, so a byte that is read outside the strobes is
// wrong.
//
// Runs one instruction from reset through zilog_z80_native and compares the
// measured T-state count against the UM0080 total. Only instructions whose
// total equals the sum of their bus cycles are asserted here (M1 + memory/I-O
// cycles); instructions with internal T-states (INC (HL), JR, PUSH, CALL, the
// block groups, ...) are listed separately as not yet modelled.
#include <cstdio>
#include <cstdint>
#include <cstring>
#include <string>
#include <vector>

#include "Vzilog_z80_native.h"
#include "verilated.h"

namespace {

uint8_t g_mem[0x10000];
int g_fail = 0;

struct Case {
  const char* name;
  std::vector<uint8_t> bytes;
  int expected;
};

int measure(const std::vector<uint8_t>& bytes) {
  std::memset(g_mem, 0x00, sizeof(g_mem));  // NOP padding after the instruction
  for (size_t i = 0; i < bytes.size(); i++) g_mem[i] = bytes[i];
  g_mem[0x1234] = 0x5A;  // data for (nn)/(HL) style accesses

  static Vzilog_z80_native dut;
  dut.rst_n = 0;
  dut.wait_n_i = 1;
  dut.int_n_i = 1;
  dut.nmi_n_i = 1;
  dut.busrq_n_i = 1;
  for (int i = 0; i < 4; i++) {
    dut.clk = 0; dut.eval();
    dut.clk = 1; dut.eval();
  }
  dut.rst_n = 1;

  int cycles = 0;
  int txns = 0;
  bool prev_active = false;
  for (int i = 0; i < 400; i++) {
    dut.clk = 0;
    dut.wait_n_i = 1;
    dut.eval();
    dut.d_in_i = !dut.rd_n_o && !dut.mreq_n_o ? g_mem[dut.a_o] : 0xA5;
    dut.eval();
    if (dut.wr_n_o == 0 && dut.d_oe_o)
      g_mem[(uint16_t)dut.a_o & 0xFFFF] = (uint8_t)dut.d_out_o;
    dut.clk = 1;
    dut.eval();
    cycles++;
    // Count bus cycles: one per rising edge of cycle_active_o.
    const bool active = dut.cycle_active_o;
    if (active && !prev_active) txns++;
    prev_active = active;
    if (dut.retire_o) {
      // Subtract this harness' constant handshake overhead: one IDLE cycle
      // plus one ready cycle per transaction, and three cycles of entry and
      // retire latency around the first instruction.
      return cycles - 3 - 2 * (txns - 1);
    }
  }
  return -1;
}

// One T-state as seen on the pins.
struct Pins {
  bool m1, mreq, iorq, rd, wr, rfsh, busack, active;
  uint16_t a;
  std::string str() const {
    std::string s;
    s += m1 ? 'M' : '-'; s += mreq ? 'q' : '-'; s += iorq ? 'i' : '-';
    s += rd ? 'r' : '-'; s += wr ? 'w' : '-'; s += rfsh ? 'f' : '-';
    return s;
  }
};

struct Board {
  VerilatedContext context;
  Vzilog_z80_native d{&context};
  std::vector<uint8_t> mem = std::vector<uint8_t>(65536, 0);
  std::vector<Pins> trace;  // T-states inside a bus cycle only
  uint8_t device = 0xFF;    // interrupt acknowledge byte
  bool wait = false;
  long t = 0;

  explicit Board(const std::vector<uint8_t>& code) {
    for (size_t i = 0; i < code.size(); i++) mem[i] = code[i];
    d.wait_n_i = d.int_n_i = d.nmi_n_i = d.busrq_n_i = 1;
    d.rst_n = 0;
    for (int i = 0; i < 4; i++) { d.clk = 0; d.eval(); d.clk = 1; d.eval(); }
    d.rst_n = 1;
  }
  Pins pins() const {
    return {!d.m1_n_o, !d.mreq_n_o, !d.iorq_n_o, !d.rd_n_o, !d.wr_n_o, !d.rfsh_n_o, !d.busack_n_o, (bool)d.cycle_active_o, d.a_o};
  }
  Pins step() {
    d.clk = 0;
    d.wait_n_i = !wait;
    d.eval();
    const Pins p = pins();
    d.d_in_i = 0xA5;
    if (p.mreq && p.rd) d.d_in_i = mem[p.a];
    if (p.iorq && p.rd) d.d_in_i = 0x42;
    if (p.iorq && p.m1) d.d_in_i = device;
    if (p.mreq && p.wr) mem[p.a] = d.d_out_o;
    d.eval();
    if (p.active) trace.push_back(p);
    d.clk = 1;
    d.eval();
    t++;
    return p;
  }
  bool to_halt(int cap = 3000) {
    for (int i = 0; i < cap && !d.halted_o; i++) step();
    return d.halted_o;
  }
  std::string shape(size_t from, size_t n) const {
    std::string s;
    for (size_t i = from; i < from + n && i < trace.size(); i++) s += (i > from ? " " : "") + trace[i].str();
    return s;
  }
};

void check(const char* what, const std::string& got, const std::string& want) {
  const bool ok = got == want;
  if (!ok) g_fail++;
  std::printf("%s  %-56s %s%s%s\n", ok ? "PASS" : "FAIL", what, got.c_str(), ok ? "" : "  want ", ok ? "" : want.c_str());
}
void check(const char* what, long got, long want) {
  char g[24], w[24];
  std::snprintf(g, sizeof g, "%04lx", got);
  std::snprintf(w, sizeof w, "%04lx", want);
  check(what, std::string(g), std::string(w));
}

void cycles() {
  {  // Cycle shapes. Pins: M1, MREQ (q), IORQ (i), RD, WR, RFSH (f).
    Board b({0x3E, 0x42, 0x32, 0x00, 0x90, 0xD3, 0x10, 0xDB, 0x10, 0x32, 0x01, 0x90, 0x76});
    check("the program reaches HALT", b.to_halt(), 1);
    check("a read is taken inside its strobes", b.mem[0x9000], 0x42);
    check("a port read is taken inside its strobes", b.mem[0x9001], 0x42);
    check("opcode fetch", b.shape(0, 4), "M----- Mq-r-- -----f -q---f");
    check("memory read", b.shape(4, 3), "------ -q-r-- -q-r--");
    check("memory write", b.shape(7 + 4 + 6, 3), "------ -q--w- -q--w-");
    check("port write", b.shape(20 + 4 + 3, 4), "------ --i-w- --i-w- --i-w-");
    check("port read", b.shape(31 + 4 + 3, 4), "------ --ir-- --ir-- --ir--");
  }
  {  // Refresh address: I on A15-A8, all of R on A7-A0. Zilog manual, "Memory
     // Refresh Register": R is on the low half and I on the upper half.
    Board b({0x3E, 0xBF, 0xED, 0x47, 0x3E, 0xFF, 0xED, 0x4F, 0x00, 0x00, 0x76});
    b.to_halt();
    std::vector<uint16_t> seen;
    int rd = 0;
    for (auto& p : b.trace) if (p.rfsh) { rd += p.rd; if (p.mreq) seen.push_back(p.a); }
    check("RD is high during refresh", rd, 0);
    check("one refresh for each opcode fetch", (long)seen.size(), 9);
    if (seen.size() == 9) {
      check("refresh address before LD I,A", seen[2], 0x0002);
      check("refresh address after LD I,A", seen[3], 0xBF03);
      check("refresh keeps bit 7 of R", seen[6], 0xBFFF);
      check("refresh address counts seven bits", seen[7], 0xBF80);
    }
  }
  {  // WAIT holds each kind of cycle for as long as it is low.
    struct { const char* what; int at; int len; } k[] = {
        {"WAIT holds an opcode fetch", 0, 4}, {"WAIT holds a memory read", 4, 3},
        {"WAIT holds a memory write", 17, 3}, {"WAIT holds a port write", 27, 4}};
    for (auto& c : k)
      for (int n : {1, 5, 40}) {
        Board b({0x3E, 0x42, 0x32, 0x00, 0x90, 0xD3, 0x10, 0x76});
        while ((int)b.trace.size() < c.at) b.step();
        const long t0 = (long)b.trace.size();
        // T1 passes; WAIT is low when T2 (or the automatic wait) ends.
        const int first = c.len == 4 && c.at ? 2 : 1;
        for (int i = 0; i < first;) { i += b.step().active; }
        b.wait = true;
        const std::string held = b.pins().str();
        for (int i = 0; i < n; i++) if (b.step().str() != held) { check("strobes held during WAIT", 0, 1); break; }
        b.wait = false;
        while (b.step().active) {}
        check(c.what, (long)b.trace.size() - t0, c.len + n);
        b.to_halt();
        check("  and the program is unchanged", b.mem[0x9000], 0x42);
      }
  }
  {  // EI, then an interrupt that is already pending.
    Board b({0x31, 0x00, 0x80, 0xED, 0x56, 0xAF, 0xFB, 0x3C, 0x3C, 0x76});
    b.mem[0x38] = 0x32; b.mem[0x39] = 0x01; b.mem[0x3A] = 0x90; b.mem[0x3B] = 0x76;
    b.d.int_n_i = 0;
    b.to_halt();
    check("EI: exactly one instruction runs before INT", b.mem[0x9001], 0x01);
    check("EI: return address", b.mem[0x7FFE] | b.mem[0x7FFF] << 8, 0x0008);
    size_t at = 0;
    for (size_t i = 0; i < b.trace.size() && !at; i++) if (b.trace[i].m1 && b.trace[i].iorq) at = i - 2;
    check("interrupt acknowledge", b.shape(at, 6), "M----- M----- M-i--- M-i--- -----f -q---f");
  }
  {  // The vector byte is taken while M1 and IORQ are low.
    Board b({0x31, 0x00, 0x80, 0x3E, 0x12, 0xED, 0x47, 0xED, 0x5E, 0xFB, 0x00, 0x00, 0x76});
    b.mem[0x1234] = 0x00; b.mem[0x1235] = 0x20; b.mem[0x2000] = 0x76;
    b.device = 0x34;
    b.d.int_n_i = 0;
    b.to_halt();
    check("mode 2 vector", b.d.pc_o, 0x2001);
  }
  {  // HALT keeps fetching and refreshing.
    Board b({0x76});
    b.to_halt();
    const size_t n = b.trace.size();
    for (int i = 0; i < 300; i++) b.step();
    int fetches = 0, refreshes = 0, other = 0;
    for (size_t i = n; i < b.trace.size(); i++) {
      const Pins& p = b.trace[i];
      fetches += p.m1 && p.rd;
      refreshes += p.rfsh && p.mreq;
      other += !p.rfsh && p.a != 0x0001;
    }
    check("HALT keeps running opcode fetches", fetches >= 45, 1);
    check("HALT keeps running refresh", refreshes >= 45, 1);
    check("HALT fetches stay at the held PC", other, 0);
    check("HALT pin", !b.d.halt_n_o, 1);
  }
  {  // BUSRQ is granted between cycles, for as long as it is held.
    Board b({0x3E, 0x42, 0x32, 0x00, 0x90, 0x76});
    b.d.busrq_n_i = 0;
    int granted = 0, strobes = 0;
    for (int i = 0; i < 50; i++) { const Pins p = b.step(); granted += p.busack; strobes += p.busack && (p.mreq || p.iorq || p.rd || p.wr); }
    check("BUSACK holds while BUSRQ is low", granted >= 45, 1);
    check("no strobes while the bus is granted", strobes, 0);
    b.d.busrq_n_i = 1;
    b.to_halt();
    check("the program continues after the grant", b.mem[0x9000], 0x42);
  }
}

}  // namespace

int main() {
  const std::vector<Case> cases = {
      {"NOP", {0x00}, 4},
      {"LD B,n", {0x06, 0x11}, 7},
      {"LD A,(HL)", {0x7E}, 7},
      {"LD (HL),A", {0x77}, 7},
      {"LD (HL),n", {0x36, 0x22}, 10},
      {"LD BC,nn", {0x01, 0x34, 0x12}, 10},
      {"LD A,(nn)", {0x3A, 0x34, 0x12}, 13},
      {"LD (nn),A", {0x32, 0x34, 0x12}, 13},
      {"POP BC", {0xC1}, 10},
      {"RET", {0xC9}, 10},
      {"JP nn", {0xC3, 0x00, 0x20}, 10},
      {"IN A,(n)", {0xDB, 0x10}, 11},
      {"OUT (n),A", {0xD3, 0x10}, 11},
      {"EX DE,HL", {0xEB}, 4},
      {"EXX", {0xD9}, 4},
      {"DI", {0xF3}, 4},
  };

  std::printf("%-14s %9s %9s  %s\n", "instruction", "measured", "expected", "result");
  for (const Case& c : cases) {
    const int got = measure(c.bytes);
    const bool ok = (got == c.expected);
    std::printf("%-14s %9d %9d  %s\n", c.name, got, c.expected, ok ? "PASS" : "FAIL");
    if (!ok) g_fail++;
  }

  std::printf("\n");
  cycles();

  std::printf("\nnative timing: %s\n", g_fail == 0 ? "ALL PASS" : "FAILURES");
  return g_fail == 0 ? 0 : 1;
}
