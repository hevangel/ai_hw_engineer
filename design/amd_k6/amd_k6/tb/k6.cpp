// The K6 with its pads on a board: levels while RESET is high (DS table 25), clock ratios (DS table 13),
// Tri-State Test mode (DS 11.2), and a program that starts at FFFFFFF0h, fills the caches, is interrupted
// by SMI# and ends in Halt.
#include "Vtb_k6.h"
#include <cstring>
#include <string>
#include <vector>
#include "board.h"
typedef Board<Vtb_k6> Bus;
static int wrong = 0;
static void check(bool ok, const char* what, unsigned got = 0) { if (!ok) { printf("wrong: %s (%x)\n", what, got); wrong++; } }

int main() {
    Vtb_k6 t;
    Bus bus(t);
    std::vector<unsigned char> mem(1 << 20);
    auto put = [&](unsigned a, std::vector<unsigned char> v) { std::copy(v.begin(), v.end(), mem.begin() + a); };
    put(0xffff0, {0xea, 0x00, 0x10, 0x00, 0x00});
    put(0x1000, {0x0f, 0x20, 0xc0, 0x66, 0x25, 0xff, 0xff, 0xff, 0x9f, 0x0f, 0x22, 0xc0,    // caches on
                 0x31, 0xc0, 0x8e, 0xd0, 0xbc, 0x00, 0x70, 0xb9, 0x64, 0x00, 0x01, 0xc8, 0xe2, 0xfc,         // AX = 100 + ... + 1
                 0xa3, 0x00, 0x20, 0xff, 0x06, 0x00, 0x20, 0xa1, 0x00, 0x20, 0xe7, 0x80,    // MOV [2000h], AX; INC; OUT 80h
                 0xe6, 0x90, 0xb9, 0x00, 0x08, 0xe2, 0xfe, 0xe7, 0x84, 0xf4});              // SMI# comes in the loop; OUT 84h; HLT
    put(0x38000, {0xb0, 0x77, 0xe6, 0x88, 0x0f, 0xaa});
    std::string log;
    int smi = 0, fetches = 0;
    bool low = false, idle = false;              // idle: nobody looks at the bus
    bus.read = [&](uint32_t a, const Bus::Cycle&) { uint64_t d; memcpy(&d, &mem[a & 0xffff8], 8); return d; };
    bus.write = [&](uint32_t a, uint8_t be, uint64_t d) { for (int i = 0; i < 8; i++) if (be >> i & 1) mem[(a & 0xffff8) + i] = d >> 8 * i; };
    bus.started = [&](Bus::Cycle& c) {
        if (!fetches++) check(c.a == 0xfffffff0 && c.mio && !c.dc && !c.wr, "first cycle", c.a);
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
        t.clk = 1; t.eval();
        if (!ce) return;
        bus.drive();
        if (smi) smi--;
        t.smi_n = !(smi > 0 && smi < 4);
        low |= !t.smiact_n;
    };
    static const int ratio[8] = {9, 10, 8, 11, 5, 6, 4, 7};
    t.flush_n = t.smi_n = t.stpclk_n = t.ignne_n = t.a20m_n = 1;
    t.nmi = t.init = t.intr = 0;
    for (int run = 0; run < 24; run++) {
        bool floating = run % 3 == 2, strong = run & 1;
        bus.calm = run % 2 == 0; bus.rng.seed(run); bus.slow = 5; bus.na = run % 4; bus.masters = run & 4 && !floating ? 30 : 0;
        log.clear(); smi = fetches = 0; low = false;
        bus.reset();
        t.reset = 1; t.board = 0; t.bf = run / 3;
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
        for (int i = 0; i < 60000 && log.find('z') == std::string::npos; i++) clock();
        bus.masters = 0;
        for (int i = 0; i < 1000; i++) clock();  // the other master ends
        if (log != "80=13bb 88=77* 84=13bb z4 " || !low) { printf("wrong: program: %s\n", log.c_str()); wrong++; }
    }
    wrong += bus.mon.errors;
    printf("top: 24 starts, %ld cycles, %d wrong\n%s\n", bus.mon.cycles, wrong, wrong ? "FAIL" : "PASS");
    return wrong != 0;
}
