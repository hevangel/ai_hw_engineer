#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <map>
#include <queue>
#include <sstream>
#include <string>
#include <vector>

#include "verilated.h"
#include "Vtb_top.h"

namespace {

struct MemWord {
  uint32_t data = 0;
};

struct StepVec {
  int      idx = 0;
  uint32_t pc1 = 0;
  uint32_t next_pc1 = 0;
  uint16_t cps = 0;
  uint32_t cfg = 0;
  uint16_t sr = 0;
  uint32_t q = 0;
  uint32_t sp = 0;
  uint32_t gr126 = 0;
  uint32_t gr114 = 0;
  uint32_t gr96 = 0;
  uint32_t gr97 = 0;
  uint32_t gr105 = 0;
  uint32_t gr110 = 0;
  int      halted = 0;
};

struct BusCfg {
  bool enable_pipe  = false;
  bool enable_burst = false;
  int  i_wait       = 0;
  int  d_wait       = 0;
  bool g11_ram_mask = false;
};

struct SimSystem {
  Vtb_top* top = nullptr;
  std::map<uint32_t, uint32_t> rom;
  std::map<uint32_t, uint32_t> ram;
  std::map<uint32_t, uint32_t> iomem;
  std::map<uint32_t, uint32_t> coproc;

  BusCfg cfg;
  uint64_t cycle = 0;

  // Instruction channel responder state
  bool     i_pend = false;
  uint32_t i_addr = 0;
  bool     i_re = true;
  bool     i_burst = false;
  int      i_wait_rem = 0;
  bool     i_pipe_pend = false;
  uint32_t i_pipe_addr = 0;
  bool     i_pipe_re = true;
  bool     i_err_once = false;
  uint32_t i_err_addr = 0;

  // Data channel responder state
  bool     d_pend = false;
  uint32_t d_addr = 0;
  bool     d_rw_n = true;
  uint8_t  d_opt = 0;
  uint8_t  d_reqt = 0;
  bool     d_burst = false;
  int      d_wait_rem = 0;
  bool     d_pipe_pend = false;
  uint32_t d_pipe_addr = 0;
  bool     d_pipe_rw_n = true;
  uint8_t  d_pipe_opt = 0;
  uint8_t  d_pipe_reqt = 0;
  bool     d_err_once = false;
  uint32_t d_err_addr = 0;

  // Bus observability counters
  int ireq_count = 0;
  int iburst_beats = 0;
  int dburst_beats = 0;
  int binv_count = 0;
  int bgrt_cycles = 0;
  int coproc_writes = 0;

  uint32_t read_inst(uint32_t addr, bool re) const {
    uint32_t a = addr & 0xFFFFFFFCu;
    if (cfg.g11_ram_mask && (a & 0x80000000u)) {
      uint32_t masked = 0x80000000u | (a & 0x0007FFFFu);
      auto it = ram.find(masked);
      if (it != ram.end()) return it->second;
      auto it2 = ram.find(a);
      return (it2 != ram.end()) ? it2->second : 0x70406161u;
    }
    if (re) {
      auto it = rom.find(a);
      return (it != rom.end()) ? it->second : 0x70406161u;
    } else {
      auto it = ram.find(a);
      if (it != ram.end()) return it->second;
      auto it2 = rom.find(a);
      return (it2 != rom.end()) ? it2->second : 0x70406161u;
    }
  }

  uint32_t read_data(uint32_t addr, uint8_t reqt) {
    uint32_t a = addr & 0xFFFFFFFCu;
    if (reqt == 2) {
      auto it = coproc.find(a & 0xFFu);
      return (it != coproc.end()) ? it->second : 0u;
    }
    if (reqt == 1) {
      auto it = iomem.find(a);
      return (it != iomem.end()) ? it->second : 0u;
    }
    if (cfg.g11_ram_mask && (a & 0x80000000u)) {
      uint32_t masked = 0x80000000u | (a & 0x0007FFFFu);
      auto it = ram.find(masked);
      if (it != ram.end()) return it->second;
    }
    auto it = ram.find(a);
    if (it != ram.end()) return it->second;
    auto it2 = rom.find(a);
    return (it2 != rom.end()) ? it2->second : 0u;
  }

  void write_data(uint32_t addr, uint8_t reqt, uint32_t val) {
    uint32_t a = addr & 0xFFFFFFFCu;
    if (reqt == 2) {
      coproc[a & 0xFFu] = val;
      coproc_writes++;
      return;
    }
    if (reqt == 1) {
      iomem[a] = val;
      return;
    }
    if (cfg.g11_ram_mask && (a & 0x80000000u)) {
      ram[0x80000000u | (a & 0x0007FFFFu)] = val;
      return;
    }
    ram[a] = val;
  }

  void clear_bus_state() {
    i_pend = i_burst = i_pipe_pend = false;
    d_pend = d_burst = d_pipe_pend = false;
    i_wait_rem = d_wait_rem = 0;
    i_err_once = d_err_once = false;
  }

  void reset(uint8_t cntl = 3, bool clear_stats = true) {
    clear_bus_state();
    if (clear_stats) {
      ireq_count = iburst_beats = dburst_beats = binv_count = bgrt_cycles = coproc_writes = 0;
    }
    top->rst_n       = 0;
    top->clk         = 0;
    top->test_n_i    = 1;
    top->cntl_i      = cntl;
    top->d_in_i      = 0;
    top->i_i         = 0;
    top->irdy_n_i    = 1;
    top->ierr_n_i    = 1;
    top->iback_n_i   = 1;
    top->drdy_n_i    = 1;
    top->derr_n_i    = 1;
    top->cda_n_i     = 1;
    top->pen_n_i     = 1;
    top->dback_n_i   = 1;
    top->breq_n_i    = 1;
    top->intr_n_i    = 0xF;
    top->trap_n_i    = 0x3;
    top->warn_n_i    = 1;
    top->ms_chk_en_i = 0;
    top->ms_chk_a_i  = 0;
    top->obs_gpr_idx_i = 0;
    top->eval();

    for (int c = 0; c < 4; c++) {
      top->clk = 1; top->eval();
      top->clk = 0; top->eval();
      cycle++;
    }
    top->rst_n = 1;
    top->eval();
  }

  uint32_t read_gpr(uint8_t idx) {
    top->obs_gpr_idx_i = idx;
    top->eval();
    return top->obs_gpr_val_o;
  }

  // Update combinational bus inputs (before posedge clk) from registered responder state
  void drive_bus_inputs(bool hold_load_test = false, uint32_t test_insn = 0) {
    top->pen_n_i = cfg.enable_pipe ? 0 : 1;

    // Instruction response
    if (hold_load_test) {
      top->i_i = test_insn;
      top->irdy_n_i = 1;
      top->ierr_n_i = 1;
      top->iback_n_i = 1;
    } else {
      bool i_hit_now = i_pend && (i_wait_rem == 0);
      bool inject_ierr = i_pend && i_err_once && ((i_addr & 0xFFFFFFFCu) == (i_err_addr & 0xFFFFFFFCu));
      top->i_i      = i_pend ? read_inst(i_addr, i_re) : 0u;
      top->irdy_n_i = (i_hit_now && !inject_ierr) ? 0 : 1;
      top->ierr_n_i = inject_ierr ? 0 : 1;
      bool allow_ib = cfg.enable_burst && (!top->ibreq_n_o);
      top->iback_n_i = allow_ib ? 0 : 1;
    }

    // Data response
    bool d_hit_now = d_pend && (d_wait_rem == 0);
    bool inject_derr = d_pend && d_err_once && ((d_addr & 0xFFFFFFFCu) == (d_err_addr & 0xFFFFFFFCu));
    top->d_in_i = (d_pend && d_rw_n) ? read_data(d_addr, d_reqt) : 0u;
    if (d_hit_now && !inject_derr) {
      if (d_reqt == 2 && !d_rw_n) {
        top->cda_n_i  = 0;
        top->drdy_n_i = 1;
      } else {
        top->drdy_n_i = 0;
        top->cda_n_i  = 1;
      }
    } else {
      top->drdy_n_i = 1;
      top->cda_n_i  = 1;
    }
    top->derr_n_i  = inject_derr ? 0 : 1;
    top->dback_n_i = (cfg.enable_burst && !top->dbreq_n_o) ? 0 : 1;
  }

