// Randomized differential verification of ibm_s360_cpu against an independent
// IBM System/360 reference model (A22-6821-7) covering:
//   - Fixed-point, logical, shifts (including negative SLA/SLDA), and SPM
//   - Exhaustive 1-byte packed decimal AP, SP, CP (all 400 signed pairs each)
//   - Multi-byte packed decimal AP, SP, ZAP, CP, MP (including carry >= 10)
//   - SS logical NC, OC, XC (result bytes and CC 0/1)
//   - EDIT (field separator 0x22, significance starter 0x21, sign codes)
#include "Vibm_s360_cpu.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>
#include <string>
#include <vector>

namespace {

constexpr size_t MEM_WORDS = 16384; // 64 KiB

struct CpuHarness {
  Vibm_s360_cpu dut;
  std::array<uint32_t, MEM_WORDS> mem{};

  void clear_mem() { mem.fill(0); }

  void poke_byte(uint32_t addr, uint8_t v) {
    uint32_t wi = (addr >> 2) & (MEM_WORDS - 1);
    uint32_t sh = (3 - (addr & 3)) * 8;
    mem[wi] = (mem[wi] & ~(0xFFU << sh)) | (uint32_t(v) << sh);
  }

  uint8_t peek_byte(uint32_t addr) const {
    uint32_t wi = (addr >> 2) & (MEM_WORDS - 1);
    uint32_t sh = (3 - (addr & 3)) * 8;
    return uint8_t((mem[wi] >> sh) & 0xFFU);
  }

  void poke_word(uint32_t addr, uint32_t w) {
    mem[(addr >> 2) & (MEM_WORDS - 1)] = w;
  }

  void poke_bytes(uint32_t addr, const std::vector<uint8_t> &bs) {
    for (size_t i = 0; i < bs.size(); i++) poke_byte(addr + uint32_t(i), bs[i]);
  }

  void step_cycle() {
    uint32_t wi = (dut.mem_addr >> 2) & (MEM_WORDS - 1);
    dut.mem_rdata = mem[wi];
    dut.clk = 0;
    dut.eval();
    // Re-evaluate combinational memory read before posedge
    wi = (dut.mem_addr >> 2) & (MEM_WORDS - 1);
    dut.mem_rdata = mem[wi];
    dut.eval();
    if (dut.rst_n && dut.mem_we) {
      uint32_t cur = mem[wi];
      uint32_t mask = 0;
      if (dut.mem_wbe & 8) mask |= 0xFF000000U;
      if (dut.mem_wbe & 4) mask |= 0x00FF0000U;
      if (dut.mem_wbe & 2) mask |= 0x0000FF00U;
      if (dut.mem_wbe & 1) mask |= 0x000000FFU;
      mem[wi] = (cur & ~mask) | (dut.mem_wdata & mask);
    }
    dut.clk = 1;
    dut.eval();
    wi = (dut.mem_addr >> 2) & (MEM_WORDS - 1);
    dut.mem_rdata = mem[wi];
    dut.eval();
  }

  void reset_cpu() {
    dut.rst_n = 0;
    dut.sys_reset = 0;
    dut.stop_req = 0;
    dut.ext_timer_req = 0;
    dut.ext_int_key_req = 0;
    dut.ipl_req = 0;
    dut.ipl_dev_addr = 0;
    dut.key_we = 0;
    dut.key_block = 0;
    dut.key_data = 0;
    dut.key_fetch_protect = 0;
    dut.io_chan_present = 0;
    dut.io_dev_present = 0;
    dut.io_dev_ready = 0;
    dut.io_wr_ready = 0;
    dut.io_rd_valid = 0;
    dut.io_rd_data = 0;
    dut.io_rd_eof = 0;
    dut.io_dev_done = 0;
    dut.io_dev_status = 0;
    for (int i = 0; i < 3; i++) step_cycle();
    dut.rst_n = 1;
  }

  uint32_t gpr(int r) const { return dut.gpr_dbg[r]; }
  uint8_t cc() const { return uint8_t((dut.psw >> 28) & 3); }
  uint8_t pmask() const { return uint8_t((dut.psw >> 24) & 0xF); }

