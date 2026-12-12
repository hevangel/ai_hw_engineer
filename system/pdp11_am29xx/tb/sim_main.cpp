// Host harness for the PDP-11/20 Am29xx machine.
//
// Batch mode:
//   Vpdp11_am29xx --image FILE [--trace FILE] [--max-micro N] [--max-insts N]
//                [--sw N] [--memout FILE] [--regout FILE] [--tty FILE]
//                [--tape FILE] [--punch FILE] [--kbd TEXT] [--kbd-every MICROCYCLES] [--tick-every N] [--tty-fast]
//                [--fst FILE [--fst-cycles N]] [--memk K] [--rf FILE [--rf-platters N]]
//                [--rk FILE] [--script FILE] [--tick-insts FILE]
// Server mode (--server): one command per line on stdin, one JSON object per
// line on stdout; used by the web front panel (host/server.py).
//
// The image is "addr word" octal pairs (byte address, 16-bit word), one per
// line, plus "start ADDR". The trace has one line per instruction in SIMH
// history order: PC SP PSW IR, octal, the state at the instruction fetch.
// A batch run ends at a halt, at --max-micro or after --max-insts
// instructions (the machine stops at the next fetch).
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

#include "Vpdp11_am29xx.h"
#include "verilated.h"
#include "verilated_fst_c.h"

namespace {

struct Machine {
  VerilatedContext *ctx = nullptr;
  Vpdp11_am29xx *top = nullptr;
  std::deque<unsigned> keys, tape;
  bool tape_mounted = false;
  FILE *fpu = nullptr;
  std::string tty_out;
  FILE *ftr = nullptr, *ftt = nullptr;
  unsigned long kbd_every = 0, tick_every = 0;
  unsigned long long micro = 0, insts = 0, last_key = 0;
  unsigned start = 0200;
  VerilatedFstC *fst = nullptr;
  unsigned long long fst_left = 0;
  uint64_t ts = 0;
  // Debug history for the panel: the last instructions (trace pulses) and
  // the last microcycles (sequencer address, Y bus, MAR, PSW, IR).
  struct Inst { unsigned pc, sp, psw, ir; unsigned long long n; };
  struct Micro { unsigned ua, y, mar, psw, ir, tr; };
  // RF11 (unit 0) and RK11 (unit 1) surfaces, 16-bit words; written back
  // to their files at exit when attached.
  std::vector<uint16_t> disk[2];
  std::string disk_path[2];
  bool disk_dirty[2] = {false, false};
  // Console script: "expect TEXT" waits until TEXT appears in the output
  // after the previous match, "send TEXT" queues keys (\n is RETURN).
  // Line clock ticks at given instruction counts (--tick-insts): the tick
  // is raised once the trace count reaches each entry, for lockstep runs
  // against a SIMH history.
  std::vector<unsigned long long> tick_at;
  size_t tick_ix = 0;
  struct ScriptLine { bool expect; std::string text; };
  std::deque<ScriptLine> script;
  size_t script_pos = 0;
  std::deque<Inst> ihist;
  std::deque<Micro> mhist;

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

  // Power-up: reset, let the microcode clear the registers and settle in
  // its console loop.
  void power_up() {
    top->rst_n_i = 0;
    for (int i = 0; i < 4; i++) cycle();
    top->rst_n_i = 1;
    for (int i = 0; i < 40; i++) cycle();
  }

  // Console START: bus INIT, PSW 0, PC <- addr, run.
  // The console acts only while the processor is halted: halt it first, as
  // an operator would before pressing START or loading a program.
  void halt_now() {
    if (top->halted_o) return;
    unsigned keep = top->halt_i;
    top->halt_i = 1;
    for (int i = 0; i < 100000 && !top->halted_o; i++) step();
    top->halt_i = keep;
  }

  void start_at(unsigned pc) {
    halt_now();
    top->start_addr_i = pc & 0177777;
    top->start_i = 1;
    cycle();
    top->start_i = 0;
    // The console loop sees the request, runs bus INIT and leaves the halt.
    for (int i = 0; i < 100 && top->halted_o; i++) step();
  }

