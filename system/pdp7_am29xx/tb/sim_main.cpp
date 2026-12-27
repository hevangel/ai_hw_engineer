// Host harness for the PDP-7 Am29xx machine.
//
// Batch mode:
//   Vpdp7_am29xx --image FILE [--trace FILE] [--max-micro N] [--max-insts N] [--sr N]
//                [--memout FILE] [--tape FILE] [--punch FILE] [--tty FILE] [--drm FILE]
//                [--lpt FILE] [--dt FILE] [--dtN FILE ...] [--dtwlk MASK]
//                [--kbd TEXT] [--kbd-every N] [--tick-every N]
//                [--fst FILE [--fst-cycles N]] [--dpy FILE]
//
// --dpy FILE writes one line "x y intensity" per Type 340 point plotted.
// Server mode (--server): one command per line on stdin, one JSON object per
// line on stdout; used by the web front panel (host/server.py).
//
// The image is "addr word" octal pairs, one per line, plus "start ADDR".
// The trace has one line per instruction start in SIMH history order:
// PC L AC MQ IR (octal). A batch run ends at a halt or at --max-micro.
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

#include "Vpdp7_am29xx.h"
#include "verilated.h"
#include "verilated_fst_c.h"

namespace {

struct Machine {
  VerilatedContext *ctx = nullptr;
  Vpdp7_am29xx *top = nullptr;
  std::deque<unsigned> tape, keys;
  // Type 24 drum image in SIMH's format: one little-endian 32-bit word per
  // 18-bit word, 131,072 words; written back at exit when --drm is given.
  std::vector<uint32_t> drum = std::vector<uint32_t>(131072, 0);
  // Type 550 DECtape drives 0-7 (--dt is drive 1, --dtN drive N): SIMH's
  // 18b image, one 32-bit word per 18-bit word, 578 blocks of 256 words;
  // a drive is attached when an image is given and is written back at exit.
  // --dtwlk MASK (octal) write-locks drives.
  static constexpr unsigned DT_WORDS = 578 * 256;
  std::vector<uint32_t> dtape[8];
  bool mount(const std::string &path) {
    FILE *f = std::fopen(path.c_str(), "rb");
    if (!f) return false;
    int c;
    while ((c = std::fgetc(f)) != EOF) tape.push_back((unsigned)c & 0377);
    std::fclose(f);
    return true;
  }

  Machine() { for (auto &v : dtape) v.assign(DT_WORDS, 0); }
  // Type 647 printer (--lpt): the 120-character line buffer and the paper,
  // written as SIMH's lp647_svc writes its attached file.
  FILE *flp = nullptr;
  unsigned char lbuf[120] = {0};
  int lbp = 0;
  void lpt(unsigned cmd, unsigned w) {
    static const char *cc[8] = {"\n", "\n\n", "\n\n\n", "\n\n\n\n\n\n",
                                "\n\n\n\n\n\n\n\n\n\n\n",
                                "\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n",
                                "\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n\n",
                                "\f"};
    if (cmd >= 1 && cmd <= 3) {          // LPB1/2/3: characters high first
      for (int k = (int)cmd - 1; k >= 0; k--)
        if (lbp < 120) lbuf[lbp++] |= (w >> (6 * k)) & 077;
    } else if (cmd == 4) {               // clear the buffer
      std::memset(lbuf, 0, sizeof lbuf); lbp = 0;
    } else if (cmd == 5 && flp) {        // print and/or space
      if ((w & 020) == 0) {
        for (int i = 0; i < lbp; i++) std::fputc(lbuf[i] | (lbuf[i] >= 040 ? 0 : 0100), flp);
        if ((w & 060) == 0) std::fputc('\r', flp);
        std::memset(lbuf, 0, sizeof lbuf); lbp = 0;
      }
      if (w & 060) std::fputs(cc[w & 07], flp);
    }
  }
  std::string tty_out;
  FILE *ftr = nullptr, *fpu = nullptr, *ftt = nullptr, *fdp = nullptr;
  unsigned long kbd_every = 0, tick_every = 0;
  unsigned long long micro = 0, insts = 0, last_key = 0;
  unsigned long long max_insts = 0;   // 0: no instruction limit
  bool stop = false;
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
    top->host_wdata_i = pc & 077777;
    cycle();
    top->host_pc_we_i = 0;
  }

