// Persistent Verilator RTL simulator & Host Media Bridge for IBM System/360 Model 30.
//
// Line-oriented stdin/stdout JSON protocol driven by host/server.py:
//   STATE                          -> return current lamps, PSW, GPRs, media, output buffers
//   RUN <cycles>                   -> step <cycles> clock cycles and return state
//   SYSRESET                       -> pulse 2030 SYSTEM RESET (preserves core storage)
//   LOAD <unit_hex>                -> pulse 2030 LOAD (IPL from 00C / 180 / 190) and step 1400 cycles
//   START                          -> pulse 2030 START
//   STOP                           -> pulse 2030 STOP (enter MANUAL)
//   INTERRUPT                      -> pulse 2030 INTERRUPT key (external interrupt 0x18/0x58)
//   DISPLAY <addr_hex>             -> read 32-bit word from core storage at <addr_hex>
//   ALTER <addr_hex> <data_hex>    -> write 32-bit word to core storage (in MANUAL mode)
//   CONIN <hex_ebcdic>             -> push EBCDIC bytes to 1052 keyboard FIFO & commit line
//   CARD_HEX <hex_bytes>           -> push one 80-byte card (padded with EBCDIC spaces 0x40)
//   EOF_KEY <0|1>                  -> set 2540 Reader EOF key
//   RING <0|1>                     -> set 2400 Tape write-protect ring (1=writable)
//   DEMO_CARD                      -> load built-in 2-card IPL demo deck into 2540 Reader
//   DEMO_DISK                      -> load built-in CKD IPL demo image into 2311 Disk
//   DEMO_TAPE                      -> load built-in AWS IPL demo reel into 2400 Tape
//   DISK_HEX <off_hex> <hex_bytes> -> write raw bytes into 2311 CKD disk backing store
//   TAPE_HEX <off_hex> <hex_bytes> -> write raw bytes into 2400 AWS tape backing store
//   CLEAR_OUT                      -> clear captured 1052 / 1403 / 2540 punch output logs
//   CAPTURE <cycles>               -> record Verilator FST waveform for <cycles> cycles
//   QUIT                           -> clean exit

#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iomanip>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

#include "Vibm_s360_model30.h"
#include "verilated.h"
#include "verilated_fst_c.h"

namespace {

// Minimal EBCDIC (CP037) -> ASCII table for printable 1052/1403/2540 display
char ebcdic_to_ascii(uint8_t e) {
  static const char map[256] = {
      /* 00 */ '.','.','.','.','.','.','.','.','.','.','.','.','.','.','.','.',
      /* 10 */ '.','.','.','.','.','.','.','.','.','.','.','.','.','.','.','.',
      /* 20 */ '.','.','.','.','.','.','.','.','.','.','.','.','.','.','.','.',
      /* 30 */ '.','.','.','.','.','.','.','.','.','.','.','.','.','.','.','.',
      /* 40 */ ' ','.','.','.','.','.','.','.','.','.','[','.','<','(','+','!',
      /* 50 */ '&','.','.','.','.','.','.','.','.','.','!','$','*',')',';','^',
      /* 60 */ '-','/','.','.','.','.','.','.','.','.','|',',','%','_','>','?',
      /* 70 */ '.','.','.','.','.','.','.','.','.','`',':','#','@','\'','=','"',
      /* 80 */ '.','a','b','c','d','e','f','g','h','i','.','.','.','.','.','.',
      /* 90 */ '.','j','k','l','m','n','o','p','q','r','.','.','.','.','.','.',
      /* A0 */ '.','~','s','t','u','v','w','x','y','z','.','.','.','.','.','.',
      /* B0 */ '.','.','.','.','.','.','.','.','.','.','.','.','.','.','.','.',
      /* C0 */ '{','A','B','C','D','E','F','G','H','I','.','.','.','.','.','.',
      /* D0 */ '}','J','K','L','M','N','O','P','Q','R','.','.','.','.','.','.',
      /* E0 */ '\\','.','S','T','U','V','W','X','Y','Z','.','.','.','.','.','.',
      /* F0 */ '0','1','2','3','4','5','6','7','8','9','.','.','.','.','.','.'
  };
  return map[e];
}

std::string json_escape(const std::string& s) {
  std::string out;
  out.reserve(s.size() + 8);
  for (unsigned char c : s) {
    switch (c) {
      case '"':  out += "\\\""; break;
      case '\\': out += "\\\\"; break;
      case '\n': out += "\\n"; break;
      case '\r': out += "\\r"; break;
      case '\t': out += "\\t"; break;
      default:
        if (c < 0x20 || c >= 0x7F) {
          char buf[8];
          std::snprintf(buf, sizeof(buf), "\\u%04x", c);
          out += buf;
        } else {
          out.push_back(static_cast<char>(c));
        }
    }
  }
  return out;
}

std::vector<uint8_t> parse_hex_bytes(const std::string& hex) {
  std::vector<uint8_t> out;
  auto nib = [](char c) -> int {
    if (c >= '0' && c <= '9') return c - '0';
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    if (c >= 'A' && c <= 'F') return c - 'A' + 10;
    return -1;
  };
  for (size_t i = 0; i + 1 < hex.size(); ) {
    int hi = nib(hex[i]);
    if (hi < 0) { ++i; continue; }
    int lo = nib(hex[i + 1]);
    if (lo < 0) { ++i; continue; }
    out.push_back(static_cast<uint8_t>((hi << 4) | lo));
    i += 2;
  }
  return out;
}

std::string hex_u32(uint32_t v) {
  char buf[16];
  std::snprintf(buf, sizeof(buf), "%08X", v);
  return buf;
}

std::string hex_u64(uint64_t v) {
  char buf[24];
  std::snprintf(buf, sizeof(buf), "%016llX", static_cast<unsigned long long>(v));
  return buf;
}

class Model30Sim {
 public:
  Model30Sim() : disk_(8192, 0xFF), tape_(16384, 0x00) {
    const char* env_fst = std::getenv("MODEL30_FST_PATH");
    fst_path_ = env_fst ? env_fst : "work/model30-waveform.fst";
    dut_ = new Vibm_s360_model30();
    init_inputs();
    hard_reset();
  }

