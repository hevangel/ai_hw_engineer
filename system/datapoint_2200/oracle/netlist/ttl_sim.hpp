// Unit-delay event simulator for a flat list of 7400-series packages.
//
// The package models below are written from the generic 7400-series function
// tables, not from this system's RTL, so a board netlist run through them is
// an independent check on the RTL. Undriven inputs float high, open-collector
// outputs are wired-AND with a pull-up. One time unit stands for one gate
// delay (about 10 ns).
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <map>
#include <sstream>
#include <string>
#include <vector>

class TtlSim {
 public:
  explicit TtlSim(const std::string& path) {
    std::ifstream in(path);
    if (!in) fail("cannot read " + path);
    net("GND"); net("+5V");
    std::string line;
    while (std::getline(in, line)) {
      std::istringstream s(line);
      std::string ref, type, f;
      s >> ref >> type;
      std::map<int, int> pins;
      while (s >> f) {
        auto eq = f.find('=');
        pins[std::stoi(f.substr(0, eq))] = net(f.substr(eq + 1));
      }
      place(ref, type, pins);
    }
    val[gnd()] = 0; force[gnd()] = 0;
    val[vcc()] = 1; force[vcc()] = 1;
    for (size_t i = 0; i < cells.size(); ++i) mark(int(i));
  }
  int find(const std::string& n) const {
    auto i = ids.find(n);
    if (i == ids.end()) fail("no net " + n);
    return i->second;
  }
  bool get(int n) const { return val[n]; }
  bool get(const std::string& n) const { return val[find(n)]; }
  // Drive a net from outside: 0/1 forces, -1 releases.
  void drive(int n, int v) {
    if (force[n] == v) return;
    force[n] = int8_t(v);
    resolve(n);
  }
  // Pull a wired-AND net low from outside (true) or let it go (false).
  void pull(int n, bool low) {
    if (ext_low[n] == low) return;
    ext_low[n] = low;
    resolve(n);
  }
  // One gate delay. Returns false when nothing is pending.
  bool step() {
    if (dirty.empty() && pending.empty()) return false;
    std::vector<int> run;
    run.swap(dirty);
    for (int c : run) queued[c] = 0;
    for (int c : run) cells[c].eval(cells[c]);
    std::vector<int> touched;
    touched.swap(pending);
    for (int n : touched) resolve(n);
    return true;
  }
  // Power-on: evaluate packages one at a time so that cross-coupled gates
  // fall into one state instead of oscillating in lockstep.
  void power_on() {
    for (int limit = 200000; !dirty.empty(); --limit) {
      if (!limit) fail("no stable power-on state");
      int c = dirty.back(); dirty.pop_back(); queued[c] = 0;
      cells[c].eval(cells[c]);
      std::vector<int> t; t.swap(pending);
      for (int n : t) resolve(n);
    }
  }
  void settle(int limit = 2000) {
    while (step())
      if (--limit == 0) {
        for (auto& i : ids) for (int d : drv_of[i.second]) for (int p : pending) if (p == i.second && d >= 0) fprintf(stderr, "ttl_sim: still changing: %s\n", i.first.c_str());
        fail("netlist does not settle");
      }
  }
  uint8_t* ram(const std::string& ref) {
    for (auto& c : cells) if (c.ref == ref && !c.mem.empty()) return c.mem.data();
    fail("no ram " + ref);
  }
  const std::map<std::string, int>& nets() const { return ids; }
  std::function<void(int, bool)> on_change;

 private:
  struct Cell {
    std::string ref;
    std::vector<int> in, out;      // nets; -1 = open
    std::vector<int> drv;          // driver slot per output
    std::function<void(Cell&)> eval;
    uint32_t q = 0;
    uint8_t last = 1;
    std::vector<uint8_t> mem;
  };
  struct Driver { int net; bool oc; int8_t v; };
  std::map<std::string, int> ids;
  std::vector<uint8_t> val, ext_low;
  std::vector<int8_t> force;
  std::vector<std::vector<int>> fan, drv_of;
  std::vector<Driver> drivers;
  std::vector<Cell> cells;
  std::vector<int> dirty, pending;
  std::vector<uint8_t> queued;