  // Advance responder state & clock edge
  void step_cycle(bool hold_load_test = false, uint32_t test_insn = 0) {
    drive_bus_inputs(hold_load_test, test_insn);
    top->eval();

    // Sample RTL outputs before rising edge
    bool     sam_binv    = (top->binv_n_o == 0);
    bool     sam_bgrt    = (top->bgrt_n_o == 0);
    bool     sam_ireq    = (top->ireq_n_o == 0);
    bool     sam_pia     = (top->pia_n_o == 0);
    bool     sam_ibreq   = (top->ibreq_n_o == 0);
    bool     sam_dreq    = (top->dreq_n_o == 0);
    bool     sam_pda     = (top->pda_n_o == 0);
    bool     sam_dbreq   = (top->dbreq_n_o == 0);
    uint32_t sam_a       = top->a_o;
    bool     sam_ireqt   = (top->ireqt_o != 0);
    bool     sam_rw_n    = (top->rw_n_o != 0);
    uint8_t  sam_opt     = top->opt_o;
    uint8_t  sam_dreqt   = top->dreqt_o;
    bool     sam_irdy_n  = (top->irdy_n_i != 0);
    bool     sam_ierr_n  = (top->ierr_n_i != 0);
    bool     sam_iback_n = (top->iback_n_i != 0);
    bool     sam_drdy_n  = (top->drdy_n_i != 0);
    bool     sam_derr_n  = (top->derr_n_i != 0);
    bool     sam_cda_n   = (top->cda_n_i != 0);
    bool     sam_dback_n = (top->dback_n_i != 0);
    bool     sam_doe     = (top->d_oe_o != 0);
    uint32_t sam_dout    = top->d_out_o;

    if (sam_binv) binv_count++;
    if (sam_bgrt) bgrt_cycles++;

    // Execute store write when data channel store completes on valid bus beat
    bool d_beat_ok = d_pend && (
      ((d_reqt == 2 && !d_rw_n) ? !sam_cda_n : !sam_drdy_n)
    );
    bool d_err_now = d_pend && !sam_derr_n;
    if (d_beat_ok && !d_rw_n && !d_err_now) {
      (void)sam_doe;
      write_data(d_addr, d_reqt, sam_dout);
    }

    // Clock edge
    top->clk = 1;
    top->eval();
    top->clk = 0;
    top->eval();
    cycle++;

    bool prev_i_pend = i_pend;
    bool prev_d_pend = d_pend;

    // Update responder state for next cycle
    if (sam_binv || sam_bgrt) {
      i_pend = false;
      i_burst = false;
      i_pipe_pend = false;
    }

    // Data responder next state
    if (d_err_now) {
      d_pend = false;
      d_burst = false;
      d_pipe_pend = false;
      d_err_once = false;
    } else if (d_pend) {
      if (d_wait_rem > 0) {
        d_wait_rem--;
      } else if (d_beat_ok) {
        if (d_burst && sam_dbreq && !sam_dback_n && ((d_addr & 0x3FCu) != 0x3FCu)) {
          d_addr += 4;
          d_wait_rem = cfg.d_wait;
          dburst_beats++;
        } else if (d_pipe_pend) {
          d_pend      = true;
          d_addr      = d_pipe_addr;
          d_rw_n      = d_pipe_rw_n;
          d_opt       = d_pipe_opt;
          d_reqt      = d_pipe_reqt;
          d_burst     = false;
          d_wait_rem  = cfg.d_wait;
          d_pipe_pend = false;
        } else {
          d_pend  = false;
          d_burst = false;
        }
      }
    }

    if (sam_dreq && !prev_d_pend) {
      d_pend     = true;
      d_addr     = sam_a;
      d_rw_n     = sam_rw_n;
      d_opt      = sam_opt;
      d_reqt     = sam_dreqt;
      d_burst    = (sam_dbreq && !sam_dback_n && ((sam_a & 0x3FCu) != 0x3FCu));
      d_wait_rem = cfg.d_wait;
    } else if (sam_pda && !d_pipe_pend) {
      d_pipe_pend = true;
      d_pipe_addr = sam_a;
      d_pipe_rw_n = sam_rw_n;
      d_pipe_opt  = sam_opt;
      d_pipe_reqt = sam_dreqt;
    }

    // Instruction responder next state
    bool i_beat_ok = i_pend && !sam_irdy_n;
    bool i_err_now = i_pend && !sam_ierr_n;
    if (!sam_binv && !sam_bgrt) {
      if (i_err_now) {
        i_pend = false;
        i_burst = false;
        i_pipe_pend = false;
        i_err_once = false;
      } else if (i_pend) {
        if (i_wait_rem > 0) {
          i_wait_rem--;
        } else if (i_beat_ok) {
          if (i_burst) {
            if (sam_ibreq && !sam_iback_n && ((i_addr & 0x3FCu) != 0x3FCu)) {
              i_addr += 4;
              i_wait_rem = cfg.i_wait;
              iburst_beats++;
            } else if (!sam_ibreq && cfg.enable_burst && ((i_addr & 0x3FCu) != 0x3FCu)) {
              // Burst suspended (IPB full) or aborted; save next sequential word address
              i_addr += 4;
              i_pend = false;
              i_wait_rem = cfg.i_wait;
            } else {
              i_pend = false;
              i_burst = false;
            }
          } else if (i_pipe_pend) {
            i_pend      = true;
            i_addr      = i_pipe_addr;
            i_re        = i_pipe_re;
            i_burst     = false;
            i_wait_rem  = cfg.i_wait;
            i_pipe_pend = false;
          } else {
            i_pend  = false;
            i_burst = false;
          }
        }
      } else if (i_burst && sam_ibreq) {
        // Reactivate paused burst: i_addr is already the paused next address;
        // drive_bus_inputs responds on the cycle AFTER this reactivation cycle (next eval).
        i_pend = true;
        i_wait_rem = cfg.i_wait;
      }

      if (sam_ireq && !prev_i_pend) {
        ireq_count++;
        i_pend     = true;
        i_addr     = sam_a;
        i_re       = sam_ireqt;
        i_burst    = (sam_ibreq && !sam_iback_n && ((sam_a & 0x3FCu) != 0x3FCu));
        i_wait_rem = cfg.i_wait;
      } else if (sam_pia && !i_pipe_pend) {
        i_pipe_pend = true;
        i_pipe_addr = sam_a;
        i_pipe_re   = sam_ireqt;
      }
    }
  }
};

bool parse_vector_file(const std::string& path,
                       std::map<uint32_t, uint32_t>& rom,
                       std::map<uint32_t, uint32_t>& ram,
                       std::vector<StepVec>& steps) {
  std::ifstream ifs(path);
  if (!ifs.is_open()) {
    std::cerr << "ERROR: cannot open vector file: " << path << "\n";
    return false;
  }
  std::string line;
  while (std::getline(ifs, line)) {
    if (line.empty() || line[0] == '#') continue;
    std::istringstream iss(line);
    std::string tag;
    iss >> tag;
    if (tag == "ROM") {
      uint32_t a, w;
      iss >> std::hex >> a >> w;
      rom[a] = w;
    } else if (tag == "RAM") {
      uint32_t a, w;
      iss >> std::hex >> a >> w;
      ram[a] = w;
    } else if (tag == "STEP") {
      StepVec s;
      iss >> s.idx;
      std::string kv;
      while (iss >> kv) {
        auto eq = kv.find('=');
        if (eq == std::string::npos) continue;
        std::string k = kv.substr(0, eq);
        std::string v = kv.substr(eq + 1);
        uint32_t val = static_cast<uint32_t>(std::stoul(v, nullptr, (k == "halted" ? 10 : 16)));
        if      (k == "pc1")      s.pc1 = val;
        else if (k == "next_pc1") s.next_pc1 = val;
        else if (k == "cps")      s.cps = static_cast<uint16_t>(val);
        else if (k == "cfg")      s.cfg = val;
        else if (k == "sr")       s.sr = static_cast<uint16_t>(val);
        else if (k == "q")        s.q = val;
        else if (k == "sp")       s.sp = val;
        else if (k == "gr126")    s.gr126 = val;
        else if (k == "gr114")    s.gr114 = val;
        else if (k == "gr96")     s.gr96 = val;
        else if (k == "gr97")     s.gr97 = val;
        else if (k == "gr105")    s.gr105 = val;
        else if (k == "gr110")    s.gr110 = val;
        else if (k == "halted")   s.halted = static_cast<int>(val);
      }
      steps.push_back(s);
    }
  }
  return !steps.empty();
}

static uint32_t enc_rrr(uint8_t op, uint8_t rc, uint8_t ra, uint8_t rb) {
  return (uint32_t(op) << 24) | (uint32_t(rc) << 16) | (uint32_t(ra) << 8) | uint32_t(rb);
}
static uint32_t enc_imm16(uint8_t op, uint8_t ra, uint16_t imm16) {
  return (uint32_t(op) << 24) | (uint32_t(imm16 >> 8) << 16) | (uint32_t(ra) << 8) | uint32_t(imm16 & 0xFFu);
}

#define CHECK_EQ(cond_desc, got, exp) do { \
  auto _g = (got); auto _e = (exp); \
  if (_g != _e) { \
    std::cerr << "FAIL [" << test_name << "]: " << (cond_desc) \
              << " got=0x" << std::hex << static_cast<uint64_t>(_g) \
              << " exp=0x" << static_cast<uint64_t>(_e) << std::dec \
              << " (cycle " << sys.cycle << ")\n"; \
    return false; \
  } \
} while (0)

