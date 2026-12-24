// Run the RTL processor beside the original board netlist, phase by phase.
//
//   lockstep <flat netlist> <programs> <seed>
//
// Every program is random: legal code, undefined codes, or raw bytes, with
// random INPUT data, STOP and RUN. Compared in every phase except those in
// which the TTL has moved on the leading edge of a strobe and the RTL moves on
// the trailing edge (steps 8, 9 and the first two phases of step 0): all
// registers, address, flags, stack pointer, instruction register, memory
// position and control lines. Memory and stack are compared after each program.
#include <verilated.h>
#include <random>
#include "Vprocessor_dut.h"
#include "Vprocessor_dut___024root.h"
#include "board.hpp"

using Dut = Vprocessor_dut;
static uint64_t words, instructions;
static int covered[256];

struct Pair {
  Board b;
  VerilatedContext ctx;
  Dut d{&ctx};
  explicit Pair(const char* f) : b(f) {
    d.rst_n = 0; d.clk = 0;
    for (int i = 0; i < 4; ++i) tick();
    d.rst_n = 1; d.eval();
  }
  void tick() { d.clk = 1; d.eval(); d.clk = 0; d.eval(); }
};

int main(int argc, char** argv) {
  if (argc < 4) return 2;
  Pair p(argv[1]);
  Board& b = p.b; Dut& d = p.d; auto& s = b.s;
  auto* r = d.rootp;
  CData* bank[4] = {&r->processor_dut__DOT__u_memory__DOT__g_card__BRA__0__KET____DOT__g_fitted__DOT__u_card__DOT__cells[0],
                    &r->processor_dut__DOT__u_memory__DOT__g_card__BRA__1__KET____DOT__g_fitted__DOT__u_card__DOT__cells[0],
                    &r->processor_dut__DOT__u_memory__DOT__g_card__BRA__2__KET____DOT__g_fitted__DOT__u_card__DOT__cells[0],
                    &r->processor_dut__DOT__u_memory__DOT__g_card__BRA__3__KET____DOT__g_fitted__DOT__u_card__DOT__cells[0]};
  auto put = [&](int a, int v) {
    b.mem[a] = uint8_t(v);
    for (int i = 0; i < 8; ++i) bank[a >> 11][(a & 2047) << 3 | i] = v >> i & 1;
  };
  auto peek = [&](int a) { int v = 0; for (int i = 0; i < 8; ++i) v |= bank[a >> 11][(a & 2047) << 3 | i] << i; return v; };
  std::mt19937 rng(unsigned(std::atoi(argv[3])));
  auto rnd = [&](int n) { return int(rng() % unsigned(n)); };

  int n_ws = s.find("WORD_SELECT"), n_f = s.find("/IRegister/FETCH"), n_rw = s.find("MEM_RW"), n_inh = s.find("INH_MEMORY"),
      n_rd = s.find("MEM_READ"), n_wr = s.find("MEM_WRITE"), n_out = s.find("~MEM_OUTPUTS"), n_e1 = s.find("~ENABLE_1"), n_e2 = s.find("~ENABLE_2"),
      n_io = s.find("IO_READ"), n_run = s.find("RUN_SW"), n_halt = s.find("~HALT"), n_rst = s.find("~RESET_P");
  int ir[8], sp[4];
  for (int i = 0; i < 8; ++i) ir[i] = s.find(std::string(i && i < 5 ? "I" : "IR") + char('0' + i));
  for (int i = 0; i < 4; ++i) sp[i] = s.find("SP" + std::to_string(i));
  // The first power-on differences (arbitrary TTL state) end with a program
  // that sets every register, and with the position counters aligned.
  auto sync = [&] { return b.step() == d.step && b.t() == d.phase; };
  while (!sync()) b.phase();
  // Position: rotate the netlist until both memories show the same word.
  long guard = 0;
  while (b.word_counter() != d.mem_word) { for (int i = 0; i < 40; ++i) b.phase(); if (++guard > 200) { fprintf(stderr, "no common position\n"); return 1; } }
  int sp_off = -1;

  long fails = 0;
  bool regs_known = false;
  auto check = [&](const char* what, int net, int rtl, long prog, long ph) {
    if (net == rtl) return;
    if (fails++ < 12) fprintf(stderr, "program %ld phase %ld (step %d T%d) %s: netlist %o RTL %o, P %o ir %03o\n", prog, ph, d.step, d.phase, what, net, rtl, d.address, d.ir);
  };
  auto both = [&](long prog, long ph) {
    b.phase(); p.tick();
    if (d.step == 9 && d.phase == 3) ++words;
    if (d.instruction_end) ++instructions;
    if (d.fetching && d.step == 9 && d.phase == 0) covered[d.ir]++;
    if (d.step >= 8 || (d.step == 0 && d.phase < 2)) return;
    check("P", b.pc(), d.address, prog, ph);
    check("word select", s.get(n_ws), d.word_select, prog, ph);
    check("fetch", s.get(n_f), d.fetching, prog, ph);
    check("mem rw", s.get(n_rw), d.executing, prog, ph);
    check("memory clocks", !s.get(n_inh), d.mem_clocks, prog, ph);
    check("position", b.word_counter(), d.mem_word, prog, ph);
    check("running", b.running(), d.running, prog, ph);
    check("mem read", s.get(n_rd), d.mem_read, prog, ph);
    check("mem write", s.get(n_wr), d.mem_write, prog, ph);
    if (d.phase == 3) {   // when memory takes its input
      int v = 0; for (int i = 0; i < 8; ++i) v |= s.get(ir[i]) << i;
      check("ir", v, d.ir, prog, ph);
      check("strobe", !s.get(n_e1) || !s.get(n_e2), d.ex_strobe, prog, ph);
      if (d.ex_strobe) check("command", !s.get(n_e2) << 4 | (v >> 1 & 15), d.ex_code, prog, ph);
      check("input strobe", !s.get(n_io), d.input_strobe, prog, ph);
      if (regs_known) {
        check("bus", !s.get(n_out), d.bus_data, prog, ph);
        const int rtl[7] = {d.a_out, d.reg_b, d.reg_c, d.reg_d, d.reg_e, d.reg_h, d.reg_l};
        const char* name[7] = {"A", "B", "C", "D", "E", "H", "L"};
        for (int k = 0; k < 7; ++k) check(name[k], b.r(k), rtl[k], prog, ph);
        check("flags", b.flags(), d.flags, prog, ph);
        int q = 0; for (int i = 0; i < 4; ++i) q |= s.get(sp[i]) << i;
        if (sp_off < 0) sp_off = (q - d.sp) & 15;
        check("stack pointer", (q - sp_off) & 15, d.sp, prog, ph);
      }
    }
  };

  long programs = std::atol(argv[2]);
  for (long prog = -1; prog < programs && !fails; ++prog) {
    // Load only while halted, between words.
    for (int i = 0; i < 40 || !(d.step == 1 && d.phase == 1); ++i) both(prog, -1);
    int kind = prog < 0 ? 3 : rnd(4);
    for (int a = 0; a < 8192; ++a) {
      int v = rnd(256);
      if (kind < 3 && rnd(3)) {
        switch (rnd(kind == 0 ? 6 : 9)) {
          case 0: v = 0300 | rnd(64); break;
          case 1: v = 0200 | rnd(64); break;
          case 2: v = rnd(8) << 3 | 4; break;
          case 3: v = rnd(8) << 3 | 6; break;
          case 4: v = rnd(2) ? 0002 : 0012; break;
          case 5: v = 0101 | rnd(32) << 1; break;
          case 6: v = 0100 | rnd(32) << 1; break;
          case 7: v = rnd(8) << 3 | 3 | rnd(2) << 2; break;
          default: v = rnd(64); break;
        }
        if (v == 0377 || v < 2) v = 0300;
      }
      put(a, v);
    }
    if (prog < 0) {   // define A-L, the flags and all sixteen stack words
      int a = 0;
      for (int k = 0; k < 7; ++k) { put(a++, k << 3 | 6); put(a++, 0x35 + 0x1b * k); }
      put(a++, 0201); put(a++, 0032);
      for (int k = 0; k < 16; ++k) { put(a, 0106); put(a + 1, (a + 3) & 255); put(a + 2, (a + 3) >> 8); a += 3; }
      put(a, 0);
    }
    b.set_input(rnd(256));
    int in = 0; for (int i = 0; i < 8; ++i) in |= !s.get("AIN" + std::to_string(i)) << i;   // the interface input bus is active low
    d.a_in = in;
    // RESTART's P clear, on some programs.
    if (prog < 0 || rnd(3) == 0) {
      s.drive(n_rst, 0); d.reset_p = 1; both(prog, -2); s.drive(n_rst, 1); d.reset_p = 0;
    }
    // Press and release RUN in the middle of a word, away from the edges.
    while (!(d.step == 2 && d.phase == 0)) both(prog, -3);
    s.drive(n_run, 1); d.run_sw = 1; for (int i = 0; i < 40; ++i) both(prog, -4);
    s.drive(n_run, 0); d.run_sw = 0; both(prog, -5);
    long len = prog < 0 ? 200000 : 40L * (400 + rnd(3000));
    for (long i = 0; i < len && !fails; ++i) both(prog, i);
    if (prog < 0) {
      if (d.running) { fprintf(stderr, "set-up program did not halt\n"); return 1; }
      regs_known = true;
      continue;
    }
    // STOP at a random word, between strobes.
    for (int i = rnd(400) * 1; i > 0 || !(d.step >= 1 && d.step < 7); --i) both(prog, -6);
    s.drive(n_halt, 0); d.stop = 1; for (int i = 0; i < 40 * 200; ++i) both(prog, -7);
    s.drive(n_halt, -1); d.stop = 0;
    for (int a = 0; a < 8192; ++a) check("memory", b.mem[a], peek(a), prog, a);
    for (int k = 0; k < 16; ++k) check("stack", b.stack((k + sp_off) & 15), r->processor_dut__DOT__u_processor__DOT__u_address__DOT__stack[k], prog, k);
  }
  int codes = 0; for (int c : covered) codes += c > 0;
  printf("lockstep seed %s: %s, %ld programs, %llu words, %llu instructions, %d of 256 codes fetched, %ld mismatches\n", argv[3],
         fails ? "FAIL" : "PASS", programs, (unsigned long long)words, (unsigned long long)instructions, codes, fails);
  return fails != 0;
}
