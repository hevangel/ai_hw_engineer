// Datapoint 2200 simulator behind the system/HOST.md line protocol.
//
// The host owns only what is outside the machine: the magnetic tape (a row of
// bit cells per cassette), the phosphor (the last dots the beam drew) and the
// operator's fingers. Everything else is the RTL.
#include <verilated.h>
#include <verilated_fst_c.h>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <iterator>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>
#include "Vdatapoint_2200_top.h"
#include "Vdatapoint_2200_top___024root.h"

static constexpr int LEADER = 3072, GAP = 1178;          // cells; 6 inches, and the gap this machine writes
static constexpr int TAPE = 1430000;                     // 130,000 characters
static constexpr uint64_t MAX_RUN = 200000000;

struct Tape {
  std::vector<uint8_t> cells;
  bool in = false, protect = false, tab = false;
  std::string name;
};

// Nothing in the RTL acts on the falling edge, so outside a waveform capture
// the model need not be evaluated there: telling Verilator that the clock was
// low is enough. If a Verilator version names that variable otherwise, the
// second overload is chosen and the falling edge is evaluated as usual.
template <class Root> auto low_edge_known(Root* r, int) -> decltype(r->__Vtrigprevexpr___TOP__clk__0, r->__Vtrigprevexpr___TOP__clk__1, bool()) {
  r->__Vtrigprevexpr___TOP__clk__0 = r->__Vtrigprevexpr___TOP__clk__1 = 0;
  return true;
}
template <class Root> bool low_edge_known(Root*, long) { return false; }

class Machine {
 public:
  static constexpr uint64_t HALF_CLOCK_PS = 101626;      // 4.92 MHz
  uint64_t trace_start = 0;
  VerilatedContext ctx;
  Vdatapoint_2200_top top{&ctx};
  VerilatedFstC* trace = nullptr;
  uint64_t cycles = 0, instructions = 0, frames = 0, capture = 0;
  Tape tape[2];
  uint8_t dots[12][80][5] = {}, code[12][80] = {};
  uint64_t speaker_on = 0;
  std::string beeps;                                      // drain
  bool speaker_was = false;
  uint64_t speaker_last = 0;

  Machine() { ctx.traceEverOn(true); power(); }
  ~Machine() { top.final(); }

  void clock() {
    int d = top.deck;
    uint32_t p = top.position;
    auto& t = tape[d];
    top.tape_bit = t.in && p < t.cells.size() ? t.cells[p] : 0;
    if (trace || !top.rst_n || !low_edge_known(top.rootp, 0)) { top.clk = 0; top.eval(); }
    if (trace) trace->dump((ctx.time() - trace_start) * HALF_CLOCK_PS);
    ctx.timeInc(1);
    if (top.tape_write && p < t.cells.size()) t.cells[p] = top.tape_write_bit;
    if (top.instruction_end) ++instructions;
    top.clk = 1; top.eval();
    if (trace) trace->dump((ctx.time() - trace_start) * HALF_CLOCK_PS);
    ctx.timeInc(1);
    ++cycles;
    if (top.beam_valid && top.beam_column < 5) {
      dots[top.beam_line][top.beam_char][top.beam_column] = top.beam_dots;
      code[top.beam_line][top.beam_char] = top.beam_code;
    }
    frames += top.frame_start;
    if (top.speaker && !speaker_was) {
      if (cycles - speaker_last > 100000) beeps += beeps.empty() ? "1" : ",1";
      speaker_last = cycles;
    }
    speaker_was = top.speaker;
    top.key_strobe = 0;
  }
  void run(uint64_t n) { while (n--) clock(); }
  void power() {
    top.rst_n = 0;
    top.key_strobe = top.key_run = top.key_stop = top.key_restart = top.key_keyboard = top.key_display = 0;
    top.ext_in = 0;
    auto* m = memory(0);
    (void)m;
    for (int a = 0; a < 8192; ++a) poke(a, 0);            // contents are lost with power
    std::memset(dots, 0, sizeof dots);
    std::memset(code, 0, sizeof code);
    wires();
    run(8);
    top.rst_n = 1;
  }
  void wires() {
    top.in_place = tape[0].in | tape[1].in << 1;
    top.write_protect = tape[0].protect | tape[1].protect << 1;
    top.auto_restart = tape[0].tab | tape[1].tab << 1;
    top.tape_length1 = uint32_t(tape[0].cells.size());
    top.tape_length2 = uint32_t(tape[1].cells.size());
  }
  // Keep a console key down for 20 ms.
  void press(CData& key) { key = 1; run(98400); key = 0; run(80); }

