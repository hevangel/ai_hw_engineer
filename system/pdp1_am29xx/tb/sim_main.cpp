// Host harness for the PDP-1 Am29xx machine.
//
// Two modes share one core:
//   * batch:  --image FILE --trace FILE [--max-micro N] [--tw N] [--ss N]
//             runs from reset and writes one line per retired instruction
//             for the external-oracle diff.
//             --kbd TEXT types ASCII text on the typewriter keyboard (SIMH's
//             FIO-DEC translation and case shifts), --kbd-gap N paces it.
//   * server: line commands on stdin, one JSON object per line on stdout,
//             used by the web front panel and the system tests.
//
// A microcycle is one full clock period: the rising edge updates the glue
// registers and the Am2910, the transparent slice latches read during the high
// phase, and the slice RAM writes on the low phase.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <array>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

#include "Vpdp1_am29xx.h"
#include "verilated.h"
#if VM_TRACE_FST
#include "verilated_fst_c.h"
#endif

static unsigned long sbs_every = 0;
static FILE *lpt_fp = nullptr;
static unsigned long tick_every = 0;
static bool sbs16 = false, drp = false;
static unsigned ctl_word = 0;
// --ctl-script: "N WORD" lines (N decimal and ascending, WORD octal). Once N
// points have been plotted the control boxes read WORD (SIMH: ws_log.c).
static std::deque<std::pair<unsigned long, unsigned>> ctl_script;
static unsigned long dpy_points = 0;
static int pen_x = -1, pen_y = -1;
static std::string tape_path;
static FILE *ptp_fp = nullptr;   // --ptp: punched frames
static FILE *tty_fp = nullptr;
static FILE *dpy_fp = nullptr;   // --dpy: Type 30 points, "x y intensity" per plot   // --tty: typewriter codes, one 6-bit code per byte
static long stop_pc = -1;
static std::vector<uint32_t> drum(131072, 0);
static std::vector<uint32_t> dtape(578 * 256, 0);
static std::string dt_path;
static std::string drum_path, memout_path;

namespace {

constexpr int kMemWords = 4096;   // one bank
unsigned mem_banks = 1;           // --mem K: fitted core, 4K-64K words

// SIMH pdp1_stddev.c ascii_to_fiodec: FIO-DEC code, 0100 = upper case,
// 0200 = either case, 0 = no key.
static const unsigned kAsciiToFiodec[128] = {
    0, 0, 0, 0, 0, 0, 0, 0,
    0275, 0236, 0277, 0, 0213, 0277, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0,
    0200, 0105, 0101, 0104, 0, 0, 0106, 0102,
    057, 055, 0173, 0154, 033, 054, 073, 021,
    020, 001, 002, 003, 004, 005, 006, 007,
    010, 011, 0, 0, 0107, 0133, 0110, 0121,
    040, 0161, 0162, 0163, 0164, 0165, 0166, 0167,
    0170, 0171, 0141, 0142, 0143, 0144, 0145, 0146,
    0147, 0150, 0151, 0122, 0123, 0124, 0125, 0126,
    0127, 0130, 0131, 0157, 056, 0155, 0111, 0140,
    0120, 061, 062, 063, 064, 065, 066, 067,
    070, 071, 041, 042, 043, 044, 045, 046,
    047, 050, 051, 022, 023, 024, 025, 026,
    027, 030, 031, 0, 0156, 0, 0103, 0275};

struct Machine {
  Vpdp1_am29xx *top = nullptr;
  VerilatedContext *ctx = nullptr;
  std::deque<unsigned> tape;
  std::deque<unsigned> keys;
  // Keys are offered at least kbd_gap microcycles apart (--kbd-gap), as a
  // typist or SIMH's keyboard poll would: the keyboard buffer holds one code.
  unsigned long long kbd_gap = 30000, kbd_next = 0;
  unsigned kbd_uc = 0;                            // typist's case, as SIMH tty_uc
  // Type ASCII text as SIMH's keyboard does: rubout is backspace, a key in
  // the other case is preceded by the case-shift code (074 upper, 072 lower).
  void type_text(const std::string &text) {
    for (unsigned char ch : text) {
      unsigned c = ch & 0177;
      if (c == 0177) c = '\b';
      unsigned in = kAsciiToFiodec[c];
      if (in == 0) continue;
      if (!(in & 0200) && (in & 0100) != kbd_uc) {
        kbd_uc = in & 0100;
        keys.push_back(kbd_uc ? 074 : 072);
      }
      keys.push_back(in & 077);
    }
  }
  std::vector<std::string> trace_lines;
  std::vector<std::array<int, 3>> plots;
  std::vector<unsigned> tty_codes;
  unsigned micro = 0;
  unsigned long long total_micro = 0;
#if VM_TRACE_FST
  VerilatedFstC *tfp = nullptr;
#endif

