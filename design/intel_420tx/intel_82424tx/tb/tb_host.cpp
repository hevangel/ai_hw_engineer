// Bus-level testbench of cdc_bridge: an Intel486 bus master (data sheet 9.2
// and 10.2: ADS#, BRDY#, KEN#, BLAST#, burst order) against DRAM and PCI
// models with random waits.
#include "Vcdc_bridge.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <map>
#include <memory>
#include <vector>

static std::unique_ptr<Vcdc_bridge> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } } while (0)

struct Req { bool pci; uint32_t cmd, ad, be, wdata, row; };
static std::vector<Req> log_;             // every downstream request
static std::map<uint32_t, uint32_t> dram; // by dword address
static uint32_t pci_read_value = 0x11223344;
static bool pci_mabort, pci_tabort;
static int wait_;                          // clocks left for the open request
static bool open_;
static Req held;
static int inits;

static int flush_left = -1, flushes;
static int snoop_at = -1;
static std::function<void()> snoop_hook;
static void tick() {
    if (snoop_at == 0) d->snoop_req = 1;
    if (snoop_at >= 0) snoop_at--;
    if (snoop_hook) { d->eval(); snoop_hook(); }
    d->eval();
    // the flush walk takes a while
    if (d->flush_req && flush_left < 0) flush_left = std::rand() % 20;
    d->flush_done = d->flush_req && flush_left == 0;
    if (flush_left > 0) flush_left--;
    if (d->flush_done) { flush_left = -1; flushes++; }
    d->dram_done = 0; d->pci_done = 0; d->pci_mabort = 0; d->pci_tabort = 0;
    d->eval();
    CHECK(!(d->dram_req && d->pci_req), "one downstream port at a time");
    if (d->dram_req || d->pci_req) {
        Req r{bool(d->pci_req),
              d->pci_req ? uint32_t(d->pci_cmd) : uint32_t(d->dram_we),
              d->pci_req ? uint32_t(d->pci_ad) : uint32_t(d->dram_addr) << 2,
              d->pci_req ? uint32_t(d->pci_be) : uint32_t(d->dram_be),
              d->pci_req ? uint32_t(d->pci_wdata) : uint32_t(d->dram_wdata),
              d->pci_req ? 0u : uint32_t(d->dram_row)};
        if (!open_) { open_ = true; held = r; wait_ = std::rand() % 5; }
        CHECK(r.pci == held.pci && r.cmd == held.cmd && r.ad == held.ad
              && r.be == held.be && r.wdata == held.wdata, "request held");
        if (wait_ == 0) {
            if (r.pci) {
                d->pci_done = 1; d->pci_rdata = pci_read_value;
                d->pci_mabort = pci_mabort; d->pci_tabort = pci_tabort;
            } else {
                d->dram_done = 1; d->dram_rdata = dram[r.ad >> 2];
                if (r.cmd)
                    for (int i = 0; i < 4; i++)
                        if (r.be >> i & 1)
                            dram[r.ad >> 2] = (dram[r.ad >> 2] & ~(0xFFu << 8 * i))
                                              | (r.wdata & 0xFFu << 8 * i);
            }
            log_.push_back(r);
            open_ = false;
        } else {
            wait_--;
        }
    } else {
        CHECK(!open_, "request kept until done");
    }
    d->eval();
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    inits += d->init_req;
}

#include "bfm486.h"
static void outb(uint16_t p, uint8_t v) {
    cycle(IOWR, p & ~3u, 1u << (p & 3), uint32_t(v) << 8 * (p & 3));
}
static uint8_t inb(uint16_t p) {
    return cycle(IORD, p & ~3u, 1u << (p & 3)).data[0] >> 8 * (p & 3);
}
static void cw(uint8_t off, uint8_t v) { outb(0xC000 | off, v); }
static uint8_t cr(uint8_t off) { return inb(0xC000 | off); }
static void reset() {
    d->rst_n = 0; d->ads_n = 1; d->blast_n = 0; d->smiact_n = 1; d->snoop_req = 0;
    tick(); tick(); d->rst_n = 1; tick();
    log_.clear(); dram.clear(); pci_mabort = pci_tabort = false; inits = 0;
    open_ = false;
}

