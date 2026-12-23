// Directed interrupt and HALT tests for the Z80 core.
//
// Each case runs with an always-ready bus and with 1 and 3 stalled clocks per
// transfer, because acceptance is decided at the boundary where the next fetch
// would start and must not depend on when that fetch completes.
#include "bench.h"

namespace {

uint8_t g_mem[0x10000];
uint8_t g_iack = 0x00;     // byte the device puts on the bus in the ack cycle
uint8_t g_port = 0xFF;
int g_failures = 0;

struct Dut {
  Vzilog_z80 d;
  int cycles = 0;

  void reset() {
    d.ce_i = 1;
    d.rst_n = 0;
    d.bus_ready_i = 1;
    d.int_i = 0;
    d.nmi_i = 0;
    d.bus_rdata_i = 0;
    for (int i = 0; i < 4; i++) {
      d.clk = 0; d.eval();
      d.clk = 1; d.eval();
    }
    d.rst_n = 1;
void run(int w) {
  {  // NMI: vector, IFFs, return address, R and RETN.
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xFB, 0x00, 0x00, 0x00, 0x00, 0x00, 0x76});
    b.put(0x66, {0xED, 0x5F, 0xED, 0x45});  // LD A,R; RETN
    while (b.retired < 4) b.step();
    b.d.nmi_i = 1; b.run(1); b.d.nmi_i = 0;
    for (int i = 0; i < 200 && b.d.pc_o != 0x66; i++) b.step();
    check(w, "NMI enters at 0066", b.d.pc_o, 0x0066);
    check(w, "NMI clears IFF1", b.d.iff1_o, 0);
    check(w, "NMI counts one refresh for its ignored fetch", b.d.r_o, b.count('f'));
    const uint16_t back = b.word(0x7FFE);
    for (int i = 0; i < 400 && !b.d.iff1_o; i++) b.step();
    check(w, "RETN restores IFF1", b.d.iff1_o, 1);
    check(w, "RETN returns to the interrupted PC", b.d.pc_o, back);
    check(w, "LD A,R in the handler copies IFF2 to P/V", b.f() >> 2 & 1, 1);
    check(w, "stack is balanced", b.d.sp_o, 0x8000);
  }
  {  // A nested NMI keeps IFF2 (Young, section 5.3).
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xFB, 0x00, 0x00});
    b.put(0x66, {0x00, 0x00, 0x00, 0xED, 0x57, 0x76});  // LD A,I; HALT
    while (b.retired < 4) b.step();
    b.d.nmi_i = 1; b.run(1); b.d.nmi_i = 0;
    for (int i = 0; i < 200 && b.d.pc_o != 0x67; i++) b.step();
    b.d.nmi_i = 1; b.run(1); b.d.nmi_i = 0;
    b.to_halt();
    check(w, "two NMIs were taken", b.d.sp_o, 0x7FFC);
    check(w, "a nested NMI keeps IFF2", b.f() >> 2 & 1, 1);
  }
  {  // NMI wins over INT.
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xED, 0x56, 0xFB, 0x00, 0x00, 0x76});
    b.put(0x38, {0x3E, 0x38, 0x76});
    b.put(0x66, {0x3E, 0x66, 0x76});
    while (b.retired < 3) b.step();
    b.d.nmi_i = 1; b.d.int_i = 1;
    b.to_halt();
    check(w, "NMI is taken before INT", b.a(), 0x66);
  }
  {  // INT, mode 1, already pending when EI runs: exactly one instruction first.
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xED, 0x56, 0xAF, 0xFB, 0x3C, 0x3C, 0x76});
    b.put(0x38, {0x76});
    b.d.int_i = 1;
    b.to_halt();
    check(w, "EI: exactly one instruction runs before INT", b.a(), 0x01);
    check(w, "EI: return address follows that instruction", b.word(0x7FFE), 0x0008);
    check(w, "mode 1 enters at 0038", b.d.pc_o, 0x0039);
    check(w, "INT clears IFF1", b.d.iff1_o, 0);
    check(w, "INT runs one acknowledge cycle", b.count('a'), 1);
    check(w, "acknowledge counts one refresh", b.d.r_o, b.count('f') + b.count('a'));
  }
  {  // EI EI EI: each defers again.
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xED, 0x56, 0xAF, 0xFB, 0xFB, 0xFB, 0x3C, 0x3C, 0x76});
    b.put(0x38, {0x76});
    b.d.int_i = 1;
    b.to_halt();
    check(w, "EI EI EI: INT waits for the instruction after the last", b.word(0x7FFE), 0x000A);
  }
  {  // DD prefixes hold off INT until the instruction is complete.
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xED, 0x56, 0xFB, 0xDD, 0xDD, 0x21, 0x34, 0x12, 0x76});
    b.put(0x38, {0x76});
    b.d.int_i = 1;
    b.to_halt();
    check(w, "no INT between a prefix and its instruction", b.word(0x7FFE), 0x000B);
    check(w, "the prefixed instruction completed", b.d.ix_o, 0x1234);
  }
  {  // Mode 2, all eight bits of the vector byte are used (Young, section 5.2).
    Bench b(w, 0, {0x31, 0x00, 0x80, 0x3E, 0x12, 0xED, 0x47, 0xED, 0x5E, 0xFB, 0x00, 0x00, 0x76});
    b.put(0x1235, {0x00, 0x20});
    b.put(0x2000, {0x76});
    b.device = 0x35;
    b.d.int_i = 1;
    b.to_halt();
    check(w, "mode 2 reads its vector from I and the device byte", b.d.pc_o, 0x2001);
    check(w, "mode 2 return address", b.word(0x7FFE), 0x000B);
  }
  // Mode 0: the device supplies the instruction.
  const std::vector<uint8_t> im0 = {0x31, 0x00, 0x80, 0xAF, 0xFB, 0x00, 0x21, 0x55, 0x66, 0x76};
  {
    Bench b(w, 0, im0);
    b.device = 0xE7;  // RST 20
    b.put(0x20, {0x76});
    b.d.int_i = 1;
    b.to_halt();
    check(w, "mode 0, RST 20: entry", b.d.pc_o, 0x0021);
    check(w, "mode 0, RST 20: return address", b.word(0x7FFE), 0x0006);
  }
  {
    Bench b(w, 0, im0);
    b.device = 0x3C;  // INC A
    b.d.int_i = 1;
    b.to_halt();
    check(w, "mode 0, INC A: executed once", b.a(), 0x01);
    check(w, "mode 0, INC A: nothing pushed", b.d.sp_o, 0x8000);
    check(w, "mode 0, INC A: the program continues", b.reg(6) << 8 | b.reg(7), 0x6655);
    check(w, "mode 0, INC A: PC", b.d.pc_o, 0x000A);
  }
  {
    Bench b(w, 0, im0);
    b.device = 0x3E;  // LD A,n: n is a memory read at the held PC
    b.d.int_i = 1;
    b.to_halt();
    check(w, "mode 0, LD A,n: operand read at the held PC", b.a(), 0x21);
    check(w, "mode 0, LD A,n: PC is not advanced", b.reg(6) << 8 | b.reg(7), 0x6655);
  }
  {
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xFB, 0x00, 0x33, 0x33, 0x76});
    b.device = 0xCD;  // CALL nn
    b.put(0x3333, {0x76});
    b.d.int_i = 1;
    b.to_halt();
    check(w, "mode 0, CALL nn: entry", b.d.pc_o, 0x3334);
    check(w, "mode 0, CALL nn: return address is the held PC", b.word(0x7FFE), 0x0005);
  }
  {  // HALT repeats the fetch after it and keeps refresh running.
    Bench b(w, 0, {0x31, 0x00, 0x80, 0xED, 0x56, 0xFB, 0x76, 0x3C});
    b.put(0x38, {0x76});
    b.to_halt();
    const size_t n = b.log.size();
    const int r = b.d.r_o;
    b.run(40 * (w + 1));
    int bad = 0;
    for (size_t i = n; i < b.log.size(); i++) bad += b.log[i].kind != 'f' || b.log[i].addr != 0x0007;
    check(w, "HALT: one fetch per bus slot", (long)(b.log.size() - n), 40);
    check(w, "HALT: every fetch is at the held PC", bad, 0);
    check(w, "HALT: R counts them", b.d.r_o - r, 40);
    check(w, "HALT: PC is frozen", b.d.pc_o, 0x0007);
    b.d.int_i = 1;
    for (int i = 0; i < 200 && b.d.halt_o; i++) b.step();
    b.to_halt();
    check(w, "HALT: INT returns after the HALT", b.word(0x7FFE), 0x0007);
  }
  {  // NMI is an edge. A line that stays high ends HALT once.
    Bench b(w, 0, {0x31, 0x00, 0x80, 0x76, 0x3C, 0x3C, 0x76});
    b.put(0x66, {0x76, 0x3C, 0x3C, 0x3C});
    b.to_halt();
    b.d.nmi_i = 1;
    for (int i = 0; i < 200 && b.d.halt_o; i++) b.step();
    b.run(200 * (w + 1));
    check(w, "HALT in the handler holds while NMI stays high", b.d.pc_o, 0x0067);
    check(w, "nothing after that HALT ran", b.a(), 0x00);
    check(w, "one NMI was taken", b.d.sp_o, 0x7FFE);
    b.d.nmi_i = 0; b.run(2);
    b.d.nmi_i = 1; b.run(1); b.d.nmi_i = 0;
    b.run(100 * (w + 1));
    check(w, "a one-clock NMI pulse ends HALT", b.d.sp_o, 0x7FFC);
    check(w, "requests held until accepted", b.unstable, 0);
  }
}

}  // namespace

int main() {
  for (int w : {0, 1, 3}) run(w);
  std::printf("%s: interrupt and HALT tests, %d failures\n", g_failures ? "FAIL" : "PASS", g_failures);
  return g_failures != 0;
}