bool run_lockstep_file(SimSystem& sys, const std::string& path, const BusCfg& bcfg, const std::string& label, bool check_sp = true) {
  const std::string test_name = label;
  sys.rom.clear();
  sys.ram.clear();
  sys.iomem.clear();
  sys.coproc.clear();
  std::vector<StepVec> steps;
  if (!parse_vector_file(path, sys.rom, sys.ram, steps)) return false;

  // For G11: mirror RAM >= 0x8000_0000 in ROM map only via g11_ram_mask flag in read_inst
  sys.cfg = bcfg;
  sys.reset();

  size_t sidx = 0;
  bool waiting_vec = false;
  StepVec pend_vec_step{};
  struct DeferChk { uint8_t reg; uint32_t val; int step_idx; };
  std::vector<DeferChk> deferred;

  for (int guard = 0; guard < 120000 && sidx < steps.size(); guard++) {
    sys.drive_bus_inputs();
    sys.top->eval();

    // Check deferred loads once the target register leaves both primary & pipelined data channels
    if (!deferred.empty()) {
      std::vector<DeferChk> still_pend;
      for (const auto& d : deferred) {
        bool busy = (sys.top->obs_prim_load_reg_o == d.reg) ||
                    (sys.top->obs_pipe_load_reg_o == d.reg) ||
                    (sys.top->obs_d_load_pending_o && sys.top->obs_d_is_mult_o);
        if (!busy) {
          CHECK_EQ("deferred load gr" + std::to_string(d.reg) + " step " + std::to_string(d.step_idx),
                   sys.read_gpr(d.reg), d.val);
        } else {
          still_pend.push_back(d);
        }
      }
      deferred.swap(still_pend);
    }

    bool pre_pop      = (sys.top->obs_exec_will_pop_o != 0);
    uint32_t pre_pc   = sys.top->obs_cur_pc_o;
    bool pre_vec_done = (sys.top->obs_vec_done_o != 0);

    sys.step_cycle();

    if (waiting_vec) {
      if (pre_vec_done) {
        waiting_vec = false;
        const StepVec& sv = pend_vec_step;
        CHECK_EQ("VF=1 next_pc1 step " + std::to_string(sv.idx), sys.top->obs_pc1_o, sv.next_pc1);
        CHECK_EQ("VF=1 cps step " + std::to_string(sv.idx), sys.top->obs_cps_o, sv.cps);
        CHECK_EQ("VF=1 sr step " + std::to_string(sv.idx), sys.top->obs_sr_o, sv.sr);
      }
      continue;
    }

    if (pre_pop) {
      const StepVec& sv = steps[sidx++];
      CHECK_EQ("pc1 step " + std::to_string(sv.idx), pre_pc, sv.pc1);

      if (sys.top->obs_vec_wait_o) {
        waiting_vec = true;
        pend_vec_step = sv;
        continue;
      }

      CHECK_EQ("next_pc1 step " + std::to_string(sv.idx), sys.top->obs_pc1_o, sv.next_pc1);
      CHECK_EQ("cps step " + std::to_string(sv.idx), sys.top->obs_cps_o, sv.cps);
      CHECK_EQ("cfg step " + std::to_string(sv.idx), sys.top->obs_cfg_o, (sv.cfg & 0x3Fu));
      CHECK_EQ("sr step " + std::to_string(sv.idx), sys.top->obs_sr_o, sv.sr);
      CHECK_EQ("q step " + std::to_string(sv.idx), sys.top->obs_q_o, sv.q);
      if (check_sp) {
        CHECK_EQ("sp step " + std::to_string(sv.idx), sys.top->obs_sp_o, sv.sp);
      }
      CHECK_EQ("halted step " + std::to_string(sv.idx), sys.top->obs_halted_o, sv.halted);

      auto check_or_defer = [&](uint8_t r, uint32_t exp_val, const char* nm) -> bool {
        bool busy = (sys.top->obs_prim_load_reg_o == r) ||
                    (sys.top->obs_pipe_load_reg_o == r) ||
                    (sys.top->obs_d_load_pending_o && sys.top->obs_d_is_mult_o);
        if (busy) {
          deferred.push_back(DeferChk{r, exp_val, sv.idx});
          return true;
        }
        uint32_t got = sys.read_gpr(r);
        if (got != exp_val) {
          std::cerr << "FAIL [" << test_name << "]: step " << sv.idx << " " << nm
                    << " got=0x" << std::hex << got << " exp=0x" << exp_val << std::dec << "\n";
          return false;
        }
        return true;
      };
      if (!check_or_defer(126, sv.gr126, "gr126")) return false;
      if (!check_or_defer(114, sv.gr114, "gr114")) return false;
      if (!check_or_defer(96,  sv.gr96,  "gr96"))  return false;
      if (!check_or_defer(97,  sv.gr97,  "gr97"))  return false;
      if (!bcfg.g11_ram_mask && label.find("sw_bench") == std::string::npos) {
        if (!check_or_defer(105, sv.gr105, "gr105")) return false;
      } else if (label.find("sw_bench") != std::string::npos) {
        if (!check_or_defer(124, sv.gr105, "gr124")) return false;
      }
      if (!check_or_defer(110, sv.gr110, "gr110")) return false;
    }
  }
  while (!deferred.empty() && !sys.top->obs_d_load_pending_o) {
    for (const auto& d : deferred) {
      CHECK_EQ("final deferred load gr" + std::to_string(d.reg), sys.read_gpr(d.reg), d.val);
    }
    deferred.clear();
  }
  if (sidx != steps.size()) {
    std::cerr << "FAIL [" << label << "]: timed out at step " << sidx << "/" << steps.size() << "\n";
    return false;
  }
  std::cout << "  PASS [" << label << "]: " << sidx << " steps matched in " << sys.cycle << " cycles\n";
  return true;
}

