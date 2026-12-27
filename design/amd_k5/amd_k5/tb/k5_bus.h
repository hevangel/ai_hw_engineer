// 64-bit bus model for the K5: memory with optional ROM window, wait states,
// bursts in the 486/Pentium order, and hooks for I/O and special cycles.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <functional>
#include <vector>
#include "Vtb_k5.h"
#include "verilated.h"
#include "k5_monitor.h"
#if VM_COVERAGE
#include <verilated_cov.h>
inline void coverage_at_exit() { std::atexit([] { Verilated::threadContextp()->coveragep()->write(); }); }
#else
inline void coverage_at_exit() {}
#endif

struct Rng {
    uint64_t s;
    explicit Rng(uint64_t seed = 1) : s(seed * 0x9e3779b97f4a7c15ull + 1) {}
    uint32_t next() { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return uint32_t(s >> 16); }
    uint32_t below(uint32_t n) { return next() % n; }
};

struct K5Bus {
    Vtb_k5 *t;
    std::vector<uint8_t> mem;
    std::vector<uint8_t> rom;            // mapped below 4 GB and below 1 MB
    Rng rng{1};
    int waits = 0;                       // wait states before the first transfer
    int burst_waits = 0;
    bool random_waits = false;
    bool writeback = true;
    uint64_t bus_clocks = 0, cycles = 0, bursts = 0, writebacks = 0, codefills = 0;
    std::function<uint64_t(uint32_t, uint8_t)> io_read = [](uint32_t, uint8_t) { return ~0ull; };
    std::function<void(uint32_t, uint8_t, uint64_t)> io_write = [](uint32_t, uint8_t, uint64_t) {};
    std::function<bool(uint32_t, uint8_t, uint64_t *, bool)> mmio;   // true when it took the access
    std::function<void(uint8_t, uint32_t, uint64_t)> special = [](uint8_t, uint32_t, uint64_t) {};
    std::function<uint8_t()> inta = [] { return uint8_t(0xff); };
    std::function<bool(uint32_t)> cacheable = [](uint32_t a) { return a < 0xa0000 || (a >= 0x100000 && a < 0xf0000000u); };
    bool trace = false;
    // Cycle in progress
    bool active = false, burst = false, iswr = false;
    int beat = 0, wait = 0;
    uint32_t addr = 0;
    uint8_t be = 0;
    int mio = 0, dc = 0, wr = 0, cache = 0;

    K5Bus(Vtb_k5 *top, size_t size) : t(top), mem(size) {}

