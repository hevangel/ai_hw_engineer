// cdc_target against a PCI master model: every memory command and others, MEMCS#
// one or two clocks after FRAME# or never, late IRDY#, bursts that resume after
// a disconnect, byte enables, with posting on and off, and DRAM, decoder and
// snoop models answering after random waits.
#include "Vcdc_target.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <memory>
#include <set>
#include <vector>

static std::unique_ptr<Vcdc_target> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    if (fails < 20) std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } \
    } while (0)

static std::map<uint32_t, uint32_t> dram, flat;   // by dword address
static bool flip;
static std::set<uint32_t> stale;
static std::set<uint32_t> owed;   // taken from the master, not in DRAM                  // lines written, not snooped
static int dram_wait = -1, snoop_wait = -1, writes_done, snoops;

static uint32_t merge(uint32_t old, uint32_t v, unsigned be) {
    for (int i = 0; i < 4; i++)
        if (be >> i & 1) old = (old & ~(0xFFu << 8 * i)) | (v & 0xFFu << 8 * i);
    return old;
}

static void tick() {
    d->dram_done = 0; d->snoop_done = 0;
    d->dec_to_dram = (d->dec_addr >> 28) == 0;     // the decoder: below 256 MB
    d->dec_row = d->dec_addr >> 25;
    d->eval();
    if (d->dram_req) {
        if (dram_wait < 0) dram_wait = std::rand() % 6;
        if (dram_wait == 0) {
            uint32_t &v = dram[d->dram_addr];
            if (d->dram_we) {
                v = merge(v, d->dram_wdata, d->dram_be);
                stale.insert(d->dram_addr >> 2);
                owed.erase(d->dram_addr);
                writes_done++;
                CHECK(d->dram_row == (d->dram_addr >> 23), "row with its address");
            }
            d->dram_rdata = v;
            d->dram_done = 1;
            dram_wait = -1;
        } else {
            dram_wait--;
        }
    }
    if (d->snoop_req) {
        if (snoop_wait < 0) snoop_wait = std::rand() % 8;
        if (snoop_wait == 0) {
            d->snoop_done = 1; snoops++;
            CHECK(stale.erase(d->snoop_addr) == 1, "the line that was written");
            snoop_wait = -1;
        } else {
            snoop_wait--;
        }
    }
    d->eval();
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    // what the rest of the chip is told about the buffer
    if (!owed.empty()) CHECK(d->unwritten, "not yet in memory");
    if (!stale.empty()) CHECK(d->unsnooped, "not yet invalidated");
}

struct Dword { uint32_t data; unsigned be; };

// One transaction of up to v.size() dwords. memcs: the clock after the address
// phase in which MEMCS# is asserted (1 or 2), or 0 for never. Returns the number
// transferred, or -1 on master abort.
static int pci(unsigned cmd, uint32_t addr, std::vector<Dword> &v, int memcs,
               int irdy_late, bool own = false) {
    const bool write = cmd & 1, began_posting = d->post_en;
    d->own_cycle = own;
    d->frame_n_i = 0; d->irdy_n_i = 1; d->ad_i = addr; d->cbe_n_i = cmd;
    d->memcs_n = 1; d->eval();
    CHECK(!d->tgt_oe && !d->ad_oe, "quiet in the address phase");
    tick();
    bool irdy = false, claimed = false, stopping = false, frame = true;
    int n = 0, wait = irdy_late, idle = 0;
    bool offered = false;                      // TRDY# not yet taken
    for (int clk = 1; clk < 400; clk++) {
        if (!irdy && wait-- <= 0) irdy = true;
        if (irdy && frame && (stopping || n + 1 >= int(v.size()))) frame = false;
        d->frame_n_i = !frame; d->irdy_n_i = !irdy;
        const unsigned at = n < int(v.size()) ? n : 0;
        d->ad_i = write ? v[at].data : 0xDEADBEEF; d->cbe_n_i = ~v[at].be & 0xF;
        d->memcs_n = !(clk == memcs);
        d->eval();
        if (!d->devsel_n_o) {
            CHECK(d->tgt_oe, "DEVSEL# driven");
            CHECK(clk >= 3, "slow DEVSEL#");
            claimed = true;
        }
        if (!claimed && clk == 5) break;           // master abort
        const bool trdy = !d->trdy_n_o, stop = !d->stop_n_o;
        if (flip && clk > 2 && std::rand() % 8 == 0) d->post_en = !d->post_en;
        if (stop) CHECK(claimed, "STOP# with DEVSEL#");
        if (write) CHECK(!d->ad_oe, "AD released for a write");
        const bool done = irdy && (trdy || stop) && !frame;
        if (offered) CHECK(trdy, "TRDY# stays until the master takes it");
        offered = trdy && !irdy;
        if (irdy && trdy) {
            CHECK(!d->devsel_n_o, "TRDY# with DEVSEL#");
            const uint32_t w = (addr >> 2) + n;
            CHECK((w >> 2) == (addr >> 4), "a burst stays in its line");
            if (write) {
                flat[w] = merge(flat[w], v[n].data, v[n].be);
                if (dram[w] != flat[w]) owed.insert(w);
                if (!began_posting && v[n].be)
                    CHECK(dram[w] == flat[w] && stale.empty(),
                          "in memory and invalidated before TRDY#");
            } else {
                CHECK(d->ad_oe, "read data driven");
                v[n].data = d->ad_o;
                CHECK(d->ad_o == flat[w], "read back");
            }
            n++;
            idle = 0;
        }
        if (stop) stopping = true;
        tick();
        if (done) break;
        if (irdy && trdy && frame) {              // the next data phase
            irdy = false;
            wait = std::rand() % 4 == 0 ? std::rand() % 4 : 0;
        }
        CHECK(++idle < 200 || !claimed, "target makes progress");
    }
    d->frame_n_i = 1; d->irdy_n_i = 1; d->memcs_n = 1; d->own_cycle = 0;
    d->eval();
    if (claimed) {
        CHECK(d->devsel_n_o && d->trdy_n_o && d->stop_n_o && d->tgt_oe,
              "driven high");
        tick();
    }
    tick();
    CHECK(!d->tgt_oe && !d->ad_oe, "released");
    return claimed ? n : -1;
}

