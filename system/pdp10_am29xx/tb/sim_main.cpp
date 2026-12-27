// Host harness for the PDP-10 Am29xx machine.
//
// Batch mode:
//   Vpdp10_am29xx --image FILE [--trace FILE] [--max-micro N] [--sw N] [--memk K]
//                [--memout FILE] [--tape FILE] [--punch FILE] [--tty FILE] [--readin]
//                [--lpt FILE] [--dt U:FILE]... [--dp U:FILE]...
//                [--as ADDR --acond C] [--cont N]
//                [--kbd TEXT] [--kbd-every N] [--tick-every N]
//                [--fst FILE [--fst-cycles N]]
// Server mode (--server): one command per line on stdin, one JSON object per
// line on stdout; used by the web front panel (host/server.py).
//
// The image is "addr word" octal pairs, one per line, plus "start ADDR".
// The trace has one line per instruction in SIMH history order (after the
// effective address, before execution): PC AC EA FLAGS IR, octal. FLAGS is
// SIMH's history encoding (flags << 5 | push overflow << 3). A byte
// instruction's second pass is marked "B" and has no IR. A batch run ends
// at a halt or at --max-micro; --cont N continues after the first N halts.
// --as and --acond set the console address switches and the address
// condition switches (octal: 20 instruction fetch, 10 data fetch, 4 write,
// 2 address stop, 1 address break), as SIMH's AS and ACOND registers.
//
// A microcycle is one clock period: the rising edge updates the glue
// registers and the Am2910, the slice latches read during the high phase and
// the slice RAM writes on the low phase.
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

#include "Vpdp10_am29xx.h"
#include "verilated.h"
#include "verilated_fst_c.h"

namespace {

// The line printer mechanism and its paper (SIMH kx10_lp.c lpt_svc,
// lpt_output and lpt_printline): the LP10 controller in the RTL hands over
// each character of a DATAO word, or a line clear. Lines are 132 columns;
// a page is 66 lines with a 6-line margin.
struct Printer {
  FILE *f = nullptr;
  int col = 0, pos = 0, line = 1;
  bool del = false;
  char buf[134 * 3];
  static constexpr int capac = 66, margin = 6;

  void printline(int nl) {
    bool trim = false;
    while (col >= 0 && pos > 0 && buf[pos - 1] == ' ') { col--; pos--; trim = true; }
    if (col != 0 || trim) buf[pos++] = '\r';
    if (nl != 0) { buf[pos++] = '\n'; line++; }
    if (nl > 0 && line >= capac - margin) { buf[pos++] = '\f'; line = 0; }
    else if (nl < 0 && line >= capac) line = 0;
    if (f) std::fwrite(buf, 1, pos, f);
    col = 0;
    pos = 0;
  }
  void output(char c) {
    if (c == 0) return;
    if (col == 132) printline(1);
    if (c >= 040 && c < 0177) { buf[pos++] = c; col++; }
  }
  void skip(int mod) {
    printline(1);
    while (line % mod != 0) { if (f) std::fputs("\r\n", f); line++; }
  }
  void clear() {
    del = false;
    for (int p = 0; p < col; p++) buf[p] = ' ';
    pos = col;
    printline(0);
  }
  void put(char c) {
    if (del) { output(c); del = false; return; }
    if (c == 0177) { del = true; return; }
    if (c >= 040) { output(c); return; }
    switch (c) {
    case 011: output(' '); while ((col & 07) != 0) output(' '); break;
    case 015: printline(0); break;
    case 012: printline(1); break;
    case 014: printline(0); if (f) std::fputc('\f', f); line = 0; break;
    case 013: skip(20); break;
    case 020: skip(30); break;
    case 021: skip(2); break;
    case 022: skip(3); break;
    case 023: printline(-1); break;
    default: break;
    }
  }
};

// A DECtape on a TU55/TU56 transport, as SIMH's 18b/36b image: one
// little-endian 32-bit word per 18-bit half word, 578 blocks of 128 words.
// The image is written back on exit only if the program wrote to it, then
// at full length, as SIMH's dt_flush.
struct DecTape {
  static constexpr unsigned kHalves = 578 * 256;
  std::string path;
  std::vector<uint32_t> buf;
  bool mounted = false, written = false;