  void clock_cycle() {
    top->clk_i = 1;
    top->eval();
    top->clk_i = 0;
    top->eval();
    micro++;
    total_micro++;
  }

  void reset() {
    top->rst_n_i = 0;
    top->resume_i = 1;
    for (int i = 0; i < 4; i++) clock_cycle();
    top->rst_n_i = 1;
    top->resume_i = 0;
    clock_cycle();
  }

  void load_word(unsigned addr, unsigned word) {
    top->host_addr_i = addr & 0xffff;
    top->host_wdata_i = word & 0x3ffff;
    top->host_we_i = 1;
    clock_cycle();
    top->host_we_i = 0;
  }

  unsigned read_word(unsigned addr) {
    top->host_addr_i = addr & 0xffff;
    top->eval();
    return top->host_rdata_o & 0x3ffff;
  }

  void feed_io() {
    {
      unsigned a = top->drm_maddr_o & 0x1ffff;
      if (top->drm_mwe_o) drum[a] = top->drm_mwdata_o & 0x3ffff;
      top->drm_mrdata_i = drum[a];
    }
    {
      unsigned a = top->dt_maddr_o % dtape.size();
      if (top->dt_mwe_o) dtape[a] = top->dt_mwdata_o & 0x3ffff;
      top->dt_mrdata_i = dtape[a];
    }
    top->tape_valid_i = !tape.empty();
    top->tape_data_i = tape.empty() ? 0 : tape.front();
    top->kbd_valid_i = !keys.empty() && total_micro >= kbd_next;
    top->kbd_data_i = keys.empty() ? 0 : keys.front();
    if (top->tape_pop_o && !tape.empty()) tape.pop_front();
    if (top->kbd_pop_o && !keys.empty()) { keys.pop_front(); kbd_next = total_micro + kbd_gap; }
  }

  // Halted with no console key action (such as read-in) in progress.
  bool idle() const { return top->halted_o && !top->key_busy_o; }

  // STOP: the machine halts at the end of the current instruction.
  void stop() {
    top->stop_i = 1;
    for (int i = 0; i < 100000 && !idle(); i++) step_cycle();
    top->stop_i = 0;
  }

  // A console lever key. The keys act on a halted machine, so stop it first.
  // READ IN returns once the reader has started; the caller runs the machine.
  void press(int code, bool up) {
    if (!idle()) stop();
    top->key_i = code;
    top->key_up_i = up;
    top->key_stb_i = 1;
    step_cycle();
    top->key_stb_i = 0;
    for (int i = 0; code != 3 && i < 100 && top->key_busy_o; i++) step_cycle();
  }

  bool mount(const std::string &path) {
    FILE *f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    int c;
    while ((c = std::fgetc(f)) != EOF) tape.push_back((unsigned)c & 0377);
    std::fclose(f);
    return true;
  }