static void settle() {
    for (int i = 0; i < 100; i++) tick();
    CHECK(!d->unsnooped && !d->unwritten && stale.empty(), "buffer emptied");
    for (auto &kv : flat) CHECK(dram[kv.first] == kv.second, "memory contents");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = std::make_unique<Vcdc_target>();
    d->rst_n = 0; d->frame_n_i = 1; d->irdy_n_i = 1; d->memcs_n = 1; d->enable = 1;
    for (int i = 0; i < 2; i++) { d->clk = 1; d->eval(); d->clk = 0; d->eval(); }
    d->rst_n = 1;
    std::srand(82424);
    const unsigned mem_cmds[] = {0x6, 0x7, 0xC, 0xE, 0xF};
    int longest_w = 0, longest_r = 0;
    for (int i = 0; i < 6000; i++) {
        if (i % 500 == 0) { settle(); d->post_en = i / 500 & 1; }
        flip = i >= 5000;
        const unsigned cmd = mem_cmds[std::rand() % 5];
        uint32_t addr = 4 * (std::rand() % 32);
        std::vector<Dword> v(1 + std::rand() % 6);
        for (auto &x : v)
            x = {uint32_t(std::rand()) * 2654435761u,
                 std::rand() % 3 ? 0xFu : unsigned(std::rand() % 16)};
        // the master resumes after each disconnect
        for (size_t at = 0; at < v.size();) {
            std::vector<Dword> part(v.begin() + at, v.end());
            const int n = pci(cmd, addr + 4 * at, part, 1 + std::rand() % 2,
                              std::rand() % 4);
            CHECK(n >= 0, "claimed");
            if (n < 0) break;
            const int room = 4 - ((addr >> 2) + at & 3);
            CHECK(n <= room, "not past the line");
            if (cmd & 1) {
                if (!d->post_en && !flip) CHECK(n <= 1, "one dword without posting");
                longest_w = n > longest_w ? n : longest_w;
            } else {
                longest_r = n > longest_r ? n : longest_r;
            }
            at += n;
            if (std::rand() % 3 == 0) for (int k = std::rand() % 8; k > 0; k--) tick();
        }
    }
    settle();
    flip = false;
    CHECK(longest_w == 4 && longest_r == 4, "whole lines were burst");

    std::vector<Dword> v{{1, 0xF}};
    const int w = writes_done;
    CHECK(pci(0x7, 0x100, v, 0, 0) < 0, "no MEMCS#: not ours");
    CHECK(pci(0x7, 0x40000000, v, 1, 0) < 0, "not DRAM: not ours");
    for (unsigned cmd : {0x0u, 0x1u, 0x2u, 0x3u, 0xAu, 0xBu})
        CHECK(pci(cmd, 0x100, v, 1, 0) < 0, "not a memory command");
    CHECK(pci(0x7, 0x100, v, 1, 0, true) < 0, "our own cycle");
    d->enable = 0;
    CHECK(pci(0x7, 0x100, v, 1, 0) < 0, "PCICMD bit 1 off");
    d->enable = 1; d->post_en = 1;
    for (int i = 0; i < 40; i++) tick();
    CHECK(writes_done == w, "memory untouched");
    // a burst with another address order is disconnected after one dword
    std::vector<Dword> two{{5, 0xF}, {6, 0xF}};
    CHECK(pci(0x7, 0x202, two, 1, 0) == 1, "not linear");
    // no byte enabled: nothing to write, nothing to invalidate
    for (int i = 0; i < 60; i++) tick();
    const int s = snoops, w2 = writes_done;
    std::vector<Dword> none{{7, 0}};
    CHECK(pci(0x7, 0x300, none, 1, 0) == 1, "taken");
    for (int i = 0; i < 40; i++) tick();
    CHECK(snoops == s && writes_done == w2, "no invalidation");
    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails != 0;
}