static void test_dram_and_line_fill() {
    reset();
    cycle(MEMWR, 0x1000, 0xF, 0xA1B2C3D4);
    cycle(MEMWR, 0x1000, 0x2, 0x0000EE00);
    CHECK(dram[0x400] == 0xA1B2EED4, "byte enables reach DRAM");
    for (int i = 1; i < 4; i++) dram[0x400 + i] = 0x1000u + i;
    log_.clear();
    Res r = cycle(MEMRD, 0x1000, 0x1);
    CHECK(!r.ken && r.data.size() == 1 && log_.size() == 1 && log_[0].be == 0x1,
          "L1 disabled: single transfer, the CPU's byte enables");
    cw(0x50, 0x04);                              // primary cache enable
    outb(0xCF8, 0x10); cw(0x50, 0x04);
    for (uint32_t first = 0x1000; first <= 0x100C; first += 4) {
        log_.clear();
        r = cycle(MEMRD, first, 0x1);
        CHECK(r.ken && r.data.size() == 4 && log_.size() == 4, "line fill");
        for (int n = 0; n < 4; n++) {
            uint32_t at = first ^ 4u * n;
            CHECK(log_[n].ad == at && log_[n].be == 0xF, "burst order, whole dword");
            CHECK(r.data[n] == dram[at >> 2], "fill data");
        }
    }
    r = cycle(MEMWR, 0x1000, 0xF, 1);
    CHECK(!r.ken && r.data.size() == 1, "writes are not cached");
}

static void test_memory_routing() {
    reset();
    outb(0xCF8, 0x10);
    log_.clear();
    cycle(MEMRD, 0x00A0000, 0x3);
    CHECK(log_.size() == 1 && log_[0].pci && log_[0].cmd == 0x6
          && log_[0].ad == 0xA0000 && log_[0].be == 0x3, "video memory read is PCI");
    CHECK(cycle(MEMRD, 0x00A0000, 0x3).data[0] == pci_read_value, "PCI read data");
    log_.clear();
    cycle(MEMWR, 0x4000000, 0xC, 0xABCD0000);    // above the top of DRAM
    CHECK(log_[0].pci && log_[0].cmd == 0x7 && log_[0].wdata == 0xABCD0000
          && log_[0].be == 0xC, "memory write to PCI");
    cw(0x64, 0x08); cw(0x60, 0x04);             // rows end at 4 and 8 MB
    cw(0x61, 0x08); cw(0x62, 0x08); cw(0x63, 0x08);
    log_.clear();
    cycle(MEMRD, 0x0500000, 0xF);
    CHECK(!log_[0].pci && log_[0].row == 1, "row number goes with the request");
    // F0000h: read DRAM, write PCI, then write protected and cacheable code.
    cw(0x59, 0x50); cw(0x50, 0x04);
    log_.clear();
    Res r = cycle(CODE, 0xF0000, 0xF);
    CHECK(r.ken && log_.size() == 4 && !log_[0].pci, "shadow code fills the cache");
    log_.clear();
    CHECK(!cycle(MEMRD, 0xF0000, 0xF).ken, "shadow data is not cached");
    cycle(MEMWR, 0xF0000, 0xF, 5);
    CHECK(log_[1].pci, "shadow write goes to PCI");
    // SMRAM: closed, only SMM reaches DRAM.
    cw(0x57, 0x08);
    log_.clear();
    cycle(MEMRD, 0xA0000, 0xF);
    cycle(MEMRD, 0xA0000, 0xF, 0, true);
    CHECK(log_[0].pci && !log_[1].pci, "SMIACT# opens SMRAM");
}