  void deposit(unsigned a, unsigned w) {
    top->host_addr_i = a & 077777;
    top->host_wdata_i = w & 0777777;
    top->host_we_i = 1;
    cycle();
    top->host_we_i = 0;
  }

  unsigned examine(unsigned a) {
    top->host_addr_i = a & 077777;
    top->eval();
    return top->host_rdata_o & 0777777;
  }

  bool load(const std::string &path) {
    FILE *fi = std::fopen(path.c_str(), "r");
    if (!fi) return false;
    char line[256];
    while (std::fgets(line, sizeof line, fi)) {
      unsigned a, w;
      if (std::sscanf(line, "start %o", &a) == 1) { start = a; continue; }
      if (std::sscanf(line, "%o %o", &a, &w) == 2) deposit(a, w);
    }
    std::fclose(fi);
    return true;
  }

  void add_keys(const std::string &text) {
    for (char c : text) {
      unsigned k = (unsigned char)c & 0177;
      if (k == '\n') k = '\r';
      if (k >= 'a' && k <= 'z') k -= 040;    // SIMH KSR: upper case, mark parity
      keys.push_back(k | 0200);
    }
  }

  // One microcycle with the host devices attached.
  void step() {
    {
      unsigned a = top->drm_addr_o & 0377777;
      if (top->drm_we_o) drum[a] = top->drm_wdata_o & 0777777;
      top->drm_rdata_i = drum[a];
      unsigned du = (top->dt_maddr_o >> 18) & 7, t = (top->dt_maddr_o & 0777777) % DT_WORDS;
      if (top->dt_mwe_o) dtape[du][t] = top->dt_mwdata_o & 0777777;
      top->dt_mrdata_i = dtape[du][t];
    }
    top->lpt_online_i = flp != nullptr;
    top->tape_valid_i = !tape.empty();
    top->tape_data_i = tape.empty() ? 0 : tape.front();
    top->kbd_valid_i = !keys.empty() && (kbd_every == 0 || insts >= last_key + kbd_every);
    top->kbd_data_i = keys.empty() ? 0 : keys.front();
    top->tick_i = tick_every && micro && (micro % tick_every) == 0;
    cycle();
    micro++;
    if (top->tape_pop_o && !tape.empty()) tape.pop_front();
    if (top->kbd_pop_o && !keys.empty()) { keys.pop_front(); last_key = insts; }
    if (top->lpt_stb_o) lpt(top->lpt_cmd_o, top->lpt_word_o);
    if (top->punch_stb_o && fpu) std::fputc(top->punch_data_o, fpu);
    if (top->dpy_stb_o && fdp)
      std::fprintf(fdp, "%u %u %u\n", (unsigned)top->dpy_x_o, (unsigned)top->dpy_y_o, (unsigned)top->dpy_int_o);
    if (top->tty_stb_o) {
      char c = top->tty_data_o & 0177;
      if (ftt) std::fputc(c, ftt);
      tty_out.push_back(c);
    }
    if (top->trace_o) {
      // --max-insts N: stop at the start of instruction N+1, where SIMH's
      // "step N" stops; that start is not logged.
      if (max_insts && insts == max_insts) { stop = true; return; }
      insts++;
      if (ftr)
        std::fprintf(ftr, "%06o  %o %06o  %06o  %06o\n", (unsigned)top->trace_pc_o,
                     (unsigned)top->trace_l_o, (unsigned)top->trace_ac_o,
                     (unsigned)top->trace_mq_o, (unsigned)top->trace_ir_o);
    }
  }