  bool mount(const std::string &p) {
    path = p;
    buf.assign(kHalves, 0);
    FILE *f = std::fopen(p.c_str(), "rb");
    if (!f) return false;
    size_t n = std::fread(buf.data(), sizeof(uint32_t), kHalves, f);
    (void)n;
    std::fclose(f);
    mounted = true;
    return true;
  }
  static unsigned off(unsigned a) { return (((a >> 7) & 01777) * 128 + (a & 0177)) * 2; }
  uint64_t read(unsigned a) const {
    unsigned o = off(a);
    if (!mounted || o + 1 >= kHalves) return 0;
    return ((uint64_t)(buf[o] & 0777777) << 18) | (buf[o + 1] & 0777777);
  }
  void write(unsigned a, uint64_t w) {
    unsigned o = off(a);
    if (!mounted || o + 1 >= kHalves) return;
    buf[o] = (uint32_t)((w >> 18) & 0777777);
    buf[o + 1] = (uint32_t)(w & 0777777);
    written = true;
  }
  void flush() {
    if (!mounted || !written) return;
    FILE *f = std::fopen(path.c_str(), "wb");
    if (!f) { std::perror(path.c_str()); return; }
    std::fwrite(buf.data(), sizeof(uint32_t), kHalves, f);
    std::fclose(f);
  }
};

// A disk pack on an RP03 drive, as SIMH's disk image ("SIMH" format): one
// little-endian 64-bit word per 36-bit word, sector after sector (128
// words, 10 sectors per surface, 20 surfaces per cylinder). Words past the
// end of the file read as zero; a write extends the file to the end of its
// sector, as SIMH writes whole sectors. Written back on exit if written.
struct DiskPack {
  std::string path;
  std::vector<uint64_t> w;
  bool mounted = false, written = false;

  bool mount(const std::string &p) {
    path = p;
    w.clear();
    FILE *f = std::fopen(p.c_str(), "rb");
    if (!f) return false;
    uint64_t v;
    while (std::fread(&v, sizeof v, 1, f) == 1) w.push_back(v);
    std::fclose(f);
    mounted = true;
    return true;
  }
  uint64_t read(unsigned a) const {
    return (mounted && a < w.size()) ? (w[a] & 0777777777777ULL) : 0;
  }
  void write(unsigned a, uint64_t v) {
    if (!mounted) return;
    size_t end = ((size_t)a / 128 + 1) * 128;
    if (w.size() < end) w.resize(end, 0);
    w[a] = v & 0777777777777ULL;
    written = true;
  }
  void flush() {
    if (!mounted || !written) return;
    FILE *f = std::fopen(path.c_str(), "r+b");
    if (!f) { std::perror(path.c_str()); return; }
    std::fwrite(w.data(), sizeof(uint64_t), w.size(), f);
    std::fclose(f);
  }
};

struct Machine {
  VerilatedContext *ctx = nullptr;
  Vpdp10_am29xx *top = nullptr;
  std::deque<unsigned> keys;
  Printer lpt;
  DecTape dt[8];
  DiskPack dp[8];
  std::vector<unsigned char> tape;
  std::string tty_out;
  FILE *ftr = nullptr, *fpu = nullptr, *ftt = nullptr;
  unsigned long kbd_every = 0, tick_every = 0;
  unsigned long long micro = 0, insts = 0, last_key = 0;
  unsigned start = 0;
  VerilatedFstC *fst = nullptr;
  unsigned long long fst_left = 0;
  uint64_t ts = 0;

  // Waveform dumping is limited to the first --fst-cycles microcycles.
  void cycle() {
    top->clk_i = 1;
    top->eval();
    dump();
    top->clk_i = 0;
    top->eval();
    dump();
    if (fst && fst_left && --fst_left == 0) { fst->close(); delete fst; fst = nullptr; }
  }

  void dump() {
    ts += 5;
    if (fst) fst->dump(ts);
  }

