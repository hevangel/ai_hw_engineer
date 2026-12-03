#include "Vtb_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <fstream>
#include <iostream>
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

struct McuSys {
  Vtb_top* top;
  std::unordered_map<uint32_t, uint32_t> rom, ram, iomem;
  uint8_t bus_width = 0;
  uint64_t rom_cs_cnt = 0, ras_cnt = 0, pia_cs_cnt = 0, icache_hits = 0, dcache_hits = 0;

  explicit McuSys(Vtb_top* t) : top(t) {}

  uint32_t read_gpr(uint8_t idx) {
    top->obs_gpr_idx_i = idx; top->eval(); return top->obs_gpr_val_o;
  }

  void reset() {
    top->clk = 0; top->rst_n = 0; top->test_n_i = 1; top->cntl_i = 3;
    top->id_in_i = 0; top->rdy_n_i = 1; top->err_n_i = 1;
    top->bus_width_i = bus_width; top->pio_in_i = 0x5A3Cu;
    top->breq_n_i = 1; top->intr_n_i = 0xF; top->trap_n_i = 3; top->warn_n_i = 1;
    top->tck_i = 0; top->trst_n_i = 0; top->tms_i = 1; top->tdi_i = 0;
    top->obs_gpr_idx_i = 0;
    for (int i = 0; i < 4; ++i) { top->clk = 0; top->eval(); top->clk = 1; top->eval(); }
    top->rst_n = 1; top->trst_n_i = 1; top->eval();
    rom_cs_cnt = ras_cnt = pia_cs_cnt = icache_hits = dcache_hits = 0;
  }

  uint32_t mem_read_word(bool is_inst, bool ireqt, uint8_t dreqt, uint32_t addr) {
    uint32_t wa = addr & ~3u;
    if (is_inst) {
      if (ireqt) { auto it = rom.find(wa); if (it != rom.end()) return it->second; }
      auto it = ram.find(wa);
      return (it != ram.end()) ? it->second : 0x70400101u;
    }
    auto& m = (dreqt == 1) ? iomem : ((dreqt == 2) ? rom : ram);
    auto it = m.find(wa);
    return (it != m.end()) ? it->second : 0u;
  }

  void mem_write_beat(uint8_t dreqt, uint8_t opt, uint32_t addr, uint32_t wdata) {
    auto& m = (dreqt == 1) ? iomem : ram;
    uint32_t wa = addr & ~3u;
    uint32_t cur = m[wa];
#ifdef IS_29205
    bool is16 = (opt == 0);
#else
    bool is16 = (bus_width == 1 && opt == 0);
#endif
    if (is16) {
      if ((addr & 2) == 0) cur = (cur & 0x0000FFFFu) | ((wdata & 0xFFFFu) << 16);
      else                 cur = (cur & 0xFFFF0000u) | (wdata & 0xFFFFu);
    } else if (opt == 1) {
      int shift = 24 - 8 * (addr & 3);
      cur = (cur & ~(0xFFu << shift)) | (((wdata >> shift) & 0xFFu) << shift);
    } else if (opt == 2) {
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
      if (top->rom_cs_n_o != 0xF) rom_cs_cnt++;
      if (top->ras_n_o != 0xF)    ras_cnt++;
      if (top->pia_cs_n_o != 0x3F) pia_cs_cnt++;
      uint32_t a = top->a_o;
      if (top->rw_n_o) {
        uint32_t w = mem_read_word(top->is_inst_o, top->ireqt_o, top->dreqt_o, a);
#ifdef IS_29205
        bool is16 = (top->is_inst_o || top->opt_o == 0);
#else
        bool is16 = (bus_width == 1 && (top->is_inst_o || top->opt_o == 0));
#endif
        if (bus_width == 2 && top->is_inst_o) {
          int sh = 24 - 8 * (a & 3);
          top->id_in_i = (w >> sh) & 0xFFu;
        } else if (is16) {
          int sh = (a & 2) ? 0 : 16;
          top->id_in_i = (w >> sh) & 0xFFFFu;
        } else {
          top->id_in_i = w;
        }
      } else {
        mem_write_beat(top->dreqt_o, top->opt_o, a, top->id_out_o);
      }
      top->rdy_n_i = 0; top->err_n_i = 1;
    } else {
      top->rdy_n_i = 1; top->err_n_i = 1;
    }
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    if (top->icache_hit_o) icache_hits++;
    if (top->dcache_hit_o) dcache_hits++;
  }

