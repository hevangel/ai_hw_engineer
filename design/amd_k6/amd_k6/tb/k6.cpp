// The K6 with its pads on a board: levels while RESET is high (DS table 25), clock ratios (DS table 13),
// Tri-State Test mode (DS 11.2), the self-test after RESET and what the pins do during it (DS 11.1), a
// program that starts at FFFFFFF0h, fills the caches, is interrupted by SMI# and ends in Halt, the clock
// that stands then (DS ch. 12), and the boundary scan (DS 11.3).
//
// usage: Vtb_k6 [MODEL] [BSR-TABLE]          MODEL: 6, 7, or model and stepping of the K6-2 (hexadecimal): 80, 8c
#include "Vtb_k6.h"
#include "Vtb_k6___024root.h"
#ifdef K6_2                                      // one level more
#define TAG(i) t.rootp->tb_k6__DOT__k__BRA__##i##__KET____DOT__chip__DOT__chip__DOT__chip__DOT__core__DOT__lsu__DOT__dtlb__DOT__tag
#else
#define TAG(i) t.rootp->tb_k6__DOT__k__BRA__##i##__KET____DOT__chip__DOT__chip__DOT__core__DOT__lsu__DOT__dtlb__DOT__tag
#endif
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <map>
#include <random>
#include <string>
#include <vector>
#include "board.h"
typedef Board<Vtb_k6> Bus;
static int wrong = 0;
static void check(bool ok, const char* what, unsigned got = 0) { if (!ok) { printf("wrong: %s (%x)\n", what, got); wrong++; } }

// Level of a pin by its name in DS table 38; `floating` if the two chips differ
static bool level(Vtb_k6& t, const std::string& n, bool& floating) {
    static const char* one[] = {"ADS#", "ADSC#", "APCHK#", "CACHE#", "FERR#", "HIT#", "HITM#", "LOCK#", "PCHK#", "SMIACT#",
                                "BREQ", "D/C#", "HLDA", "M/IO#", "PCD", "PWT", "SCYC", "VCC2DET", "W/R#"};
    for (int i = 0; i < 19; i++)
        if (n == one[i]) { floating = !(t.same >> (19 - i) & 1); return t.value >> (19 - i) & 1; }
    int k = atoi(n.c_str() + (n[0] == 'D' && n[1] == 'P' ? 2 : n[0] == 'B' ? 2 : 1));
    if (n == "AP") { floating = t.ap_f >> 0 & 1; return t.ap_o; }
    if (n[0] == 'D' && n[1] == 'P') { floating = t.dp_f >> k & 1; return t.dp_o >> k & 1; }
    if (n[0] == 'D') { floating = t.d_f >> k & 1; return t.d_o >> k & 1; }
    if (n[0] == 'A') { floating = t.a_f >> (k - 3) & 1; return t.a_o >> (k - 3) & 1; }
    floating = t.be_f >> k & 1;                  // BEk#
    return t.be_n >> k & 1;
}
static std::string pin_of(std::string n) {       // of an enable bit
    n = n.substr(0, n.size() - 2);
    static const std::map<std::string, std::string> m = {{"ADS", "ADS#"}, {"ADSC", "ADSC#"}, {"CACHE", "CACHE#"}, {"DC", "D/C#"},
        {"MIO", "M/IO#"}, {"WR", "W/R#"}, {"LOCK", "LOCK#"}, {"PCHK", "PCHK#"}, {"APCHK", "APCHK#"}, {"HIT", "HIT#"}, {"HITM", "HITM#"},
        {"SMIACT", "SMIACT#"}, {"FERR", "FERR#"}};
    if (n.size() == 3 && n[0] == 'B' && n[1] == 'E') return n + "#";
    auto i = m.find(n);
    return i == m.end() ? n : i->second;
}

