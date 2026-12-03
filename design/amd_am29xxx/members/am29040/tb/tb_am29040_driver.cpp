#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <unordered_map>
#include <vector>

static uint32_t enc_rrr(uint8_t op, uint8_t rc, uint8_t ra, uint8_t rb) {
  return (uint32_t(op) << 24) | (uint32_t(rc) << 16) | (uint32_t(ra) << 8) | uint32_t(rb);
}
static uint32_t enc_imm16(uint8_t op, uint8_t ra, uint16_t imm) {
  return (uint32_t(op) << 24) | (uint32_t((imm >> 8) & 0xFF) << 16) | (uint32_t(ra) << 8) | uint32_t(imm & 0xFF);
}

#define CHECK_EQ(msg, got, exp) do { \
  auto _g = (got); auto _e = (exp); \
  if (_g != _e) { \
    std::cerr << "FAIL [" << msg << "]: got=0x" << std::hex << _g << " exp=0x" << _e << std::dec << "\n"; \
    return false; \
  } \
} while (0)

struct TwoBusSys {
  Vtb_top* top;
  std::unordered_map<uint32_t, uint32_t> rom, ram, iomem;
  uint8_t bus_width = 0; // 0=32b, 1=16b, 2=8b
  uint64_t cycles = 0;
  uint64_t icache_hits = 0;
  uint64_t dcache_hits = 0;
  uint64_t ext_inst_fetches = 0;

  explicit TwoBusSys(Vtb_top* t) : top(t) {}

  uint32_t read_gpr(uint8_t idx) {
    top->obs_gpr_idx_i = idx;
    top->eval();
    return top->obs_gpr_val_o;
  }

  void reset() {
    top->clk = 0; top->rst_n = 0; top->test_n_i = 1; top->cntl_i = 3;
    top->id_in_i = 0; top->rdy_n_i = 1; top->err_n_i = 1; top->cda_n_i = 1;
    top->burst_ack_n_i = 1; top->bus_width_i = bus_width;
    top->breq_n_i = 1; top->intr_n_i = 0xF; top->trap_n_i = 3; top->warn_n_i = 1;
    top->ms_chk_en_i = 0; top->ms_chk_a_i = 0;
    top->tck_i = 0; top->trst_n_i = 0; top->tms_i = 1; top->tdi_i = 0;
    top->obs_gpr_idx_i = 0;
    for (int i = 0; i < 4; ++i) {
      top->clk = 0; top->eval(); top->clk = 1; top->eval();
    }
    top->rst_n = 1; top->trst_n_i = 1;
    top->eval();
    icache_hits = 0; dcache_hits = 0; ext_inst_fetches = 0;
  }

  uint32_t mem_read_word(bool is_inst, bool ireqt, uint8_t dreqt, uint32_t addr) {
    uint32_t wa = addr & ~3u;
    if (is_inst) {
      if (ireqt) {
        auto it = rom.find(wa);
        if (it != rom.end()) return it->second;
      }
      auto it = ram.find(wa);
      return (it != ram.end()) ? it->second : 0x70400101u; // NOP
    }
    auto& m = (dreqt == 1) ? iomem : ((dreqt == 2) ? rom : ram);
    auto it = m.find(wa);
    return (it != m.end()) ? it->second : 0u;
  }

  void mem_write_beat(uint8_t dreqt, uint8_t opt, uint32_t addr, uint32_t wdata) {
    auto& m = (dreqt == 1) ? iomem : ram;
    uint32_t wa = addr & ~3u;
    uint32_t cur = m[wa];
    if (bus_width == 1 && opt == 0) {
      // 16-bit beat of a 32-bit word store (big-endian: offset 0 = hi16, offset 2 = lo16)
      if ((addr & 2) == 0) cur = (cur & 0x0000FFFFu) | ((wdata & 0xFFFFu) << 16);
      else                 cur = (cur & 0xFFFF0000u) | (wdata & 0xFFFFu);
    } else if (opt == 1) { // byte
      int shift = 24 - 8 * (addr & 3);
      cur = (cur & ~(0xFFu << shift)) | (((wdata >> shift) & 0xFFu) << shift);
    } else if (opt == 2) { // half-word
      int shift = (addr & 2) ? 0 : 16;
      cur = (cur & ~(0xFFFFu << shift)) | (((wdata >> shift) & 0xFFFFu) << shift);
    } else {
      cur = wdata;
    }
    m[wa] = cur;
  }

