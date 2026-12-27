// KE11-A unit test: random and corner-case operations on the stepping
// unit and on the one-step reference model; after each operation AC, MQ,
// SR (with SC) and SC must agree. Usage: Vke11_tb [N] [SEED]
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>

#include "Vke11_tb.h"
#include "verilated.h"

static Vke11_tb *t;
static unsigned long long cycles;

static void clk() {
  t->clk_i = 1; t->eval();
  t->clk_i = 0; t->eval();
  cycles++;
}

// One bus write; then the processor would be held until hold_o drops.
static unsigned wr(unsigned reg, unsigned data, bool byte) {
  t->addr_i = 0177300 | reg;
  t->wdata_i = data & 0177777;
  t->byte_i = byte;
  t->we_i = 1;
  clk();
  t->we_i = 0;
  unsigned n = 0;
  while (t->hold_o) { clk(); n++; if (n > 1000) { std::printf("hold stuck\n"); std::exit(1); } }
  return n;
}

static unsigned rd(bool dut, unsigned reg) {
  t->addr_i = 0177300 | reg;
  t->eval();
  return dut ? t->rdata_o : t->ref_rdata_o;
}

int main(int argc, char **argv) {
  unsigned long n = argc > 1 ? std::strtoul(argv[1], nullptr, 0) : 2000000;
  unsigned seed = argc > 2 ? std::strtoul(argv[2], nullptr, 0) : 1;
  t = new Vke11_tb;
  t->rst_n_i = 0; clk(); t->rst_n_i = 1; clk();
  std::mt19937 rng(seed);
  static const unsigned corner[] = {0, 1, 2, 0177777, 0177776, 0100000, 0100001, 077777, 077776,
                                    040000, 0140000, 0177400, 0377, 0200, 0177600};
  auto pick = [&]() -> unsigned {
    unsigned r = rng() % 8;
    if (r < 3) return corner[rng() % (sizeof corner / sizeof corner[0])];
    if (r == 3) return rng() & 0377;          // small
    return rng() & 0177777;
  };
  static const unsigned ops[] = {000, 006, 012, 014, 016};
  static const char *names[] = {"DIV", "MUL", "NOR", "LSH", "ASH"};
  unsigned long long steps[5] = {0}, maxs[5] = {0}, count[5] = {0};
  for (unsigned long i = 0; i < n; i++) {
    unsigned ac = pick(), mq = pick();
    if (rng() % 4 == 0) ac = (mq & 0100000) ? 0177777 : 0;   // a 16-bit dividend
    wr(004, mq, false);
    wr(002, ac, false);
    if (rng() % 8 == 0) wr(010, rng(), false);               // load SR and SC
    unsigned k = rng() % 5, op = ops[k];
    bool byte = (k != 2) && (rng() % 8 == 0);
    unsigned d = pick();
    if (k >= 3 && rng() % 2) d = rng() % 64;                  // every shift count
    unsigned s = wr(op, d, byte);
    steps[k] += s; count[k]++;
    if (s > maxs[k]) maxs[k] = s;
    for (unsigned reg : {002u, 004u, 010u, 012u}) {
      unsigned a = rd(true, reg), b = rd(false, reg);
      if (a != b) {
        std::printf("MISMATCH %s ac=%06o mq=%06o data=%06o byte=%d: reg %02o dut %06o ref %06o\n",
                    names[k], ac, mq, d, byte, reg, a, b);
        return 1;
      }
    }
  }
  for (int k = 0; k < 5; k++)
    std::printf("%s: %llu operations, %.1f steps average, %llu at most\n", names[k], count[k],
                count[k] ? (double)steps[k] / count[k] : 0.0, maxs[k]);
  std::printf("PASS KE11-A: %lu operations identical to the reference\n", n);
  delete t;
  return 0;
}
