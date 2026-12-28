// The posted write buffer and PCI master against a burst-capable target that
// varies DEVSEL# speed, wait states, disconnects, retries and aborts, and an
// arbiter that takes the grant away. The processor side writes runs of
// successive dwords, reads them back and does other cycles; PCI must see every
// write once, in order, before any later cycle.
#include "Vpost_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <map>
#include <memory>

static std::unique_ptr<Vpost_top> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    if (fails < 20) std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } \
    } while (0)

struct W { uint32_t addr, data; unsigned be; };
static std::deque<W> expect;                 // writes PCI has not seen yet
static std::map<uint32_t, uint32_t> target_mem;
static const uint32_t NOBODY = 0xF0000000;   // no DEVSEL#
static const uint32_t ABORTS = 0xE0000000;   // target abort

static uint32_t merge(uint32_t old, uint32_t v, unsigned be) {
    for (int i = 0; i < 4; i++)
        if (be >> i & 1) old = (old & ~(0xFFu << 8 * i)) | (v & 0xFFu << 8 * i);
    return old;
}

// Target and arbiter state.
static int gnt_was = 1;
static bool no_hold;
static bool frame_prev;
static bool in_tx, claimed, stop_on, irdy_was, frame_was_off;
static uint32_t t_addr;
static unsigned t_cmd, t_speed, t_clk;
static int t_wait, gnt_hold = 0, par_of, ad_driven;
static int phases, bursts, max_phases, mabort_events, tabort_events, long_after;

static int hold_for;
static void tick() {
    d->devsel_n_i = 1; d->trdy_n_i = 1; d->stop_n_i = 1; d->ad_i = 0;
    if (gnt_hold <= 0) {
        d->gnt_n = std::rand() % 3 == 0;
        gnt_hold = 1 + std::rand() % (d->gnt_n ? 6 : 40);
    }
    gnt_hold--;
    d->frame_n_i = 1; d->irdy_n_i = 1;
    d->eval();
    bool frame = d->frame_oe && !d->frame_n_o;
    bool irdy = d->irdy_oe && !d->irdy_n_o;
    d->frame_n_i = !frame; d->irdy_n_i = !irdy;
    const bool start = frame && !in_tx;
    if (frame_prev && !frame) CHECK(irdy, "FRAME# goes off with IRDY# on");
    frame_prev = frame;
    if (start) {
        CHECK(!irdy, "address phase");
        CHECK(!gnt_was, "started while granted");
    }
    if (irdy) {
        CHECK(in_tx, "data phase inside a transaction");
        if (frame_was_off) CHECK(!frame, "FRAME# does not come back");
        frame_was_off = !frame;
        const bool write = t_cmd & 1, nobody = t_addr >= NOBODY;
        const unsigned be = ~d->cbe_n_o & 0xF;
        if (!nobody && t_clk >= t_speed) {
            claimed = true;
            d->devsel_n_i = 0;
        }
        if (claimed) {
            if (t_addr >= ABORTS && t_addr < NOBODY) {
                if (t_clk > t_speed) { d->devsel_n_i = 1; d->stop_n_i = 0; }
            } else if (stop_on) {
                d->stop_n_i = 0;              // held until FRAME# goes off
            } else if (t_wait > 0) {
                t_wait--;
            } else {
                const int how = std::rand() % 12;
                if (how == 0) {               // retry or disconnect, no data
                    d->stop_n_i = 0; stop_on = true;
                } else {
                    d->trdy_n_i = 0;
                    if (how == 1) { d->stop_n_i = 0; stop_on = true; }
                    if (write) {
                        CHECK(d->ad_oe, "write data driven");
                        CHECK(!expect.empty(), "no write that was not asked for");
                        if (!expect.empty()) {
                            W w = expect.front();
                            expect.pop_front();
                            CHECK(w.addr == t_addr && w.be == be
                                  && merge(0, w.data, be) == merge(0, d->ad_o, be),
                                  "the next write, in order");
                        }
                        uint32_t &m = target_mem[t_addr];
                        m = merge(m, d->ad_o, be);
                    } else {
                        CHECK(!d->ad_oe, "AD released for read data");
                        CHECK(expect.empty(), "writes before a later cycle");
                        d->ad_i = target_mem[t_addr];
                    }
                    t_addr += 4;
                    phases++;
                    t_wait = std::rand() % 8 == 0 ? std::rand() % 6 : 0;
                }
            }
        }
        t_clk++;
    }
    d->eval();
    gnt_was = d->gnt_n;
    if (ad_driven) CHECK(d->par_oe && d->par_o == par_of, "even parity");
    ad_driven = d->rst_n && d->ad_oe;
    par_of = __builtin_parity(d->ad_o) ^ __builtin_parity(unsigned(d->cbe_n_o));
    if (start) {
        CHECK(d->ad_oe, "address driven");
        in_tx = true; claimed = false; stop_on = false; frame_was_off = false;
        t_addr = d->ad_o; t_cmd = d->cbe_n_o; t_clk = 0; phases = 0;
        t_speed = std::rand() % 4;
        t_wait = std::rand() % 3;
    } else if (!frame && !irdy && in_tx) {
        in_tx = false;
        if (phases > 1) bursts++;
        if (phases > max_phases) max_phases = phases;
    }
    mabort_events += d->ev_mabort;
    tabort_events += d->ev_tabort;
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    // changes after the edge, so the processor sees what the edge will
    if (hold_for > 0) hold_for--;
    else if (!no_hold && std::rand() % 40 == 0) hold_for = std::rand() % 30;
    d->hold = hold_for > 0;
    d->hd_busy = std::rand() % 8 == 0;    // cache lines written back
}