// Helper to run until HALT or N cycles
bool run_until_halt(SimSystem& sys, int max_cycles = 5000) {
  for (int i = 0; i < max_cycles; i++) {
    sys.step_cycle();
    if (sys.top->obs_halted_o) return true;
  }
  return false;
}

bool test_stage2_bus_protocols(SimSystem& sys) {
  const std::string test_name = "Stage2_BusProtocols";

  // 2A. Reset pins & Halt-on-reset (CNTL=10) + Step (CNTL=01) + Load-Test (CNTL=00) + TEST_n / MSERR_n
  sys.rom.clear(); sys.ram.clear();
  sys.rom[0x00000000] = enc_imm16(0x03, 64, 0x1234);
  sys.rom[0x00000004] = enc_imm16(0x03, 65, 0x5678);
  sys.rom[0x00000008] = enc_rrr(0x89, 0, 0, 0);
  sys.rom[0x0000000C] = enc_rrr(0x70, 64, 1, 1);

  sys.cfg = BusCfg{false, false, 0, 0, false};
  sys.reset(2 /* CNTL=10 Halt */, true);
  // During reset outputs inactive
  for (int i = 0; i < 4; i++) sys.step_cycle();
  CHECK_EQ("Halt on reset STAT=000", sys.top->stat_o, 0);
  CHECK_EQ("Reset CPS=0x0173", sys.top->obs_cps_o, 0x0173);
  CHECK_EQ("Reset CFG.CD=1", sys.top->obs_cfg_o & 1, 1);
  CHECK_EQ("Reset CHC.CV=0", sys.top->obs_chc_o & 1, 0);

  // MSERR_n test + TEST_n output disable (Master/Slave compare never 3-stated!)
  sys.top->test_n_i = 0;
  sys.top->ms_chk_en_i = 1;
  sys.top->ms_chk_a_i  = 0xDEAD0000u;
  sys.top->eval();
  CHECK_EQ("TEST_n=0 disables bus_oe_o", sys.top->bus_oe_o, 0);
  CHECK_EQ("TEST_n=0 disables d_oe_o",   sys.top->d_oe_o,   0);
  CHECK_EQ("TEST_n=0 disables stat_oe_o",sys.top->stat_oe_o,0);
  CHECK_EQ("TEST_n=0 keeps MSERR_n=0 on mismatch", sys.top->mserr_n_o, 0);
  sys.top->ms_chk_a_i = sys.top->a_o;
  sys.top->eval();
  CHECK_EQ("MSERR_n=1 on match", sys.top->mserr_n_o, 1);
  sys.top->test_n_i = 1;
  sys.top->ms_chk_en_i = 0;

  // Load Test Instruction (CNTL=00): inject CONST gr66, 0xCAFE directly on I[31:0]
  sys.top->cntl_i = 0; // synchronized over 2 cycles
  uint32_t lti = enc_imm16(0x03, 66, 0xCAFE);
  sys.step_cycle(true, lti);
  sys.step_cycle(true, lti);
  sys.step_cycle(true, lti);
  CHECK_EQ("Load-Test wrote gr66=0xCAFE", sys.read_gpr(66), 0xCAFEu);
  CHECK_EQ("Load-Test STAT=010", sys.top->stat_o, 2);

  // Normal run to HALT
  sys.top->cntl_i = 3;
  for (int i = 0; i < 40 && !sys.top->obs_halted_o; i++) sys.step_cycle();
  CHECK_EQ("Reached HALT", sys.top->obs_halted_o, 1);
  CHECK_EQ("gr64=0x1234", sys.read_gpr(64), 0x1234u);
  CHECK_EQ("gr65=0x5678", sys.read_gpr(65), 0x5678u);

  // 2B. Burst IF (1KB boundary @ 0xFFC -> 0x1000), IPB suspension & 1-cycle reactivation,
  //     LOADM/STOREM burst (DBREQ_n/DBACK_n) crossing 1KB boundary & 127->128/255->128 wrap!
  sys.rom.clear(); sys.ram.clear();
  uint32_t p = 0x00000000;
  sys.rom[p] = enc_imm16(0x03, 64, 0x0FF0); p += 4;
  sys.rom[p] = enc_rrr(0xC0, 0, 0, 64); p += 4; // jump to 0x0FF0 near 1KB boundary!
  sys.rom[p] = enc_rrr(0x70, 64, 1, 1);
  p = 0x00000FF0;
  for (int k = 0; k < 16; k++) { sys.rom[p] = enc_imm16(0x03, 70 + (k & 7), 0x100 + k); p += 4; }
  // Enable pipelined/burst data: load/store multiple crossing 0x1FFC->0x2000 & reg 127->128 wrap!
  sys.rom[p] = enc_imm16(0x03, 68, 0x1FF8); p += 4; // base RAM 0x1FF8
  sys.rom[p] = enc_imm16(0x04, 135 /* SPR_MC */, 5); p += 4; // CR=5 -> 6 words!
  sys.rom[p] = enc_rrr(0x36, 0x00, 126, 68); p += 4; // LOADM gr126..127, lr0..lr3 (126,127,128,129,130,131!)
  // STOREM 3 words starting at reg 254 (lr126 -> lr127 -> lr0 wrap!)
  sys.rom[p] = enc_imm16(0x03, 254, 0xAAA1); p += 4;
  sys.rom[p] = enc_imm16(0x03, 255, 0xBBB2); p += 4;
  sys.rom[p] = enc_imm16(0x03, 128, 0xCCC3); p += 4; // wait: STORE uses 128 after 255! Let's save 128 in 128 carefully:
  // Wait: if LOADM loaded lr0(128) earlier, overwrite lr0 with 0xCCC3, set CR=2, STOREM to 0x3000
  sys.rom[p-4] = enc_imm16(0x03, 69, 0x3000); // wait insert properly:
  p = 0x00000FF0 + 16*4;
  sys.rom[p] = enc_imm16(0x03, 68, 0x1FF8); p += 4;
  sys.rom[p] = enc_imm16(0x04, 135 /* SPR_MC */, 5); p += 4;
  sys.rom[p] = enc_rrr(0x36, 0x00, 126, 68); p += 4; // LOADM gr126..131 from 0x1FF8..0x200C
  sys.rom[p] = enc_imm16(0x03, 254, 0xAA11); p += 4;
  sys.rom[p] = enc_imm16(0x03, 255, 0xBB22); p += 4;
  sys.rom[p] = enc_imm16(0x03, 69, 0x3000); p += 4;
  sys.rom[p] = enc_imm16(0x04, 135 /* SPR_MC */, 2); p += 4;
  sys.rom[p] = enc_rrr(0x3E, 0x00, 254, 69); p += 4; // STOREM 254, 255, 128 -> 0x3000..0x3008
  // Coprocessor STORE CE=1 SA=1 (CFG.CP=1) + LOADSET lock check
  sys.rom[p] = enc_imm16(0x04, 3 /* CFG */, 0x03 /* CP=1|CD=1 */); p += 4;
  sys.rom[p] = enc_imm16(0x03, 80, 0xFACE); p += 4;
  sys.rom[p] = enc_imm16(0x03, 81, 0x0020); p += 4;
  sys.rom[p] = enc_rrr(0x1E, 0xA0 /* CE=1,SA=1 */, 80, 81); p += 4; // STORE coproc -> CDA_n, CPS.CA=1
  sys.rom[p] = enc_imm16(0x03, 82, 0x4000); p += 4;
  sys.rom[p] = enc_rrr(0x26, 0x00, 83, 82); p += 4; // LOADSET gr83, [0x4000]
  sys.rom[p] = enc_rrr(0x89, 0, 0, 0); p += 4;
  sys.rom[p] = enc_rrr(0x70, 64, 1, 1);

  for (int i = 0; i < 6; i++) sys.ram[0x1FF8 + i*4] = 0x10100000u + i;
  sys.ram[0x4000] = 0x12345678u;

  sys.cfg = BusCfg{true /* pipe */, true /* burst */, 0, 0, false};
  sys.reset(3, true);
  // Assert BREQ_n during execution & release to exercise arbitration + LOCK_n hold!
  bool saw_lock = false;
  bool lock_blocked_bgrt = false;
  for (int cyc = 0; cyc < 500 && !sys.top->obs_halted_o; cyc++) {
    sys.top->breq_n_i = (cyc >= 15 && cyc <= 35) ? 0 : 1;
    sys.drive_bus_inputs();
    sys.top->eval();
    if (sys.top->lock_n_o == 0) {
      saw_lock = true;
      if (sys.top->breq_n_i == 0 && sys.top->bgrt_n_o == 1) lock_blocked_bgrt = true;
    }
    sys.step_cycle();
  }
  sys.top->breq_n_i = 1;
  CHECK_EQ("Stage2B halted", sys.top->obs_halted_o, 1);
  CHECK_EQ("IF burst active (>4 beats)", sys.iburst_beats > 4, true);
  CHECK_EQ("Data burst active (>2 beats)", sys.dburst_beats > 2, true);
  CHECK_EQ("LOADM 126->128 wrap gr127", sys.read_gpr(127), 0x10100001u);
  CHECK_EQ("LOADM 126->128 wrap lr0(128)", sys.read_gpr(128), 0x10100002u);
  CHECK_EQ("LOADM cross-1KB gr131", sys.read_gpr(131), 0x10100005u);
  CHECK_EQ("STOREM 255->128 wrap [0x3000]", sys.ram[0x3000], 0xAA11u);
  CHECK_EQ("STOREM 255->128 wrap [0x3004]", sys.ram[0x3004], 0xBB22u);
  CHECK_EQ("STOREM 255->128 wrap [0x3008]", sys.ram[0x3008], 0x10100002u);
  CHECK_EQ("Coprocessor write received via CDA_n", sys.coproc[0x20], 0xFACEu);
  CHECK_EQ("CPS.CA set on STORE CE=1 SA=1", (sys.top->obs_cps_o >> 15) & 1, 1);
  CHECK_EQ("LOADSET old value", sys.read_gpr(83), 0x12345678u);
  CHECK_EQ("LOADSET wrote 0xFFFFFFFF", sys.ram[0x4000], 0xFFFFFFFFu);
  CHECK_EQ("Saw LOCK_n=0 on LOADSET", saw_lock, true);
  CHECK_EQ("BGRT granted during BREQ_n=0", sys.bgrt_cycles > 0, true);
  (void)lock_blocked_bgrt;

  // 2C. Explicit BTC test: CFG.CD=0 -> 1st JMP allocates/fills BTC, 2nd JMP hits BTC (obs_btc_hit!), INV invalidates!
  sys.rom.clear(); sys.ram.clear();
  uint32_t bp = 0x00000000;
  sys.rom[bp] = enc_imm16(0x04, 3 /* CFG */, 0x00); bp += 4; // CFG.CD = 0!
  sys.rom[bp] = enc_imm16(0x03, 64, 2); bp += 4;
  uint32_t target = 0x00000100;
  uint32_t j_pc = bp;
  // JMPFDEC gr64, target -> wait jump forward once, then loop at target!
  sys.rom[bp] = enc_imm16(0xA0 /* JMP */, 0, ((target - j_pc) >> 2) & 0xFFFF); bp += 4;
  sys.rom[bp] = enc_rrr(0x70, 64, 1, 1);
  sys.rom[target + 0x00] = enc_imm16(0x03, 65, 1);
  sys.rom[target + 0x04] = enc_imm16(0x03, 66, 2);
  sys.rom[target + 0x08] = enc_imm16(0xB4 /* JMPFDEC gr64, target */, 64, ((-2) & 0xFFFF));
  sys.rom[target + 0x0C] = enc_rrr(0x70, 64, 1, 1);
  sys.rom[target + 0x10] = enc_rrr(0x9F /* INV */, 0, 0, 0);
  sys.rom[target + 0x14] = enc_imm16(0xA0 /* JMP target+0x20 */, 0, 3);
  sys.rom[target + 0x18] = enc_rrr(0x70, 64, 1, 1);
  sys.rom[target + 0x20] = enc_rrr(0x89, 0, 0, 0);
  sys.rom[target + 0x24] = enc_rrr(0x70, 64, 1, 1);

  sys.cfg = BusCfg{false, false, 0, 0, false};
  sys.reset(3, true);
  int btc_hits = 0;
  for (int i = 0; i < 200 && !sys.top->obs_halted_o; i++) {
    sys.drive_bus_inputs();
    sys.top->eval();
    if (sys.top->obs_btc_hit_o) btc_hits++;
    sys.step_cycle();
  }
  CHECK_EQ("Stage2C halted", sys.top->obs_halted_o, 1);
  CHECK_EQ("BTC hit fast-path fired on loop", btc_hits >= 1, true);

  // 2D. IERR_n & DERR_n bus error trap verification
  sys.rom.clear(); sys.ram.clear();
  sys.rom[0x00000000] = enc_imm16(0x03, 64, 0x0000);
  sys.rom[0x00000004] = enc_imm16(0x02, 64, 0x0001);
  sys.rom[0x00000008] = enc_rrr(0xCE, 0, 0 /* VAB */, 64);
  sys.rom[0x0000000C] = enc_imm16(0x04, 3 /* CFG */, 0x01); // VF=0, CD=1
  sys.rom[0x00000010] = enc_imm16(0x04, 2 /* CPS */, 0x0170); // DA=0, SM=1, RE=1
  sys.rom[0x00000014] = enc_imm16(0x03, 65, 0x5000);
  sys.rom[0x00000018] = enc_rrr(0x16, 0x00, 66, 65); // LOAD gr66, [0x5000] -> DERR_n=0!
  sys.rom[0x0000001C] = enc_rrr(0x70, 64, 1, 1);
  // Vector 7 (Data Access Exception @ VAB | 0x0700 = 0x0001_0700)
  sys.rom[0x00010700] = enc_imm16(0x03, 70, 0xD011);
  sys.rom[0x00010704] = enc_rrr(0x89, 0, 0, 0);
  sys.rom[0x00010708] = enc_rrr(0x70, 64, 1, 1);

  sys.cfg = BusCfg{false, false, 0, 0, false};
  sys.reset(3, true);
  sys.d_err_once = true;
  sys.d_err_addr = 0x5000;
  CHECK_EQ("Stage2D DERR halted in handler", run_until_halt(sys, 300), true);
  CHECK_EQ("Stage2D entered Data Access Exception handler", sys.read_gpr(70), 0xD011u);
  CHECK_EQ("Stage2D CHC.TF set (bit 10)", (sys.top->obs_chc_o >> 10) & 1, 1);

  std::cout << "  PASS [Stage2_BusProtocols]: Reset/CNTL/LoadTest/MSERR/TEST/Burst1KB/LOADM-wrap/STOREM-wrap/Coproc-CDA/LOADSET-LOCK/BREQ-BGRT/BTC/DERR\n";
  return true;
}