  ~Model30Sim() {
    if (tfp_) {
      tfp_->close();
      delete tfp_;
    }
    delete dut_;
  }

  void init_inputs() {
    dut_->clk = 0;
    dut_->rst_n = 0;
    dut_->panel_sys_reset_pulse = 0;
    dut_->panel_load_pulse = 0;
    dut_->panel_load_unit = 0x00C;
    dut_->panel_start_pulse = 0;
    dut_->panel_stop_pulse = 0;
    dut_->panel_ext_int_pulse = 0;
    dut_->panel_addr = 0;
    dut_->panel_store_btn = 0;
    dut_->panel_data_in = 0;
    dut_->cr_online = 1;
    dut_->cr_eof_key = 0;
    dut_->cr_wr_en = 0;
    dut_->cr_wr_data = 0;
    dut_->cr_commit = 0;
    dut_->cp_online = 1;
    dut_->prt_online = 1;
    dut_->con_online = 1;
    dut_->con_rx_push = 0;
    dut_->con_rx_data = 0;
    dut_->con_rx_commit = 0;
    dut_->tape_online = 1;
    dut_->tape_write_ring = 1;
    dut_->tape_rdata = 0;
    dut_->disk_online = 1;
    dut_->disk_rdata = 0xFF;
  }

  void eval_backing_stores() {
    uint32_t daddr = dut_->disk_addr & 0x1FFFU;
    dut_->disk_rdata = disk_[daddr];
    uint32_t taddr = dut_->tape_addr & 0x3FFFU;
    dut_->tape_rdata = tape_[taddr];
  }