// One processor cycle. Returns the clocks until done.
static int cpu(unsigned cmd, uint32_t addr, unsigned be, uint32_t data,
               uint32_t *rdata = nullptr, int *abort = nullptr) {
    d->h_req = 1; d->h_cmd = cmd; d->h_ad = addr; d->h_be = be; d->h_wdata = data;
    const bool posted = d->post_en && cmd == 7;
    if (cmd & 1 && addr < ABORTS) expect.push_back({addr, data, be});
    for (int n = 1; n < 2000; n++) {
        d->eval();
        if (d->h_done) {
            if (!posted) CHECK(!d->hold, "held until a master's data shows");
            if (rdata) *rdata = d->h_rdata;
            if (abort) *abort = d->h_mabort ? 1 : d->h_tabort ? 2 : 0;
            if (!posted) {
                // the data phase of this cycle came after every queued write
                CHECK(!(cmd & 1) || addr >= ABORTS || expect.empty(), "written");
            }
            tick();
            d->h_req = 0;
            return n;
        }
        tick();
    }
    CHECK(false, "cycle hangs");
    d->h_req = 0;
    return 2000;
}

static void drain() {
    for (int i = 0; i < 3000 && (!expect.empty() || in_tx); i++) tick();
    for (int i = 0; i < 20; i++) tick();
    CHECK(expect.empty() && !in_tx, "buffer drains");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::srand(82424);
    d = std::make_unique<Vpost_top>();
    d->rst_n = 0; d->gnt_n = 1; d->frame_n_i = 1; d->irdy_n_i = 1;
    tick(); tick(); d->rst_n = 1;

    std::map<uint32_t, uint32_t> flat;
    for (int round = 0; round < 32; round++) {
        drain();
        d->post_en = round & 1; d->burst_en = round >> 1 & 1;
        d->mlt = round >> 2 & 3 ? 2 : 0;
        uint32_t next = 0x80000000;
        for (int i = 0; i < 600; i++) {
            const int what = std::rand() % 10;
            uint32_t addr = 0x80000000 + 4 * (std::rand() % 64);
            if (what < 7) {                  // a write, often the next dword
                if (std::rand() % 4) addr = next;
                unsigned be = std::rand() % 4 ? 0xF : 1 + std::rand() % 15;
                uint32_t v = uint32_t(std::rand()) * 2654435761u;
                cpu(7, addr, be, v);
                flat[addr] = merge(flat[addr], v, be);
                next = addr + 4;
            } else if (what < 9) {           // memory or I/O read
                uint32_t got = 0;
                cpu(what == 7 ? 6 : 2, addr, 0xF, 0, &got);
                CHECK(got == flat[addr], "read sees earlier writes");
            } else {                         // I/O write
                uint32_t v = std::rand();
                cpu(3, addr, 0xF, v);
                flat[addr] = v;
            }
            for (int k = std::rand() % 6 == 0 ? std::rand() % 12 : 0; k > 0; k--)
                tick();
        }
    }
    drain();
    for (auto &kv : flat) CHECK(target_mem[kv.first] == kv.second, "target memory");
    CHECK(bursts > 500 && max_phases >= 4, "bursts happened");

    // Directed: what posting and bursting promise.
    hold_for = 0; no_hold = true;
    d->post_en = 1; d->burst_en = 1; d->mlt = 2;
    drain();
    int total = 0;
    for (int i = 0; i < 4; i++) total += cpu(7, 0x90000000 + 4 * i, 0xF, i);
    CHECK(total == 4, "four writes posted at once");
    CHECK(cpu(7, 0x90000010, 0xF, 4) > 1, "the fifth waits for room");
    drain();
    int before = mabort_events;
    expect.clear();
    cpu(7, NOBODY, 0xF, 1);
    expect.clear();                          // nobody takes it
    for (int i = 0; i < 100; i++) tick();
    CHECK(mabort_events == before + 1, "posted master abort reported");
    cpu(7, ABORTS, 0xF, 1);
    for (int i = 0; i < 100; i++) tick();
    CHECK(tabort_events == 1, "posted target abort reported");
    int how = 0;
    cpu(6, NOBODY, 0xF, 0, nullptr, &how);
    CHECK(how == 1 && mabort_events == before + 1, "a read's abort goes to it");
    cpu(6, ABORTS, 0xF, 0, nullptr, &how);
    CHECK(how == 2 && tabort_events == 1, "and its target abort");
    cpu(7, 0x90000020, 0xF, 9);
    drain();
    // the shutdown cycle's message is not the processor's data: nothing of it
    // may be left for the next write
    int how1 = 0;
    cpu(1, NOBODY, 0x1, 0xDEAD0001, nullptr, &how1);
    expect.clear();                          // nobody takes it
    CHECK(how1 == 1, "special cycle ends in master abort");
    for (uint32_t v : {0x5A5A0001u, 0x5A5A0002u}) {
        cpu(7, 0x90000040, 0xF, v);
        drain();
        CHECK(target_mem[0x90000040] == v, "the write's own data");
    }

    d->final();
    std::printf("%s: %d checks, %d failures, %d bursts\n", fails ? "FAIL" : "PASS",
                checks, fails, bursts);
    d.reset();
    return fails != 0;
}