static void test_io() {
    reset();
    log_.clear();
    pci_read_value = 0x55667788;
    CHECK(inb(0x61) == 0x77 && log_.back().cmd == 0x2 && log_.back().ad == 0x61
          && log_.back().be == 0x2, "I/O read goes to PCI");
    outb(0x21, 0xFB);
    CHECK(log_.back().cmd == 0x3 && log_.back().ad == 0x21
          && log_.back().wdata == 0xFB00, "I/O write goes to PCI");
    // A dword write to CF8h is a mechanism #1 probe: not the CSE register.
    log_.clear();
    cycle(IOWR, 0xCF8, 0xF, 0x80000000);
    CHECK(log_.size() == 1 && log_[0].cmd == 0x3 && log_[0].ad == 0xCF8, "forwarded");
    CHECK(inb(0xCF8) == 0, "CSE untouched");
    log_.clear();
    cycle(IOWR, 0xCF8, 0x1, 0x10);
    CHECK(inb(0xCF8) == 0x10 && log_.empty(), "byte write reaches CSE");
    // Own registers with a wide access, one byte at a time.
    CHECK(cycle(IORD, 0xC000, 0xF).data[0] == 0x04838086, "dword read of the ID");
    CHECK((cycle(IORD, 0xC004, 0xC).data[0] >> 16) == 0x0240, "status word");
    cycle(IOWR, 0xC060, 0xF, 0x10100804);
    CHECK(cycle(IORD, 0xC060, 0xF).data[0] == 0x10100804, "dword write of four rows");
    cycle(IOWR, 0xC060, 0x6, 0x00201800);
    CHECK(cycle(IORD, 0xC060, 0xF).data[0] == 0x10201804, "only enabled bytes");
    // Configuration cycles for other devices.
    log_.clear();
    cycle(IOWR, 0xC204, 0x3, 0x000F);
    CHECK(log_.size() == 1 && log_[0].cmd == 0xB && log_[0].ad == ((1u << 18) | 4)
          && log_[0].be == 0x3 && log_[0].wdata == 0x000F, "configuration write");
    CHECK(cycle(IORD, 0xC200, 0xF).data[0] == pci_read_value && log_.back().cmd == 0xA,
          "configuration read");
    CHECK(cr(0x07) == 0x02, "no abort seen");
    pci_mabort = true;
    CHECK(cycle(IORD, 0xC900, 0xF).data[0] == 0xFFFFFFFF, "no device reads ones");
    pci_mabort = false;
    CHECK(cr(0x07) == 0x22, "received master abort");
    pci_tabort = true;
    CHECK(cycle(MEMRD, 0x80000000, 0xF).data[0] == 0xFFFFFFFF, "target abort");
    pci_tabort = false;
    CHECK(cr(0x07) == 0x32, "received target abort");
    cw(0x07, 0x30);
    CHECK(cr(0x07) == 0x02, "cleared by writing ones");
}

static void test_inta_and_special() {
    reset();
    outb(0xCF8, 0x10);
    pci_read_value = 0x0000004F;
    log_.clear();
    cycle(INTA, 0x4, 0x1);                       // first: address 4
    CHECK(log_.empty(), "first acknowledge stays local");
    Res r = cycle(INTA, 0x0, 0x1);
    CHECK(log_.size() == 1 && log_[0].cmd == 0x0 && r.data[0] == 0x4F,
          "second returns the PCI vector");
    log_.clear();
    cycle(SPECIAL, 0x0, 0x4);                    // HALT, BE# 1011
    cycle(SPECIAL, 0x10, 0x4);                   // stop grant
    int flushed = flushes;
    cycle(SPECIAL, 0x0, 0x2);                    // flush, BE# 1101
    CHECK(flushes == flushed + 1, "flush passed to the cache, BRDY# after it");
    CHECK(log_.empty() && inits == 0 && cr(0x71) == 0, "answered locally");
    pci_mabort = true;                           // special cycles end this way
    cycle(SPECIAL, 0x0, 0x1);                    // shutdown, BE# 1110
    pci_mabort = false;
    CHECK(log_.size() == 1 && log_[0].cmd == 0x1 && log_[0].wdata == 0,
          "shutdown special cycle on PCI");
    CHECK(inits == 1, "and one INIT pulse");
    CHECK(cr(0x71) == 0x01 && cr(0x07) == 0x02, "recorded, no master abort");
    cw(0x71, 0x01);
    CHECK(cr(0x71) == 0, "cleared by writing one");
}