  void tick() {
    // Low half-cycle
    dut_->clk = 0;
    eval_backing_stores();
    dut_->eval();
    eval_backing_stores();
    dut_->eval();
    if (tfp_) tfp_->dump(sim_time_++);

    // Rising edge
    dut_->clk = 1;
    dut_->eval();
    // Synchronous backing-store writes & output stream capture
    if (dut_->rst_n) {
      if (dut_->disk_we) {
        disk_[dut_->disk_addr & 0x1FFFU] = dut_->disk_wdata;
      }
      if (dut_->tape_we) {
        tape_[dut_->tape_addr & 0x3FFFU] = dut_->tape_wdata;
      }
      if (dut_->con_tx_valid) {
        console_log_.push_back(ebcdic_to_ascii(dut_->con_tx_data));
      }
      if (dut_->con_tx_cr) {
        console_log_.push_back('\n');
      }
      if (dut_->con_alarm_pulse) {
        alarm_count_++;
      }
      if (dut_->prt_valid) {
        printer_log_.push_back(ebcdic_to_ascii(dut_->prt_data));
      }
      if (dut_->prt_eol) {
        if (dut_->prt_ff) {
          printer_log_ += "\n--- FORM FEED ---\n";
          form_feeds_++;
        } else {
          int sp = dut_->prt_space ? dut_->prt_space : 1;
          for (int i = 0; i < sp; ++i) printer_log_.push_back('\n');
        }
      }
      if (dut_->cp_punch_valid) {
        punch_cur_.push_back(ebcdic_to_ascii(dut_->cp_punch_data));
      }
      if (dut_->cp_punch_done) {
        punch_log_ += punch_cur_ + "\n";
        punch_cur_.clear();
        punched_cards_++;
      }
    }
    eval_backing_stores();
    dut_->eval();
    if (tfp_) tfp_->dump(sim_time_++);
    cycles_++;
  }

  void hard_reset() {
    dut_->rst_n = 0;
    tick();
    tick();
    dut_->rst_n = 1;
    tick();
  }

  void step(int n) {
    for (int i = 0; i < n; ++i) tick();
  }

  void pulse_sys_reset() {
    dut_->panel_sys_reset_pulse = 1;
    tick();
    dut_->panel_sys_reset_pulse = 0;
    tick();
  }

  void pulse_load(uint16_t unit) {
    dut_->panel_load_unit = unit & 0x7FFU;
    dut_->panel_load_pulse = 1;
    tick();
    dut_->panel_load_pulse = 0;
    step(1400);
  }

  void pulse_start() {
    dut_->panel_start_pulse = 1;
    tick();
    dut_->panel_start_pulse = 0;
    step(120);
  }

  void pulse_stop() {
    dut_->panel_stop_pulse = 1;
    tick();
    dut_->panel_stop_pulse = 0;
    tick();
  }

  void pulse_interrupt() {
    dut_->panel_ext_int_pulse = 1;
    tick();
    dut_->panel_ext_int_pulse = 0;
    step(120);
  }

  void alter_word(uint32_t addr, uint32_t data) {
    dut_->panel_addr = addr & 0xFFFFFFU;
    dut_->panel_data_in = data;
    dut_->panel_store_btn = 1;
    tick();
    dut_->panel_store_btn = 0;
    dut_->eval();
  }

  void display_word(uint32_t addr) {
    dut_->panel_addr = addr & 0xFFFFFFU;
    dut_->eval();
  }

  void push_console_input(const std::vector<uint8_t>& bytes) {
    for (uint8_t b : bytes) {
      dut_->con_rx_push = 1;
      dut_->con_rx_data = b;
      tick();
    }
    dut_->con_rx_push = 0;
    dut_->con_rx_commit = 1;
    tick();
    dut_->con_rx_commit = 0;
  }

  void push_card_bytes(const std::vector<uint8_t>& bytes) {
    for (size_t i = 0; i < 80; ++i) {
      dut_->cr_wr_en = 1;
      dut_->cr_wr_data = (i < bytes.size()) ? bytes[i] : 0x40;
      tick();
    }
    dut_->cr_wr_en = 0;
    dut_->cr_commit = 1;
    tick();
    dut_->cr_commit = 0;
  }