// ---- The Test Access Port. The clock of the chip stands, so that its state holds ----
struct Tap {
    Vtb_k6& t;
    void clock(int tms, int tdi) { t.tms = tms; t.tdi = tdi; t.tck = 0; t.eval(); t.tck = 1; t.eval(); t.tck = 0; t.eval(); }
    void reset() { for (int i = 0; i < 5; i++) clock(1, 0); clock(0, 0); }           // Run-Test/Idle
    // From Run-Test/Idle: shifts `n` bits and returns what comes out; TDO has to be driven then, and only then
    std::vector<int> scan(bool ir, std::vector<int> in) {
        check(!t.tdo_driven && t.tdo_float, "TDO driven in Idle");
        clock(1, 0); if (ir) clock(1, 0); clock(0, 0); clock(0, 0);                   // Capture, Shift
        std::vector<int> out;
        for (size_t i = 0; i < in.size(); i++) {
            check(t.tdo_driven, "TDO not driven while shifting");
            out.push_back(t.tdo);
            clock(i + 1 == in.size(), in[i]);
        }
        clock(1, 0); clock(0, 0);                                                     // Update, Idle
        check(!t.tdo_driven && t.tdo_float, "TDO driven after a scan");
        return out;
    }
    void instruction(int code) {
        std::vector<int> in(5);
        for (int i = 0; i < 5; i++) in[i] = code >> i & 1;
        auto out = scan(true, in);
        unsigned v = 0;
        for (int i = 0; i < 5; i++) v |= out[i] << i;
        check(v == 1, "IR capture", v);
    }
};
static unsigned word(const std::vector<int>& v) { unsigned r = 0; for (size_t i = 0; i < v.size() && i < 32; i++) r |= unsigned(v[i]) << i; return r; }