  // Power-up: hold reset (the sequencer sits at its JZ vector), release,
  // and load the PC from the START address.
  void reset(unsigned pc) {
    top->rst_n_i = 0;
    top->resume_i = 0;
    for (int i = 0; i < 4; i++) cycle();
    top->rst_n_i = 1;
    set_pc(pc);
  }

  void set_pc(unsigned pc) {
    top->host_pc_we_i = 1;
    top->host_wdata_i = pc & 0777777;
    cycle();
    top->host_pc_we_i = 0;
  }

  void deposit(unsigned a, uint64_t w) {
    top->host_addr_i = a & 0777777;
    top->host_wdata_i = w & 0777777777777ULL;
    top->host_we_i = 1;
    cycle();
    top->host_we_i = 0;
  }

  uint64_t examine(unsigned a) {
    top->host_addr_i = a & 0777777;
    top->eval();
    return top->host_rdata_o & 0777777777777ULL;
  }

  bool load(const std::string &path) {
    FILE *fi = std::fopen(path.c_str(), "r");
    if (!fi) return false;
    char line[256];
    while (std::fgets(line, sizeof line, fi)) {
      unsigned a;
      unsigned long long w;
      if (std::sscanf(line, "start %o", &a) == 1) { start = a; continue; }
      if (std::sscanf(line, "%o %llo", &a, &w) == 2) deposit(a, w);
    }
    std::fclose(fi);
    return true;
  }

  void add_keys(const std::string &text) {
    for (char c : text) {
      unsigned k = (unsigned char)c & 0177;
      if (k == '\n') k = '\r';
      keys.push_back(k);
    }
  }

  // One microcycle with the host devices attached.
  void step() {
    // The reader's tape is memory at the position the reader asks for.
    top->tape_valid_i = top->tape_addr_o < tape.size();
    top->tape_data_i = top->tape_addr_o < tape.size() ? tape[top->tape_addr_o] : 0;
    {
      unsigned a = top->dt_rd_addr_o;
      top->dt_rd_data_i = dt[(a >> 17) & 7].read(a & 0377777);
      unsigned d = top->dp_rd_addr_o;
      top->dp_rd_data_i = dp[(d >> 24) & 7].read(d & 077777777);
    }
    top->kbd_valid_i = !keys.empty() && (kbd_every == 0 || insts >= last_key + kbd_every);
    top->kbd_data_i = keys.empty() ? 0 : keys.front();
    top->tick_i = tick_every && micro && (micro % tick_every) == 0;
    cycle();
    micro++;
    if (top->kbd_pop_o && !keys.empty()) { keys.pop_front(); last_key = insts; }
    if (top->punch_stb_o && fpu) std::fputc(top->punch_data_o, fpu);
    if (top->dt_wr_o) {
      unsigned a = top->dt_wr_addr_o;
      dt[(a >> 17) & 7].write(a & 0377777, top->dt_wr_data_o);
    }
    if (top->dp_wr_o) {
      unsigned a = top->dp_wr_addr_o;
      dp[(a >> 24) & 7].write(a & 077777777, top->dp_wr_data_o);
    }
    if (top->lpt_clr_o) lpt.clear();
    if (top->lpt_stb_o) lpt.put((char)top->lpt_data_o);
    if (top->tty_stb_o) {
      char c = top->tty_data_o & 0177;
      if (ftt) std::fputc(c, ftt);
      tty_out.push_back(c);
    }
    if (top->trace_o) {
      insts++;
      if (ftr) {
        unsigned fl = ((unsigned)top->trace_flags_o << 5) | ((unsigned)top->trace_pushovf_o << 3);
        if (top->trace_byf5_o)
          std::fprintf(ftr, "B %06o %012llo %06o %06o\n", (unsigned)top->trace_pc_o,
                       (unsigned long long)top->trace_ac_o, (unsigned)top->trace_ea_o, fl);
        else
          std::fprintf(ftr, "I %06o %012llo %06o %06o %012llo\n", (unsigned)top->trace_pc_o,
                       (unsigned long long)top->trace_ac_o, (unsigned)top->trace_ea_o, fl,
                       (unsigned long long)top->trace_ir_o);
      }
    }
  }