  void load_demo_card_deck() {
    // Card 1: IPL PSW (IA=0x0400) + IPL CCW1 (Read 56B -> 0x400, SLI=1)
    std::vector<uint8_t> c1(80, 0x40);
    auto put32 = [](std::vector<uint8_t>& v, size_t off, uint32_t w) {
      v[off + 0] = (w >> 24) & 0xFF;
      v[off + 1] = (w >> 16) & 0xFF;
      v[off + 2] = (w >> 8) & 0xFF;
      v[off + 3] = w & 0xFF;
    };
    put32(c1, 0, 0x00000000);
    put32(c1, 4, 0x00000400);
    put32(c1, 8, 0x02000400);
    put32(c1, 12, 0x20000038);
    push_card_bytes(c1);

    // Card 2: prints "CARD" + CR on 1052 (0x01F) and punches "CARD" on 2540 (0x00D)
    std::vector<uint8_t> c2(80, 0x40);
    put32(c2, 0, 0x41100428);  // LA 1,0x428
    put32(c2, 4, 0x50100048);  // ST 1,0x48
    put32(c2, 8, 0x9C00001F);  // SIO 01F
    put32(c2, 12, 0x9D00001F); // TIO 01F
    put32(c2, 16, 0x4720040C); // BC 2,0x40C
    put32(c2, 20, 0x41100430); // LA 1,0x430
    put32(c2, 24, 0x50100048); // ST 1,0x48
    put32(c2, 28, 0x9C00000D); // SIO 00D
    put32(c2, 32, 0x47F00420); // BC 15,0x420
    put32(c2, 36, 0xC3C1D9C4); // "CARD"
    put32(c2, 40, 0x09000424); // 1052 Write+CR 4B
    put32(c2, 44, 0x20000004);
    put32(c2, 48, 0x01000424); // 2540 Punch 4B
    put32(c2, 52, 0x20000004);
    push_card_bytes(c2);
  }

  void write_ckd_rec(int cyl, int head, int off, int r_num, const std::vector<uint8_t>& data) {
    size_t base = static_cast<size_t>((cyl * 2 + head) * 1024 + off);
    if (base + 8 + data.size() > disk_.size()) return;
    disk_[base + 0] = (cyl >> 8) & 0xFF;
    disk_[base + 1] = cyl & 0xFF;
    disk_[base + 2] = (head >> 8) & 0xFF;
    disk_[base + 3] = head & 0xFF;
    disk_[base + 4] = r_num & 0xFF;
    disk_[base + 5] = 0;
    disk_[base + 6] = (data.size() >> 8) & 0xFF;
    disk_[base + 7] = data.size() & 0xFF;
    for (size_t i = 0; i < data.size(); ++i) disk_[base + 8 + i] = data[i];
  }

  void load_demo_disk() {
    std::fill(disk_.begin(), disk_.end(), 0xFF);
    auto words = [](std::initializer_list<uint32_t> ws) {
      std::vector<uint8_t> out;
      for (uint32_t w : ws) {
        out.push_back((w >> 24) & 0xFF);
        out.push_back((w >> 16) & 0xFF);
        out.push_back((w >> 8) & 0xFF);
        out.push_back(w & 0xFF);
      }
      return out;
    };
    write_ckd_rec(0, 0, 0, 1, words({
        0x00000000, 0x00000400,
        0x06000400, 0x20000038,
        0x00000000, 0x00000000
    }));
    write_ckd_rec(0, 0, 32, 2, words({
        0x41100428, 0x50100048,
        0x9C000190, 0x9D000190,
        0x4720040C, 0x41100430,
        0x50100048, 0x9C00000E,
        0x47F00420, 0x00000000,
        0x06000500, 0x20000008,
        0x09000500, 0x20000008
    }));
    write_ckd_rec(0, 0, 96, 3, words({0xD4F3F0C4, 0xC9E2D25A})); // "M30DISK!"
  }

  void load_demo_tape() {
    std::fill(tape_.begin(), tape_.end(), 0x00);
    auto put_aws = [&](size_t pos, uint16_t prev_len, const std::vector<uint8_t>& pay) -> size_t {
      uint16_t cur = static_cast<uint16_t>(pay.size());
      tape_[pos + 0] = cur & 0xFF;
      tape_[pos + 1] = (cur >> 8) & 0xFF;
      tape_[pos + 2] = prev_len & 0xFF;
      tape_[pos + 3] = (prev_len >> 8) & 0xFF;
      tape_[pos + 4] = 0xA0;
      tape_[pos + 5] = 0x00;
      for (size_t i = 0; i < pay.size(); ++i) tape_[pos + 6 + i] = pay[i];
      return pos + 6 + pay.size();
    };
    auto words = [](std::initializer_list<uint32_t> ws) {
      std::vector<uint8_t> out;
      for (uint32_t w : ws) {
        out.push_back((w >> 24) & 0xFF);
        out.push_back((w >> 16) & 0xFF);
        out.push_back((w >> 8) & 0xFF);
        out.push_back(w & 0xFF);
      }
      return out;
    };
    size_t p1 = put_aws(0, 0, words({
        0x00000000, 0x00000400,
        0x02000400, 0x20000020,
        0x00000000, 0x00000000
    }));
    put_aws(p1, 24, words({
        0x41100410, 0x50100048,
        0x9C00000E, 0x47F0040C,
        0x89000418, 0x20000008,
        0xE2F3F6F0, 0x61F3F05A // "S360/30!"
    }));
  }