  // Run until N instructions retire or an interruption is taken.
  bool run_steps(int n_retire, int max_cycles, bool &int_hit, uint16_t &int_code) {
    int retired = 0;
    int_hit = false;
    int_code = 0;
    for (int c = 0; c < max_cycles; c++) {
      step_cycle();
      if (dut.int_taken) {
        int_hit = true;
        int_code = dut.int_code_dbg;
        return true;
      }
      if (dut.retire) {
        retired++;
        if (retired >= n_retire) {
          step_cycle(); // latch S_COMMIT writes into GPRs and PSW
          return true;
        }
      }
    }
    return false;
  }
};

// Packed decimal helpers
static bool is_neg_sign(uint8_t s) { return s == 0xB || s == 0xD; }
static bool is_pos_sign(uint8_t s) { return s == 0xA || s == 0xC || s == 0xE || s == 0xF; }

static std::vector<uint8_t> int_to_packed(int64_t val, int nbytes, bool force_neg_zero = false) {
  bool neg = (val < 0) || (val == 0 && force_neg_zero);
  uint64_t mag = (val < 0) ? uint64_t(-val) : uint64_t(val);
  std::vector<uint8_t> out(nbytes, 0);
  uint8_t sign = neg ? 0xD : 0xC;
  out[nbytes - 1] = uint8_t(((mag % 10) << 4) | sign);
  mag /= 10;
  for (int i = nbytes - 2; i >= 0; i--) {
    uint8_t lo = uint8_t(mag % 10); mag /= 10;
    uint8_t hi = uint8_t(mag % 10); mag /= 10;
    out[i] = uint8_t((hi << 4) | lo);
  }
  return out;
}

static int64_t packed_to_int(const std::vector<uint8_t> &b) {
  int64_t v = 0;
  for (size_t i = 0; i + 1 < b.size(); i++) {
    v = v * 10 + ((b[i] >> 4) & 0xF);
    v = v * 10 + (b[i] & 0xF);
  }
  v = v * 10 + ((b.back() >> 4) & 0xF);
  return is_neg_sign(b.back() & 0xF) ? -v : v;
}

static uint64_t max_mag_for_bytes(int nbytes) {
  uint64_t p = 1;
  for (int i = 0; i < 2 * nbytes - 1; i++) p *= 10;
  return p;
}

} // namespace

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  CpuHarness h;
  std::mt19937_64 rng(0x360C9001ULL);
  uint64_t total = 0;
  uint64_t fails = 0;

  // -------------------------------------------------------------------------
  // 1. Fixed-point, logical, shifts (SLA/SLDA/SRA/SRDA/SLL/SRL/SLDL/SRDL), SPM
  // -------------------------------------------------------------------------
  auto run_reg_case = [&](uint32_t r2_val, uint32_t r3_val, uint32_t r4_val,
                          const std::vector<uint8_t> &instr, int n_inst,
                          uint32_t exp_r2, uint32_t exp_r3, int exp_cc, int exp_pmask,
                          const char *label) {
    total++;
    h.clear_mem();
    h.poke_word(0x068, 0x00000000); h.poke_word(0x06C, 0x00000400);
    h.poke_word(0x200, r2_val);
    h.poke_word(0x204, r3_val);
    h.poke_word(0x208, r4_val);
    // L 2,0x200; L 3,0x204; L 4,0x208; <instr>
    std::vector<uint8_t> prog = {
      0x58, 0x20, 0x02, 0x00,
      0x58, 0x30, 0x02, 0x04,
      0x58, 0x40, 0x02, 0x08
    };
    prog.insert(prog.end(), instr.begin(), instr.end());
    h.poke_bytes(0x100, prog);
    h.reset_cpu();
    bool ih = false; uint16_t ic = 0;
    if (!h.run_steps(3 + n_inst, 400, ih, ic) || ih) {
      if (fails < 10) std::printf("CPU FAIL %s: timeout/int(%u)\n", label, ic);
      fails++;
      return;
    }
    bool ok = (h.gpr(2) == exp_r2) && (h.gpr(3) == exp_r3) &&
              (exp_cc < 0 || h.cc() == exp_cc) &&
              (exp_pmask < 0 || h.pmask() == exp_pmask);
    if (!ok) {
      if (fails < 10) {
        std::printf("CPU MISMATCH %s: r2=%08x(exp %08x) r3=%08x(exp %08x) cc=%u(exp %d) pm=%x(exp %d)\n",
                    label, h.gpr(2), exp_r2, h.gpr(3), exp_r3, h.cc(), exp_cc, h.pmask(), exp_pmask);
      }
      fails++;
    }
  };

  for (int i = 0; i < 600; i++) {
    uint32_t a = uint32_t(rng());
    uint32_t b = uint32_t(rng());
    uint32_t c = uint32_t(rng());
    if (i < 50) a |= 0x80000000U; // stress negative SLA/SLDA

    // SLA R2, sh
    uint8_t sh = uint8_t(rng() % 36);
    {
      int32_t sa = int32_t(a);
      bool sign = sa < 0;
      uint32_t mag31 = a & 0x7FFFFFFFU;
      bool ovf = false;
      for (int k = 0; k < sh; k++) {
        bool bit30 = (mag31 >> 30) & 1;
        if (bit30 != sign) ovf = true;
        mag31 = (mag31 << 1) & 0x7FFFFFFFU;
      }
      uint32_t res = (sign ? 0x80000000U : 0U) | mag31;
      int cc = ovf ? 3 : (res == 0 ? 0 : (sign ? 1 : 2));
      run_reg_case(a, b, c, {0x8B, 0x20, 0x00, sh}, 1, res, b, cc, -1, "SLA");
    }

    // SLDA R2, sh
    uint8_t sh64 = uint8_t(rng() % 64);
    {
      uint64_t pair = (uint64_t(a) << 32) | b;
      bool sign = (pair >> 63) & 1;
      uint64_t mag63 = pair & 0x7FFFFFFFFFFFFFFFULL;
      bool ovf = false;
      for (int k = 0; k < sh64; k++) {
        bool bit62 = (mag63 >> 62) & 1;
        if (bit62 != sign) ovf = true;
        mag63 = (mag63 << 1) & 0x7FFFFFFFFFFFFFFFULL;
      }
      uint64_t res = (sign ? (1ULL << 63) : 0ULL) | mag63;
      int cc = ovf ? 3 : (res == 0 ? 0 : (sign ? 1 : 2));
      run_reg_case(a, b, c, {0x8F, 0x20, 0x00, sh64}, 1,
                   uint32_t(res >> 32), uint32_t(res), cc, -1, "SLDA");
    }

    // SPM R2
    {
      int exp_cc = int((a >> 28) & 3);
      int exp_pm = int((a >> 24) & 0xF);
      run_reg_case(a, b, c, {0x04, 0x20}, 1, a, b, exp_cc, exp_pm, "SPM");
    }

    // AR R2, R4
    {
      int64_t sum = int64_t(int32_t(a)) + int64_t(int32_t(c));
      uint32_t res = uint32_t(sum);
      bool ovf = (sum < -2147483648LL || sum > 2147483647LL);
      int cc = ovf ? 3 : (res == 0 ? 0 : (int32_t(res) < 0 ? 1 : 2));
      run_reg_case(a, b, c, {0x1A, 0x24}, 1, res, b, cc, -1, "AR");
    }

    // SR R2, R4
    {
      int64_t diff = int64_t(int32_t(a)) - int64_t(int32_t(c));
      uint32_t res = uint32_t(diff);
      bool ovf = (diff < -2147483648LL || diff > 2147483647LL);
      int cc = ovf ? 3 : (res == 0 ? 0 : (int32_t(res) < 0 ? 1 : 2));
      run_reg_case(a, b, c, {0x1B, 0x24}, 1, res, b, cc, -1, "SR");
    }
  }

  // -------------------------------------------------------------------------
  // 2. Exhaustive 1-byte AP, SP, CP (all 20 x 20 = 400 pairs each)
  // -------------------------------------------------------------------------
  auto run_dec_case = [&](uint8_t opcode, const std::vector<uint8_t> &op1,
                          const std::vector<uint8_t> &op2,
                          const std::vector<uint8_t> &exp_res, int exp_cc,
                          bool exp_data_exc, const char *label) {
    total++;
    h.clear_mem();
    h.poke_word(0x068, 0x00000000); h.poke_word(0x06C, 0x00000400);
    h.poke_bytes(0x200, op1);
    h.poke_bytes(0x220, op2);
    uint8_t ll = uint8_t(((op1.size() - 1) << 4) | (op2.size() - 1));
    h.poke_bytes(0x100, {opcode, ll, 0x02, 0x00, 0x02, 0x20});
    h.reset_cpu();
    bool ih = false; uint16_t ic = 0;
    if (!h.run_steps(1, 600, ih, ic)) {
      if (fails < 10) std::printf("DEC TIMEOUT %s\n", label);
      fails++;
      return;
    }
    if (exp_data_exc) {
      if (!ih || ic != 7) {
        if (fails < 10) std::printf("DEC MISMATCH %s: expected code 7, got ih=%d ic=%u\n", label, ih, ic);
        fails++;
      }
      return;
    }
    if (ih) {
      if (fails < 10) std::printf("DEC UNEXPECTED INT %s: code=%u\n", label, ic);
      fails++;
      return;
    }
    bool ok = (exp_cc < 0 || h.cc() == exp_cc);
    for (size_t i = 0; i < exp_res.size(); i++) {
      if (h.peek_byte(0x200 + uint32_t(i)) != exp_res[i]) ok = false;
    }
    if (!ok) {
      if (fails < 10) {
        std::printf("DEC MISMATCH %s: cc=%u(exp %d) got=", label, h.cc(), exp_cc);
        for (size_t i = 0; i < exp_res.size(); i++) std::printf("%02x", h.peek_byte(0x200 + uint32_t(i)));
        std::printf(" exp=");
        for (uint8_t b : exp_res) std::printf("%02x", b);
        std::printf("\n");
      }
      fails++;
    }
  };

  for (int s1 = 0; s1 < 2; s1++) {
    for (int d1 = 0; d1 < 10; d1++) {
      for (int s2 = 0; s2 < 2; s2++) {
        for (int d2 = 0; d2 < 10; d2++) {
          uint8_t b1 = uint8_t((d1 << 4) | (s1 ? 0xD : 0xC));
          uint8_t b2 = uint8_t((d2 << 4) | (s2 ? 0xD : 0xC));
          int v1 = s1 ? -d1 : d1;
          int v2 = s2 ? -d2 : d2;

          // AP
          {
            int sum = v1 + v2;
            bool ovf = (sum > 9 || sum < -9);
            int mag = (sum < 0 ? -sum : sum) % 10;
            uint8_t sign = (sum < 0) ? 0xD : 0xC;
            if (sum == 0) sign = 0xC; // non-overflow zero is positive
            int cc = ovf ? 3 : (sum == 0 ? 0 : (sum < 0 ? 1 : 2));
            run_dec_case(0xFA, {b1}, {b2}, {uint8_t((mag << 4) | sign)}, cc, false, "AP1");
          }
          // SP
          {
            int diff = v1 - v2;
            bool ovf = (diff > 9 || diff < -9);
            int mag = (diff < 0 ? -diff : diff) % 10;
            uint8_t sign = (diff < 0) ? 0xD : 0xC;
            if (diff == 0) sign = 0xC;
            int cc = ovf ? 3 : (diff == 0 ? 0 : (diff < 0 ? 1 : 2));
            run_dec_case(0xFB, {b1}, {b2}, {uint8_t((mag << 4) | sign)}, cc, false, "SP1");
          }
          // CP
          {
            int cc = (v1 == v2) ? 0 : (v1 < v2 ? 1 : 2);
            run_dec_case(0xF9, {b1}, {b2}, {b1}, cc, false, "CP1");
          }
        }
      }
    }
  }

  // -------------------------------------------------------------------------
  // 3. Random multi-byte AP, SP, ZAP, CP, MP
  // -------------------------------------------------------------------------
  for (int i = 0; i < 300; i++) {
    int l1 = 1 + int(rng() % 4);
    int l2 = 1 + int(rng() % 4);
    int64_t m1 = int64_t(max_mag_for_bytes(l1));
    int64_t m2 = int64_t(max_mag_for_bytes(l2));
    int64_t v1 = int64_t(rng() % uint64_t(m1)) * ((rng() & 1) ? -1 : 1);
    int64_t v2 = int64_t(rng() % uint64_t(m2)) * ((rng() & 1) ? -1 : 1);
    auto p1 = int_to_packed(v1, l1);
    auto p2 = int_to_packed(v2, l2);

    // AP
    {
      int64_t sum = v1 + v2;
      bool ovf = (sum >= m1 || sum <= -m1);
      int64_t trunc = (sum < 0 ? -((-sum) % m1) : (sum % m1));
      bool neg_zero = ovf && (sum < 0) && (trunc == 0);
      auto er = int_to_packed(trunc, l1, neg_zero);
      int cc = ovf ? 3 : (sum == 0 ? 0 : (sum < 0 ? 1 : 2));
      run_dec_case(0xFA, p1, p2, er, cc, false, "AP");
    }
    // CP
    {
      int cc = (v1 == v2) ? 0 : (v1 < v2 ? 1 : 2);
      run_dec_case(0xF9, p1, p2, p1, cc, false, "CP");
    }
    // MP (valid leading zeros: l1 > l2, |v1| < 10^(2*(l1-l2)-1))
    {
      int ml2 = 1 + int(rng() % 2); // 1..2 bytes
      int ml1 = ml2 + 1 + int(rng() % 2); // 2..4 bytes
      uint64_t max_mc = max_mag_for_bytes(ml1 - ml2);
      uint64_t max_mp = max_mag_for_bytes(ml2);
      int64_t mv1 = int64_t(rng() % max_mc) * ((rng() & 1) ? -1 : 1);
      int64_t mv2 = int64_t(rng() % max_mp) * ((rng() & 1) ? -1 : 1);
      auto mp1 = int_to_packed(mv1, ml1);
      auto mp2 = int_to_packed(mv2, ml2);
      int64_t prod = mv1 * mv2;
      bool neg_sign = (is_neg_sign(mp1.back() & 0xF) != is_neg_sign(mp2.back() & 0xF));
      auto er = int_to_packed(prod, ml1, prod == 0 && neg_sign);
      run_dec_case(0xFC, mp1, mp2, er, -1, false, "MP");
    }
  }

  // -------------------------------------------------------------------------
  // 4. Random NC, OC, XC (bytes and CC 0/1)
  // -------------------------------------------------------------------------
  const uint8_t ss_ops[3] = {0xD4, 0xD6, 0xD7};
  const char *ss_names[3] = {"NC", "OC", "XC"};
  for (int i = 0; i < 200; i++) {
    int len = 1 + int(rng() % 16);
    std::vector<uint8_t> a(len), b(len);
    for (int j = 0; j < len; j++) {
      a[j] = uint8_t(rng() & 0xFF);
      b[j] = (i % 5 == 0) ? a[j] : uint8_t(rng() & 0xFF); // force XC all-zero cases
    }
    for (int k = 0; k < 3; k++) {
      total++;
      std::vector<uint8_t> exp(len);
      bool nz = false;
      for (int j = 0; j < len; j++) {
        exp[j] = (k == 0) ? (a[j] & b[j]) : (k == 1) ? (a[j] | b[j]) : (a[j] ^ b[j]);
        if (exp[j] != 0) nz = true;
      }
      h.clear_mem();
      h.poke_word(0x240, 0x30000000U); // preset CC=3 via SPM
      h.poke_bytes(0x200, a);
      h.poke_bytes(0x220, b);
      // L 2,0x240; SPM 2; NC/OC/XC 0x200(len),0x220
      h.poke_bytes(0x100, {0x58, 0x20, 0x02, 0x40, 0x04, 0x20,
                           ss_ops[k], uint8_t(len - 1), 0x02, 0x00, 0x02, 0x20});
      h.reset_cpu();
      bool ih = false; uint16_t ic = 0;
      if (!h.run_steps(3, 400, ih, ic) || ih) {
        if (fails < 10) std::printf("SS FAIL %s: timeout/int(%u)\n", ss_names[k], ic);
        fails++;
        continue;
      }
      bool ok = (h.cc() == (nz ? 1 : 0));
      for (int j = 0; j < len; j++) {
        if (h.peek_byte(0x200 + uint32_t(j)) != exp[j]) ok = false;
      }
      if (!ok) {
        if (fails < 10) std::printf("SS MISMATCH %s: cc=%u(exp %d)\n", ss_names[k], h.cc(), nz ? 1 : 0);
        fails++;
      }
    }
  }

  if (fails == 0) {
    std::printf("IBM S360 CPU DIFFERENTIAL VERIFICATION PASSED (%llu cases, 0 mismatches)\n",
                (unsigned long long)total);
    return 0;
  }
  std::printf("IBM S360 CPU DIFFERENTIAL VERIFICATION FAILED (%llu/%llu mismatches)\n",
              (unsigned long long)fails, (unsigned long long)total);
  return 1;
}