  void deposit(unsigned a, unsigned w) {
    top->host_addr_i = (a >> 1) & 077777;
    top->host_wdata_i = w & 0177777;
    top->host_we_i = 1;
    cycle();
    top->host_we_i = 0;
  }

  unsigned examine(unsigned a) {
    top->host_addr_i = (a >> 1) & 077777;
    top->eval();
    return top->host_rdata_o & 0177777;
  }

  unsigned reg(unsigned r) {
    return (unsigned)((top->regs_o[r / 2] >> ((r & 1) * 16)) & 0177777);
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
      keys.push_back(k);
    }
  }

  void step() {
    top->kbd_valid_i = !keys.empty() && (kbd_every == 0 || micro >= last_key + kbd_every);
    top->kbd_data_i = keys.empty() ? 0 : keys.front();
    top->tick_i = tick_every && micro && (micro % tick_every) == 0;
    if (tick_ix < tick_at.size() && insts >= tick_at[tick_ix]) { top->tick_i = 1; tick_ix++; }
    top->ptr_attached_i = tape_mounted;
    top->ptr_valid_i = !tape.empty();
    top->ptr_data_i = tape.empty() ? 0 : tape.front();
    top->ptp_attached_i = fpu != nullptr;
    cycle();
    if (top->ptr_pop_o && !tape.empty()) tape.pop_front();
    if (top->ptp_stb_o && fpu) std::fputc(top->ptp_data_o, fpu);
    if (top->dsk_we_o) {
      auto &d = disk[top->dsk_unit_o];
      if (top->dsk_addr_o < d.size()) { d[top->dsk_addr_o] = top->dsk_wdata_o; disk_dirty[top->dsk_unit_o] = true; }
    }
    if (top->dsk_rd_o) {
      auto &d = disk[top->dsk_unit_o];
      top->dsk_rdata_i = top->dsk_addr_o < d.size() ? d[top->dsk_addr_o] : 0;
    }
    micro++;
    if (top->kbd_pop_o && !keys.empty()) { keys.pop_front(); last_key = micro; }
    // Console printer as SIMH's default TTO mode 7P: seven bits, and
    // nonprinting characters other than BEL, BS, HT, LF and CR suppressed
    // (UNIX sends 0200-0377 fill characters after CR and NL).
    unsigned pc7 = top->tty_data_o & 0177;
    if (top->tty_stb_o && pc7 != 0177 && (pc7 >= 040 || ((0x2780u >> pc7) & 1))) {
      char c = (char)pc7;
      if (ftt) std::fputc(c, ftt);
      tty_out.push_back(c);
      run_script();
    }
    mhist.push_back({(unsigned)top->microaddr_o, (unsigned)top->y_o, (unsigned)top->mar_o,
                     (unsigned)top->psw_o, (unsigned)top->ir_o, (unsigned)top->trace_o});
    if (mhist.size() > 96) mhist.pop_front();
    if (top->trace_o) {
      insts++;
      ihist.push_back({(unsigned)top->trace_pc_o, (unsigned)top->trace_sp_o,
                       (unsigned)top->trace_psw_o, (unsigned)top->trace_ir_o, insts});
      if (ihist.size() > 64) ihist.pop_front();
      if (ftr)
        std::fprintf(ftr, "%06o %06o %03o %06o\n", (unsigned)top->trace_pc_o,
                     (unsigned)top->trace_sp_o, (unsigned)top->trace_psw_o,
                     (unsigned)top->trace_ir_o);
    }
  }

  void run_script() {
    while (!script.empty()) {
      ScriptLine &l = script.front();
      if (l.expect) {
        size_t f = tty_out.find(l.text, script_pos);
        if (f == std::string::npos) return;
        script_pos = f + l.text.size();
      } else {
        add_keys(l.text);
      }
      script.pop_front();
    }
  }