  CData* memory(int card) {
    auto* r = top.rootp;
#define CARD(n) case n: return &r->datapoint_2200_top__DOT__u_memory__DOT__g_card__BRA__##n##__KET____DOT__g_fitted__DOT__u_card__DOT__cells[0];
    switch (card) {
      CARD(0) CARD(1) CARD(2) CARD(3)
    }
#undef CARD
    return nullptr;
  }
  void poke(int a, int v) { auto* m = memory(a >> 11); for (int i = 0; i < 8; ++i) m[(a & 2047) << 3 | i] = v >> i & 1; }
  int peek(int a) { auto* m = memory(a >> 11); int v = 0; for (int i = 0; i < 8; ++i) v |= m[(a & 2047) << 3 | i] << i; return v; }
};

// ---- tape images -----------------------------------------------------------
// SIMH-style records: little-endian length, bytes, length again (unpadded).
static std::vector<std::vector<uint8_t>> read_tap(const std::string& path) {
  std::ifstream in(path, std::ios::binary);
  if (!in) throw std::runtime_error("cannot read the tape image");
  std::vector<uint8_t> f((std::istreambuf_iterator<char>(in)), {});
  std::vector<std::vector<uint8_t>> out;
  size_t p = 0;
  auto word = [&](size_t q) { return uint32_t(f[q] | f[q + 1] << 8 | f[q + 2] << 16 | uint32_t(f[q + 3]) << 24); };
  while (p + 4 <= f.size()) {
    uint32_t n = word(p);
    if (n == 0) { p += 4; continue; }
    if (n == 0xffffffffu) break;
    if (n > 65536 || p + 8 + n > f.size() || word(p + 4 + n) != n) throw std::runtime_error("not a tape image: bad record at byte " + std::to_string(p));
    out.emplace_back(f.begin() + long(p) + 4, f.begin() + long(p) + 4 + n);
    p += 8 + n;
  }
  return out;
}
static std::vector<uint8_t> cells_of(const std::vector<std::vector<uint8_t>>& records) {
  std::vector<uint8_t> c(LEADER, 0);
  c.insert(c.end(), GAP, 1);
  for (auto& r : records) {
    for (uint8_t b : r) {
      c.push_back(0); c.push_back(1); c.push_back(0);
      for (int i = 0; i < 8; ++i) c.push_back(b >> i & 1);
    }
    c.push_back(0); c.push_back(1); c.push_back(0);
    c.insert(c.end(), GAP, 1);
  }
  if (c.size() < size_t(TAPE)) c.resize(TAPE, 1); else c.insert(c.end(), 20 * GAP, 1);
  c.insert(c.end(), LEADER, 0);
  return c;
}
static std::vector<std::vector<uint8_t>> records_of(const std::vector<uint8_t>& c) {
  std::vector<std::vector<uint8_t>> out;
  auto sync = [&](size_t p) { return p + 2 < c.size() && !c[p] && c[p + 1] && !c[p + 2]; };
  for (size_t p = LEADER; p + 14 + LEADER < c.size();) {
    if (!(sync(p) && sync(p + 11))) { ++p; continue; }
    std::vector<uint8_t> r;
    for (; sync(p) && sync(p + 11); p += 11) {
      int v = 0;
      for (int i = 0; i < 8; ++i) v |= c[p + 3 + size_t(i)] << i;
      r.push_back(uint8_t(v));
    }
    p += 3;
    out.push_back(std::move(r));
  }
  return out;
}

static std::string hex(const uint8_t* p, size_t n) {
  static const char* d = "0123456789abcdef";
  std::string s;
  for (size_t i = 0; i < n; ++i) { s += d[p[i] >> 4]; s += d[p[i] & 15]; }
  return s;
}