  // Stopped: halted, and the microcode has finished the halting
  // instruction and is waiting in its idle loop (word 1).
  bool stopped() { return top->halted_o && top->microaddr_o == 1; }

  std::string json() {
    char buf[1024];
    std::string acs;
    for (unsigned a = 0; a < 16; a++) {
      char b[24];
      std::snprintf(b, sizeof b, "%s%llu", a ? "," : "", (unsigned long long)examine(a));
      acs += b;
    }
    std::snprintf(buf, sizeof buf,
                  "{\"pc\":%u,\"ir\":%llu,\"ma\":%u,\"flags\":%u,\"pih\":%u,\"pie\":%u,"
                  "\"pion\":%u,\"halted\":%u,\"microaddr\":%u,\"microcycles\":%llu,"
                  "\"instructions\":%llu,\"ac\":[%s]}",
                  (unsigned)top->pc_o, (unsigned long long)top->ir_o, (unsigned)top->ma_o,
                  (unsigned)top->flags_o, (unsigned)top->pih_o, (unsigned)top->pie_o,
                  (unsigned)top->pi_on_o, (unsigned)top->halted_o, (unsigned)top->microaddr_o,
                  micro, insts, acs.c_str());
    return buf;
  }
};

std::string json_escape(const std::string &s) {
  std::string o;
  for (unsigned char c : s) {
    if (c == '"' || c == '\\') { o += '\\'; o += (char)c; }
    else if (c == '\n') o += "\\n";
    else if (c == '\r') o += "\\r";
    else if (c < 040 || c >= 0177) { char b[8]; std::snprintf(b, sizeof b, "\\u%04x", c); o += b; }
    else o += (char)c;
  }
  return o;
}

int serve(Machine &m) {
  std::string line;
  while (std::getline(std::cin, line)) {
    std::istringstream iss(line);
    std::string cmd;
    iss >> cmd;
    std::string reply;
    if (cmd == "STATE") {
      reply = m.json();
    } else if (cmd == "RUN") {           // RUN n: up to n microcycles or a halt
      unsigned long n = 0;
      iss >> n;
      for (unsigned long i = 0; i < n && !m.stopped(); i++) m.step();
      reply = m.json();
    } else if (cmd == "STEP") {          // STEP n: n instructions
      unsigned long n = 1;
      iss >> n;
      unsigned long long target = m.insts + n;
      // Stop at the start of the next instruction (its trace pulse).
      for (unsigned long guard = 0; guard < 2000000 && !m.stopped(); guard++) {
        m.step();
        if (m.insts > target) break;
      }
      reply = m.json();
    } else if (cmd == "RESET") {
      unsigned pc = m.start;
      std::string a;
      if (iss >> a) pc = std::strtoul(a.c_str(), nullptr, 8);
      m.reset(pc);
      m.tty_out.clear();
      reply = m.json();
    } else if (cmd == "CONT") {
      m.top->resume_i = 1;
      m.cycle();
      m.top->resume_i = 0;
      reply = m.json();
    } else if (cmd == "LOAD") {
      std::string path;
      iss >> path;
      reply = m.load(path) ? m.json() : "{\"ok\":false,\"error\":\"cannot open image\"}";
    } else if (cmd == "SW") {
      std::string v;
      iss >> v;
      m.top->sw_i = std::strtoull(v.c_str(), nullptr, 8) & 0777777777777ULL;
      reply = m.json();
    } else if (cmd == "DEPOSIT") {
      std::string a, w;
      iss >> a >> w;
      m.deposit(std::strtoul(a.c_str(), nullptr, 8), std::strtoull(w.c_str(), nullptr, 8));
      reply = m.json();
    } else if (cmd == "EXAMINE") {
      std::string a;
      iss >> a;
      unsigned addr = std::strtoul(a.c_str(), nullptr, 8);
      char buf[64];
      std::snprintf(buf, sizeof buf, "{\"addr\":%u,\"word\":%llu}", addr,
                    (unsigned long long)m.examine(addr));
      reply = buf;
    } else if (cmd == "KEY") {           // KEY hex-encoded text
      std::string hex, text;
      iss >> hex;
      for (size_t i = 0; i + 1 < hex.size(); i += 2)
        text.push_back((char)std::strtoul(hex.substr(i, 2).c_str(), nullptr, 16));
      m.add_keys(text);
      reply = m.json();
    } else if (cmd == "TTY") {
      reply = "{\"tty\":\"" + json_escape(m.tty_out) + "\"}";
    } else if (cmd == "QUIT") {
      break;
    } else {
      reply = "{\"ok\":false,\"error\":\"unknown command\"}";
    }
    std::cout << reply << "\n";
    std::cout.flush();
  }
  return 0;
}

}  // namespace