  bool load_script(const std::string &path) {
    FILE *fi = std::fopen(path.c_str(), "r");
    if (!fi) return false;
    char line[1024];
    while (std::fgets(line, sizeof line, fi)) {
      std::string t = line;
      while (!t.empty() && (t.back() == '\n' || t.back() == '\r')) t.pop_back();
      bool ex = t.rfind("expect ", 0) == 0, se = t.rfind("send ", 0) == 0;
      if (!ex && !se) continue;
      std::string body = t.substr(ex ? 7 : 5), o;
      for (size_t i = 0; i < body.size(); i++) {
        if (body[i] == '\\' && i + 1 < body.size()) {
          char n = body[++i];
          o.push_back(n == 'n' ? '\n' : n == 'r' ? '\r' : n == 't' ? '\t' : n);
        } else {
          o.push_back(body[i]);
        }
      }
      script.push_back({ex, o});
    }
    std::fclose(fi);
    return true;
  }

  bool attach(int unit, const std::string &path, size_t words) {
    disk[unit].assign(words, 0);
    disk_path[unit] = path;
    FILE *fd = std::fopen(path.c_str(), "rb");
    if (fd) {
      size_t n = std::fread(disk[unit].data(), 2, words, fd);
      (void)n;
      std::fclose(fd);
    }
    return true;
  }

  void detach_all() {
    for (int u = 0; u < 2; u++) {
      if (disk_path[u].empty() || !disk_dirty[u]) continue;
      // Write back up to the last nonzero word, as SIMH leaves a file.
      size_t n = disk[u].size();
      while (n && disk[u][n - 1] == 0) n--;
      FILE *fd = std::fopen(disk_path[u].c_str(), "wb");
      if (!fd) { std::perror(disk_path[u].c_str()); continue; }
      std::fwrite(disk[u].data(), 2, n, fd);
      std::fclose(fd);
    }
  }

  // Stopped: the HALT microword has run (the console loop follows).
  bool stopped() { return top->halted_o; }