  bool run_until_halt(int max_cyc) {
    for (int i = 0; i < max_cyc; ++i) { step_cycle(); if (top->obs_halted_o) return true; }
    return false;
  }
};

struct OracleStep {
  int step;
  uint32_t pc1, next_pc1, cps, cfg, sr, q, sp, gr126, gr114, gr96, gr97, gr105, gr110;
  int halted;
};

static bool run_lockstep_file(McuSys& sys, const std::string& path, const std::string& tag) {
  std::ifstream fin(path);
  if (!fin) { std::cerr << "Cannot open " << path << "\n"; return false; }
  sys.rom.clear(); sys.ram.clear(); sys.iomem.clear();
  sys.bus_width = 0;
  std::vector<OracleStep> steps;
  std::string line;
  while (std::getline(fin, line)) {
    if (line.rfind("ROM ", 0) == 0) { uint32_t a, v; sscanf(line.c_str(), "ROM %x %x", &a, &v); sys.rom[a] = v; }
    else if (line.rfind("RAM ", 0) == 0) { uint32_t a, v; sscanf(line.c_str(), "RAM %x %x", &a, &v); sys.ram[a] = v; }
    else if (line.rfind("STEP ", 0) == 0) {
      OracleStep s{};
      sscanf(line.c_str(), "STEP %d pc1=%x next_pc1=%x cps=%x cfg=%x sr=%x q=%x sp=%x gr126=%x gr114=%x gr96=%x gr97=%x gr105=%x gr110=%x halted=%d",
             &s.step, &s.pc1, &s.next_pc1, &s.cps, &s.cfg, &s.sr, &s.q, &s.sp,
             &s.gr126, &s.gr114, &s.gr96, &s.gr97, &s.gr105, &s.gr110, &s.halted);
      steps.push_back(s);
    }
  }
  sys.reset();
  size_t idx = 0; int idle = 0;
  while (idx < steps.size() && idle < 5000) {
    bool will_pop = sys.top->obs_exec_will_pop_o;
    uint32_t cur_pc = sys.top->obs_cur_pc_o;
    sys.step_cycle();
    if (will_pop) {
      idle = 0;
      const auto& st = steps[idx];
      if (cur_pc != st.pc1 || sys.top->obs_pc1_o != st.next_pc1) {
        std::cerr << "FAIL [" << tag << "]: PC mismatch step " << st.step << "\n"; return false;
      }
      bool lp = sys.top->obs_d_load_pending_o; uint8_t lreg = sys.top->obs_d_load_pending_reg_o;
      if ((!lp || lreg != 1) && sys.top->obs_sp_o != st.sp) { std::cerr << "FAIL SP step " << st.step << "\n"; return false; }
      if ((!lp || lreg != 126) && sys.read_gpr(126) != st.gr126) { std::cerr << "FAIL gr126 step " << st.step << "\n"; return false; }
      if ((!lp || lreg != 96) && sys.read_gpr(96) != st.gr96) { std::cerr << "FAIL gr96 step " << st.step << "\n"; return false; }
      idx++;
    } else idle++;
  }
  if (idx != steps.size()) { std::cerr << "FAIL [" << tag << "]: timeout\n"; return false; }
  std::cout << "  PASS [" << tag << "]: " << idx << " steps matched (rom_cs=" << sys.rom_cs_cnt << " ras=" << sys.ras_cnt << ")\n";
  return true;
}