int main() {
  Machine m;
  auto& t = m.top;
  const char* fst = std::getenv("FST_PATH");
  std::string line;
  auto state = [&](const std::string& more = "") {
    std::ostringstream o;
    o << "{\"cycles\":" << m.cycles << ",\"instructions\":" << m.instructions << ",\"frames\":" << m.frames
      << ",\"captureVersion\":" << m.capture << ",\"running_light\":" << int(t.light_run) << ",\"halt_light\":" << int(t.light_halt)
      << ",\"keyboard_light\":" << int(t.light_keyboard) << ",\"display_light\":" << int(t.light_display)
      << ",\"rebooting\":" << int(t.rebooting) << ",\"p\":" << t.address << ",\"a\":" << int(t.a) << ",\"b\":" << int(t.b)
      << ",\"c\":" << int(t.c) << ",\"d\":" << int(t.d) << ",\"e\":" << int(t.e) << ",\"h\":" << int(t.h) << ",\"l\":" << int(t.l)
      << ",\"ir\":" << int(t.ir) << ",\"flags\":" << int(t.flags) << ",\"sp\":" << int(t.sp)
      << ",\"fetching\":" << int(t.fetching) << ",\"executing\":" << int(t.executing) << ",\"mem_word\":" << int(t.mem_word)
      << ",\"mem_clocks\":" << int(t.mem_clocks) << ",\"cursor\":[" << int(t.cursor_x) << "," << int(t.cursor_y) << "," << int(t.cursor_on)
      << "],\"crt_ready\":" << int(t.crt_ready) << ",\"tape\":{\"deck\":" << t.deck + 1 << ",\"status\":" << int(t.tape_status)
      << ",\"moving\":" << int(t.tape_moving) << ",\"reverse\":" << int(t.tape_reverse) << ",\"fast\":" << int(t.tape_fast) << "},\"decks\":[";
    for (int i = 0; i < 2; ++i)
      o << (i ? "," : "") << "{\"loaded\":" << m.tape[i].in << ",\"position\":" << (i ? t.position2 : t.position1) << ",\"length\":" << m.tape[i].cells.size()
        << ",\"protected\":" << m.tape[i].protect << ",\"auto\":" << m.tape[i].tab << "}";
    o << "],\"beeps\":[" << m.beeps << "]" << more << "}";
    m.beeps.clear();
    return o.str();
  };
  while (std::getline(std::cin, line)) {
    std::istringstream in(line);
    std::string cmd, more;
    in >> cmd;
    try {
      auto num = [&](uint64_t lo, uint64_t hi) {
        long long v;
        if (!(in >> v) || v < (long long)lo || v > (long long)hi) throw std::runtime_error("bad argument");
        return uint64_t(v);
      };
      auto rest = [&] { std::string s; std::getline(in >> std::ws, s); if (s.empty()) throw std::runtime_error("path missing"); return s; };
      if (cmd == "QUIT") break;
      if (cmd == "STATE") {
      } else if (cmd == "RUN") m.run(num(0, MAX_RUN));
      else if (cmd == "STEP") {                            // whole instructions, with a bound
        for (uint64_t n = num(1, 100000); n; --n) {
          uint64_t at = m.instructions, end = m.cycles + 40 * 400;
          while (m.instructions == at && m.cycles < end) m.clock();
        }
        m.run(8);                                          // past the word boundary
      } else if (cmd == "TRACE") {                         // STEP n, one record per instruction
        std::ostringstream o;
        o << ",\"trace\":[";
        for (uint64_t i = 0, n = num(1, 100000); i < n; ++i) {
          uint64_t at = m.instructions, end = m.cycles + 40 * 400;
          while (m.instructions == at && m.cycles < end) m.clock();
          uint64_t when = m.cycles;
          m.run(8);
          o << (i ? ",[" : "[") << when << "," << t.address << "," << int(t.a) << "," << int(t.b) << "," << int(t.c) << "," << int(t.d)
            << "," << int(t.e) << "," << int(t.h) << "," << int(t.l) << "," << int(t.flags) << "," << int(t.sp) << "]";
        }
        more = o.str() + "]";
      } else if (cmd == "WORD") m.run(40 * num(1, 1000000));
      else if (cmd == "UNTIL") {                           // run to the fetch of an address
        uint64_t a = num(0, 8191), limit = num(1, MAX_RUN), end = m.cycles + limit;
        bool hit = false;
        while (!hit && m.cycles < end) { m.clock(); hit = t.fetching && t.address == a && t.step == 1; }
        more = std::string(",\"hit\":") + (hit ? "true" : "false");
      } else if (cmd == "HALTED") {                        // run until the processor halts
        uint64_t end = m.cycles + num(1, MAX_RUN);
        while (t.light_run && m.cycles < end) m.clock();
      } else if (cmd == "KEY") { t.key_code = CData(num(0, 127)); t.key_strobe = 1; m.clock(); }
      else if (cmd == "HOLD") { t.key_keyboard = CData(num(0, 1)); t.key_display = CData(num(0, 1)); }
      else if (cmd == "RUNKEY") m.press(t.key_run);
      else if (cmd == "STOPKEY") m.press(t.key_stop);
      else if (cmd == "RESTART") m.press(t.key_restart);
      else if (cmd == "POWER") m.power();
      else if (cmd == "TAPE" || cmd == "BLANK") {
        int d = int(num(1, 2)) - 1;
        bool wp = num(0, 1), tab = num(0, 1);
        Tape n;
        n.cells = cells_of(cmd == "TAPE" ? read_tap(rest()) : std::vector<std::vector<uint8_t>>{});
        n.in = true; n.protect = wp; n.tab = tab;
        m.tape[d].in = false; m.wires(); m.run(4);         // the deck sees the change
        m.tape[d] = std::move(n);
        m.wires();
      } else if (cmd == "EJECT") { m.tape[num(1, 2) - 1] = Tape{}; m.wires(); m.run(4); }
      else if (cmd == "SAVE") {
        int d = int(num(1, 2)) - 1;
        if (!m.tape[d].in) throw std::runtime_error("no cassette in that deck");
        std::ofstream out(rest(), std::ios::binary);
        auto word = [&](uint32_t v) { for (int i = 0; i < 4; ++i) out.put(char(v >> 8 * i)); };
        auto recs = records_of(m.tape[d].cells);
        for (auto& r : recs) { word(uint32_t(r.size())); out.write(reinterpret_cast<const char*>(r.data()), long(r.size())); word(uint32_t(r.size())); }
        if (!out) throw std::runtime_error("cannot write the tape image");
        more = ",\"records\":" + std::to_string(recs.size());
      } else if (cmd == "LOAD") {                          // debug: bytes straight into memory
        int a = int(num(0, 8191));
        std::ifstream f(rest(), std::ios::binary);
        if (!f) throw std::runtime_error("cannot read the program");
        std::vector<uint8_t> b((std::istreambuf_iterator<char>(f)), {});
        if (a + b.size() > 8192) throw std::runtime_error("program does not fit");
        for (size_t i = 0; i < b.size(); ++i) m.poke(a + int(i), b[i]);
      } else if (cmd == "POKE") { int a = int(num(0, 8191)); m.poke(a, int(num(0, 255))); }
      else if (cmd == "MEM") {
        int a = int(num(0, 8191)), n = int(num(1, 8192));
        std::vector<uint8_t> b;
        for (int i = 0; i < n && a + i < 8192; ++i) b.push_back(uint8_t(m.peek(a + i)));
        more = ",\"mem\":\"" + hex(b.data(), b.size()) + "\"";
      } else if (cmd == "STACK") {
        more = ",\"stack\":[";
        for (int i = 0; i < 16; ++i) more += (i ? "," : "") + std::to_string(m.top.rootp->datapoint_2200_top__DOT__u_processor__DOT__u_address__DOT__stack[i]);
        more += "]";
      } else if (cmd == "FRAME") more = ",\"dots\":\"" + hex(&m.dots[0][0][0], sizeof m.dots) + "\"";
      else if (cmd == "TEXT") {
        more = ",\"text\":[";
        for (int y = 0; y < 12; ++y) {
          more += y ? ",\"" : "\"";
          for (int x = 0; x < 80; ++x) {
            char c = char(m.code[y][x]);
            if (c < 32 || c == 127) c = ' ';
            if (c == '"' || c == '\\') more += '\\';
            more += c;
          }
          more += "\"";
        }
        more += "]";
      } else if (cmd == "CAPTURE") {
        uint64_t n = num(1, 2000000);
        if (!fst) throw std::runtime_error("no waveform path");
        std::string tmp = std::string(fst) + ".tmp";
        m.trace = new VerilatedFstC;
        m.top.trace(m.trace, 99);
        m.trace_start = m.ctx.time();                      // a capture starts at zero
        m.trace->open(tmp.c_str());
        m.run(n);
        m.trace->close();
        delete m.trace;
        m.trace = nullptr;
        if (std::rename(tmp.c_str(), fst)) throw std::runtime_error("cannot write the waveform");
        ++m.capture;
      } else throw std::runtime_error("unknown command");
      std::cout << state(more) << "\n" << std::flush;
    } catch (const std::exception& e) {
      std::string s;
      for (char c : std::string(e.what())) { if (c == '"' || c == '\\') s += '\\'; s += c; }
      std::cout << "{\"error\":\"" << s << "\"}\n" << std::flush;
    }
  }
}