    uint8_t *at(uint32_t a) {
        if (!rom.empty()) {
            if (a >= 0u - uint32_t(rom.size())) return &rom[a + uint32_t(rom.size())];
            if (a < 0x100000 && a >= 0x100000 - rom.size()) return &rom[a - (0x100000 - uint32_t(rom.size()))];
        }
        return a < mem.size() ? &mem[a] : nullptr;
    }
    bool isrom(uint32_t a) const {
        return !rom.empty() && (a >= 0u - uint32_t(rom.size()) || (a < 0x100000 && a >= 0x100000 - rom.size()));
    }
    uint64_t rd(uint32_t a, uint8_t en) {
        uint64_t v = ~0ull;
        if (mmio && mmio(a, en, &v, false)) return v;
        uint8_t *p = at(a & ~7u);
        if (p) memcpy(&v, p, 8);
        return v;
    }
    void wrq(uint32_t a, uint8_t en, uint64_t v) {
        if (mmio && mmio(a, en, &v, true)) return;
        if (isrom(a)) return;
        uint8_t *p = at(a & ~7u);
        if (p) for (int i = 0; i < 8; i++) if (en >> i & 1) p[i] = uint8_t(v >> (8 * i));
    }
    static uint8_t parity(uint64_t v) {
        uint8_t p = 0;
        for (int i = 0; i < 8; i++) p |= uint8_t(__builtin_parity(unsigned(v >> (8 * i)) & 0xff) << i);
        return p;
    }
    // Called after each rising CLK edge has been evaluated: looks at the pins
    // the K5 drives in this clock and sets the inputs for the next edge.
    void clock() {
        bus_clocks++;
        t->brdy_n = 1; t->ken_n = 1; t->wbwt = 0;
        if (na) t->na_n = 1;                   // else the bench may use the pin
        ioxfer = false;
        if (ewbe && t->ewbe_n && --ewwait <= 0) t->ewbe_n = 0;
        if (active) {
            if (!t->c_oe) { active = two = snapv = false; return; }     // BOFF#
            if (!t->ads_n) { nx = {}; swap(); start(); swap(); two = true; }
            // The memory controller reads a burst when the cycle begins to wait for data.
            if (!snapv && burst && !wr && mio) { for (int i = 0; i < 4; i++) snap[i] = rd((addr & ~31u) + 8 * i, 0xff); snapv = true; }
            if (wait > 0) {
                wait--;
                // NA#: KEN# and WB/WT# count now, and not with BRDY#
                if (na && !nadone && !two && beat == 0 && rng.below(2)) { t->na_n = 0; t->ken_n = !kenq; t->wbwt = writeback; nadone = true; }
            } else transfer();
        } else if (!t->ads_n && t->c_oe) { snapv = false; start(); }
    }
    // The cycle that NA# let start before the end of the current one
    struct Cycle { uint32_t addr; int wait, beat, mio, dc, wr, cache, iswr; uint8_t be; bool burst, kenq, nadone; } nx = {};
    bool two = false, nadone = false, na = false, ewbe = false, ioxfer = false;
    int ewwait = 0;
    uint64_t snap[4] = {};
    bool snapv = false;
    void swap() {
        Cycle c = {addr, wait, beat, mio, dc, wr, cache, iswr, be, burst, kenq, nadone};
        addr = nx.addr; wait = nx.wait; beat = nx.beat; mio = nx.mio; dc = nx.dc; wr = nx.wr; cache = nx.cache; iswr = nx.iswr; be = nx.be; burst = nx.burst; kenq = nx.kenq; nadone = nx.nadone;
        nx = c;
    }
    void start() {
        active = true; beat = 0; cycles++; nadone = false;
        addr = t->a_o; be = uint8_t(~t->be_n);
        mio = t->mio; dc = t->dc; wr = t->wr; cache = !t->cache_n;
        iswr = wr;
        if (mio && dc && !wr) readbe = be;
        if (mio && !dc && !wr) code[ncode++ & 15] = addr;
        bool ken = !wr && cache && mio && cacheable(addr) && !(mmio && mmio(addr, 0, nullptr, false));
        burst = wr ? cache : ken;
        kenq = ken;
        wait = random_waits ? int(rng.below(4)) : waits;
        if (trace) printf("  bus %s %s %08x be=%02x %s%s\n", mio ? "mem" : "io ", wr ? "wr" : "rd", addr, be, burst ? "burst " : "", !t->lock_n ? "lock" : "");
    }
    bool kenq = false;
    uint32_t code[16] = {}; unsigned ncode = 0;     // the last instruction reads
    uint8_t readbe = 0;                 // byte enables of the last data read
    void transfer() {
        uint32_t a = burst ? (wr ? addr + 8 * beat : (addr & ~31u) | ((addr ^ uint32_t(8 * beat)) & 24)) : addr;
        t->brdy_n = 0; t->ken_n = nadone ? kenq : !kenq; t->wbwt = writeback != nadone; ioxfer = !mio;
        if (!wr) {
            uint64_t v;
            if (mio) v = burst ? snap[a >> 3 & 3] : rd(a, be);
            else if (dc) v = io_read(addr | __builtin_ctz(be), be);
            else v = be == 0x10 ? 0 : inta();       // the first cycle carries nothing
            if (mio && !burst) for (int i = 0; i < 8; i++) if (!(be >> i & 1)) v = (v & ~(0xffull << 8 * i)) | 0xa5ull << 8 * i;   // not asked for
            t->d_i = v; t->dp_i = parity(v);
            if (trace) printf("      data %016lx\n", (unsigned long)v);
        } else done_write = true;
        waddr = a; dbe = burst ? 0xff : be; dmio = mio; ddc = dc; daddr = addr;
        beat++;
        if (!burst || beat == 4) {
            active = snapv = false;
            if (burst) counted = wr ? 1 : dc ? 2 : 3;
            if (wr && ewbe) { t->ewbe_n = rng.below(2); ewwait = 1 + int(rng.below(20)); }
            if (two) {                      // a dead clock when the data bus turns around
                bool turn = wr;
                swap(); two = false; active = true; pipelined++;
                if (turn && !wr && wait == 0) wait = 1;
            }
        }
        else wait = random_waits ? int(rng.below(3)) : burst_waits;
    }
    int counted = 0;                     // burst ending at the next edge, unless BOFF# discards it
    bool done_write = false;
    uint32_t waddr = 0, daddr = 0;
    uint8_t dbe = 0;
    int dmio = 0, ddc = 0;
    uint64_t pipelined = 0;
    // Write data is taken at the rising edge that ends the transfer.
    void sample() {
        if (counted && t->boff_n) { bursts++; writebacks += counted == 1; codefills += counted == 3; }
        counted = 0;
        if (!done_write) return;
        done_write = false;
        if (!t->boff_n) return;              // BOFF# overrides BRDY#
        uint64_t v = t->d_o;
        if (trace) printf("      data %016lx\n", (unsigned long)v);
        if (dmio) wrq(waddr, dbe, v);
        else if (ddc) io_write(daddr | __builtin_ctz(dbe), dbe, v);
        else special(dbe, daddr, v);
    }
};

// CLK and processor clock with the ratio num:den, edges aligned
struct K5Clock {
    Vtb_k5 *t;
    int num = 3, den = 2;                // processor clocks per bus clocks
    uint64_t core = 0;
    int phase = 0;
    K5Monitor mon;
    explicit K5Clock(Vtb_k5 *top) : t(top) {}
    // One processor clock; returns true when CLK rose with it
    bool tick(K5Bus &bus, const std::function<void()> &before) {
        t->cclk = 0; t->clk = 0; t->eval();
        before();
        // CLK rises den times in num processor clocks
        bool rise = (phase + 1) * den / num != phase * den / num;
        phase = (phase + 1) % num;
        if (rise) { mon.clock(t); bus.sample(); }
        t->cclk = 1; t->clk = rise; t->eval();
        if (rise) bus.clock();
        core++;
        return rise;
    }
    void reset(K5Bus &bus) {
        t->reset = 1; t->init = 0; t->flush_n = 1; t->smi_n = 1; t->nmi = 0; t->intr = 0; t->stpclk_n = 1; t->rs_n = 1; t->ignne_n = 1; t->a20m_n = 1;
        t->brdy_n = 1; t->ken_n = 1; t->na_n = 1; t->wbwt = 1; t->boff_n = 1; t->ahold = 0; t->hold = 0; t->eads_n = 1; t->inv = 0; t->ewbe_n = 0;
        t->pen_n = 1; t->buschk_n = 1; t->frcmc_n = 1; t->bf = 3; t->trst_n = 1; t->tms = 1; t->tdi = 1; t->tck = 0; t->a_i = 0; t->ap_i = 0; t->d_i = 0; t->dp_i = 0;
        tick(bus, [] {}); t->trst_n = 0;     // the asynchronous reset needs an edge
        for (int i = 0; i < 30; i++) tick(bus, [] {});
        t->reset = 0;
    }
};