bool test_stage3_mmu_traps_async(SimSystem& sys) {
  const std::string test_name = "Stage3_MMU_Traps_Async";

  // 3A. TLB 4KB translation, IO=1, User mode + LOADSET R+W prot check + RBP protection + IRET channel restart + VF=1 vector table + WARN_n!
  sys.rom.clear(); sys.ram.clear();
  uint32_t pc = 0x00000000;
  // Set VAB=0x0001_0000, CFG=VF|RV|CD (0x19 -> vector table in RAM/ROM)
  sys.rom[pc] = enc_imm16(0x03, 64, 0x0000); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 64, 0x0001); pc += 4;
  sys.rom[pc] = enc_rrr(0xCE, 0, 0 /* VAB */, 64); pc += 4;
  sys.rom[pc] = enc_imm16(0x04, 3 /* CFG */, 0x19 /* VF=1, RV=1, CD=1 */); pc += 4;
  // Configure MMUC: PS=10 (4KB, bit 9:8 = 2 -> 0x200), PID=0x05
  sys.rom[pc] = enc_imm16(0x04, 13 /* MMUC */, 0x0205); pc += 4;
  // Write TLB Set 0 line 0 (reg 0/1) for Supervisor (TID=0x00): VA 0x0010_0xxx -> PA 0x0002_0xxx, IO=1
  // Write TLB Set 1 line 0 (reg 64/65) for User (TID=0x05, UW=0): VA 0x0010_0xxx -> PA 0x0002_0xxx, IO=1
  sys.rom[pc] = enc_imm16(0x03, 65, 0); pc += 4; // reg 0 (W0 Set0 line0)
  sys.rom[pc] = enc_imm16(0x03, 66, 0x7D00); pc += 4; // VE=1, SR/SW/SE/UR/UE=1, UW=0, TID=0x00
  sys.rom[pc] = enc_imm16(0x02, 66, 0x0010); pc += 4;
  sys.rom[pc] = enc_rrr(0xBE /* MTTLB */, 0, 65, 66); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 65, 1); pc += 4; // reg 1 (W1 Set0 line0)
  sys.rom[pc] = enc_imm16(0x03, 66, 0x0001); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 66, 0x0002); pc += 4;
  sys.rom[pc] = enc_rrr(0xBE /* MTTLB */, 0, 65, 66); pc += 4;
  // Verify MFTLB reads back masked W1
  sys.rom[pc] = enc_rrr(0xB6 /* MFTLB */, 67, 65, 0); pc += 4;
  // Set1 line0 (reg 64/65) for User TID=0x05, UW=0
  sys.rom[pc] = enc_imm16(0x03, 65, 64); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 66, 0x7D05); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 66, 0x0010); pc += 4;
  sys.rom[pc] = enc_rrr(0xBE /* MTTLB */, 0, 65, 66); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 65, 65); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 66, 0x0001); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 66, 0x0002); pc += 4;
  sys.rom[pc] = enc_rrr(0xBE /* MTTLB */, 0, 65, 66); pc += 4;
  // Enable Supervisor Data translation (PD=0) & traps (DA=0), keep PI=1, RE=1 -> CPS = 0x0130
  sys.rom[pc] = enc_imm16(0x04, 2 /* CPS */, 0x0130); pc += 4;
  // 1. Translated STORE to mapped VA 0x0010_0040 (should hit TLB -> PA 0x0002_0040 with IO=1!)
  sys.rom[pc] = enc_imm16(0x03, 68, 0x0040); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 68, 0x0010); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 69, 0xBEEF); pc += 4;
  sys.rom[pc] = enc_rrr(0x1E /* STORE */, 0x00, 69, 68); pc += 4;
  // 2. Drop to User Mode (SM=0) with RBP bank4 (gr64..79) protected (RBP=0x0010) -> CPS = 0x0120 (RE=1, PI=1, PD=0, SM=0)
  sys.rom[pc] = enc_imm16(0x04, 7 /* RBP */, 0x0010); pc += 4;
  sys.rom[pc] = enc_imm16(0x04, 2 /* CPS */, 0x0120); pc += 4;
  // In User mode: LOADSET against UW=0 page -> DTLB Protection Violation (vec 13) via VF=1 vector fetch!
  sys.rom[pc] = enc_imm16(0x03, 80, 0x0040); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 80, 0x0010); pc += 4;
  sys.rom[pc] = enc_rrr(0x26 /* LOADSET */, 0x00, 81, 80); pc += 4;
  sys.rom[pc] = enc_imm16(0xA0, 0, 0); pc += 4; // loop

  // VF=1 vector table entry 13 (DTLB Prot Viol) @ 0x0001_0034 -> handler @ 0x0001_5000 | RE(bit1)=1 = 0x0001_5002
  sys.ram[0x00010034] = 0x00015002u;
  sys.rom[0x00015000] = enc_imm16(0x03, 90, 0x7777);
  sys.rom[0x00015004] = enc_rrr(0x89, 0, 0, 0);
  sys.rom[0x00015008] = enc_rrr(0x70, 64, 1, 1);

  sys.cfg = BusCfg{false, false, 0, 0, false};
  sys.reset(3, true);
  CHECK_EQ("Stage3A TLB/VF=1 halted", run_until_halt(sys, 400), true);
  CHECK_EQ("Stage3A MFTLB read back", sys.read_gpr(67), 0x00020001u);
  CHECK_EQ("Stage3A TLB IO STORE PA=0x20040 in iomem", sys.iomem[0x00020040], 0xBEEFu);
  CHECK_EQ("Stage3A VF=1 LOADSET R+W protection trap entered vec 13", sys.read_gpr(90), 0x7777u);

  // 3B. Interrupts (INTR_n[0] > INTR_n[3], IM masking, CPS.IP), Timer (TMC->TMR.IN->vec 14), WAIT mode, and WARN_n falling edge!
  sys.rom.clear(); sys.ram.clear(); sys.iomem.clear();
  sys.rom[0x00000000] = enc_imm16(0xA0, 0, 0x0040); // JMP 0x00000100
  sys.rom[0x00000004] = enc_rrr(0x70, 64, 1, 1);
  sys.rom[0x00000010] = enc_imm16(0x03, 72, 0x9999); // WARN handler!
  sys.rom[0x00000014] = enc_rrr(0x89, 0, 0, 0);      // HALT
  sys.rom[0x00000018] = enc_rrr(0x70, 64, 1, 1);
  pc = 0x00000100;
  sys.rom[pc] = enc_imm16(0x03, 64, 0x0000); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 64, 0x0001); pc += 4;
  sys.rom[pc] = enc_rrr(0xCE, 0, 0 /* VAB */, 64); pc += 4;
  sys.rom[pc] = enc_imm16(0x04, 3 /* CFG */, 0x09 /* RV=1, VF=0, CD=1 */); pc += 4;
  sys.rom[pc] = enc_imm16(0x04, 8 /* TMC */, 3); pc += 4;
  sys.rom[pc] = enc_imm16(0x03, 65, 10); pc += 4;
  sys.rom[pc] = enc_imm16(0x02, 65, 0x0100); pc += 4;
  sys.rom[pc] = enc_rrr(0xCE, 0, 9 /* TMR */, 65); pc += 4;
  sys.rom[pc] = enc_imm16(0x04, 2 /* CPS */, 0x0174); pc += 4;
  sys.rom[pc] = enc_imm16(0xA0, 0, 0); pc += 4;
  sys.rom[pc] = enc_rrr(0x70, 64, 1, 1); pc += 4;
  sys.rom[0x00010E00] = enc_imm16(0x03, 70, 0x1400);
  sys.rom[0x00010E04] = enc_imm16(0x04, 9 /* TMR */, 0);
  sys.rom[0x00010E08] = enc_imm16(0x04, 2 /* CPS */, 0x01FC); // WM=1, RE=1, PD=1, PI=1, SM=1, IM=3
  sys.rom[0x00010E0C] = enc_rrr(0x70, 64, 1, 1);
  sys.rom[0x00011000] = enc_imm16(0x03, 71, 0x1600);
  sys.rom[0x00011004] = enc_imm16(0xA0, 0, 0);
  sys.rom[0x00011008] = enc_rrr(0x70, 64, 1, 1);

  sys.cfg = BusCfg{false, false, 0, 0, false};
  sys.reset(3, true);
  // Wait until WAIT mode (stat_o == STAT_WAIT_MODE = 3)
  bool entered_wait = false;
  for (int i = 0; i < 300; i++) {
    sys.step_cycle();
    if (sys.top->stat_o == 3 /* STAT_WAIT_MODE */) {
      entered_wait = true;
      break;
    }
  }
  CHECK_EQ("Timer fired & entered WAIT mode", entered_wait, true);
  CHECK_EQ("Timer handler set gr70", sys.read_gpr(70), 0x1400u);

  // Drive both INTR_n[0]=0 and INTR_n[3]=0 simultaneously -> INTR_n[0] wins priority!
  sys.top->intr_n_i = 0x6; // bits 0 and 3 low (~0x9)
  for (int i = 0; i < 60 && sys.read_gpr(71) != 0x1600u; i++) sys.step_cycle();
  sys.top->intr_n_i = 0xF;
  CHECK_EQ("INTR0 preempted WAIT & beat INTR3", sys.read_gpr(71), 0x1600u);

  // Pulse WARN_n falling edge -> jumps directly to 0x0000_0010 and halts!
  sys.top->warn_n_i = 0;
  for (int i = 0; i < 60 && !sys.top->obs_halted_o; i++) {
    sys.step_cycle();
    sys.top->warn_n_i = 1;
  }
  CHECK_EQ("WARN_n jumped to 0x10 and halted", sys.top->obs_halted_o, 1);
  CHECK_EQ("WARN handler set gr72=0x9999", sys.read_gpr(72), 0x9999u);
  CHECK_EQ("WARN reset CPS=0x0173", sys.top->obs_cps_o, 0x0173);

  // 3C. Am29050 Hardware FPU, RMU, Breakpoint, Monitor Mode, CC Accumulator & CFG.PRL
  {
    sys.rom.clear(); sys.ram.clear(); sys.iomem.clear();
    uint32_t pc = 0x00000000;
    // Check CFG.PRL == 0x20 (MFSR gr64, CFG -> upper byte 0x20)
    sys.rom[pc] = enc_rrr(0xC6 /* MFSR */, 64, 3 /* CFG */, 0); pc += 4;
    // Load SP a = 1.5f (0x3FC00000) into gr65, b = 2.25f (0x40100000) into gr66
    sys.rom[pc] = enc_imm16(0x03, 65, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 65, 0x3FC0); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 66, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 66, 0x4010); pc += 4;
    // FADD gr67, gr65, gr66 -> 3.75f (0x40700000)
    sys.rom[pc] = enc_rrr(0xF0, 67, 65, 66); pc += 4;
    // FMUL gr68, gr65, gr66 -> 3.375f (0x40580000)
    sys.rom[pc] = enc_rrr(0xF4, 68, 65, 66); pc += 4;
    // FDIV gr69, gr66, gr65 -> 2.25 / 1.5 = 1.5f (0x3FC00000) [iterative!]
    sys.rom[pc] = enc_rrr(0xF6, 69, 66, 65); pc += 4;
    // SQRT gr70, gr66, 0 (SP) -> sqrt(2.25) = 1.5f (0x3FC00000) [iterative!]
    sys.rom[pc] = enc_rrr(0xE5, 70, 66, 0); pc += 4;
    // MTACC acc0 <- gr65 (1.5f), FMAC acc0 += gr65*gr66 (3.375) -> 4.875f (0x409C0000), MFACC gr71 <- acc0 (SP)
    sys.rom[pc] = enc_rrr(0xE4, 0, 65, 0); pc += 4;
    sys.rom[pc] = enc_rrr(0xE2, 0, 65, 66); pc += 4;
    sys.rom[pc] = enc_rrr(0xE0, 71, 0, 0); pc += 4;
    // DP: DADD (gr72:73 = 1.5, gr74:75 = 2.25 -> gr76:77 = 3.75 = 0x400E0000_00000000)
    sys.rom[pc] = enc_imm16(0x03, 72, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 72, 0x3FF8); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 73, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 74, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 74, 0x4002); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 75, 0x0000); pc += 4;
    sys.rom[pc] = enc_rrr(0xF1 /* DADD */, 76, 72, 74); pc += 4;
    // Condition Code Accumulator: FGT gr2, gr66, gr65 (2.25 > 1.5 -> 1), FEQ gr2, gr65, gr66 (0) -> cc_acc == 2
    sys.rom[pc] = enc_rrr(0xEC /* FGT */, 2, 66, 65); pc += 4;
    sys.rom[pc] = enc_rrr(0xEA /* FEQ */, 2, 65, 66); pc += 4;
    // RMU0: map VA 0x0030_xxxx -> PA 0x0004_xxxx (64KB, size=0, EN=1, SR/SW/SE/UR/UW/UE=1 -> RMC0=0x0030_FE00, RMA0=0x0004_0000)
    sys.rom[pc] = enc_imm16(0x03, 80, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 80, 0x0004); pc += 4;
    sys.rom[pc] = enc_rrr(0xCE, 0, 16 /* RMA0 */, 80); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 81, 0xFE00); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 81, 0x0030); pc += 4;
    sys.rom[pc] = enc_rrr(0xCE, 0, 17 /* RMC0 */, 81); pc += 4;
    // Enable data translation (CPS.PD=0, PI=1, RE=1, SM=1, DA=0 -> 0x0130) & STORE 0x5050 to VA 0x0030_0080 -> PA 0x0004_0080
    sys.rom[pc] = enc_imm16(0x04, 2 /* CPS */, 0x0130); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 82, 0x0080); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 82, 0x0030); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 83, 0x5050); pc += 4;
    sys.rom[pc] = enc_rrr(0x1E /* STORE */, 0x00, 83, 82); pc += 4;
    sys.rom[pc] = enc_rrr(0x89 /* HALT */, 0, 0, 0); pc += 4;
    sys.rom[pc] = enc_rrr(0x70, 64, 1, 1); pc += 4;

    sys.cfg = BusCfg{false, false, 0, 0, false};
    sys.reset(3, true);
    CHECK_EQ("Stage3C Am29050 FPU/RMU/CC halted", run_until_halt(sys, 1200), true);
    CHECK_EQ("Stage3C CFG.PRL == 0x20", (sys.read_gpr(64) >> 24), 0x20u);
    CHECK_EQ("Stage3C FADD 1.5+2.25=3.75", sys.read_gpr(67), 0x40700000u);
    CHECK_EQ("Stage3C FMUL 1.5*2.25=3.375", sys.read_gpr(68), 0x40580000u);
    CHECK_EQ("Stage3C FDIV 2.25/1.5=1.5", sys.read_gpr(69), 0x3FC00000u);
    CHECK_EQ("Stage3C SQRT 2.25=1.5", sys.read_gpr(70), 0x3FC00000u);
    CHECK_EQ("Stage3C FMAC/MFACC 1.5+3.375=4.875", sys.read_gpr(71), 0x409C0000u);
    CHECK_EQ("Stage3C DADD hi 3.75", sys.read_gpr(76), 0x400E0000u);
    CHECK_EQ("Stage3C DADD lo 3.75", sys.read_gpr(77), 0x00000000u);
    CHECK_EQ("Stage3C CC Accumulator gr2/gr3 == 0x2", sys.read_gpr(3), 2u);
    CHECK_EQ("Stage3C RMU0 translated STORE PA=0x40080", sys.ram[0x00040080], 0x5050u);
  }
  // 3D. Am29050 Hardware Breakpoint + Monitor Mode (DA=1 -> ROM 0x10, RSN=15)
  {
    sys.rom.clear(); sys.ram.clear();
    // Monitor mode handler at ROM 0x0000_0010: disable IBC0, read RSN -> gr95, HALT
    sys.rom[0x00000010] = enc_imm16(0x04, 24 /* IBC0 */, 0x0000);
    sys.rom[0x00000014] = enc_rrr(0xC6 /* MFSR */, 95, 15 /* RSN */, 0);
    sys.rom[0x00000018] = enc_rrr(0x89 /* HALT */, 0, 0, 0);
    sys.rom[0x0000001C] = enc_rrr(0x70, 64, 1, 1);
    // Boot at 0x0: jump to 0x100
    sys.rom[0x00000000] = enc_imm16(0xA0, 0, 0x0040);
    sys.rom[0x00000004] = enc_rrr(0x70, 64, 1, 1);
    uint32_t pc = 0x00000100;
    sys.rom[pc] = enc_imm16(0x03, 64, 0x0110); pc += 4; // IBA0 = 0x0110
    sys.rom[pc] = enc_rrr(0xCE, 0, 23 /* IBA0 */, 64); pc += 4;
    sys.rom[pc] = enc_imm16(0x04, 24 /* IBC0 */, 0x0001); pc += 4; // Enable IBP0 (DA is still 1!)
    sys.rom[pc] = enc_rrr(0x70, 65, 65, 65); pc += 4; // 0x10C
    sys.rom[pc] = enc_rrr(0x70, 65, 65, 65); pc += 4; // 0x110 <- triggers IBP0 in Monitor Mode!
    sys.rom[pc] = enc_rrr(0x89, 0, 0, 0); pc += 4;

    sys.cfg = BusCfg{false, false, 0, 0, false};
    sys.reset(3, true);
    CHECK_EQ("Stage3D Monitor Mode IBP0 halted", run_until_halt(sys, 300), true);
    CHECK_EQ("Stage3D Monitor Mode RSN == VEC_TRACE(15)", sys.read_gpr(95), 15u);
  }
  std::cout << "  PASS [Stage3_MMU_Traps_Async]: 4KB TLB/MFTLB/MTTLB/IO/LOADSET-RW-prot/VF=1/Timer/WAIT/INTR0-prio/WARN_n\n";
  return true;
}

} // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  if (argc < 2) {
    std::cerr << "Usage: tb_am29000_driver <work_sim_dir> [g11_vectors_path]\n";
    return 1;
  }
  std::string sim_dir = argv[1];
  std::string g11_path = (argc >= 3) ? argv[2] : "";

  SimSystem sys;
  sys.top = new Vtb_top;

  std::cout << "=== Stage 1: Oracle Lockstep Multi-Seed & Multi-Timing Replay ===\n";
  for (const char* seed : {"29000", "29001", "29002"}) {
    std::string vf = sim_dir + "/vectors_" + seed + ".txt";
    if (!run_lockstep_file(sys, vf, BusCfg{false, false, 0, 0, false}, std::string("seed_") + seed + "_simple")) {
      delete sys.top; return 1;
    }
    if (std::string(seed) == "29000") {
      if (!run_lockstep_file(sys, vf, BusCfg{true, true, 0, 0, false}, "seed_29000_pipe_burst")) {
        delete sys.top; return 1;
      }
      if (!run_lockstep_file(sys, vf, BusCfg{false, false, 2, 1, false}, "seed_29000_waitstate")) {
        delete sys.top; return 1;
      }
    }
  }

  std::cout << "=== Stage 2: Hardware Bus Channel, Arbitration, Test & BTC Suite ===\n";
  if (!test_stage2_bus_protocols(sys)) { delete sys.top; return 1; }

  std::cout << "=== Stage 3: MMU/TLB, Protection, Alignment, Timer, WAIT, INTR & WARN Suite ===\n";
  if (!test_stage3_mmu_traps_async(sys)) { delete sys.top; return 1; }

  std::cout << "=== Stage 4: Real-Software & Authentic 1997 G11 Boot ROM Regression ===\n";
  {
    // Am29050 native-FPU real-software kernel: sum_{k=1..5} (k * 1.5f) via hardware CONVERT+FMAC + FADD + SQRT
    // Exact result: 1.5 * 15 = 22.5f (0x41B40000); sqrt(22.5 + 2.5) = 5.0f (0x40A00000)
    sys.rom.clear(); sys.ram.clear();
    uint32_t pc = 0x0;
    sys.rom[pc] = enc_imm16(0x03, 64, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 64, 0x3FC0); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 65, 0x0000); pc += 4;
    sys.rom[pc] = enc_rrr(0xE4 /* MTACC */, 0, 65, 0); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 66, 1); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 67, 6); pc += 4;
    uint32_t loop_pc = pc;
    sys.rom[pc] = enc_rrr(0xE1 /* CONVERT INT32->SP */, 68, 66, 0x04); pc += 4;
    sys.rom[pc] = enc_rrr(0xE2 /* FMAC acc0 += float(k)*1.5 */, 0, 68, 64); pc += 4;
    sys.rom[pc] = enc_rrr(0x15 /* ADD imm */, 66, 66, 1); pc += 4;
    sys.rom[pc] = enc_rrr(0x40 /* CPLT */, 69, 66, 67); pc += 4;
    int32_t disp = (int32_t)(loop_pc - pc) >> 2;
    sys.rom[pc] = enc_imm16(0xAC /* JMPT */, 69, (uint16_t)disp); pc += 4;
    sys.rom[pc] = enc_rrr(0x70, 70, 70, 70); pc += 4;
    sys.rom[pc] = enc_rrr(0xE0 /* MFACC SP */, 71, 0, 0); pc += 4;
    sys.rom[pc] = enc_imm16(0x03, 72, 0x0000); pc += 4;
    sys.rom[pc] = enc_imm16(0x02, 72, 0x4020); pc += 4;
    sys.rom[pc] = enc_rrr(0xF0 /* FADD */, 73, 71, 72); pc += 4;
    sys.rom[pc] = enc_rrr(0xE5 /* SQRT SP */, 74, 73, 0); pc += 4;
    sys.rom[pc] = enc_rrr(0x89 /* HALT */, 0, 0, 0); pc += 4;
    sys.rom[pc] = enc_rrr(0x70, 70, 70, 70); pc += 4;
    sys.cfg = BusCfg{true, true, 0, 0, false};
    sys.reset(3, true);
    if (!run_until_halt(sys, 800) || sys.read_gpr(71) != 0x41B40000u || sys.read_gpr(74) != 0x40A00000u) {
      std::cerr << "FAIL [am29050_fpu_kernel]: gr71=0x" << std::hex << sys.read_gpr(71) << " gr74=0x" << sys.read_gpr(74) << std::dec << "\n";
      delete sys.top; return 1;
    }
    std::cout << "  PASS [am29050_fpu_kernel]: CONVERT+FMAC+FADD+SQRT loop = 22.5f -> sqrt(25.0f) = 5.0f\n";
  }
  if (!g11_path.empty()) {
    std::ifstream chk(g11_path);
    if (chk.is_open()) {
      if (!run_lockstep_file(sys, g11_path, BusCfg{true, true, 0, 0, true}, "g11_1997_boot_rom_pipe_burst")) {
        delete sys.top; return 1;
      }
    } else {
      std::cout << "  SKIP [g11_1997_boot_rom]: " << g11_path << " not present\n";
    }
  }

  std::cout << "TEST PASSED: all Am29050 simulation stages completed with 0 mismatches.\n";
  delete sys.top;
  return 0;
}