static bool test_mcu_peripherals_and_jtag(McuSys& sys) {
  sys.rom.clear(); sys.ram.clear(); sys.iomem.clear();
  sys.bus_width = 0;
  uint32_t pc = 0x0;
  // Base I/O peripheral address 0x8000_0000 in gr64 (AS=1 -> rc_f=0x40 in STORE/LOAD for I/O space!)
  sys.rom[pc] = enc_imm16(0x03, 64, 0x0000); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 64, 0x8000); pc += 4;
  // 1. Read MCU_ID at 0x8000_0078 -> gr65
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x78); pc += 4;
  sys.rom[pc] = enc_rrr(0x16 /* LOAD AS=1 */, 0x40, 65, 66); pc += 4;
  // 2. PIO: set PIO_DIR=0xFFFF @ 0x10, PIO_OUT=0xA55A @ 0x14, read PIO_IN @ 0x18 -> gr67
  sys.rom[pc] = enc_imm16(0x03, 68, 0xFFFF); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x10); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E /* STORE AS=1 */, 0x40, 68, 66); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 69, 0xA55A); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x14); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E, 0x40, 69, 66); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x18); pc += 4;
  sys.rom[pc] = enc_rrr(0x16, 0x40, 67, 66); pc += 4;
  // 3. Serial loopback: SER_CTRL=0x03 @ 0x30, SER_TX=0x5C @ 0x34, read SER_RX @ 0x38 -> gr70
  sys.rom[pc] = enc_imm16(0x03, 71, 0x0003); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x30); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E, 0x40, 71, 66); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 72, 0x005C); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x34); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E, 0x40, 72, 66); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x38); pc += 4;
  sys.rom[pc] = enc_rrr(0x16, 0x40, 70, 66); pc += 4;
  // 4. Parallel port: PAR_CTRL=0x03 (IEEE-1284 ECP on 29202) @ 0x20, PAR_DATA=0x7E @ 0x24, read PAR_STAT @ 0x28 -> gr73
  sys.rom[pc] = enc_imm16(0x03, 74, 0x0003); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x20); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E, 0x40, 74, 66); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 75, 0x007E); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x24); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E, 0x40, 75, 66); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x28); pc += 4;
  sys.rom[pc] = enc_rrr(0x16, 0x40, 73, 66); pc += 4;
  // 5. DMA Ch0: CNT=3, EN=1 -> 0x0001_0003 @ 0x58, wait 6 cycles, read INT_STAT @ 0x70 -> gr76
  sys.rom[pc] = enc_imm16(0x03, 77, 0x0003); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 77, 0x0001); pc += 4;
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x58); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E, 0x40, 77, 66); pc += 4;
  for (int n = 0; n < 4; ++n) { sys.rom[pc] = enc_rrr(0x70, 80, 80, 80); pc += 4; }
  sys.rom[pc] = enc_rrr(0x15, 66, 64, 0x70); pc += 4;
  sys.rom[pc] = enc_rrr(0x16, 0x40, 76, 66); pc += 4;
  // 6. External PIA access at 0x0000_1000 (AS=1 -> pia_cs_n_o active)
  sys.rom[pc] = enc_imm16(0x03, 78, 0x1000); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E, 0x40, 72, 78); pc += 4;
  sys.rom[pc] = enc_rrr(0x89 /* HALT */, 0, 0, 0); pc += 4;
  sys.rom[pc] = enc_rrr(0x70, 80, 80, 80); pc += 4;

  sys.reset();
  CHECK_EQ("MCU periph test halted", sys.run_until_halt(800), true);
#ifdef IS_29243
  CHECK_EQ("Am29243 MCU_ID", sys.read_gpr(65), 0x00029243u);
  CHECK_EQ("Am29243 has NO video", (uint32_t)sys.top->vid_active_o, 0u);
#elif defined(IS_29245)
  CHECK_EQ("Am29245 MCU_ID", sys.read_gpr(65), 0x00029245u);
  CHECK_EQ("Am29245 has NO D-cache", sys.dcache_hits, 0u);
#else
  CHECK_EQ("Am29240 MCU_ID", sys.read_gpr(65), 0x00029240u);
