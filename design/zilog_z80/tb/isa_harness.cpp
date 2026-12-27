// Directed instruction checks that the pinned emulator cannot give, because it
// leaves the behaviour out: undocumented flags, MEMPTR, the Q latch, the port
// address of OUTI, and the write order of EX (SP),HL.
//
// Expected values come from the SingleStepTests/z80 corpus and from Young, "The
// Undocumented Z80 Documented". scripts/run_corpus.sh runs the whole corpus.
#include "bench.h"

namespace {

// Loads A and F through the stack: LD SP,0F00; POP AF; LD SP,8000.
std::vector<uint8_t> with_af(uint8_t a, uint8_t f, std::vector<uint8_t> code) {
  std::vector<uint8_t> p = {0x18, 0x02, f, a, 0x31, 0x02, 0x00, 0xF1, 0x31, 0x00, 0x80};
  p.insert(p.end(), code.begin(), code.end());
  p.push_back(0x76);
  return p;
}

long flags(int w, uint8_t a, uint8_t f, const std::vector<uint8_t>& code, uint8_t port = 0xFF) {
  Bench b(w, 0, with_af(a, f, code));
  b.port = port;
  b.mem[0x9000] = 0x01;
  return b.to_halt() ? b.f() : -1;
}

void run(int w) {
  // LDI and LDD: F5 and F3 are bits 1 and 3 of A + the byte moved.
  check(w, "LDI: F5 and F3 from A + byte", flags(w, 0x0D, 0x00, {0x21, 0x00, 0x90, 0x11, 0x00, 0xA0, 0x01, 0x02, 0x00, 0xED, 0xA0}), 0x2C);
  check(w, "LDD: F5 and F3 from A + byte", flags(w, 0x04, 0x00, {0x21, 0x00, 0x90, 0x11, 0x00, 0xA0, 0x01, 0x01, 0x00, 0xED, 0xA8}), 0x00);

  // F5 and F3 follow the value.
  check(w, "LD A,I: F5 and F3 from I", flags(w, 0x28, 0x00, {0xED, 0x47, 0xED, 0x57}), 0x28);
  check(w, "LD A,R: F5 and F3 from R", flags(w, 0x26, 0x00, {0xED, 0x4F, 0xED, 0x5F}), 0x28);
  check(w, "IN B,(C): F5 and F3 from the byte", flags(w, 0x00, 0x00, {0xED, 0x40}, 0x28), 0x2C);
  check(w, "IN F,(C): F5 and F3 from the byte", flags(w, 0x00, 0x00, {0xED, 0x70}, 0x28), 0x2C);

  // Block I/O: N is bit 7 of the byte, H and C the carry of the sum, P/V the
  // parity of (sum & 7) xor B. INI: FF + 35 = 134, 4 xor 4 = 0. OUTI: 01 + L (01)
  // = 02, 2 xor 4 = 6. Both are even.
  check(w, "INI: flags", flags(w, 0x00, 0x00, {0x21, 0x00, 0xA0, 0x01, 0x34, 0x05, 0xED, 0xA2}, 0xFF), 0x17);
  check(w, "OUTI: flags", flags(w, 0x00, 0x00, {0x21, 0x00, 0x90, 0x01, 0x34, 0x05, 0xED, 0xA3}), 0x04);
  {
    Bench b(w, 0, {0x21, 0x00, 0x90, 0x01, 0x34, 0x05, 0xED, 0xA3, 0x76});
    b.to_halt();
    long port = -1;
    for (auto& t : b.log) if (t.kind == 'o') port = t.addr;
    check(w, "OUTI: B is decremented before the port address", port, 0x0434);
  }
  {
    Bench b(w, 0, {0x31, 0x00, 0x80, 0x21, 0x34, 0x12, 0xE3, 0x76});
    b.put(0x8000, {0x78, 0x56});
    b.to_halt();
    std::vector<Transfer> wr;
    for (auto& t : b.log) if (t.kind == 'w') wr.push_back(t);
    check(w, "EX (SP),HL: two writes", (long)wr.size(), 2);
    if (wr.size() == 2) {
      check(w, "EX (SP),HL: H goes first, to SP + 1", wr[0].addr, 0x8001);
      check(w, "EX (SP),HL: then L, to SP", wr[1].addr, 0x8000);
    }
    check(w, "EX (SP),HL: memory", b.word(0x8000), 0x1234);
    check(w, "EX (SP),HL: HL", b.reg(6) << 8 | b.reg(7), 0x5678);
  }

  // MEMPTR, seen through BIT 0,(HL): F5 and F3 are its bits 13 and 11.
  const std::vector<uint8_t> bit = {0x21, 0x00, 0x90, 0xCB, 0x46};  // LD HL,9000; BIT 0,(HL)
  auto wz = [&](std::vector<uint8_t> code) { code.insert(code.end(), bit.begin(), bit.end()); return flags(w, 0x28, 0x00, code) & 0x28; };
  check(w, "MEMPTR: LD A,(27FF) leaves 2800", wz({0x3A, 0xFF, 0x27}), 0x28);
  check(w, "MEMPTR: LD (0FFF),A leaves A in the high byte", wz({0x32, 0xFF, 0x0F}), 0x28);
  check(w, "MEMPTR: LD HL,(0FFF) leaves 1000", wz({0x2A, 0xFF, 0x0F}), 0x00);
  check(w, "MEMPTR: ADD HL,BC leaves HL + 1", wz({0x21, 0xFF, 0x1F, 0x09}), 0x20);
  check(w, "MEMPTR: JP cc not taken still loads it", wz({0xB7, 0xCA, 0x00, 0x08}), 0x08);

  // Q latch: SCF and CCF take F5 and F3 from A, or from A | F when the
  // instruction before them left F alone.
  check(w, "SCF after an instruction that writes F", flags(w, 0x00, 0x28, {0xB7, 0x37}), 0x45);
  check(w, "SCF after an instruction that does not", flags(w, 0x00, 0x28, {0x00, 0x37}), 0x29);
  check(w, "CCF after an instruction that writes F", flags(w, 0x00, 0x28, {0xB7, 0x3F}), 0x45);
  check(w, "CCF after an instruction that does not", flags(w, 0x00, 0x28, {0x00, 0x3F}), 0x29);
  check(w, "SCF behind a DD prefix", flags(w, 0x20, 0x00, {0xB7, 0x3E, 0x00, 0xDD, 0x37}), 0x21);
}

}  // namespace

int main() {
  for (int w : {0, 2}) run(w);
  std::printf("%s: directed instruction tests, %d failures\n", g_failures ? "FAIL" : "PASS", g_failures);
  return g_failures != 0;
}