  unsigned long tick_cnt = 0;
  void step_cycle() {
    feed_io();
    top->tick_i = (tick_every && (++tick_cnt % tick_every) == 0);
    clock_cycle();
    if (top->dpy_stb_o && dpy_fp)
      std::fprintf(dpy_fp, "%d %d %d\n", (int)top->dpy_x_o, (int)top->dpy_y_o, (int)top->dpy_int_o);
    if (top->dpy_stb_o) {
      dpy_points++;
      while (!ctl_script.empty() && dpy_points >= ctl_script.front().first) {
        top->ctl_i = ctl_script.front().second & 0x3ffff;
        ctl_script.pop_front();
      }
      plots.push_back({(int)top->dpy_x_o, (int)top->dpy_y_o, (int)top->dpy_int_o});
      if (plots.size() > 20000) plots.erase(plots.begin(), plots.begin() + 10000);
    }
    if (top->lpt_stb_o && lpt_fp) std::fputc((int)top->lpt_char_o, lpt_fp);
    if (top->punch_stb_o && ptp_fp) std::fputc((int)(top->punch_data_o & 0377), ptp_fp);
    if (top->tty_stb_o && tty_fp) std::fputc((int)(top->tty_data_o & 077), tty_fp);
    if (top->tty_stb_o) {
      tty_codes.push_back((unsigned)top->tty_data_o & 0x3fff);
      if (tty_codes.size() > 4000) tty_codes.erase(tty_codes.begin(), tty_codes.begin() + 2000);
    }
  }
};

std::string json_state(Machine &m) {
  char buf[512];
  std::snprintf(buf, sizeof(buf),
                "{\"pc\":%u,\"ac\":%u,\"io\":%u,\"ir\":%u,\"mb\":%u,\"ma\":%u,"
                "\"ov\":%u,\"halted\":%u,\"illegal\":%u,\"microaddr\":%u,\"sbsEnb\":%u,"
                "\"sbsPending\":%u,\"flags\":%u,\"microcycles\":%llu,"
                "\"coreCycles\":%u,\"readin\":%u}",
                (unsigned)m.top->pc_o, (unsigned)m.top->ac_o, (unsigned)m.top->io_o,
                (unsigned)m.top->ir_o, (unsigned)m.top->mb_o, (unsigned)m.top->ma_o,
                (unsigned)m.top->ov_o, (unsigned)m.idle(),
                (unsigned)m.top->illegal_o, (unsigned)m.top->microaddr_o,
                (unsigned)m.top->sbs_enb_o,
                (unsigned)m.top->sbs_pending_o, (unsigned)m.top->flag_o,
                (unsigned long long)m.total_micro, (unsigned)m.top->core_cycles_o,
                (unsigned)m.top->readin_o);
  return buf;
}

bool load_hex(Machine &m, const std::string &path, std::string &err) {
  std::ifstream in(path);
  if (!in) {
    err = "cannot open " + path;
    return false;
  }
  std::string line;
  int loaded = 0;
  while (std::getline(in, line)) {
    if (line.empty() || line[0] == '#' || line[0] == ';') continue;
    std::istringstream iss(line);
    unsigned addr = 0, word = 0;
    if (!(iss >> std::oct >> addr >> word)) {
      err = "bad image line: " + line;
      return false;
    }
    m.load_word(addr, word);
    loaded++;
  }
  return loaded > 0 || (err.clear(), true);
}

void run_cycles(Machine &m, unsigned long cycles) {
  for (unsigned long i = 0; i < cycles; i++) {
    m.step_cycle();
    if (m.top->trace_o) {
      char buf[256];
      std::snprintf(buf, sizeof(buf), "%04o %06o %06o %06o %o %02o %llu\n",
                    (unsigned)m.top->trace_pc_o & 0xffff,
                    (unsigned)m.top->trace_ir_o & 0x3ffff,
                    (unsigned)m.top->trace_ac_o & 0x3ffff,
                    (unsigned)m.top->trace_io_o & 0x3ffff,
                    (unsigned)m.top->trace_ov_o & 1,
                    (unsigned)m.top->trace_pf_o & 0x3f,
                    (unsigned long long)m.top->trace_micro_o);
      m.trace_lines.emplace_back(buf);
    }
    if (m.idle()) break;
    if (stop_pc >= 0 && m.top->trace_o && (long)(m.top->trace_pc_o & 0xffff) == stop_pc) break;
  }
}

}  // namespace