  std::string json() {
    char buf[512];
    std::snprintf(buf, sizeof buf,
                  "{\"pc\":%u,\"ac\":%u,\"l\":%u,\"mq\":%u,\"ir\":%u,\"mb\":%u,\"ma\":%u,"
                  "\"sc\":%u,\"ion\":%u,\"em\":%u,\"halted\":%u,\"microaddr\":%u,"
                  "\"microcycles\":%llu,\"instructions\":%llu}",
                  (unsigned)top->pc_o, (unsigned)top->ac_o, (unsigned)top->l_o,
                  (unsigned)top->mq_o, (unsigned)top->ir_o, (unsigned)top->mb_o,
                  (unsigned)top->ma_o, (unsigned)top->sc_o, (unsigned)top->ion_o,
                  (unsigned)top->memm_o, (unsigned)top->halted_o,
                  (unsigned)top->microaddr_o, micro, insts);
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
      for (unsigned long i = 0; i < n && !m.top->halted_o; i++) m.step();
      reply = m.json();
    } else if (cmd == "STEP") {          // STEP n: n instructions
      unsigned long n = 1;
      iss >> n;
      unsigned long long target = m.insts + n;
      // Stop at the start of the next instruction (its trace pulse).
      for (unsigned long guard = 0; guard < 2000000 && !m.top->halted_o; guard++) {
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
    } else if (cmd == "TAPE") {          // TAPE path: mount a tape (raw frames)
      std::string path;
      iss >> path;
      m.tape.clear();
      reply = m.mount(path) ? "{\"ok\":true,\"frames\":" + std::to_string(m.tape.size()) + "}"
                            : "{\"ok\":false,\"error\":\"cannot open tape\"}";
    } else if (cmd == "SR") {
      std::string v;
      iss >> v;
      m.top->sr_i = std::strtoul(v.c_str(), nullptr, 8) & 0777777;
      reply = m.json();
    } else if (cmd == "DEPOSIT") {
      std::string a, w;
      iss >> a >> w;
      m.deposit(std::strtoul(a.c_str(), nullptr, 8), std::strtoul(w.c_str(), nullptr, 8));
      reply = m.json();
    } else if (cmd == "EXAMINE") {
      std::string a;
      iss >> a;
      unsigned addr = std::strtoul(a.c_str(), nullptr, 8);
      char buf[64];
      std::snprintf(buf, sizeof buf, "{\"addr\":%u,\"word\":%u}", addr, m.examine(addr));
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
  std::string image, trace_path, memout, tape_path, punch_path, tty_path, dpy_path, kbd, drm_path, lpt_path, dt_path[8];
  unsigned dt_wlk = 0;
  unsigned long long max_micro = 200000000ULL;
  unsigned sr = 0;
  bool server = false;
  Machine m;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    auto next = [&]() -> std::string { return (i + 1 < argc) ? argv[++i] : ""; };
    if (a == "--image") image = next();
    else if (a == "--trace") trace_path = next();
    else if (a == "--max-micro") max_micro = std::strtoull(next().c_str(), nullptr, 0);
    else if (a == "--sr") sr = std::strtoul(next().c_str(), nullptr, 8);
    else if (a == "--memout") memout = next();
    else if (a == "--tape") tape_path = next();
    else if (a == "--punch") punch_path = next();
    else if (a == "--drm") drm_path = next();
    else if (a == "--lpt") lpt_path = next();
    else if (a == "--dt") dt_path[1] = next();
    else if (a.size() == 5 && a.compare(0, 4, "--dt") == 0 && a[4] >= '0' && a[4] <= '7')
      dt_path[a[4] - '0'] = next();
    else if (a == "--dtwlk") dt_wlk = std::strtoul(next().c_str(), nullptr, 8);
    else if (a == "--tty") tty_path = next();
    else if (a == "--dpy") dpy_path = next();
    else if (a == "--kbd") kbd = next();
    else if (a == "--kbd-every") m.kbd_every = std::strtoul(next().c_str(), nullptr, 0);
    else if (a == "--tick-every") m.tick_every = std::strtoul(next().c_str(), nullptr, 0);
    else if (a == "--max-insts") m.max_insts = std::strtoull(next().c_str(), nullptr, 0);
    else if (a == "--server") server = true;
    else if (a == "--fst") fst_path = next();
    else if (a == "--fst-cycles") fst_cycles = std::strtoull(next().c_str(), nullptr, 0);
  }

  m.ctx = new VerilatedContext;
  if (!fst_path.empty()) m.ctx->traceEverOn(true);
  m.top = new Vpdp7_am29xx{m.ctx};
  m.top->sr_i = sr & 0777777;
  m.top->rst_n_i = 0;
  for (int i = 0; i < 4; i++) m.cycle();

  if (server) {
    if (!image.empty()) m.load(image);
    m.reset(m.start);
    if (m.tick_every == 0) m.tick_every = 16667;   // 60 Hz at 1 MHz microcycles
    return serve(m);
  }
  if (image.empty()) {
    std::fprintf(stderr, "usage: %s --image FILE ... | --server\n", argv[0]);
    return 2;
  }
  // Load while reset holds the sequencer at its power-up vector.
  if (!m.load(image)) { std::perror(image.c_str()); return 2; }
  if (!drm_path.empty()) {
    FILE *fd = std::fopen(drm_path.c_str(), "rb");
    if (fd) { size_t n = std::fread(m.drum.data(), 4, m.drum.size(), fd); (void)n; std::fclose(fd); }
  }
  {
    unsigned att = 0;
    for (int u = 0; u < 8; u++) {
      if (dt_path[u].empty()) continue;
      att |= 1u << u;
      FILE *fd = std::fopen(dt_path[u].c_str(), "rb");
      if (fd) { size_t n = std::fread(m.dtape[u].data(), 4, Machine::DT_WORDS, fd); (void)n; std::fclose(fd); }
    }
    m.top->dt_att_i = att;
    m.top->dt_wlk_i = dt_wlk & 0377;
  }
  if (!tape_path.empty() && !m.mount(tape_path)) { std::perror(tape_path.c_str()); return 2; }
  m.add_keys(kbd);
  m.ftr = trace_path.empty() ? nullptr : std::fopen(trace_path.c_str(), "w");
  m.fpu = punch_path.empty() ? nullptr : std::fopen(punch_path.c_str(), "wb");
  m.ftt = tty_path.empty() ? nullptr : std::fopen(tty_path.c_str(), "wb");
  m.fdp = dpy_path.empty() ? nullptr : std::fopen(dpy_path.c_str(), "w");
  m.flp = lpt_path.empty() ? nullptr : std::fopen(lpt_path.c_str(), "wb");

  if (!fst_path.empty()) {
    m.fst = new VerilatedFstC;
    m.top->trace(m.fst, 2);
    m.fst->open(fst_path.c_str());
    m.fst_left = fst_cycles;
  }
  m.top->rst_n_i = 1;
  m.set_pc(m.start);
  while (m.micro < max_micro) {
    m.step();
    if (m.top->halted_o || m.stop) break;
  }
  std::printf("%s pc=%06o l=%o ac=%06o mq=%06o sc=%02o insts=%llu micro=%llu\n",
              m.top->halted_o ? "HALT" : "LIMIT",
              m.stop ? (unsigned)m.top->trace_pc_o : (unsigned)m.top->pc_o, (unsigned)m.top->l_o,
              (unsigned)m.top->ac_o, (unsigned)m.top->mq_o, (unsigned)m.top->sc_o, m.insts, m.micro);
  if (!memout.empty()) {
    FILE *fm = std::fopen(memout.c_str(), "w");
    for (unsigned a = 0; a < 32768; a++) {
      unsigned w = m.examine(a);
      if (w) std::fprintf(fm, "%06o %06o\n", a, w);
    }
    std::fclose(fm);
  }
  if (!drm_path.empty()) {
    FILE *fd = std::fopen(drm_path.c_str(), "wb");
    if (fd) { std::fwrite(m.drum.data(), 4, m.drum.size(), fd); std::fclose(fd); }
  }
  if (m.flp) std::fclose(m.flp);
  for (int u = 0; u < 8; u++) {
    if (dt_path[u].empty()) continue;
    FILE *fd = std::fopen(dt_path[u].c_str(), "wb");
    if (fd) { std::fwrite(m.dtape[u].data(), 4, Machine::DT_WORDS, fd); std::fclose(fd); }
  }
  if (m.top->dt_csum_miss_o) std::fprintf(stderr, "DT checksum needed before ready\n");
  if (m.fst) { m.fst->close(); delete m.fst; }
  if (m.ftr) std::fclose(m.ftr);
  if (m.fpu) std::fclose(m.fpu);
  if (m.ftt) std::fclose(m.ftt);
  if (m.fdp) std::fclose(m.fdp);
  delete m.top;
  delete m.ctx;
  return 0;
}