int main(int argc, char **argv) {
  Verilated::commandArgs(argc, argv);
  std::string fst_path;
  unsigned long long fst_cycles = 4000;
  std::string image, trace_path, memout, tape_path, punch_path, tty_path, kbd, lpt_path;
  unsigned long long max_micro = 200000000ULL;
  unsigned long long sw = 0;
  unsigned memk = 256;
  bool server = false, readin = false;
  unsigned long long as = 0, acond = 0, conts = 0;
  Machine m;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    auto next = [&]() -> std::string { return (i + 1 < argc) ? argv[++i] : ""; };
    if (a == "--image") image = next();
    else if (a == "--trace") trace_path = next();
    else if (a == "--max-micro") max_micro = std::strtoull(next().c_str(), nullptr, 0);
    else if (a == "--sw") sw = std::strtoull(next().c_str(), nullptr, 8);
    else if (a == "--memk") memk = std::strtoul(next().c_str(), nullptr, 10);
    else if (a == "--memout") memout = next();
    else if (a == "--tape") tape_path = next();
    else if (a == "--readin") readin = true;
    else if (a == "--lpt") lpt_path = next();
    else if (a == "--punch") punch_path = next();
    else if (a == "--as") as = std::strtoull(next().c_str(), nullptr, 8);
    else if (a == "--acond") acond = std::strtoull(next().c_str(), nullptr, 8);
    else if (a == "--cont") conts = std::strtoull(next().c_str(), nullptr, 0);
    else if (a == "--dt") {
      std::string v = next();
      unsigned u = v.size() > 2 && v[1] == ':' ? (unsigned)(v[0] - '0') : 8;
      if (u > 7 || !m.dt[u].mount(v.substr(2))) {
        std::fprintf(stderr, "--dt U:FILE: cannot mount %s\n", v.c_str());
        return 2;
      }
    }
    else if (a == "--dp") {
      std::string v = next();
      unsigned u = v.size() > 2 && v[1] == ':' ? (unsigned)(v[0] - '0') : 8;
      if (u > 7 || !m.dp[u].mount(v.substr(2))) {
        std::fprintf(stderr, "--dp U:FILE: cannot mount %s\n", v.c_str());
        return 2;
      }
    }
    else if (a == "--tty") tty_path = next();
    else if (a == "--kbd") kbd = next();
    else if (a == "--kbd-every") m.kbd_every = std::strtoul(next().c_str(), nullptr, 0);
    else if (a == "--tick-every") m.tick_every = std::strtoul(next().c_str(), nullptr, 0);
    else if (a == "--server") server = true;
    else if (a == "--fst") fst_path = next();
    else if (a == "--fst-cycles") fst_cycles = std::strtoull(next().c_str(), nullptr, 0);
  }

  m.ctx = new VerilatedContext;
  if (!fst_path.empty()) m.ctx->traceEverOn(true);
  m.top = new Vpdp10_am29xx{m.ctx};
  m.top->sw_i = sw & 0777777777777ULL;
  m.top->as_i = as & 0777777;
  m.top->acond_i = acond & 037;
  m.top->mem_size_i = (memk >= 256 ? 256 : memk) * 1024;
  m.top->rst_n_i = 0;
  for (int i = 0; i < 4; i++) m.cycle();

  if (server) {
    if (!image.empty()) m.load(image);
    m.reset(m.start);
    if (m.tick_every == 0) m.tick_every = 16667;   // 60 Hz at 1 MHz microcycles
    m.top->tty_fast_i = 1;   // the panel is not a SIMH comparison: fast teletype
    return serve(m);
  }
  if (image.empty() && !readin) {
    std::fprintf(stderr, "usage: %s --image FILE ... | --server\n", argv[0]);
    return 2;
  }
  // Load while reset holds the sequencer at its power-up vector.
  if (!image.empty() && !m.load(image)) { std::perror(image.c_str()); return 2; }
  if (!tape_path.empty()) {
    FILE *ft = std::fopen(tape_path.c_str(), "rb");
    if (!ft) { std::perror(tape_path.c_str()); return 2; }
    int c;
    while ((c = std::fgetc(ft)) != EOF) m.tape.push_back((unsigned)c & 0377);
    std::fclose(ft);
  }
  m.add_keys(kbd);
  m.ftr = trace_path.empty() ? nullptr : std::fopen(trace_path.c_str(), "w");
  m.fpu = punch_path.empty() ? nullptr : std::fopen(punch_path.c_str(), "wb");
  m.ftt = tty_path.empty() ? nullptr : std::fopen(tty_path.c_str(), "wb");

  if (!fst_path.empty()) {
    m.fst = new VerilatedFstC;
    m.top->trace(m.fst, 2);
    m.fst->open(fst_path.c_str());
    m.fst_left = fst_cycles;
  }
  m.top->tape_att_i = !tape_path.empty();
  m.top->punch_att_i = m.fpu != nullptr;
  m.lpt.f = lpt_path.empty() ? nullptr : std::fopen(lpt_path.c_str(), "wb");
  m.top->lpt_att_i = m.lpt.f != nullptr;
  {
    unsigned att = 0;
    for (int u = 0; u < 8; u++) if (m.dt[u].mounted) att |= 1u << u;
    m.top->dt_att_i = att;
    att = 0;
    for (int u = 0; u < 8; u++) if (m.dp[u].mounted) att |= 1u << u;
    m.top->dp_att_i = att;
    m.top->dp_wprt_i = 0;
  }
  m.top->rst_n_i = 1;
  if (readin) {
    // READ IN: one press of the key; the run starts when the read-in
    // sequence ends.
    m.top->readin_i = 1;
    m.step();
    m.top->readin_i = 0;
    while (m.micro < max_micro && m.top->halted_o) m.step();
  } else {
    m.set_pc(m.start);
  }
  // --cont N: press CONTINUE after each of the first N halts (an address
  // stop, or a HALT the program means to be continued from).
  while (m.micro < max_micro) {
    m.step();
    if (m.stopped()) {
      if (conts == 0) break;
      conts--;
      m.top->resume_i = 1;
      m.step();
      m.top->resume_i = 0;
    }
  }
  std::printf("%s pc=%06o flags=%05o insts=%llu micro=%llu\n",
              m.top->halted_o ? "HALT" : "LIMIT", (unsigned)m.top->pc_o,
              (unsigned)m.top->flags_o, m.insts, m.micro);
  if (!memout.empty()) {
    FILE *fm = std::fopen(memout.c_str(), "w");
    for (unsigned a = 0; a < 01000000; a++) {
      uint64_t w = m.examine(a);
      if (w || a < 020) std::fprintf(fm, "%06o %012llo\n", a, (unsigned long long)w);
    }
    std::fclose(fm);
  }
  if (m.fst) { m.fst->close(); delete m.fst; }
  if (m.ftr) std::fclose(m.ftr);
  if (m.fpu) std::fclose(m.fpu);
  if (m.lpt.f) std::fclose(m.lpt.f);
  for (auto &t : m.dt) t.flush();
  for (auto &d : m.dp) d.flush();
  if (m.ftt) std::fclose(m.ftt);
  delete m.top;
  delete m.ctx;
  return 0;
}