int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  Machine m;
  m.ctx = new VerilatedContext;
  m.ctx->commandArgs(argc, argv);
  m.top = new Vpdp1_am29xx{m.ctx};

  std::string image, trace_path, kbd_text;
  unsigned long max_micro = 400000;
  unsigned tw = 0, ss = 0;
  bool batch = false, readin = false;

  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    if (a == "--image" && i + 1 < argc) image = argv[++i];
    else if (a == "--trace" && i + 1 < argc) trace_path = argv[++i];
    else if (a == "--max-micro" && i + 1 < argc) max_micro = std::strtoul(argv[++i], nullptr, 0);
    else if (a == "--tw" && i + 1 < argc) tw = std::strtoul(argv[++i], nullptr, 8);
    else if (a == "--ss" && i + 1 < argc) ss = std::strtoul(argv[++i], nullptr, 8);
    else if (a == "--sbs16") sbs16 = true;
    else if (a == "--drp") drp = true;   // Type 23 parallel drum on --drum
    else if (a == "--ctl" && i + 1 < argc) ctl_word = std::strtoul(argv[++i], nullptr, 8);
    else if (a == "--ctl-script" && i + 1 < argc) {
      std::ifstream in(argv[++i]);
      if (!in) { std::cerr << "cannot open " << argv[i] << "\n"; return 1; }
      unsigned long n; unsigned w;
      while (in >> std::dec >> n >> std::oct >> w) ctl_script.emplace_back(n, w);
    }
    else if (a == "--pen" && i + 1 < argc) std::sscanf(argv[++i], "%d,%d", &pen_x, &pen_y);
    else if (a == "--tick" && i + 1 < argc) tick_every = std::strtoul(argv[++i], nullptr, 0);
    else if (a == "--tape" && i + 1 < argc) tape_path = argv[++i];
    else if (a == "--stop-pc" && i + 1 < argc) stop_pc = std::strtol(argv[++i], nullptr, 8);
    else if (a == "--dt" && i + 1 < argc) dt_path = argv[++i];
    else if (a == "--drum" && i + 1 < argc) drum_path = argv[++i];
    else if (a == "--memout" && i + 1 < argc) memout_path = argv[++i];
    else if (a == "--lpt" && i + 1 < argc) lpt_fp = std::fopen(argv[++i], "wb");
    else if (a == "--ptp" && i + 1 < argc) ptp_fp = std::fopen(argv[++i], "wb");
    else if (a == "--dpy" && i + 1 < argc) dpy_fp = std::fopen(argv[++i], "w");
    else if (a == "--tty" && i + 1 < argc) tty_fp = std::fopen(argv[++i], "wb");
    else if (a == "--kbd" && i + 1 < argc) kbd_text = argv[++i];
    else if (a == "--kbd-gap" && i + 1 < argc) m.kbd_gap = std::strtoull(argv[++i], nullptr, 0);
    else if (a == "--sbs-every" && i + 1 < argc) sbs_every = std::strtoul(argv[++i], nullptr, 0);
    else if (a == "--ta" && i + 1 < argc) m.top->ta_i = std::strtoul(argv[++i], nullptr, 8);
    else if (a == "--readin") readin = true;   // press READ IN with --tape mounted
    else if (a == "--batch") batch = true;
    else if (a == "--mem" && i + 1 < argc) {
      unsigned k = std::strtoul(argv[++i], nullptr, 0);   // K words, multiple of 4
      mem_banks = (k < 4 ? 4 : k > 64 ? 64 : k) / 4;
    }
  }

  m.top->tw_i = tw & 0x3ffff;
  m.top->ss_i = ss & 0x3f;
  m.top->tape_valid_i = 0;
  m.top->kbd_valid_i = 0;
  m.type_text(kbd_text);
  m.kbd_next = m.kbd_gap;   // the first key comes one gap after the start
  m.top->sbs_req_i = 0;
  m.top->sbs16_i = sbs16;
  m.top->drp_sel_i = drp;
  m.top->ctl_i = ctl_word;
  m.top->pen_en_i = pen_x >= 0;
  m.top->pen_x_i = pen_x < 0 ? 0 : pen_x;
  m.top->pen_y_i = pen_y < 0 ? 0 : pen_y;
  m.top->host_we_i = 0;
  m.top->mem_banks_i = mem_banks;
  m.top->rst_n_i = 0;
  m.top->resume_i = 0;
  m.top->eval();
  m.reset();

  if (!image.empty()) {
    std::string err;
    // Hold the CPU in reset while the image is written: a running CPU would
    // execute (and store into) a half-loaded image, so results would depend on
    // the image length.
    m.top->rst_n_i = 0;
    m.top->resume_i = 1;
    if (!load_hex(m, image, err)) {
      std::cerr << err << "\n";
      return 1;
    }
    m.reset();
  }

  if (!tape_path.empty()) {
    // The reader takes the tape frame by frame (8 channels); rpb assembles
    // words from frames with channel 8 punched.
    if (!m.mount(tape_path)) { std::cerr << "cannot open " << tape_path << "\n"; return 1; }
  }
  if (!dt_path.empty()) {
    FILE *f = std::fopen(dt_path.c_str(), "rb");
    if (f) { size_t n = std::fread(dtape.data(), 4, dtape.size(), f); (void)n; std::fclose(f); }
  }
  if (!drum_path.empty()) {
    FILE *f = std::fopen(drum_path.c_str(), "rb");
    if (f) { size_t n = std::fread(drum.data(), 4, drum.size(), f); (void)n; std::fclose(f); }
  }
  if (readin) {
    m.press(3, false);
    m.trace_lines.clear();
  }
  if (batch) {
    if (sbs_every == 0) {
      run_cycles(m, max_micro);
    } else {
      // Host sequence-break requests: one pulse every sbs_every micro-cycles.
      for (unsigned long done = 0; done < max_micro; done += sbs_every) {
        m.top->sbs_req_i = 1;
        run_cycles(m, 1);
        m.top->sbs_req_i = 0;
        run_cycles(m, sbs_every - 1);
        if (m.idle()) break;
      }
    }
    if (!trace_path.empty()) {
      std::ofstream out(trace_path);
      for (auto &line : m.trace_lines) out << line;
    }
    if (!drum_path.empty()) {
      FILE *f = std::fopen(drum_path.c_str(), "wb");
      if (f) { std::fwrite(drum.data(), 4, drum.size(), f); std::fclose(f); }
    }
    if (!dt_path.empty()) {
      FILE *f = std::fopen(dt_path.c_str(), "wb");
      if (f) { std::fwrite(dtape.data(), 4, dtape.size(), f); std::fclose(f); }
      if (m.top->dt_csum_miss_o) std::fprintf(stderr, "DT checksum needed before ready\n");
    }
    if (!memout_path.empty()) {
      FILE *f = std::fopen(memout_path.c_str(), "w");
      if (f) { for (unsigned a = 0; a < kMemWords * mem_banks; a++) std::fprintf(f, "%06o\n", m.read_word(a)); std::fclose(f); }
    }
    std::printf("%s\n", json_state(m).c_str());
    std::printf("TRACES %zu\n", m.trace_lines.size());
    std::cout.flush();
    return 0;
  }

  std::string line;
  while (std::getline(std::cin, line)) {
    std::istringstream iss(line);
    std::string cmd;
    iss >> cmd;
    if (cmd.empty()) continue;
    if (cmd == "STATE") {
      std::cout << json_state(m) << "\n";
    } else if (cmd == "RUN" || cmd == "STEP") {
      unsigned long n = 1;
      iss >> n;
      if (cmd == "RUN") {
        run_cycles(m, n);
      } else {
        unsigned long done = 0;
        size_t before = m.trace_lines.size();
        while (done < n) {
          m.step_cycle();
          if (m.top->trace_o) {
            char buf[256];
            std::snprintf(buf, sizeof(buf), "%04o %06o %06o %06o %o %02o %llu\n",
                          (unsigned)m.top->trace_pc_o & 0xffff,
                          (unsigned)m.top->trace_ir_o & 0x3ffff,
                          (unsigned)m.top->trace_ac_o & 0x3ffff,
                          (unsigned)m.top->trace_io_o & 0x3ffff,
                          (unsigned)m.top->trace_ov_o & 1,
                          (unsigned)m.top->trace_pf_o & 0x3f,
                          (unsigned long long)m.top->trace_micro_o);
            m.trace_lines.emplace_back(buf);
            done++;
          }
          if (m.idle()) break;
        }
        (void)before;
      }
      std::cout << json_state(m) << "\n";
    } else if (cmd == "RESUME") {
      m.top->resume_i = 1;
      m.step_cycle();
      m.top->resume_i = 0;
      std::cout << json_state(m) << "\n";
    } else if (cmd == "CYCLES") {
      unsigned long n = 1;
      iss >> n;
      for (unsigned long i = 0; i < n; i++) {
        std::printf("C %04o %06o %06o %06o %06o %o %06o %05o %08o %o\n",
                    (unsigned)m.top->microaddr_o,
                    (unsigned)m.top->pc_o, (unsigned)m.top->ir_o,
                    (unsigned)m.top->ac_o, (unsigned)m.top->io_o,
                    (unsigned)m.top->ov_o, (unsigned)m.top->dbg_d_o,
                    (unsigned)m.top->dbg_y_o,
                    (unsigned)m.top->dbg_uc_o);
        m.step_cycle();
      }
      std::cout << json_state(m) << "\n";
    } else if (cmd == "TA") {               // extension and address switches
      unsigned value = 0;
      iss >> std::oct >> value;
      m.top->ta_i = value & 0177777;
      std::cout << json_state(m) << "\n";
    } else if (cmd == "EXTEND") {           // EXTEND switch
      unsigned value = 0;
      iss >> value;
      m.top->ext_sw_i = value & 1;
      std::cout << json_state(m) << "\n";
    } else if (cmd == "STOP") {
      m.stop();
      std::cout << json_state(m) << "\n";
    } else if (cmd == "PRESS") {            // PRESS START [UP] | EXAMINE | DEPOSIT | READIN
      std::string key, how;
      iss >> key >> how;
      int code = key == "START" ? 0 : key == "EXAMINE" ? 1 : key == "DEPOSIT" ? 2 : key == "READIN" ? 3 : -1;
      if (code < 0) { std::cout << "{\"ok\":false,\"error\":\"unknown key\"}\n"; std::cout.flush(); continue; }
      m.press(code, how == "UP");
      std::cout << json_state(m) << "\n";
    } else if (cmd == "TAPEBIN") {          // mount a tape image: raw 8-channel frames
      std::string path;
      iss >> path;
      m.tape.clear();
      bool ok = m.mount(path);
      std::cout << "{\"ok\":" << (ok ? "true" : "false") << ",\"frames\":" << m.tape.size() << "}\n";
    } else if (cmd == "TW") {
      unsigned value = 0;
      iss >> std::oct >> value;
      m.top->tw_i = value & 0x3ffff;
      std::cout << json_state(m) << "\n";
    } else if (cmd == "SS") {
      unsigned value = 0;
      iss >> std::oct >> value;
      m.top->ss_i = value & 0x3f;
      std::cout << json_state(m) << "\n";
    } else if (cmd == "RESET") {
      m.reset();
      std::cout << json_state(m) << "\n";
    } else if (cmd == "LOAD") {
      std::string path;
      iss >> path;
      std::string err;
      bool ok = load_hex(m, path, err);
      std::cout << (ok ? "{\"ok\":true}" : "{\"ok\":false,\"error\":\"" + err + "\"}") << "\n";
    } else if (cmd == "EXAMINE") {
      unsigned addr = 0;
      iss >> std::oct >> addr;
      std::cout << "{\"addr\":" << addr << ",\"word\":" << m.read_word(addr) << "}\n";
    } else if (cmd == "DEPOSIT") {
      unsigned addr = 0, word = 0;
      iss >> std::oct >> addr >> word;
      m.load_word(addr, word);
      std::cout << "{\"ok\":true}\n";
    } else if (cmd == "KEY") {
      unsigned key = 0;
      iss >> std::hex >> key;
      m.keys.push_back(key & 0x3ffff);
      std::cout << "{\"ok\":true}\n";
    } else if (cmd == "KEYCLEAR") {
      m.keys.clear();
      std::cout << "{\"ok\":true}\n";
    } else if (cmd == "TAPE") {
      std::string path;
      iss >> path;
      std::ifstream in(path);
      unsigned word = 0;
      int count = 0;
      while (in >> std::oct >> word) {
        for (int k = 12; k >= 0; k -= 6) m.tape.push_back(0200 | ((word >> k) & 077));   // binary frames
        count++;
      }
      std::cout << "{\"ok\":true,\"words\":" << count << "}\n";
    } else if (cmd == "TAPECLEAR") {
      m.tape.clear();
      std::cout << "{\"ok\":true}\n";
    } else if (cmd == "WAVE") {
#if VM_TRACE_FST
      unsigned long n = 4000;
      iss >> n;
      std::string path;
      iss >> path;
      if (path.empty()) path = "system/pdp1_am29xx/work/waveform.fst";
      if (m.tfp) { m.tfp->close(); delete m.tfp; m.tfp = nullptr; }
      m.tfp = new VerilatedFstC;
      m.top->trace(m.tfp, 5);
      m.tfp->open(path.c_str());
      m.reset();
      for (unsigned long i = 0; i < n; i++) {
        m.step_cycle();
        m.ctx->timeInc(1);
        m.tfp->dump(m.ctx->time());
      }
      m.tfp->close();
      std::printf("{\"ok\":true,\"cycles\":%lu,\"path\":\"%s\"}\n", n, path.c_str());
#else
      std::printf("{\"ok\":false,\"error\":\"FST tracing not compiled\"}\n");
#endif
    } else if (cmd == "EVENTS") {
      std::string out = "{\"plots\":[";
      for (size_t i = 0; i < m.plots.size(); i++) {
        char buf[64];
        std::snprintf(buf, sizeof(buf), "%s[%d,%d,%d]", i ? "," : "",
                      m.plots[i][0], m.plots[i][1], m.plots[i][2]);
        out += buf;
      }
      out += "],\"tty\":[";
      for (size_t i = 0; i < m.tty_codes.size(); i++) {
        char buf[16];
        std::snprintf(buf, sizeof(buf), "%s%u", i ? "," : "", m.tty_codes[i]);
        out += buf;
      }
      out += "]}";
      m.plots.clear();
      m.tty_codes.clear();
      std::cout << out << "\n";
    } else if (cmd == "TRACEDUMP") {
      std::cout << "{\"count\":" << m.trace_lines.size() << "}\n";
    } else if (cmd == "QUIT") {
      break;
    } else {
      std::cout << "{\"error\":\"unknown command\"}\n";
    }
    std::cout.flush();
  }

  m.top->final();
  delete m.top;
  delete m.ctx;
  return 0;
}