  void write_disk_bytes(uint32_t off, const std::vector<uint8_t>& data) {
    for (size_t i = 0; i < data.size() && (off + i) < disk_.size(); ++i) {
      disk_[off + i] = data[i];
    }
  }

  void write_tape_bytes(uint32_t off, const std::vector<uint8_t>& data) {
    for (size_t i = 0; i < data.size() && (off + i) < tape_.size(); ++i) {
      tape_[off + i] = data[i];
    }
  }

  void capture_fst(int ncycles) {
    if (ncycles < 1) ncycles = 1;
    if (ncycles > 20000) ncycles = 20000;
    Verilated::traceEverOn(true);
    if (tfp_) {
      tfp_->close();
      delete tfp_;
      tfp_ = nullptr;
    }
    tfp_ = new VerilatedFstC();
    dut_->trace(tfp_, 2);
    tfp_->open(fst_path_.c_str());
    for (int i = 0; i < ncycles; ++i) tick();
    tfp_->close();
    delete tfp_;
    tfp_ = nullptr;
    capture_version_++;
    capture_cycles_ = ncycles;
  }

  void clear_outputs() {
    console_log_.clear();
    printer_log_.clear();
    punch_log_.clear();
    punch_cur_.clear();
    alarm_count_ = 0;
    form_feeds_ = 0;
    punched_cards_ = 0;
  }

  void set_eof_key(bool v) { dut_->cr_eof_key = v ? 1 : 0; }
  void set_write_ring(bool v) { dut_->tape_write_ring = v ? 1 : 0; }

  std::string state_json() {
    dut_->eval();
    std::ostringstream os;
    os << "{";
    os << "\"cycles\":" << cycles_ << ",";
    os << "\"lamps\":{"
       << "\"system\":" << (dut_->lamp_system ? "true" : "false") << ","
       << "\"manual\":" << (dut_->lamp_manual ? "true" : "false") << ","
       << "\"wait\":" << (dut_->lamp_wait ? "true" : "false") << ","
       << "\"load\":" << (dut_->lamp_load ? "true" : "false") << ","
       << "\"proceed\":" << (dut_->con_proceed_lamp ? "true" : "false") << ","
       << "\"loadPt\":" << (dut_->tape_at_load_pt ? "true" : "false") << "},";
    os << "\"psw\":\"" << hex_u64(dut_->psw) << "\",";
    os << "\"ia\":\"" << hex_u32(static_cast<uint32_t>(dut_->psw & 0xFFFFFFULL)).substr(2) << "\",";
    os << "\"loadUnit\":\"" << hex_u32(dut_->panel_load_unit).substr(5) << "\",";
    os << "\"panelAddr\":\"" << hex_u32(dut_->panel_addr).substr(2) << "\",";
    os << "\"panelData\":\"" << hex_u32(dut_->panel_data_out) << "\",";
    os << "\"intCode\":\"" << hex_u32(dut_->int_code_dbg).substr(4) << "\",";
    os << "\"gprs\":[";
    for (int i = 0; i < 16; ++i) {
      if (i) os << ",";
      os << "\"" << hex_u32(dut_->gpr_dbg[i]) << "\"";
    }
    os << "],";
    os << "\"media\":{"
       << "\"cardsQueued\":" << static_cast<int>(dut_->cr_cards_queued) << ","
       << "\"punchedCards\":" << punched_cards_ << ","
       << "\"tapePos\":" << dut_->tape_cur_pos << ","
       << "\"writeRing\":" << (dut_->tape_write_ring ? "true" : "false") << ","
       << "\"formFeeds\":" << form_feeds_ << ","
       << "\"alarms\":" << alarm_count_ << "},";
    os << "\"console\":\"" << json_escape(console_log_) << "\",";
    os << "\"printer\":\"" << json_escape(printer_log_) << "\",";
    os << "\"punch\":\"" << json_escape(punch_log_) << "\",";
    os << "\"captureVersion\":" << capture_version_ << ",";
    os << "\"captureCycles\":" << capture_cycles_;
    os << "}";
    return os.str();
  }