// Invalidations for a PCI master, asked for at any point of a processor cycle.
// The CPU floats its address from the clock after it sees AHOLD.
static void test_snoop() {
    reset();
    outb(0xCF8, 0x10); cw(0x50, 0x04);
    for (int i = 0; i < 4; i++) dram[0x400 + i] = 0x1000u + i;
    for (int start = 0; start < 40; start++) {
        for (Kind kind : {MEMRD, IORD}) {
            int strobes = 0;
            bool was_hold = false, floated = false;
            uint32_t driven = 0;
            snoop_at = start;
            snoop_hook = [&] {
                bool floating = d->ahold && was_hold;
                if (floating && !floated) { driven = d->a; d->a = 0x15555555; }
                if (!floating && floated) d->a = driven;
                CHECK(!d->a_oe || floating, "drives only a floated bus");
                floated = floating;
                d->eval();
                if (!d->eads_n) {
                    strobes++;
                    CHECK(was_hold && d->a_oe && d->a_o == 0xABCDE, "address with EADS#");
                    d->snoop_req = 0;
                }
                was_hold = d->ahold;
            };
            d->snoop_addr = 0xABCDE;
            log_.clear();
            Res r = cycle(kind, kind == MEMRD ? 0x1000 : 0x60, 0xF);
            while (snoop_at >= 0) tick();        // a request after the cycle
            for (int i = 0; i < 12; i++) tick();
            snoop_hook = nullptr;
            CHECK(strobes == 1 && !d->ahold, "snooped once");
            if (kind == MEMRD)
                for (int n = 0; n < 4; n++)
                    CHECK(r.data[n] == 0x1000u + n && log_[n].ad == 0x1000u + 4 * n,
                          "the fill is not disturbed");
            d->snoop_req = 0;
        }
    }
}

// A two-transfer read that is not cacheable (64 bits from PCI), with AHOLD
// reaching into the gap between the transfers.
static void test_snoop_between_transfers() {
    reset();
    pci_read_value = 0x55667788;
    for (int k = 0; k < 640; k++) {   // random waits: sweep often
        int start = k % 16;
        log_.clear();
        int ready = 0;
        uint32_t next = 0x40000000 >> 2;
        bool hold = false, was_hold = false;
        d->ads_n = 0; d->m_io_n = 1; d->d_c_n = 1; d->w_r_n = 0;
        d->a = next; d->be_n = 0; d->blast_n = 1; d->snoop_addr = 0x100;
        tick();
        d->ads_n = 1;
        for (int i = 0; i < 60; i++) {
            if (i == start) d->snoop_req = 1;
            d->eval();
            hold = d->ahold;
            d->a = hold && was_hold ? 0x15555555 : next;
            d->eval();
            was_hold = hold;
            if (!d->eads_n) d->snoop_req = 0;
            bool brdy = !d->brdy_n;
            tick();
            if (brdy) {
                if (++ready == 2) break;
                next = 0x40000004 >> 2;
                d->blast_n = 0;
            }
        }
        d->a = next;
        for (int i = 0; i < 8; i++) { if (!d->eads_n) d->snoop_req = 0; tick(); }
        d->snoop_req = 0;
        CHECK(ready == 2 && log_.size() == 2 && log_[0].ad == 0x40000000u
              && log_[1].ad == 0x40000004u, "both transfers at their addresses");
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = std::make_unique<Vcdc_bridge>();
    std::srand(486);
    test_dram_and_line_fill();
    test_memory_routing();
    test_io();
    test_inta_and_special();
    test_snoop();
    test_snoop_between_transfers();
    d->final();
    d.reset();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    return fails != 0;
}