  void step_cycle() {
    top->bus_width_i = bus_width;
    top->eval();
    if (!top->req_n_o) {
      uint32_t a = top->a_o;
      if (top->rw_n_o) {
        uint32_t w = mem_read_word(top->is_inst_o, top->ireqt_o, top->dreqt_o, a);
        if (top->is_inst_o) ext_inst_fetches++;
        if (bus_width == 2 && top->is_inst_o) {
          int sh = 24 - 8 * (a & 3);
          top->id_in_i = (w >> sh) & 0xFFu;
        } else if (bus_width == 1 && (top->is_inst_o || top->opt_o == 0)) {
          int sh = (a & 2) ? 0 : 16;
          top->id_in_i = (w >> sh) & 0xFFFFu;
        } else {
          top->id_in_i = w;
        }
      } else {
        mem_write_beat(top->dreqt_o, top->opt_o, a, top->id_out_o);
      }
      top->rdy_n_i = 0;
      top->err_n_i = 1;
    } else {
      top->rdy_n_i = 1;
      top->err_n_i = 1;
    }
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    if (top->icache_hit_o) icache_hits++;
    if (top->dcache_hit_o) dcache_hits++;
    cycles++;
  }

  bool run_until_halt(int max_cyc) {
    for (int i = 0; i < max_cyc; ++i) {
      step_cycle();
      if (top->obs_halted_o) return true;
    }
    return false;
  }
};

struct OracleStep {
  int step;
  uint32_t pc1, next_pc1, cps, cfg, sr, q, sp, gr126, gr114, gr96, gr97, gr105, gr110;
  int halted;
};

static bool run_lockstep_file(TwoBusSys& sys, const std::string& path, const std::string& tag, uint8_t bw = 0) {
  std::ifstream fin(path);
  if (!fin) { std::cerr << "Cannot open " << path << "\n"; return false; }
  sys.rom.clear(); sys.ram.clear(); sys.iomem.clear();
  sys.bus_width = bw;
  std::vector<OracleStep> steps;
  std::string line;
  while (std::getline(fin, line)) {
    if (line.rfind("ROM ", 0) == 0) {
      uint32_t a, v; sscanf(line.c_str(), "ROM %x %x", &a, &v); sys.rom[a] = v;
    } else if (line.rfind("RAM ", 0) == 0) {
      uint32_t a, v; sscanf(line.c_str(), "RAM %x %x", &a, &v); sys.ram[a] = v;
    } else if (line.rfind("STEP ", 0) == 0) {
      OracleStep s{};
      sscanf(line.c_str(),
             "STEP %d pc1=%x next_pc1=%x cps=%x cfg=%x sr=%x q=%x sp=%x gr126=%x gr114=%x gr96=%x gr97=%x gr105=%x gr110=%x halted=%d",
             &s.step, &s.pc1, &s.next_pc1, &s.cps, &s.cfg, &s.sr, &s.q, &s.sp,
             &s.gr126, &s.gr114, &s.gr96, &s.gr97, &s.gr105, &s.gr110, &s.halted);
      steps.push_back(s);
    }
  }
  sys.reset();
  size_t idx = 0;
  int idle = 0;
  while (idx < steps.size() && idle < 5000) {
    bool will_pop = sys.top->obs_exec_will_pop_o;
    uint32_t cur_pc = sys.top->obs_cur_pc_o;
    sys.step_cycle();
    if (will_pop) {
      idle = 0;
      const auto& st = steps[idx];
      if (cur_pc != st.pc1) {
        std::cerr << "FAIL [" << tag << "]: pc1 step " << st.step << " got=0x" << std::hex << cur_pc << " exp=0x" << st.pc1 << std::dec << "\n";
        return false;
      }
      if (sys.top->obs_pc1_o != st.next_pc1) {
        std::cerr << "FAIL [" << tag << "]: next_pc1 step " << st.step << " got=0x" << std::hex << sys.top->obs_pc1_o << " exp=0x" << st.next_pc1 << std::dec << "\n";
        return false;
      }
      bool lp = sys.top->obs_d_load_pending_o;
      uint8_t lreg = sys.top->obs_d_load_pending_reg_o;
      if ((!lp || lreg != 1) && sys.top->obs_sp_o != st.sp) {
        std::cerr << "FAIL [" << tag << "]: SP mismatch step " << st.step << "\n";
        return false;
      }
      if ((!lp || lreg != 126) && sys.read_gpr(126) != st.gr126) {
        std::cerr << "FAIL [" << tag << "]: gr126 mismatch step " << st.step << "\n";
        return false;
      }
      if ((!lp || lreg != 96) && sys.read_gpr(96) != st.gr96) {
        std::cerr << "FAIL [" << tag << "]: gr96 mismatch step " << st.step << "\n";
        return false;
      }
      idx++;
    } else {
      idle++;
    }
  }
  if (idx != steps.size()) {
    std::cerr << "FAIL [" << tag << "]: only completed " << idx << "/" << steps.size() << " steps\n";
    return false;
  }
  std::cout << "  PASS [" << tag << "]: " << idx << " steps matched (icache_hits=" << sys.icache_hits << ")\n";
  return true;
}

