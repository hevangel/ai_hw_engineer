// The Version I processor and decoder boards of the user's netlist, with
// behavioural 1405 memory cards, clocked one phase (203 ns) at a time.
#pragma once
#include "ttl_sim.hpp"

class Board {
 public:
  TtlSim s;
  std::vector<uint8_t> mem = std::vector<uint8_t>(8192, 0);
  int size = 8192;
  uint64_t phases = 0;
  explicit Board(const std::string& netlist) : s(netlist) {
    auto f = [&](const char* n) { return s.find(n); };
    clk = f("D:SYS_CLK"); phi1 = f("PHI1"); phi2 = f("PHI2"); rd = f("MEM_READ"); wr = f("MEM_WRITE");
    in = f("MEM_INPUTS"); out = f("~MEM_OUTPUTS");
    s.drive(clk, 0);
    s.drive(f("~POR_IN"), 0); s.drive(f("RUN_SW"), 0); s.drive(f("EOR_REBOOT"), 0); s.drive(f("~EOR_REBOOT"), 1);
    s.drive(f("INC_P"), 1); s.drive(f("~RESET_P"), 1); s.drive(f("~MEM_WRITE_READY"), 1);
    for (int i = 0; i < 8; ++i) ain[i] = f(("AIN" + std::to_string(i)).c_str());
    for (int i = 0; i < 13; ++i) p[i] = f(((i < 6 ? "A" : "P") + std::to_string(i)).c_str());
    const char* names = "BCDEHL";
    for (int r = 0; r < 6; ++r) for (int i = 0; i < 8; ++i) reg[r][i] = f((std::string("R") + names[r] + std::to_string(i)).c_str());
    for (int i = 0; i < 8; ++i) aout[i] = f(("AOUT" + std::to_string(i)).c_str());
    s.power_on();
    for (int i = 0; i < 160; ++i) phase();
    s.drive(f("~POR_IN"), 1);
    // Leave the clock at the start of step 0, phase T0.
    while (!(step() == 0 && t() == 0)) phase();
    // Which word the registers hold first is arbitrary at power-on; the
    // position counter Z101/Z87 defines its address from here on.
    pos = (word_counter() * 8 - 1) & 511;
  }
  // One PHASE_CLK period = two crystal periods; about 20 gate delays.
  void phase() {
    for (int h = 0; h < 4; ++h) {
      s.drive(clk, h & 1);
      for (int k = 0; k < 5; ++k) { s.step(); memory(); }
    }
    ++phases;
  }
  int step() { return s.get("D:C0") | s.get("D:C1") << 1 | s.get("D:C2") << 2 | s.get("D:C3") << 3; }
  int t() { return s.get("D:T0") ? 0 : s.get("D:T1") ? 1 : s.get("D:T2") ? 2 : 3; }
  int pc() { int v = 0; for (int i = 0; i < 13; ++i) v |= s.get(p[i]) << i; return v; }
  int r(int k) { int v = 0; for (int i = 0; i < 8; ++i) v |= (k ? s.get(reg[k - 1][i]) : !s.get(aout[i])) << i; return v; }
  bool running() { return s.get("~HALT_LIGHT"); }
  int flags() { return s.get("/ALU/CARRY_FLAG") | s.get("/Flags/ZERO_FLAG") << 1 | s.get("/Flags/SIGN_FLAG") << 2 | s.get("/Flags/PARITY_FLAG") << 3; }
  int stack(int k) {
    return s.ram("P.Z98")[k] | s.ram("P.Z97")[k] << 4 | s.ram("P.Z96")[k] << 8 | (s.ram("P.Z95")[k] & 1) << 12;
  }
  int word_counter() {
    const char* n[] = {"Net-(Z101-Pad3)", "Net-(Z101-Pad2)", "Net-(Z101-Pad6)", "Net-(Z101-Pad7)", "Net-(Z115-Pad10)", "Net-(Z115-Pad12)"};
    int v = 0;
    for (int i = 0; i < 6; ++i) v |= s.get(n[i]) << i;
    return v;
  }
  void set_input(int v) { for (int i = 0; i < 8; ++i) s.drive(ain[i], v >> i & 1); }
  void run_switch() {
    int n = s.find("RUN_SW");
    s.drive(n, 1); for (int i = 0; i < 40; ++i) phase();
    s.drive(n, 0);
  }

 private:
  int clk, phi1, phi2, rd, wr, in, out, ain[8], p[13], reg[6][8], aout[8];
  int pos = -1;          // bit now at the 1405 outputs, 0..511
  bool c1 = false, c2 = false;
  // 1405 dynamic shift registers (Intel 1405A data sheet, June 1971): phi1 is
  // the output clock, phi2 the input clock. In steps 0-7 the processor drives
  // phi1 in T1, moving the next bit to the output, and phi2 in T3, taking in
  // the bit for that cell. All cards share the clocks.
  void memory() {
    bool n1 = s.get(phi1), n2 = s.get(phi2);
    if (n1 && !c1) pos = (pos + 1) & 511;
    int a = (pc() & ~63) | (pos >> 3 & 63), b = pos & 7;
    if (!n2 && c2 && s.get(wr) && a < size) mem[a] = uint8_t((mem[a] & ~(1 << b)) | s.get(in) << b);
    s.pull(out, s.get(rd) && pos >= 0 && a < size && (mem[a] >> b & 1));
    c1 = n1; c2 = n2;
  }
};