static void boundary_scan(Vtb_k6& t, int model, const std::vector<std::string>& bsr, unsigned seed) {
    std::mt19937_64 rng(seed);
    Tap tap{t};
    unsigned id = model >= 0x80 ? 0x00580003 | (model & 15) << 28 : model == 7 ? 0x00570003 : 0x20560003;
    t.board = 0;
    t.trst_n = 0; t.eval(); t.trst_n = 1;
    tap.clock(0, 0);
    check(word(tap.scan(false, std::vector<int>(32, 0))) == id, "IDCODE after TRST#");
    tap.instruction(0x1f);
    check((word(tap.scan(false, {1, 0, 1, 1, 0, 0, 1, 0})) & 0xff) == 0x9a, "BYPASS");
    tap.instruction(0x0b);                                // an undefined code is BYPASS
    check((word(tap.scan(false, {1, 0, 1, 1, 0, 0, 1, 0})) & 0xff) == 0x9a, "undefined instruction");
    tap.reset();
    check(word(tap.scan(false, std::vector<int>(32, 0))) == id, "IDCODE after TMS");
    tap.instruction(0x1f);
    t.trst_n = 0; t.eval(); t.trst_n = 1;                  // TRST# alone selects IDCODE again
    tap.clock(0, 0);
    check(word(tap.scan(false, std::vector<int>(32, 0))) == id, "TRST# outside of RESET");

    // SAMPLE/PRELOAD: inputs and outputs as they are
    static const char* inputs[] = {"HOLD", "BOFF#", "AHOLD", "STPCLK#", "INIT", "IGNNE#", "BF1", "BF2", "RESET", "BF0", "FLUSH#", "INTR",
                                   "NMI", "SMI#", "EADS#", "CLK", "BRDY#", "BRDYC#", "A20M#", "KEN#", "NA#", "WB/WT#", "EWBE#", "INV"};
    for (int round = 0; round < 40; round++) {
        std::map<std::string, int> in;
        for (auto n : inputs) in[n] = rng() & 1;
        t.hold = in["HOLD"]; t.boff_n = in["BOFF#"]; t.ahold = in["AHOLD"]; t.stpclk_n = in["STPCLK#"]; t.init = in["INIT"];
        t.ignne_n = in["IGNNE#"]; t.bf = in["BF2"] << 2 | in["BF1"] << 1 | in["BF0"]; t.reset = in["RESET"]; t.flush_n = in["FLUSH#"];
        t.intr = in["INTR"]; t.nmi = in["NMI"]; t.smi_n = in["SMI#"]; t.eads_n = in["EADS#"]; t.bus_clk = in["CLK"]; t.brdy_n = in["BRDY#"];
        t.brdyc_n = in["BRDYC#"]; t.a20m_n = in["A20M#"]; t.ken_n = in["KEN#"]; t.na_n = in["NA#"]; t.wbwt = in["WB/WT#"];
        t.ewbe_n = in["EWBE#"]; t.inv = in["INV"];
        t.board = 1;                                      // the board drives what the chip does not
        t.a_i = rng(); t.ap_i = rng() & 1; t.d_i = rng(); t.dp_i = rng();
        t.eval();
        tap.instruction(0x01);
        auto out = tap.scan(false, std::vector<int>(281, 0));
        for (int i = 0; i < 281; i++) {
            const std::string& n = bsr[i];
            bool floating;
            if (n == "Reserved") continue;
            if (n.size() > 2 && n.substr(n.size() - 2) == "_E") continue;
            if (in.count(n)) check(out[i] == in[n], ("sample of input " + n).c_str(), i);
            else {
                bool v = level(t, n, floating);
                check(floating || out[i] == v, ("sample of pin " + n).c_str(), i);
            }
        }
    }
    t.reset = 0;
    t.board = 0; t.eval();

    // EXTEST: every output and bidirectional pin from its two bits
    tap.instruction(0x01);
    auto pins = [&] {                                     // of each pin with an enable bit: 0, 1, or 2 if it floats
        std::vector<int> r;
        for (int i = 0; i < 281; i++)
            if (bsr[i].size() > 2 && bsr[i].substr(bsr[i].size() - 2) == "_E") {
                bool floating, v = level(t, pin_of(bsr[i]), floating);
                r.push_back(floating ? 2 : v);
            }
        return r;
    };
    auto before = pins();
    for (int round = 0; round < 60; round++) {
        std::vector<int> v(281);
        for (auto& b : v) b = rng() & 1;
        tap.scan(false, v);                               // preload
        if (!round) {
            t.eval();
            check(pins() == before, "SAMPLE/PRELOAD leaves the pins");
            tap.instruction(0x00);
        }
        std::map<std::string, int> enable;
        for (int i = 0; i < 281; i++)
            if (bsr[i].size() > 2 && bsr[i].substr(bsr[i].size() - 2) == "_E") enable[pin_of(bsr[i])] = v[i];
        t.eval();
        for (int i = 0; i < 281; i++) {
            auto e = enable.find(bsr[i]);
            if (e == enable.end()) continue;
            bool floating, is = level(t, bsr[i], floating);
            check(floating == !e->second, ("EXTEST drive of " + bsr[i]).c_str(), i);
            if (e->second) check(is == v[i], ("EXTEST value of " + bsr[i]).c_str(), i);
        }
        check(enable.size() == 128, "pins with an enable bit", enable.size());
        // Other bits are shifted in: the pins hold until Update-DR, and TDO floats in Pause-DR
        auto held = pins();
        tap.clock(1, 0); tap.clock(0, 0); tap.clock(0, 0);                       // Capture, Shift
        for (int i = 0; i < 281; i++) tap.clock(i == 280, rng() & 1);            // Exit1
        t.eval();
        check(pins() == held, "pins change while shifting");
        tap.clock(0, 0);                                                        // Pause
        check(!t.tdo_driven && t.tdo_float, "TDO driven in Pause-DR");
        tap.clock(1, 0); tap.clock(1, 0); tap.clock(0, 0);                       // Exit2, Update, Idle
    }
    // HIGHZ floats all of them, VCC2DET and VCC2H/L# stay
    tap.instruction(0x03);
    for (int i = 0; i < 281; i++) {
        bool floating;
        if (bsr[i].size() > 2 && bsr[i].substr(bsr[i].size() - 2) == "_E") { level(t, pin_of(bsr[i]), floating); check(floating, ("HIGHZ " + bsr[i]).c_str()); }
    }
    bool floating;
    check(!level(t, "VCC2DET", floating) && !floating, "VCC2DET in HIGHZ");
    check(model >= 7 ? t.vcc2hl_low : t.vcc2hl_float, "VCC2H/L#");
    t.trst_n = 0; t.eval(); t.trst_n = 1; t.eval();
    t.hold = t.ahold = t.stpclk_n = t.ignne_n = t.a20m_n = t.smi_n = t.flush_n = t.eads_n = t.brdy_n = t.brdyc_n = 1;
    t.hold = t.ahold = 0; t.boff_n = 1; t.init = t.intr = t.nmi = t.inv = 0;
}