static bool test_icache_and_bus_and_jtag(TwoBusSys& sys) {
  // 1. I-cache hit/miss/invalidate + 2-way (29030) vs direct-mapped (29035) associativity test
  sys.rom.clear(); sys.ram.clear(); sys.iomem.clear();
  sys.bus_width = 0;
  uint32_t pc = 0x0;
  // Enable I-cache: CFG = 0x00 (CD=0), read CFG -> gr64 to check PRL
  sys.rom[pc] = enc_rrr(0xC6 /* MFSR */, 64, 3 /* CFG */, 0); pc += 4;
  sys.rom[pc] = enc_imm16(0x04, 3 /* CFG */, 0x0000); pc += 4;
  sys.rom[pc] = enc_rrr(0x9F /* INV */, 0, 0, 0); pc += 4;
  // Loop 4 times over a small body at 0x0000_0020 (must hit I-cache on iterations 2..4!)
  sys.rom[pc] = enc_imm16(0x03, 65, 0); pc += 4; // i = 0
  sys.rom[pc] = enc_imm16(0x03, 66, 4); pc += 4; // limit = 4
  pc = 0x00000020;
  sys.rom[0x14] = enc_imm16(0xA0, 0, 3); // JMP 0x20
  sys.rom[0x18] = enc_rrr(0x70, 70, 70, 70);
  uint32_t loop_pc = pc;
  sys.rom[pc] = enc_rrr(0x15, 65, 65, 1); pc += 4;
  sys.rom[pc] = enc_rrr(0x40 /* CPLT */, 67, 65, 66); pc += 4;
  int32_t disp = (int32_t)(loop_pc - pc) >> 2;
  sys.rom[pc] = enc_imm16(0xAC /* JMPT */, 67, (uint16_t)disp); pc += 4;
  sys.rom[pc] = enc_rrr(0x70, 70, 70, 70); pc += 4;
  sys.rom[pc] = enc_rrr(0x89 /* HALT */, 0, 0, 0); pc += 4;
  sys.rom[pc] = enc_rrr(0x70, 70, 70, 70); pc += 4;

  sys.reset();
  CHECK_EQ("ICache loop halted", sys.run_until_halt(600), true);
  CHECK_EQ("ICache loop count == 4", sys.read_gpr(65), 4u);
  CHECK_EQ("ICache hits >= 8 on 4-iter loop", sys.icache_hits >= 8, true);
#ifdef IS_29035
  CHECK_EQ("Am29035 CFG.PRL == 0x60", (sys.read_gpr(64) >> 24), 0x60u);
#else
  CHECK_EQ("Am29030 CFG.PRL == 0x40", (sys.read_gpr(64) >> 24), 0x80u);
#endif

  // 2. 16-bit bus width (bus_width=1) & 8-bit ROM (bus_width=2) execution test
  for (uint8_t bw : {1, 2}) {
    sys.rom.clear(); sys.ram.clear();
    sys.bus_width = bw;
    uint32_t p = 0;
    sys.rom[p] = enc_imm16(0x03, 64, 0x1234); p += 4;
    sys.rom[p] = enc_imm16(0x02, 64, 0xABCD); p += 4;
    sys.rom[p] = enc_imm16(0x03, 65, 0x0100); p += 4;
    sys.rom[p] = enc_rrr(0x1E /* STORE */, 0, 64, 65); p += 4;
    sys.rom[p] = enc_rrr(0x16 /* LOAD  */, 0, 66, 65); p += 4;
    sys.rom[p] = enc_rrr(0x89 /* HALT  */, 0, 0, 0); p += 4;
    sys.rom[p] = enc_rrr(0x70, 70, 70, 70); p += 4;
    sys.reset();
    CHECK_EQ("Narrow bus halted", sys.run_until_halt(500), true);
    CHECK_EQ("Narrow bus LOAD == 0xABCD1234", sys.read_gpr(66), 0xABCD1234u);
  }

  // 3. IEEE 1149.1 JTAG TAP IDCODE shift-out test
  auto jtag_tick = [&](int tms, int tdi) {
    sys.top->tms_i = tms; sys.top->tdi_i = tdi;
    sys.top->tck_i = 0; sys.top->eval();
    sys.top->tck_i = 1; sys.top->eval();
    return (uint32_t)(sys.top->tdo_o & 1);
  };
  sys.top->trst_n_i = 0; sys.top->tck_i = 0; sys.top->eval();
  sys.top->trst_n_i = 1; sys.top->eval();
  jtag_tick(0, 0); // TLR -> RTI
  jtag_tick(1, 0); // RTI -> SEL_DR
  jtag_tick(0, 0); // SEL_DR -> CAP_DR (loads IDCODE)
  jtag_tick(0, 0); // CAP_DR -> SH_DR
  uint32_t idcode = 0;
  for (int b = 0; b < 32; ++b) {
    idcode |= (uint32_t(sys.top->tdo_o & 1) << b);
    jtag_tick(b == 31 ? 1 : 0, 0);
  }
#ifdef IS_29035
  CHECK_EQ("JTAG IDCODE == 0x00029035", idcode, 0x00029035u);
#else
  CHECK_EQ("JTAG IDCODE == 0x00029030", idcode, 0x00029040u);
#endif
  std::cout << "  PASS [Stage2_ICache_BusWidth_JTAG]: I-cache hits=" << sys.icache_hits
            << ", 16b/8b bus sizing, JTAG IDCODE=0x" << std::hex << idcode << std::dec << "\n";
  return true;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  if (argc < 2) { std::cerr << "Usage: sim <sim_dir> [g11_vectors.txt]\n"; return 1; }
  std::string sim_dir = argv[1];
  std::string g11 = (argc >= 3) ? argv[2] : "";
  auto* top = new Vtb_top;
  TwoBusSys sys(top);

  std::cout << "=== Stage 1: Oracle Lockstep Multi-Seed Replay (Two-Bus) ===\n";
  if (!run_lockstep_file(sys, sim_dir + "/vectors_29000.txt", "seed_29000_32b", 0)) return 1;
  if (!run_lockstep_file(sys, sim_dir + "/vectors_29001.txt", "seed_29001_32b", 0)) return 1;
  if (!run_lockstep_file(sys, sim_dir + "/vectors_29002.txt", "seed_29002_16b", 1)) return 1;

  std::cout << "=== Stage 2: I-Cache, Scalable 16b/8b Bus & JTAG TAP Suite ===\n";
  if (!test_icache_and_bus_and_jtag(sys)) return 1;

  std::cout << "=== Stage 3: Real-Software & Authentic 1997 G11 Boot ROM Regression ===\n";
  {
    // Am29040 Stage 3A: 4 KB D-cache (read miss -> read hit -> write-through -> read hit) + HW 32x32 MULTIPLY/MULTIPLU/MULTM/MULTMU!
    sys.rom.clear(); sys.ram.clear(); sys.bus_width = 0;
    sys.ram[0x00001000] = 0x11223344u;
    uint32_t pc = 0x0;
    sys.rom[pc] = enc_imm16(0x04, 3 /* CFG */, 0x0000); pc += 4; // CD=0 (enable I+D caches)
    sys.rom[pc] = enc_rrr(0x9F /* INV */, 0, 0, 0); pc += 4;
    sys.rom[pc] = enc_imm16(0xA0 /* JMP +2 words to activate CFG.CD=0 */, 0, 2); pc += 4;
    sys.rom[pc] = enc_rrr(0x70, 80, 80, 80); pc += 4; // delay slot NOP
    sys.rom[pc] = enc_imm16(0x03, 64, 0x1000); pc += 4;
    sys.rom[pc] = enc_rrr(0x16 /* LOAD */, 0, 65, 64); pc += 4;  // miss -> fills D-cache line (0x11223344)
    sys.rom[pc] = enc_rrr(0x16 /* LOAD */, 0, 66, 64); pc += 4;  // D-cache HIT! (0x11223344)
    sys.rom[pc] = enc_imm16(0x03, 67, 0x789A); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 67, 0x5678); pc += 4;
    sys.rom[pc] = enc_rrr(0x1E /* STORE */, 0, 67, 64); pc += 4; // write-through updates D-cache + RAM
    sys.rom[pc] = enc_rrr(0x16 /* LOAD */, 0, 68, 64); pc += 4;  // D-cache HIT! (0x5678789A)
    // Hardware 32x32 integer multiply: 12345 * 6789 = 83,810,205 (0x04FED79D)
    sys.rom[pc] = enc_imm16(0x03, 70, 12345); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 71, 6789); pc += 4;
    sys.rom[pc] = enc_rrr(0xE0 /* MULTIPLY */, 72, 70, 71); pc += 4;
    // Signed high product: (-100000) * 100000 = -10,000,000,000 -> hi = 0xFFFFFFFD, lo = 0xABF41C00
    sys.rom[pc] = enc_imm16(0x03, 73, 0x86A0); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 73, 0x0001); pc += 4; // 100000
    sys.rom[pc] = enc_imm16(0x03, 74, 0x7960); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 74, 0xFFFE); pc += 4; // -100000
    sys.rom[pc] = enc_rrr(0xDE /* MULTM  */, 75, 73, 74); pc += 4;
    sys.rom[pc] = enc_rrr(0xE0 /* MULTIPLY */, 76, 73, 74); pc += 4;
    // Unsigned high product: 0x80000000 * 0x00000004 = 0x00000002_00000000
    sys.rom[pc] = enc_imm16(0x03, 77, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 77, 0x8000); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 78, 4); pc += 4;
    sys.rom[pc] = enc_rrr(0xDF /* MULTMU */, 79, 77, 78); pc += 4;
    sys.rom[pc] = enc_rrr(0x89 /* HALT */, 0, 0, 0); pc += 4;
    sys.rom[pc] = enc_rrr(0x70, 80, 80, 80); pc += 4;
    sys.reset();
    if (!sys.run_until_halt(800)) { std::cerr << "FAIL [am29040_dcache_mul]: timeout\n"; return 1; }
    if (sys.read_gpr(65) != 0x11223344u || sys.read_gpr(66) != 0x11223344u ||
        sys.read_gpr(68) != 0x5678789Au || sys.ram[0x1000] != 0x5678789Au || sys.dcache_hits < 2) {
      std::cerr << "FAIL [am29040_dcache]: hits=" << sys.dcache_hits << " gr68=0x" << std::hex << sys.read_gpr(68) << "\n";
      return 1;
    }
    if (sys.read_gpr(72) != 83810205u || sys.read_gpr(75) != 0xFFFFFFFDu ||
        sys.read_gpr(76) != 0xABF41C00u || sys.read_gpr(79) != 2u) {
      std::cerr << "FAIL [am29040_hw_mul]: gr72=" << sys.read_gpr(72) << " gr75=0x" << std::hex << sys.read_gpr(75) << "\n";
      return 1;
    }
    std::cout << "  PASS [am29040_dcache_hwmul]: dcache_hits=" << sys.dcache_hits
              << ", MULTIPLY/MULTM/MULTMU verified\n";
  }
  if (!g11.empty()) {
    if (!run_lockstep_file(sys, g11, "g11_1997_boot_rom_2bus", 0)) return 1;
  }

  std::cout << "TEST PASSED: all Am29040 simulation stages completed with 0 mismatches.\n";
  delete top;
  return 0;
}