  std::string json() {
    char buf[1024];
    std::string rs;
    for (unsigned r = 0; r < 8; r++) {
      char b[16];
      std::snprintf(b, sizeof b, "%s%u", r ? "," : "", reg(r));
      rs += b;
    }
    std::snprintf(buf, sizeof buf,
                  "{\"pc\":%u,\"ir\":%u,\"mar\":%u,\"psw\":%u,\"dr\":%u,\"halted\":%u,"
                  "\"microaddr\":%u,\"microcycles\":%llu,\"instructions\":%llu,"
                  "\"sw\":%u,\"r\":[%s]}",
                  reg(7), (unsigned)top->ir_o, (unsigned)top->mar_o, (unsigned)top->psw_o,
                  (unsigned)top->dr_o, (unsigned)top->halted_o, (unsigned)top->microaddr_o,
                  micro, insts, (unsigned)top->sw_i, rs.c_str());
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
      for (unsigned long i = 0; i < n; i++) {
        m.step();
        if (m.stopped()) break;
      }
      reply = m.json();
    } else if (cmd == "STEP") {          // STEP n: n instructions
      unsigned long n = 1;
      iss >> n;
      unsigned long long target = m.insts + n;
      m.top->cont_i = m.top->halted_o;   // single step from a halt
      for (unsigned long guard = 0; guard < 2000000; guard++) {
        m.step();
        m.top->cont_i = 0;
        if (m.insts > target || (m.stopped() && guard > 4)) break;
      }
      m.top->cont_i = 0;
      reply = m.json();
    } else if (cmd == "START") {
      unsigned pc = m.start;
      std::string a;
      if (iss >> a) pc = std::strtoul(a.c_str(), nullptr, 8);
      m.halt_now();
      m.tty_out.clear();
      m.start_at(pc);
      reply = m.json();
    } else if (cmd == "HALT") {
      std::string v;
      iss >> v;
      m.top->halt_i = (v == "1");
      reply = m.json();
    } else if (cmd == "CONT") {
      m.top->cont_i = 1;
      m.cycle();
      m.top->cont_i = 0;
      reply = m.json();
    } else if (cmd == "LOAD") {
      std::string path;
      iss >> path;
      m.halt_now();
      reply = m.load(path) ? m.json() : "{\"ok\":false,\"error\":\"cannot open image\"}";
    } else if (cmd == "SW") {
      std::string v;
      iss >> v;
      m.top->sw_i = std::strtoul(v.c_str(), nullptr, 8) & 0177777;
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
    } else if (cmd == "HIST") {          // instruction and microcycle history
      std::string o = "{\"inst\":[";
      char b[96];
      for (size_t i = 0; i < m.ihist.size(); i++) {
        const auto &h = m.ihist[i];
        std::snprintf(b, sizeof b, "%s[%llu,%u,%u,%u,%u]", i ? "," : "", h.n, h.pc, h.sp, h.psw, h.ir);
        o += b;
      }
      o += "],\"micro\":[";
      for (size_t i = 0; i < m.mhist.size(); i++) {
        const auto &h = m.mhist[i];
        std::snprintf(b, sizeof b, "%s[%u,%u,%u,%u,%u,%u]", i ? "," : "", h.ua, h.y, h.mar, h.psw,
                      h.ir, h.tr);
        o += b;
      }
      reply = o + "]}";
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
  std::string rf_path, rk_path, script_path;
  unsigned mem_k = 56;
  int rf_platters = 1;
  std::string image, trace_path, memout, regout, tty_path, kbd, tape_path, punch_path;
  unsigned long long max_micro = 400000000ULL, max_insts = 0;
  unsigned sw = 0;
  bool server = false, tty_fast = false;
  Machine m;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    auto next = [&]() -> std::string { return (i + 1 < argc) ? argv[++i] : ""; };
    if (a == "--image") image = next();
    else if (a == "--trace") trace_path = next();
    else if (a == "--max-micro") max_micro = std::strtoull(next().c_str(), nullptr, 0);
    else if (a == "--max-insts") max_insts = std::strtoull(next().c_str(), nullptr, 0);
    else if (a == "--sw") sw = std::strtoul(next().c_str(), nullptr, 8);
    else if (a == "--memout") memout = next();
    else if (a == "--regout") regout = next();
    else if (a == "--tty") tty_path = next();
    else if (a == "--tape") tape_path = next();
    else if (a == "--punch") punch_path = next();
    else if (a == "--kbd") kbd = next();
    else if (a == "--kbd-every") m.kbd_every = std::strtoul(next().c_str(), nullptr, 0);
    else if (a == "--tick-every") m.tick_every = std::strtoul(next().c_str(), nullptr, 0);
    else if (a == "--tty-fast") tty_fast = true;
    else if (a == "--memk") mem_k = std::strtoul(next().c_str(), nullptr, 0);
    else if (a == "--rf") rf_path = next();
    else if (a == "--rf-platters") rf_platters = std::atoi(next().c_str());
    else if (a == "--rk") rk_path = next();
    else if (a == "--script") script_path = next();
    else if (a == "--tick-insts") {
      FILE *ft = std::fopen(next().c_str(), "r");
      unsigned long long k;
      while (ft && std::fscanf(ft, "%llu", &k) == 1) m.tick_at.push_back(k);
      if (ft) std::fclose(ft);
    }
    else if (a == "--server") server = true;
    else if (a == "--fst") fst_path = next();
    else if (a == "--fst-cycles") fst_cycles = std::strtoull(next().c_str(), nullptr, 0);
  }

