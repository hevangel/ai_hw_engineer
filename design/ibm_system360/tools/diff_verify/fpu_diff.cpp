// Randomized differential verification of ibm_s360_fpu against an independent
// IBM System/360 Hexadecimal Floating-Point reference model (A22-6821-7 pp. 41-51).
#include "Vibm_s360_fpu.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <random>
#include <vector>

namespace {

enum FpuOp : uint8_t {
  FPU_LP   = 0,
  FPU_LN   = 1,
  FPU_LT   = 2,
  FPU_LC   = 3,
  FPU_HLV  = 4,
  FPU_CMP  = 5,
  FPU_ADDN = 6,
  FPU_SUBN = 7,
  FPU_ADDU = 8,
  FPU_SUBU = 9,
  FPU_MUL  = 10,
  FPU_DIV  = 11
};

struct FpuOut {
  uint64_t result = 0;
  bool wr_fpr = false;
  bool set_cc = false;
  uint8_t cc = 0;
  bool exc_valid = false;
  uint16_t exc_code = 0;
  bool exc_suppress = false;
};

static int hex_clz(uint64_t frac, int digits) {
  for (int i = 0; i < digits; i++) {
    int shift = (digits - 1 - i) * 4;
    if (((frac >> shift) & 0xFULL) != 0) return i;
  }
  return digits;
}

static uint64_t pack_hfp(bool sign, int exp, uint64_t frac, bool is_long, uint64_t orig_a) {
  if (is_long) {
    return (uint64_t(sign ? 1 : 0) << 63) |
           (uint64_t(exp & 0x7F) << 56) |
           (frac & 0x00FFFFFFFFFFFFFFULL);
  }
  uint32_t hi = (uint32_t(sign ? 1 : 0) << 31) |
                (uint32_t(exp & 0x7F) << 24) |
                uint32_t(frac & 0x00FFFFFFU);
  return (uint64_t(hi) << 32) | (orig_a & 0xFFFFFFFFULL);
}

static FpuOut finish_ref(bool sign, int exp, uint64_t frac, bool is_long,
                         uint64_t orig_a, bool want_cc, bool unf_mask,
                         bool sig_mask, bool is_add_sub, bool force_zero_res) {
  FpuOut o;
  o.wr_fpr = true;
  o.set_cc = want_cc;
  if (force_zero_res || frac == 0) {
    if (is_add_sub && sig_mask) {
      // A22-6821-7 p. 45: zero result of add/sub always receives a plus sign.
      o.result = pack_hfp(false, exp & 0x7F, 0, is_long, orig_a);
      o.cc = 0;
      o.exc_valid = true;
      o.exc_code = 14;
      o.exc_suppress = false;
    } else {
      o.result = pack_hfp(false, 0, 0, is_long, orig_a);
      o.cc = 0;
    }
    return o;
  }
  if (exp > 127) {
    o.result = pack_hfp(sign, exp - 128, frac, is_long, orig_a);
    o.cc = sign ? 1 : 2;
    o.exc_valid = true;
    o.exc_code = 12;
    o.exc_suppress = false;
    return o;
  }
  if (exp < 0) {
    if (unf_mask) {
      o.result = pack_hfp(sign, exp + 128, frac, is_long, orig_a);
      o.cc = sign ? 1 : 2;
      o.exc_valid = true;
      o.exc_code = 13;
      o.exc_suppress = false;
    } else {
      o.result = pack_hfp(false, 0, 0, is_long, orig_a);
      o.cc = 0;
    }
    return o;
  }
  o.result = pack_hfp(sign, exp, frac, is_long, orig_a);
  o.cc = sign ? 1 : 2;
  return o;
}

static void add_sub_core(uint64_t a, uint64_t b, bool is_long, bool is_sub,
                         bool &out_s, int &out_e, uint64_t &out_fg, bool &out_zero) {
  const int P = is_long ? 14 : 6;
  bool sa = (a >> 63) & 1;
  int ea = int((a >> 56) & 0x7F);
  uint64_t fa = is_long ? (a & 0x00FFFFFFFFFFFFFFULL) : ((a >> 32) & 0x00FFFFFFULL);

  bool sb = ((b >> 63) & 1) ^ is_sub;
  int eb = int((b >> 56) & 0x7F);
  uint64_t fb = is_long ? (b & 0x00FFFFFFFFFFFFFFULL) : ((b >> 32) & 0x00FFFFFFULL);

  // Align into (P+1) hex digits (LSB hex digit is guard digit)
  uint64_t big_f, sml_f;
  bool big_s, sml_s;
  int big_e, diff;
  if (ea >= eb) {
    big_s = sa; big_e = ea; big_f = fa << 4;
    sml_s = sb; sml_f = fb << 4; diff = ea - eb;
  } else {
    big_s = sb; big_e = eb; big_f = fb << 4;
    sml_s = sa; sml_f = fa << 4; diff = eb - ea;
  }
  if (diff >= P + 1) {
    sml_f = 0;
  } else if (diff > 0) {
    sml_f >>= (diff * 4);
  }

  uint64_t mask_p1 = (P == 14) ? 0x0FFFFFFFFFFFFFFFULL : 0x0FFFFFFFULL;
  if (big_s == sml_s) {
    uint64_t sum = big_f + sml_f;
    if (sum > mask_p1) {
      // Carry out: shift right 1 hex digit, increment characteristic
      out_fg = (sum >> 4) & mask_p1;
      out_e = big_e + 1;
      out_s = big_s;
      out_zero = (out_fg == 0);
    } else {
      out_fg = sum & mask_p1;
      out_e = big_e;
      out_s = big_s;
      out_zero = (out_fg == 0);
    }
  } else {
    if (big_f >= sml_f) {
      out_fg = big_f - sml_f;
      out_s = big_s;
    } else {
      out_fg = sml_f - big_f;
      out_s = sml_s;
    }
    out_e = big_e;
    out_zero = (out_fg == 0);
  }
}

static FpuOut ref_fpu(uint8_t op, bool is_long, uint64_t a, uint64_t b,
                      bool unf_mask, bool sig_mask) {
  const int P = is_long ? 14 : 6;
  bool sa = (a >> 63) & 1;
  int ea = int((a >> 56) & 0x7F);
  uint64_t fa = is_long ? (a & 0x00FFFFFFFFFFFFFFULL) : ((a >> 32) & 0x00FFFFFFULL);
  bool sb = (b >> 63) & 1;
  int eb = int((b >> 56) & 0x7F);
  uint64_t fb = is_long ? (b & 0x00FFFFFFFFFFFFFFULL) : ((b >> 32) & 0x00FFFFFFULL);

  FpuOut o;
  switch (op) {
    case FPU_LP:
    case FPU_LN:
    case FPU_LT:
    case FPU_LC: {
      bool ns = (op == FPU_LP) ? false :
                (op == FPU_LN) ? true :
                (op == FPU_LC) ? !sb : sb;
      o.wr_fpr = true;
      o.set_cc = true;
      o.result = pack_hfp(ns, eb, fb, is_long, a);
      o.cc = (fb == 0) ? 0 : (ns ? 1 : 2);
      return o;
    }
    case FPU_HLV: {
      // A22-6821-7 p. 48: shift right 1 bit into guard digit; normalize with guard digit;
      // zero fraction -> true zero; exponent underflow checked.
      if (fb == 0) {
        o.wr_fpr = true;
        o.set_cc = false;
        o.result = pack_hfp(false, 0, 0, is_long, a);
        return o;
      }
      uint64_t fg = (fb << 4) >> 1; // (P+1) hex digits
      int lz = hex_clz(fg, P + 1);
      uint64_t norm_fg = fg << (lz * 4);
      int ne = eb - lz;
      uint64_t rf = norm_fg >> 4;
      return finish_ref(sb, ne, rf, is_long, a, false, unf_mask, false, false, false);
    }
    case FPU_CMP: {
      bool rs; int re; uint64_t rfg; bool rz;
      add_sub_core(a, b, is_long, true, rs, re, rfg, rz);
      o.wr_fpr = false;
      o.set_cc = true;
      o.cc = rz ? 0 : (rs ? 1 : 2);
      return o;
    }
    case FPU_ADDN:
    case FPU_SUBN: {
      bool rs; int re; uint64_t rfg; bool rz;
      add_sub_core(a, b, is_long, (op == FPU_SUBN), rs, re, rfg, rz);
      if (rz) {
        return finish_ref(rs, re, 0, is_long, a, true, unf_mask, sig_mask, true, true);
      }
      int lz = hex_clz(rfg, P + 1);
      uint64_t norm_fg = rfg << (lz * 4);
      int ne = re - lz;
      return finish_ref(rs, ne, norm_fg >> 4, is_long, a, true, unf_mask, sig_mask, true, false);
    }
    case FPU_ADDU:
    case FPU_SUBU: {
      bool rs; int re; uint64_t rfg; bool rz;
      add_sub_core(a, b, is_long, (op == FPU_SUBU), rs, re, rfg, rz);
      uint64_t rf = rfg >> 4;
      return finish_ref(rs, re, rf, is_long, a, true, unf_mask, sig_mask, true, rf == 0);
    }
    case FPU_MUL: {
      bool rs = sa ^ sb;
      if (fa == 0 || fb == 0) {
        o.wr_fpr = true;
        o.result = 0;
        return o;
      }
      int lza = hex_clz(fa, P);
      int lzb = hex_clz(fb, P);
      uint64_t na = fa << (lza * 4);
      uint64_t nb = fb << (lzb * 4);
      int e = (ea - lza) + (eb - lzb) - 64;
      unsigned __int128 prod = (unsigned __int128)na * (unsigned __int128)nb;
      uint64_t top14;
      if (is_long) {
        // 56 x 56 = 112 bits; top 14 hex digits = bits [111:56]
        top14 = uint64_t(prod >> 56);
      } else {
        // 24 x 24 = 48 bits -> placed at top of 56-bit long fraction
        top14 = uint64_t(prod << 8);
      }
      if ((top14 >> 52) == 0) {
        if (is_long) {
          top14 = uint64_t((prod << 4) >> 56);
        } else {
          top14 = uint64_t(prod << 12);
        }
        e -= 1;
      }
      return finish_ref(rs, e, top14, true, a, false, unf_mask, false, false, false);
    }
    case FPU_DIV: {
      if (fb == 0) {
        o.wr_fpr = false;
        o.set_cc = false;
        o.exc_valid = true;
        o.exc_code = 15;
        o.exc_suppress = true;
        return o;
      }
      if (fa == 0) {
        o.wr_fpr = true;
        o.result = pack_hfp(false, 0, 0, is_long, a);
        return o;
      }
      bool rs = sa ^ sb;
      int lza = hex_clz(fa, P);
      int lzb = hex_clz(fb, P);
      uint64_t na = fa << (lza * 4);
      uint64_t nb = fb << (lzb * 4);
      int e = (ea - lza) - (eb - lzb) + 64;
      int shift = 4 * P;
      if (na >= nb) {
        // Pre-shift dividend right 1 hex digit without losing its low hex digit
        shift -= 4;
        e += 1;
      }
      // Compute P hex digits = 4*P bits of quotient: floor(na * 2^shift / nb)
      unsigned __int128 num = (unsigned __int128)na << shift;
      uint64_t q = uint64_t(num / nb);
      return finish_ref(rs, e, q, is_long, a, false, unf_mask, false, false, false);
    }
    default:
      return o;
  }
}

static FpuOut run_dut(Vibm_s360_fpu &dut, uint8_t op, bool is_long,
                      uint64_t a, uint64_t b, bool unf_mask, bool sig_mask) {
  dut.start = 1;
  dut.op = op;
  dut.is_long = is_long ? 1 : 0;
  dut.a = a;
  dut.b = b;
  dut.unf_mask = unf_mask ? 1 : 0;
  dut.sig_mask = sig_mask ? 1 : 0;
  dut.clk = 0; dut.eval();
  dut.clk = 1; dut.eval();
  dut.start = 0;
  for (int cyc = 0; cyc < 120; cyc++) {
    if (dut.done) {
      FpuOut o;
      o.result = dut.result;
      o.wr_fpr = dut.wr_fpr;
      o.set_cc = dut.set_cc;
      o.cc = dut.cc;
      o.exc_valid = dut.exc_valid;
      o.exc_code = dut.exc_code;
      o.exc_suppress = dut.exc_suppress;
      return o;
    }
    dut.clk = 0; dut.eval();
    dut.clk = 1; dut.eval();
  }
  std::fprintf(stderr, "FATAL: FPU timeout op=%u long=%d\n", op, is_long);
  std::exit(2);
}

static uint64_t rand_hfp(std::mt19937_64 &rng, bool is_long) {
  int kind = rng() % 10;
  uint64_t sign = (rng() & 1) ? (1ULL << 63) : 0;
  uint64_t exp;
  if (kind == 0) exp = 0;
  else if (kind == 1) exp = 127;
  else if (kind == 2) exp = rng() % 4;
  else if (kind == 3) exp = 124 + (rng() % 4);
  else exp = 60 + (rng() % 12);

  uint64_t frac = rng() & 0x00FFFFFFFFFFFFFFULL;
  if (kind == 4) frac = 0;
  else if (kind == 5) frac &= 0x00000000000FFFFFULL; // unnormalized
  else if (kind == 6) frac = 0x0010000000000000ULL;

  if (!is_long) {
    // Keep random right half to verify preservation
    uint64_t rh = rng() & 0xFFFFFFFFULL;
    uint64_t lh_frac = (frac >> 32) & 0x00FFFFFFULL;
    return sign | (exp << 56) | (lh_frac << 32) | rh;
  }
  return sign | (exp << 56) | frac;
}

} // namespace

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  Vibm_s360_fpu dut;
  dut.rst_n = 0;
  dut.start = 0;
  for (int i = 0; i < 4; i++) {
    dut.clk = 0; dut.eval();
    dut.clk = 1; dut.eval();
  }
  dut.rst_n = 1;

  std::mt19937_64 rng(0x360F9001ULL);
  uint64_t total = 0;
  uint64_t fails = 0;

  // Directed corner cases from Fable review (#16, #17)
  struct Corner { uint8_t op; bool lng; uint64_t a; uint64_t b; bool um; bool sm; };
  std::vector<Corner> corners = {
    {FPU_HLV, false, 0x00000000DEADBEEFULL, 0x4110000000000000ULL, false, false},
    {FPU_HLV, false, 0x00000000CAFEBABEULL, 0x4200000300000000ULL, false, false},
    {FPU_HLV, false, 0x0000000012345678ULL, 0x0010000000000000ULL, true,  false},
    {FPU_HLV, false, 0x0000000012345678ULL, 0x0010000000000000ULL, false, false},
    {FPU_HLV, true,  0x0ULL,                0x4110000000000000ULL, false, false},
    {FPU_HLV, true,  0x0ULL,                0xC200000000000003ULL, false, false},
    {FPU_HLV, true,  0x0ULL,                0xC500000000000000ULL, false, false},
    {FPU_CMP, false, 0x4300010000000000ULL, 0x4010000100000000ULL, false, false},
    {FPU_CMP, false, 0x4300010000000000ULL, 0x4010000F00000000ULL, false, false},
    {FPU_CMP, true,  0x4300010000000000ULL, 0x4010000000000001ULL, false, false},
  };

  auto check_case = [&](uint8_t op, bool lng, uint64_t a, uint64_t b, bool um, bool sm) {
    total++;
    FpuOut got = run_dut(dut, op, lng, a, b, um, sm);
    FpuOut exp = ref_fpu(op, lng, a, b, um, sm);
    bool ok = (got.wr_fpr == exp.wr_fpr) &&
              (!exp.wr_fpr || got.result == exp.result) &&
              (got.set_cc == exp.set_cc) &&
              (!exp.set_cc || got.cc == exp.cc) &&
              (got.exc_valid == exp.exc_valid) &&
              (!exp.exc_valid || (got.exc_code == exp.exc_code && got.exc_suppress == exp.exc_suppress));
    if (!ok) {
      if (fails < 10) {
        std::printf("FPU MISMATCH op=%u long=%d a=%016llx b=%016llx um=%d sm=%d\n"
                    "  got: wr=%d res=%016llx setcc=%d cc=%u exc=%d(%u,sup=%d)\n"
                    "  exp: wr=%d res=%016llx setcc=%d cc=%u exc=%d(%u,sup=%d)\n",
                    op, lng, (unsigned long long)a, (unsigned long long)b, um, sm,
                    got.wr_fpr, (unsigned long long)got.result, got.set_cc, got.cc,
                    got.exc_valid, got.exc_code, got.exc_suppress,
                    exp.wr_fpr, (unsigned long long)exp.result, exp.set_cc, exp.cc,
                    exp.exc_valid, exp.exc_code, exp.exc_suppress);
      }
      fails++;
    }
  };

  for (const auto &c : corners) {
    check_case(c.op, c.lng, c.a, c.b, c.um, c.sm);
  }

  for (uint8_t op = 0; op <= FPU_DIV; op++) {
    for (int lng = 0; lng < 2; lng++) {
      for (int i = 0; i < 500; i++) {
        uint64_t a = rand_hfp(rng, lng != 0);
        uint64_t b = rand_hfp(rng, lng != 0);
        bool um = (rng() & 1) != 0;
        bool sm = (rng() & 1) != 0;
        check_case(op, lng != 0, a, b, um, sm);
      }
    }
  }

  if (fails == 0) {
    std::printf("IBM S360 FPU DIFFERENTIAL VERIFICATION PASSED (%llu cases, 0 mismatches)\n",
                (unsigned long long)total);
    return 0;
  }
  std::printf("IBM S360 FPU DIFFERENTIAL VERIFICATION FAILED (%llu/%llu mismatches)\n",
              (unsigned long long)fails, (unsigned long long)total);
  return 1;
}