#endif
  CHECK_EQ("16-bit PIO_OUT", (uint32_t)sys.top->pio_out_o, 0xA55Au);
  CHECK_EQ("16-bit PIO_IN", sys.read_gpr(67), 0x5A3Cu);
  CHECK_EQ("Serial loopback RX == 0x5C", sys.read_gpr(70), 0x5Cu);
  CHECK_EQ("Parallel data == 0x7E", (uint32_t)sys.top->par_data_o, 0x7Eu);
  CHECK_EQ("DMA Ch0 TC IRQ bit0 set", (sys.read_gpr(76) & 1u), 1u);
  CHECK_EQ("External PIA CS fired", sys.pia_cs_cnt >= 1, true);

  // JTAG IDCODE shift-out
  auto jtag_tick = [&](int tms, int tdi) {
    sys.top->tms_i = tms; sys.top->tdi_i = tdi;
    sys.top->tck_i = 0; sys.top->eval(); sys.top->tck_i = 1; sys.top->eval();
  };
  sys.top->trst_n_i = 0; sys.top->tck_i = 0; sys.top->eval(); sys.top->trst_n_i = 1; sys.top->eval();
  jtag_tick(0, 0); jtag_tick(1, 0); jtag_tick(0, 0); jtag_tick(0, 0);
  uint32_t idc = 0;
  for (int b = 0; b < 32; ++b) { idc |= (uint32_t(sys.top->tdo_o & 1) << b); jtag_tick(b == 31 ? 1 : 0, 0); }
  CHECK_EQ("JTAG IDCODE matches MCU_ID", idc, sys.read_gpr(65));
  std::cout << "  PASS [Stage2_MCU_Peripherals_JTAG]: ID=0x" << std::hex << idc << std::dec
            << ", PIO/Serial/Parallel/DMA/PIA-CS/JTAG verified\n";
  return true;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  if (argc < 2) return 1;
  std::string sim_dir = argv[1];
  std::string g11 = (argc >= 3) ? argv[2] : "";
  auto* top = new Vtb_top;
  McuSys sys(top);

  std::cout << "=== Stage 1: Oracle Lockstep Multi-Seed Replay ===\n";
  if (!run_lockstep_file(sys, sim_dir + "/vectors_29000.txt", "seed_29000")) return 1;
  if (!run_lockstep_file(sys, sim_dir + "/vectors_29001.txt", "seed_29001")) return 1;
  if (!run_lockstep_file(sys, sim_dir + "/vectors_29002.txt", "seed_29002")) return 1;

  std::cout << "=== Stage 2: On-Chip MCU Peripherals, Chip-Selects & JTAG Suite ===\n";
  if (!test_mcu_peripherals_and_jtag(sys)) return 1;

  std::cout << "=== Stage 3: Real-Software & Authentic 1997 G11 Boot ROM Regression ===\n";
#ifdef IS_29245
  if (!run_lockstep_file(sys, sim_dir + "/sw_vectors.txt", "sw_benchmark_29245")) return 1;
#else
  {
    // Am29240 / Am29243: 4-KB I-cache + D-cache + HW 32x32 MULTIPLY + 4-ch DMA (Ch2)
    sys.rom.clear(); sys.ram.clear(); sys.ram[0x1000] = 0x13572468u;
    uint32_t pc = 0x0;
    sys.rom[pc] = enc_imm16(0x04, 3 /* CFG */, 0x0000); pc += 4;
    sys.rom[pc] = enc_rrr(0x9F /* INV */, 0, 0, 0); pc += 4;
    sys.rom[pc] = enc_imm16(0xA0, 0, 2); pc += 4;
    sys.rom[pc] = enc_rrr(0x70, 80, 80, 80); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 64, 0x1000); pc += 4;
    sys.rom[pc] = enc_rrr(0x16, 0, 65, 64); pc += 4; // D-cache miss
    sys.rom[pc] = enc_rrr(0x16, 0, 66, 64); pc += 4; // D-cache HIT!
    sys.rom[pc] = enc_imm16(0x03, 70, 12345); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 71, 6789); pc += 4;
    sys.rom[pc] = enc_rrr(0xE0 /* MULTIPLY */, 72, 70, 71); pc += 4;
    sys.rom[pc] = enc_rrr(0x89 /* HALT */, 0, 0, 0); pc += 4;
    sys.rom[pc] = enc_rrr(0x70, 80, 80, 80); pc += 4;
    sys.reset();
    if (!sys.run_until_halt(800) || sys.read_gpr(66) != 0x13572468u || sys.dcache_hits < 1 || sys.read_gpr(72) != 83810205u) {
      std::cerr << "FAIL [29240/43 dcache+hwmul]: hits=" << sys.dcache_hits << " mul=" << sys.read_gpr(72) << "\n"; return 1;
    }
    std::cout << "  PASS [29240_43_dcache_hwmul]: dcache_hits=" << sys.dcache_hits << ", MULTIPLY=83810205\n";
  }
#endif
  if (!g11.empty()) {
    if (!run_lockstep_file(sys, g11, "g11_1997_boot_rom_mcu")) return 1;
  }

  std::cout << "TEST PASSED: all Am29240/243/245 simulation stages completed with 0 mismatches.\n";
  delete top;
  return 0;
}