int main(int argc, char** argv) {
    Vtb_k6 t;
    int model = argc > 1 ? strtol(argv[1], 0, 16) : 6;
    std::vector<std::string> bsr(281);
    {
        std::ifstream f(argc > 2 ? argv[2] : "spec/bsr.txt");
        int n; std::string name;
        while (f >> n >> name) bsr[n] = name;
        check(bsr[280] == "D35_E" && bsr[0] == "Reserved", "table 38 read");
    }
    Bus bus(t);
    std::vector<unsigned char> mem(1 << 20);
    auto put = [&](unsigned a, std::vector<unsigned char> v) { std::copy(v.begin(), v.end(), mem.begin() + a); };
    put(0xffff0, {0xea, 0x00, 0x10, 0x00, 0x00});
    put(0x1000, {0x66, 0xe7, 0x8c, 0x66, 0x89, 0xd0, 0x66, 0xe7, 0x8c,              // OUT 8Ch, EAX; MOV EAX, EDX; OUT again
                 0x0f, 0x20, 0xc0, 0x66, 0x25, 0xff, 0xff, 0xff, 0x9f, 0x0f, 0x22, 0xc0,    // caches on
                 0x31, 0xc0, 0x8e, 0xd0, 0xbc, 0x00, 0x70, 0xb9, 0x64, 0x00, 0x01, 0xc8, 0xe2, 0xfc,         // AX = 100 + ... + 1
                 0xa3, 0x00, 0x20, 0xff, 0x06, 0x00, 0x20, 0xa1, 0x00, 0x20, 0xe7, 0x80,    // MOV [2000h], AX; INC; OUT 80h
                 0xe6, 0x90, 0xb9, 0x00, 0x08, 0xe2, 0xfe, 0xe7, 0x84, 0xf4});              // SMI# comes in the loop; OUT 84h; HLT
    put(0x38000, {0xb0, 0x77, 0xe6, 0x88, 0x0f, 0xaa});
    std::string log;
    int smi = 0, fetches = 0;
    long clocks = 0, first = 0;                  // processor clocks since RESET fell, and to the first cycle
    bool broken = false;
    bool low = false, idle = false;              // idle: nobody looks at the bus
    bus.read = [&](uint32_t a, const Bus::Cycle&) { uint64_t d; memcpy(&d, &mem[a & 0xffff8], 8); return d; };
    bus.write = [&](uint32_t a, uint8_t be, uint64_t d) { for (int i = 0; i < 8; i++) if (be >> i & 1) mem[(a & 0xffff8) + i] = d >> 8 * i; };
    bus.started = [&](Bus::Cycle& c) {
        if (!fetches++) { first = clocks; check(c.a == 0xfffffff0 && c.mio && !c.dc && !c.wr, "first cycle", c.a); }
        check(!t.adsc_n, "ADSC# with ADS#");
    };
    bus.ended = [&](Bus::Cycle& c) {
        char s[40];
        if (c.mio || !c.wr) return;
        unsigned d = 0;
        for (int i = 7; i >= 0; i--) if (c.be >> i & 1) d = d << 8 | (c.d[0] >> 8 * i & 0xff);
        if (c.dc) snprintf(s, sizeof s, "%x=%x%s ", c.a + __builtin_ctz(c.be), d, t.smiact_n ? "" : "*");
        else snprintf(s, sizeof s, "z%x ", c.be);
        if (c.a == 0x90) smi = 40; else log += s;
    };
    auto clock = [&] {
        t.clk = 0; t.eval();
        t.ce = bus.edge(); t.eval();
        bool ce = t.ce;
        if (ce && !idle) bus.sample();
        if (!t.reset) clocks++;
        t.clk = 1; t.eval();
        // One start with a bit of the data TLB stuck, while the self-test runs: EAX has to name the array
        if (broken && !t.reset && clocks < 294000) {
            TAG(0)[0] |= 1;
            TAG(1)[0] |= 1;
        }
        if (!ce) return;
        bus.drive();
        if (smi) smi--;
        t.smi_n = !(smi > 0 && smi < 4);
        low |= !t.smiact_n;
    };
    const int ratio[8] = {9, 10, 8, 11, 5, 6, model >= 0x88 ? 12 : 4, 7};
    t.trst_n = 1; t.tck = 0; t.tms = 1; t.tdi = 1; t.bus_clk = 0;
    t.flush_n = t.smi_n = t.stpclk_n = t.ignne_n = t.a20m_n = 1;
    t.nmi = t.init = t.intr = 0;
    for (int run = 0; run < 12; run++) {
        bool floating = run % 3 == 2, strong = run & 1;
        clocks = first = 0;
        broken = run == 4;
        bus.calm = run % 2 == 0; bus.rng.seed(run); bus.slow = 5; bus.na = run % 4; bus.masters = run & 4 && !floating ? 30 : 0;    // also during the self-test
        log.clear(); smi = fetches = 0; low = false;
        bus.reset();
        t.reset = 1; t.board = 0; t.bf = (run * 3 + 1) & 7;
        for (int i = 0; i < 160; i++) {
            clock();
            if (i == 40) idle = false;           // Tri-State Test mode is over
            t.flush_n = !floating; t.brdyc_n = !strong; t.brdy_n = 1; t.eads_n = 1;
        }
        t.eval();
        // ADS# to SMIACT# high; BREQ to W/R# low
        check(t.same == 0xfffff && t.value == 0xffc00, "levels in RESET", t.value);
        check(t.a_float && t.d_float && t.tdo_float, "floating in RESET");
        check(t.ratio == ratio[t.bf], "clock ratio", t.ratio);
        check(t.drv_strong == strong, "strong drivers");
        t.reset = 0;
        idle = floating;
        if (floating) {
            for (int i = 0; i < 200; i++) { clock(); if (i == 20) t.flush_n = 1; }
            t.eval();
            check(t.same == 0x5 && !(t.value & 4), "Tri-State Test mode", t.same);
            check(t.a_float && t.d_float && t.tdo_float, "Tri-State Test mode: buses");
            continue;
        }
        t.board = 1;
        for (int i = 0; i < 400000 && log.find('z') == std::string::npos; i++) clock();
        bus.masters = 0;
        for (int i = 0; i < 1000; i++) clock();  // the other master ends
        char want[80];
        snprintf(want, sizeof want, "8c=%x 8c=%x 80=13bb 88=77* 84=13bb z4 ", broken ? 0x40 : 0, model >= 0x80 ? 0x500 + model : model == 7 ? 0x570 : 0x562);
        if (log != want || !low) { printf("wrong: program: %s\n", log.c_str()); wrong++; }
        check(first >= 295000 && first < 295100, "clocks of the self-test", first);
        // INIT starts the program again: EAX is 0 then, also after a self-test that failed
        if (broken) {
            log.clear();
            for (int i = 0; i < 2000 && log.find(' ') == std::string::npos; i++) { t.init = i < 40; clock(); }
            check(log.rfind("8c=0 ", 0) == 0, "EAX after INIT");
            for (int i = 0; i < 400000 && log.find('z') == std::string::npos; i++) clock();
        }
        // Halt: the clock of the core stands, the pins are still served, and SMI# wakes it
        boundary_scan(t, model, bsr, run);
    }
    wrong += bus.mon.errors;
    printf("top, model %x: 12 starts, %ld cycles, %d wrong\n%s\n", model, bus.mon.cycles, wrong, wrong ? "FAIL" : "PASS");
    return wrong != 0;
}