  m.ctx = new VerilatedContext;
  if (!fst_path.empty()) m.ctx->traceEverOn(true);
  m.top = new Vpdp11_am29xx{m.ctx};
  m.top->sw_i = sw & 0177777;
  m.top->tty_fast_i = tty_fast;
  // Installed memory in K bytes, as SIMH "set cpu 32K" (16K words); the I/O
  // page caps it at 56K bytes (28K words), the default.
  {
    unsigned long b = (unsigned long)mem_k * 1024UL;
    m.top->mem_bytes_i = b > 0160000 ? 0160000 : b;
  }
  if (!rf_path.empty()) m.attach(0, rf_path, (size_t)rf_platters * 262144);
  if (!rk_path.empty()) m.attach(1, rk_path, (size_t)203 * 2 * 12 * 256);
  m.top->rf_attached_i = !rf_path.empty();
  m.top->rk_attached_i = !rk_path.empty();
  if (!script_path.empty() && !m.load_script(script_path)) { std::perror(script_path.c_str()); return 2; }
  if (!fst_path.empty()) {
    m.fst = new VerilatedFstC;
    m.top->trace(m.fst, 2);
    m.fst->open(fst_path.c_str());
    m.fst_left = fst_cycles;
  }
  m.power_up();

  if (server) {
    if (!image.empty()) m.load(image);
    if (m.tick_every == 0) m.tick_every = 16667;   // 60 Hz at 1 MHz microcycles
    m.top->tty_fast_i = 1;
    return serve(m);
  }
  if (image.empty()) {
    std::fprintf(stderr, "usage: %s --image FILE ... | --server\n", argv[0]);
    return 2;
  }
  if (!m.load(image)) { std::perror(image.c_str()); return 2; }
  if (!tape_path.empty()) {
    FILE *ft = std::fopen(tape_path.c_str(), "rb");
    if (!ft) { std::perror(tape_path.c_str()); return 2; }
    int c;
    while ((c = std::fgetc(ft)) != EOF) m.tape.push_back((unsigned)c & 0377);
    std::fclose(ft);
    m.tape_mounted = true;
  }
  m.fpu = punch_path.empty() ? nullptr : std::fopen(punch_path.c_str(), "wb");
  m.add_keys(kbd);
  m.ftr = trace_path.empty() ? nullptr : std::fopen(trace_path.c_str(), "w");
  m.ftt = tty_path.empty() ? nullptr : std::fopen(tty_path.c_str(), "wb");

  m.run_script();
  m.start_at(m.start);
  bool limit = true;
  bool script_mode = !script_path.empty();
  unsigned long long script_done = 0;
  while (m.micro < max_micro) {
    // A script run ends a while after its last line has been consumed.
    if (script_mode && m.script.empty() && !script_done) script_done = m.micro;
    if (script_done && m.micro - script_done > 20000000ULL) break;
    if (max_insts && m.insts >= max_insts) m.top->halt_i = 1;   // console HALT
    m.step();
    if (m.stopped()) { limit = false; break; }
  }
  std::printf("%s pc=%06o psw=%03o insts=%llu micro=%llu\n",
              script_done ? "SCRIPT-DONE" : limit ? "LIMIT" : "HALT",
              m.reg(7), (unsigned)m.top->psw_o, m.insts, m.micro);
  if (!regout.empty()) {
    FILE *fr = std::fopen(regout.c_str(), "w");
    for (unsigned r = 0; r < 8; r++) std::fprintf(fr, "R%u %06o\n", r, m.reg(r));
    std::fprintf(fr, "PSW %06o\n", (unsigned)m.top->psw_o);
    std::fclose(fr);
  }
  if (!memout.empty()) {
    FILE *fm = std::fopen(memout.c_str(), "w");
    for (unsigned a = 0; a < 0160000; a += 2) {
      unsigned w = m.examine(a);
      if (w) std::fprintf(fm, "%06o %06o\n", a, w);
    }
    std::fclose(fm);
  }
  m.detach_all();
  if (!m.script.empty())
    std::printf("SCRIPT stuck at %s \"%s\"\n", m.script.front().expect ? "expect" : "send",
                m.script.front().text.c_str());
  if (m.fst) { m.fst->close(); delete m.fst; }
  if (m.ftr) std::fclose(m.ftr);
  if (m.ftt) std::fclose(m.ftt);
  if (m.fpu) std::fclose(m.fpu);
  delete m.top;
  delete m.ctx;
  return 0;
}