  [[noreturn]] static void fail(const std::string& m) { fprintf(stderr, "ttl_sim: %s\n", m.c_str()); exit(2); }
  int gnd() { return ids["GND"]; }
  int vcc() { return ids["+5V"]; }
  int net(const std::string& n) {
    auto r = ids.emplace(n, int(val.size()));
    if (r.second) { val.push_back(1); ext_low.push_back(0); force.push_back(-1); fan.emplace_back(); drv_of.emplace_back(); }
    return r.first->second;
  }
  void mark(int c) { if (!queued[c]) { queued[c] = 1; dirty.push_back(c); } }
  void resolve(int n) {
    int v = 1;
    if (force[n] >= 0) v = force[n];
    else {
      for (int d : drv_of[n]) if (!drivers[d].v) v = 0;
      if (ext_low[n]) v = 0;
    }
    if (v == val[n]) return;
    val[n] = uint8_t(v);
    for (int c : fan[n]) mark(c);
    if (on_change) on_change(n, v);
  }
  bool i(const Cell& c, int k) const { return c.in[k] < 0 || val[c.in[k]]; }
  void o(Cell& c, int k, bool v) {
    if (c.out[k] < 0) return;
    Driver& d = drivers[c.drv[k]];
    if (d.v == int8_t(v)) return;
    d.v = int8_t(v);
    pending.push_back(d.net);
  }
  using P = const std::map<int, int>;
  static int pin(P& p, int k) { auto i = p.find(k); return i == p.end() ? -1 : i->second; }
  Cell& add(const std::string& ref, P& p, std::vector<int> in, std::vector<int> out, bool oc,
            std::function<void(Cell&)> f) {
    Cell c;
    c.ref = ref;
    for (int k : in) c.in.push_back(pin(p, k));
    for (int k : out) {
      int n = pin(p, k);
      c.out.push_back(n);
      c.drv.push_back(int(drivers.size()));
      if (n >= 0) {
        for (int d : drv_of[n])   // two gates of one package may be paralleled for drive
          if (!(oc && drivers[d].oc) && ref != "D.Z12") fprintf(stderr, "ttl_sim: %s pin %d shares a driven net\n", ref.c_str(), k);
        drv_of[n].push_back(int(drivers.size()));
      }
      drivers.push_back({n, oc, 1});
    }
    c.eval = std::move(f);
    int id = int(cells.size());
    for (int n : c.in) if (n >= 0) fan[n].push_back(id);
    cells.push_back(std::move(c));
    queued.push_back(0);
    return cells.back();
  }
  void gate(const std::string& ref, P& p, std::vector<int> in, int out, bool oc, char kind) {
    bool any = false;
    for (int k : in) any |= pin(p, k) >= 0;
    if (!any && pin(p, out) < 0) return;
    add(ref, p, in, {out}, oc, [this, kind](Cell& c) {
      bool a = true, r = false;
      for (size_t k = 0; k < c.in.size(); ++k) { bool v = i(c, int(k)); a &= v; r |= v; }
      o(c, 0, kind == '&' ? a : kind == 'n' ? !a : kind == '|' ? r : !r);
    });
  }
  // D flip-flop, rising clock, preset and clear active low.
  void dff(const std::string& ref, P& p, int pre, int d, int ck, int clr, int q, int nq) {
    add(ref, p, {pre, d, ck, clr}, {q, nq}, false, [this](Cell& c) {
      bool ck = i(c, 2), s = !i(c, 0), r = !i(c, 3);
      if (s) c.q = 1; else if (r) c.q = 0; else if (ck && !c.last) c.q = i(c, 1);
      c.last = ck;
      o(c, 0, (s && r) || c.q);
      o(c, 1, (s && r) || !c.q);
    });
  }
  void jk(const std::string& ref, P& p, int ck, int clr, int j, int k, int q, int nq) {
    add(ref, p, {ck, clr, j, k}, {q, nq}, false, [this](Cell& c) {
      bool ck = i(c, 0);
      if (!i(c, 1)) c.q = 0;
      else if (!ck && c.last) { bool j = i(c, 2), k = i(c, 3); c.q = j ? (k ? !c.q : 1) : (k ? 0 : c.q); }
      c.last = ck;
      o(c, 0, c.q); o(c, 1, !c.q);
    });
  }
  void place(const std::string& r, const std::string& t, P& p) {
    int k = std::atoi(t.c_str());
    auto quad = [&](bool oc, char kind) { gate(r, p, {1, 2}, 3, oc, kind); gate(r, p, {4, 5}, 6, oc, kind); gate(r, p, {9, 10}, 8, oc, kind); gate(r, p, {12, 13}, 11, oc, kind); };
    auto hex = [&](bool oc, char kind) { for (int x : {1, 3, 5}) gate(r, p, {x}, x + 1, oc, kind); for (int x : {9, 11, 13}) gate(r, p, {x}, x - 1, oc, kind); };
    switch (k) {
      case 7400: case 7437: quad(false, 'n'); break;
      case 7403: quad(true, 'n'); break;
      case 7408: quad(false, '&'); break;
      case 7402: gate(r, p, {2, 3}, 1, false, 'r'); gate(r, p, {5, 6}, 4, false, 'r'); gate(r, p, {8, 9}, 10, false, 'r'); gate(r, p, {11, 12}, 13, false, 'r'); break;
      case 7404: hex(false, 'n'); break;
      case 7405: case 7406: hex(true, 'n'); break;
      case 7407: hex(true, '&'); break;
      case 7410: gate(r, p, {1, 2, 13}, 12, false, 'n'); gate(r, p, {3, 4, 5}, 6, false, 'n'); gate(r, p, {9, 10, 11}, 8, false, 'n'); break;
      case 7420: case 7440: gate(r, p, {1, 2, 4, 5}, 6, false, 'n'); gate(r, p, {9, 10, 12, 13}, 8, false, 'n'); break;
      case 7430: gate(r, p, {1, 2, 3, 4, 5, 6, 11, 12}, 8, false, 'n'); break;
      case 75451: gate(r, p, {1, 2}, 3, true, '&'); gate(r, p, {6, 7}, 5, true, '&'); break;
      case 7474: dff(r, p, 4, 2, 3, 1, 5, 6); dff(r, p, 10, 12, 11, 13, 9, 8); break;
      case 7473: jk(r, p, 1, 2, 14, 3, 12, 13); jk(r, p, 5, 6, 7, 10, 9, 8); break;
      case 7442:
        add(r, p, {15, 14, 13, 12}, {1, 2, 3, 4, 5, 6, 7, 9, 10, 11}, false, [this](Cell& c) {
          int v = i(c, 0) | i(c, 1) << 1 | i(c, 2) << 2 | i(c, 3) << 3;
          for (int n = 0; n < 10; ++n) o(c, n, n != v);
        });
        break;
      case 74154:
        add(r, p, {23, 22, 21, 20, 18, 19}, {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 14, 15, 16, 17}, false, [this](Cell& c) {
          int v = i(c, 0) | i(c, 1) << 1 | i(c, 2) << 2 | i(c, 3) << 3;
          bool en = !i(c, 4) && !i(c, 5);
          for (int n = 0; n < 16; ++n) o(c, n, !(en && n == v));
        });
        break;
      case 7485:
        add(r, p, {10, 12, 13, 15, 9, 11, 14, 1, 2, 3, 4}, {5, 6, 7}, false, [this](Cell& c) {
          int a = 0, b = 0;
          for (int n = 0; n < 4; ++n) { a |= i(c, n) << n; b |= i(c, 4 + n) << n; }
          bool lt = i(c, 8), eq = i(c, 9), gt = i(c, 10);
          o(c, 0, a > b || (a == b && !eq && !lt));
          o(c, 1, a == b && eq);
          o(c, 2, a < b || (a == b && !eq && !gt));
        });
        break;
      case 7489:
        add(r, p, {1, 15, 14, 13, 2, 3, 4, 6, 10, 12}, {5, 7, 9, 11}, true, [this](Cell& c) {
          int a = i(c, 0) | i(c, 1) << 1 | i(c, 2) << 2 | i(c, 3) << 3;
          bool me = !i(c, 4), we = !i(c, 5);
          if (me && we) c.mem[a] = uint8_t(i(c, 6) | i(c, 7) << 1 | i(c, 8) << 2 | i(c, 9) << 3);
          for (int n = 0; n < 4; ++n) o(c, n, !(me && (c.mem[a] >> n & 1)));
        }).mem.assign(16, 0);
        break;
      case 7490:   // QA ck 14; QB-QD ck 1; reset pins grounded on these boards
        add(r, p, {14}, {12}, false, [this](Cell& c) { bool ck = i(c, 0); if (!ck && c.last) c.q ^= 1; c.last = ck; o(c, 0, c.q); });
        add(r, p, {1}, {9, 8, 11}, false, [this](Cell& c) {
          bool ck = i(c, 0);
          if (!ck && c.last) c.q = c.q >= 4 ? 0 : c.q + 1;
          c.last = ck;
          for (int n = 0; n < 3; ++n) o(c, n, c.q >> n & 1);
        });
        break;
      case 7493:
        add(r, p, {14}, {12}, false, [this](Cell& c) { bool ck = i(c, 0); if (!ck && c.last) c.q ^= 1; c.last = ck; o(c, 0, c.q); });
        add(r, p, {1}, {9, 8, 11}, false, [this](Cell& c) {
          bool ck = i(c, 0);
          if (!ck && c.last) c.q = (c.q + 1) & 7;
          c.last = ck;
          for (int n = 0; n < 3; ++n) o(c, n, c.q >> n & 1);
        });
        break;
      case 7495:   // mode 1: parallel load on falling CK2 (8); mode 0: shift on falling CK1 (9)
        add(r, p, {1, 2, 3, 4, 5, 6, 8, 9}, {13, 12, 11, 10}, false, [this](Cell& c) {
          bool m = i(c, 5), ck = m ? i(c, 6) : i(c, 7);
          uint8_t now = uint8_t(i(c, 6) | i(c, 7) << 1);
          bool was = m ? c.last & 1 : c.last >> 1 & 1;
          if (!ck && was) c.q = m ? (i(c, 1) | i(c, 2) << 1 | i(c, 3) << 2 | i(c, 4) << 3) : ((c.q << 1 | i(c, 0)) & 15);
          c.last = now;
          for (int n = 0; n < 4; ++n) o(c, n, c.q >> n & 1);
        });
        break;
      case 74151:
        add(r, p, {4, 3, 2, 1, 15, 14, 13, 12, 11, 10, 9, 7}, {5, 6}, false, [this](Cell& c) {
          int s = i(c, 8) | i(c, 9) << 1 | i(c, 10) << 2;
          bool y = !i(c, 11) && i(c, s);
          o(c, 0, y); o(c, 1, !y);
        });
        break;
      case 74153:
        add(r, p, {14, 2, 1, 6, 5, 4, 3, 15, 10, 11, 12, 13}, {7, 9}, false, [this](Cell& c) {
          int s = i(c, 0) | i(c, 1) << 1;
          o(c, 0, !i(c, 2) && i(c, 3 + s));
          o(c, 1, !i(c, 7) && i(c, 8 + s));
        });
        break;
      case 74164:
        add(r, p, {1, 2, 8, 9}, {3, 4, 5, 6, 10, 11, 12, 13}, false, [this](Cell& c) {
          bool ck = i(c, 2);
          if (!i(c, 3)) c.q = 0; else if (ck && !c.last) c.q = (c.q << 1 | (i(c, 0) && i(c, 1))) & 255;
          c.last = ck;
          for (int n = 0; n < 8; ++n) o(c, n, c.q >> n & 1);
        });
        break;
      case 74193:
        add(r, p, {15, 1, 10, 9, 5, 4, 11, 14}, {3, 2, 6, 7, 12, 13}, false, [this](Cell& c) {
          bool up = i(c, 4), dn = i(c, 5);
          if (i(c, 7)) c.q = 0;
          else if (!i(c, 6)) c.q = i(c, 0) | i(c, 1) << 1 | i(c, 2) << 2 | i(c, 3) << 3;
          else if (up && !(c.last & 1) && dn) c.q = (c.q + 1) & 15;
          else if (dn && !(c.last & 2) && up) c.q = (c.q - 1) & 15;
          c.last = uint8_t(up | dn << 1);
          for (int n = 0; n < 4; ++n) o(c, n, c.q >> n & 1);
          o(c, 4, !(c.q == 15 && !up)); o(c, 5, !(c.q == 0 && !dn));
        });
        break;
      default: fail("no model for " + t + " (" + r + ")");
    }
  }
};