 private:
  Vibm_s360_model30* dut_ = nullptr;
  VerilatedFstC* tfp_ = nullptr;
  std::string fst_path_;
  uint64_t sim_time_ = 0;
  uint64_t cycles_ = 0;
  int capture_version_ = 0;
  int capture_cycles_ = 0;
  std::vector<uint8_t> disk_;
  std::vector<uint8_t> tape_;
  std::string console_log_;
  std::string printer_log_;
  std::string punch_log_;
  std::string punch_cur_;
  int alarm_count_ = 0;
  int form_feeds_ = 0;
  int punched_cards_ = 0;
};

}  // namespace

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Model30Sim sim;
  std::string line;
  while (std::getline(std::cin, line)) {
    std::istringstream iss(line);
    std::string cmd;
    if (!(iss >> cmd)) continue;
    if (cmd == "QUIT") {
      break;
    } else if (cmd == "STATE") {
      // no-op
    } else if (cmd == "RUN") {
      int n = 1000;
      iss >> n;
      if (n < 1) n = 1;
      if (n > 200000) n = 200000;
      sim.step(n);
    } else if (cmd == "SYSRESET") {
      sim.pulse_sys_reset();
    } else if (cmd == "LOAD") {
      std::string uhex = "00C";
      iss >> uhex;
      uint16_t unit = static_cast<uint16_t>(std::strtoul(uhex.c_str(), nullptr, 16));
      sim.pulse_load(unit);
    } else if (cmd == "START") {
      sim.pulse_start();
    } else if (cmd == "STOP") {
      sim.pulse_stop();
    } else if (cmd == "INTERRUPT") {
      sim.pulse_interrupt();
    } else if (cmd == "DISPLAY") {
      std::string ahex = "0";
      iss >> ahex;
      sim.display_word(static_cast<uint32_t>(std::strtoul(ahex.c_str(), nullptr, 16)));
    } else if (cmd == "ALTER") {
      std::string ahex = "0", dhex = "0";
      iss >> ahex >> dhex;
      sim.alter_word(static_cast<uint32_t>(std::strtoul(ahex.c_str(), nullptr, 16)),
                     static_cast<uint32_t>(std::strtoul(dhex.c_str(), nullptr, 16)));
    } else if (cmd == "CONIN") {
      std::string hex;
      iss >> hex;
      sim.push_console_input(parse_hex_bytes(hex));
    } else if (cmd == "CARD_HEX") {
      std::string hex;
      iss >> hex;
      sim.push_card_bytes(parse_hex_bytes(hex));
    } else if (cmd == "EOF_KEY") {
      int v = 0;
      iss >> v;
      sim.set_eof_key(v != 0);
    } else if (cmd == "RING") {
      int v = 1;
      iss >> v;
      sim.set_write_ring(v != 0);
    } else if (cmd == "DEMO_CARD") {
      sim.load_demo_card_deck();
    } else if (cmd == "DEMO_DISK") {
      sim.load_demo_disk();
    } else if (cmd == "DEMO_TAPE") {
      sim.load_demo_tape();
    } else if (cmd == "DISK_HEX") {
      std::string ohex, hex;
      iss >> ohex >> hex;
      sim.write_disk_bytes(static_cast<uint32_t>(std::strtoul(ohex.c_str(), nullptr, 16)),
                           parse_hex_bytes(hex));
    } else if (cmd == "TAPE_HEX") {
      std::string ohex, hex;
      iss >> ohex >> hex;
      sim.write_tape_bytes(static_cast<uint32_t>(std::strtoul(ohex.c_str(), nullptr, 16)),
                           parse_hex_bytes(hex));
    } else if (cmd == "CLEAR_OUT") {
      sim.clear_outputs();
    } else if (cmd == "CAPTURE") {
      int n = 400;
      iss >> n;
      sim.capture_fst(n);
    }
    std::cout << sim.state_json() << "\n" << std::flush;
  }
  return 0;
}
