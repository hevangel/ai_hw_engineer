// PCI-level checks of intel_82378ib: a PCI master, an expansion bus responder
// and the device inputs. Expected behaviour is from Intel's 82420 PCIset
// bridges data book (March 1993), sections noted.
#include <cstdint>
#include <cstdio>
#include <map>
#include <memory>
#include <vector>
#include "Vintel_82378ib.h"
#include "verilated.h"

static int checks = 0, failures = 0;
#define CHECK(c, ...)                                                        \
    do { checks++;                                                           \
         if (!(c)) { failures++; std::printf("FAIL %s:%d ", __func__, __LINE__);\
                     std::printf(__VA_ARGS__); std::printf("\n"); } } while (0)

static std::unique_ptr<Vintel_82378ib> d;

struct Cycle { bool we, mem, bios; uint32_t addr; uint8_t data; unsigned cs; };
static std::vector<Cycle> isa;               // expansion bus cycles seen
static std::map<uint32_t, uint8_t> isa_io, isa_memory;
static int isa_wait, pit_div, rst_low_clocks, rst_pulses;
static bool prev_rst = true;

static unsigned chip_selects() {
    return d->cs_rtc | d->cs_kbc << 1 | d->cs_ide << 2 | d->cs_fdc << 3
         | d->cs_com_a << 4 | d->cs_com_b << 5 | d->cs_lpt << 6
         | d->cs_port92 << 7;
}
// One PCICLK; inputs were set by the caller.
static void tick() {
    d->pit_clk = (pit_div++ >> 2) & 1;
    d->isa_ack = 0;
    d->clk = 0; d->eval();
    if (d->isa_req && ++isa_wait >= 3) {
        const uint32_t a = d->isa_addr;
        auto &m = d->isa_mem ? isa_memory : isa_io;
        const uint8_t data = d->isa_we ? d->isa_wdata
                                       : (m.count(a) ? m[a] : 0xff);
        if (d->isa_we) m[a] = data;
        d->isa_rdata = data; d->isa_ack = 1; d->eval();
        isa.push_back({bool(d->isa_we), bool(d->isa_mem), bool(d->isa_bios), a,
                       data, chip_selects()});
        isa_wait = 0;
    }
    d->clk = 1; d->eval();
    if (!d->alt_rst_n) rst_low_clocks++;
    if (prev_rst && !d->alt_rst_n) rst_pulses++;
    prev_rst = d->alt_rst_n;
}
static void run(int n) { while (n--) tick(); }

static void reset() {
    d = std::make_unique<Vintel_82378ib>();
    isa.clear(); isa_io.clear(); isa_memory.clear(); isa_wait = 0;
    d->frame_n_i = d->irdy_n_i = d->devsel_n_i = 1;
    d->serr_n = d->iochk_n = 1;
    d->req0_n = d->req1_n = d->cpureq_n = 1;
    d->irq8_n = 1; d->ferr_irq13 = 1; d->irq = 0; d->dreq = 0;
    d->dma_hlda = 0; d->dma_ready = 1; d->idsel = 0;
    d->rst_n = 0; run(4); d->rst_n = 1; run(2);
    rst_low_clocks = rst_pulses = 0;
}

// ---- PCI master --------------------------------------------------------
enum Result { OK, MASTER_ABORT, TARGET_ABORT };
struct Pci { Result result; uint32_t data; int devsel; };   // clocks to DEVSEL#

static Pci pci(int cmd, uint32_t addr, uint32_t wdata = 0, int be = 0xf,
               bool idsel = false) {
    Pci r{MASTER_ABORT, 0xffffffffu, 0};
    d->frame_n_i = 0; d->ad_i = addr; d->cbe_n_i = cmd; d->idsel = idsel;
    tick();
    d->frame_n_i = 1; d->irdy_n_i = 0; d->idsel = 0;
    d->cbe_n_i = ~be & 0xf; d->ad_i = wdata;
    for (int clock = 1; clock < 400; clock++) {
        d->clk = 0; d->eval();
        if (!d->devsel_n_o && !r.devsel) r.devsel = clock;
        if (r.devsel && d->devsel_n_o && !d->stop_n_o) {
            r.result = TARGET_ABORT; tick(); break;
        }
        if (!d->trdy_n_o) {
            r.result = OK; r.data = d->ad_o; tick(); break;
        }
        if (!r.devsel && clock > 6) break;
        tick();
    }
    d->irdy_n_i = 1; d->cbe_n_i = 0xf;
    run(3);
    return r;
}
// naturally aligned I/O access of n bytes
static Pci iowr(int a, uint32_t v, int n = 1) {
    return pci(3, a, v << 8 * (a & 3), ((1 << n) - 1) << (a & 3));
}
static uint32_t iord(int a, int n = 1) {
    const Pci r = pci(2, a, 0, ((1 << n) - 1) << (a & 3));
    return (r.data >> 8 * (a & 3)) & (uint32_t)((1ull << 8 * n) - 1);
}
static void cfgwr(int off, uint32_t v, int n = 1) {
    pci(0xb, off & ~3, v << 8 * (off & 3), ((1 << n) - 1) << (off & 3), true);
}
static uint32_t cfgrd(int off, int n = 1) {
    const Pci r = pci(0xa, off & ~3, 0, 0xf, true);
    return (r.data >> 8 * (off & 3)) & (uint32_t)((1ull << 8 * n) - 1);
}
static int inta() {
    const Pci r = pci(0, 0, 0, 1);
    return r.result == OK ? int(r.data & 0xff) : -1;
}

// ---- tests -------------------------------------------------------------
static void test_config() {                                   // 5.1.2.5
    reset();
    CHECK(pci(0xa, 0, 0, 0xf, true).data == 0x04848086u, "IDs");
    CHECK(pci(0xa, 0, 0, 0xf, false).result == MASTER_ABORT, "no IDSEL");
    CHECK(pci(0xa, 1, 0, 0xf, true).result == MASTER_ABORT, "type 1");
    cfgwr(0x4f, 0x12);
    CHECK(cfgrd(0x4f) == 0x12 && isa.empty(), "write, not forwarded");
}

static void test_decode_timing() {                            // 4.1.6, 5.1.2.2
    reset();
    CHECK(pci(2, 0x21, 0, 2).devsel == 2, "internal register: medium");
    const int sdsp[3] = {0, 1, 2}, when[3] = {4, 3, 2};       // slow, typ, fast
    for (int i = 0; i < 3; i++) {
        cfgwr(0x40, 0x20 | sdsp[i] << 3);
        const Pci r = pci(2, 0x300, 0, 1);
        CHECK(r.result == OK && r.devsel == when[i], "sdsp %d at %d", i, r.devsel);
    }
    // another target answering first stops the subtractive decode
    cfgwr(0x40, 0x20);
    isa.clear();
    d->devsel_n_i = 0;
    CHECK(pci(2, 0x300, 0, 1).result == MASTER_ABORT && isa.empty(), "claimed");
    d->devsel_n_i = 1;
    CHECK(pci(2, 0x10000, 0, 1).result == MASTER_ABORT, "I/O above 64 KB");
    CHECK(pci(1, 0x300).result == MASTER_ABORT, "special cycle ignored");
}

static void test_byte_rules() {                               // 5.1.2.1, .3
    reset();
    CHECK(iowr(0x20, 0x1111, 2).result == TARGET_ABORT, "two bytes to the PIC");
    CHECK(cfgrd(0x06, 2) == 0x0a00, "status %04x", cfgrd(0x06, 2));
    cfgwr(0x07, 0x08);
    CHECK(cfgrd(0x06, 2) == 0x0200, "cleared");
    CHECK(pci(3, 0x20, 0, 0).result == OK && isa.empty(), "no byte enables");
}

static void test_isa_forward() {
    reset();
    isa_io[0x300] = 0x11; isa_io[0x301] = 0x22; isa_io[0x302] = 0x33;
    isa_io[0x303] = 0x44;
    CHECK(iord(0x301) == 0x22, "byte");
    CHECK(iord(0x302, 2) == 0x4433, "word");
    isa.clear();
    CHECK(iord(0x300, 4) == 0x44332211u && isa.size() == 4
          && isa[0].addr == 0x300 && isa[3].addr == 0x303, "dword as bytes");
    isa.clear();
    iowr(0x302, 0xbeef, 2);
    CHECK(isa.size() == 2 && isa_io[0x302] == 0xef && isa_io[0x303] == 0xbe,
          "word write");
    // utility bus chip selects follow the lane address
    isa.clear();
    iord(0x71); iord(0x64); iord(0x3f8);
    CHECK(isa.size() == 3 && isa[0].cs == 1 && isa[1].cs == 2 && isa[2].cs == 0,
          "chip selects %x %x %x", isa[0].cs, isa[1].cs, isa[2].cs);
    cfgwr(0x4f, 0x40);                                        // port A = COM1
    isa.clear(); iord(0x3f8);
    CHECK(isa.size() == 1 && isa[0].cs == 0x30 - 0x20, "COM1");
}

static void test_memory() {                                   // 5.1.2.3, 4.1.19
    reset();
    for (int i = 0; i < 4; i++) isa_memory[0xfffff0 + i] = 0xa0 + i;
    Pci r = pci(6, 0xfffffff0u);
    CHECK(r.result == OK && r.data == 0xa3a2a1a0u && r.devsel == 2,
          "boot vector %08x at %d", r.data, r.devsel);
    CHECK(isa.size() == 4 && isa[0].mem && isa[0].bios, "BIOS cycle");
    isa.clear();
    r = pci(6, 0x000a0000, 0, 1);
    CHECK(r.result == OK && r.devsel == 4 && !isa[0].bios, "below 16 MB");
    CHECK(pci(6, 0x01000000).result == MASTER_ABORT, "16 MB and up");
    isa.clear();
    pci(7, 0x000c8000, 0x55aa0000, 0xc);
    CHECK(isa.size() == 2 && isa[0].addr == 0xc8002 && isa[1].data == 0x55,
          "write lanes");
    // MEMCS# (4.1.8): asserted during the cycle for main memory
    cfgwr(0x44, 0x10);
    auto memcs_seen = [](uint32_t a) {
        bool seen = false;
        d->frame_n_i = 0; d->ad_i = a; d->cbe_n_i = 6; tick();
        d->frame_n_i = 1; d->irdy_n_i = 0; d->cbe_n_i = 0;
        d->devsel_n_i = 0;                  // the host bridge claims it
        for (int i = 0; i < 4; i++) { tick(); seen |= !d->memcs_n; }
        d->irdy_n_i = 1; d->devsel_n_i = 1; run(3);
        return seen;
    };
    CHECK(memcs_seen(0x1000) && !memcs_seen(0xa0000) && memcs_seen(0x100000)
          && !memcs_seen(0x200000), "MEMCS#");
}

static void test_page_registers() {                           // 4.2.6-4.2.8
    reset();
    const int named[] = {0x81, 0x82, 0x83, 0x87, 0x89, 0x8a, 0x8b, 0x8f};
    for (int a : named) {
        iowr(a, a ^ 0x5a);
        CHECK(iord(a) == uint32_t(a ^ 0x5a), "page %02x", a);
    }
    CHECK(isa.empty(), "named page registers stay inside");
    iowr(0x80, 0xc3);
    CHECK(isa.size() == 1 && isa_io[0x80] == 0xc3, "POST code reaches ISA");
    isa.clear();
    CHECK(iord(0x80) == 0xc3 && isa.empty(), "read back from the SIO");
    iowr(0x91, 0x42);
    CHECK(iord(0x81) == 0x42, "9xh aliases 8xh");
    const struct { int low, high, addr_port; } ch[] = {
        {0x87, 0x487, 0x00}, {0x83, 0x483, 0x02}, {0x81, 0x481, 0x04},
        {0x82, 0x482, 0x06}, {0x8b, 0x48b, 0xc4}, {0x89, 0x489, 0xc8},
        {0x8a, 0x48a, 0xcc}};
    for (const auto &c : ch) {
        iowr(c.high, 0x77);
        CHECK(iord(c.high) == 0x77, "high %x", c.high);
        iowr(c.low, 1);
        CHECK(iord(c.high) == 0, "low page write clears %x", c.high);
        iowr(c.high, 0x77);
        iowr(c.addr_port, 0x10);
        CHECK(iord(c.high) == 0, "address write clears %x", c.high);
        iowr(c.high, 0x77);
        iowr(c.addr_port < 0x10 ? 0x0d : 0xda, 0);
        CHECK(iord(c.high) == 0, "master clear %x", c.high);
    }
}

// Runs one byte or word of a DMA channel and returns the address driven.
static uint32_t dma_one(int ch) {
    d->dreq = 1 << ch;
    uint32_t a = 0;
    for (int i = 0; i < 100; i++) {
        d->dma_hlda = d->dma_hrq;
        d->clk = 0; d->eval();
        if (d->dma_done) { a = d->dma_addr; d->dreq = 0; }
        tick();
    }
    d->dma_hlda = 0; run(5);
    return a;
}
static void test_dma() {                                      // 4.2, 5.6
    reset();
    iowr(0x0d, 0); iowr(0xda, 0);
    iowr(0xd6, 0xc0); iowr(0xd4, 0x00);               // channel 4 cascade
    iowr(0x0c, 0);
    iowr(0x04, 0x34); iowr(0x04, 0x12); iowr(0x05, 0x01); iowr(0x05, 0x00);
    iowr(0x81, 0xab); iowr(0x481, 0x7e);
    iowr(0x0b, 0x46); iowr(0x0a, 0x02);               // channel 2, write memory
    uint32_t a = dma_one(2);
    CHECK(a == 0x7eab1234u, "channel 2 %08x", a);
    CHECK((iord(0x08) & 0x04) == 0, "not yet terminal");
    a = dma_one(2);
    CHECK(a == 0x7eab1235u && (iord(0x08) & 0x04), "terminal count %08x", a);
    iowr(0xd8, 0);
    iowr(0xc4, 0x34); iowr(0xc4, 0x12); iowr(0xc6, 0x00); iowr(0xc6, 0x00);
    iowr(0x8b, 0xab);
    iowr(0xd6, 0x45); iowr(0xd4, 0x01);               // channel 5
    a = dma_one(5);
    CHECK(a == 0x00aa2468u && d->dma_word == 1, "channel 5 %08x", a);
    d->dreq = 1; iowr(0x0a, 0x00); run(10);
    CHECK(d->dma_hrq && !d->siognt_n, "SIO wins the PCI arbiter for DMA");
}

static void pic_init() {
    const uint8_t seq[][2] = {
        {0x20, 0x11}, {0x21, 0x08}, {0x21, 0x04}, {0x21, 0x01},
        {0xa0, 0x11}, {0xa1, 0x70}, {0xa1, 0x02}, {0xa1, 0x01},
        {0x21, 0x00}, {0xa1, 0x00}};
    for (auto &s : seq) iowr(s[0], s[1]);
}
static void eoi() { iowr(0xa0, 0x20); iowr(0x20, 0x20); }
static int take(int line) {                 // raise an edge, acknowledge it
    d->irq = 1 << line; run(6);
    const int v = d->intr ? inta() : -1;
    d->irq = 0; run(2); eoi(); run(2);
    return v;
}
static void test_interrupts() {                               // 5.8
    reset();
    pic_init();
    for (int l : {1, 3, 4, 5, 6, 7}) CHECK(take(l) == 0x08 + l, "IRQ%d", l);
    for (int l : {9, 10, 11, 12, 14, 15})
        CHECK(take(l) == 0x70 + l - 8, "IRQ%d", l);
    d->irq8_n = 0; run(6);
    CHECK(d->intr && inta() == 0x70, "IRQ8# is active low");
    d->irq8_n = 1; run(2); eoi();
    cfgwr(0x40, 0x00);
    d->irq = 2; run(6);
    CHECK(pci(0, 0, 0, 1).result == MASTER_ABORT && d->intr,
          "acknowledge disabled by 40h bit 5");
}

static void test_coprocessor_and_mouse() {                    // 4.5.5, 4.5.6
    reset();
    pic_init();
    d->ferr_irq13 = 0; run(2); d->ferr_irq13 = 1;     // as IRQ13: active high
    d->ferr_irq13 = 0; run(6);
    CHECK(!d->intr, "plain IRQ13 is idle low");
    d->ferr_irq13 = 1; run(6);
    CHECK(d->intr && inta() == 0x75, "plain IRQ13");
    eoi();
    cfgwr(0x4d, 0x60);                                // FERR# mode
    run(6);
    CHECK(!d->intr, "FERR# negated");
    d->ferr_irq13 = 0; run(6);
    CHECK(d->intr && inta() == 0x75 && d->ignne_n, "FERR# raises IRQ13");
    eoi();
    isa.clear();
    iowr(0xf0, 0);
    CHECK(!d->ignne_n && isa.size() == 1, "F0h asserts IGNNE# and reaches ISA");
    d->ferr_irq13 = 1; run(3);
    CHECK(d->ignne_n, "IGNNE# follows FERR#");
    iowr(0xf0, 0);
    CHECK(d->ignne_n, "no IGNNE# without FERR#");

    cfgwr(0x4d, 0x50);                                // IRQ12/M
    d->irq = 1 << 12; run(3); d->irq = 0; run(6);
    CHECK(d->intr && inta() == 0x74, "latched mouse interrupt");
    eoi();
    isa.clear();
    iord(0x60);
    CHECK(isa.size() == 1, "60h is read on ISA");
    d->irq = 1 << 12; run(6);
    CHECK(d->intr && inta() == 0x74, "next edge after the release");
}

static void test_timer_and_port61() {                         // 4.5.1, 5.7
    reset();
    pic_init();
    CHECK((iord(0x61) & 0xdf) == 0, "reset value");
    iowr(0x43, 0x34); iowr(0x40, 40); iowr(0x40, 0);          // counter 0
    run(800);
    CHECK(d->intr && inta() == 0x08, "IRQ0 from counter 0");
    iowr(0x43, 0x54); iowr(0x41, 10);                         // refresh
    const int t = iord(0x61) & 0x10;
    int changes = 0;
    for (int i = 0, last = t; i < 40; i++) {
        const int now = iord(0x61) & 0x10;
        changes += now != last; last = now;
    }
    CHECK(changes > 3, "refresh toggle %d", changes);
    iowr(0x43, 0xb6); iowr(0x42, 20); iowr(0x42, 0);          // counter 2
    auto spkr_edges = [] {
        int n = 0, last = d->spkr;
        for (int i = 0; i < 1000; i++) { tick(); n += d->spkr != last; last = d->spkr; }
        return n;
    };
    CHECK(spkr_edges() == 0, "gate closed");
    iowr(0x61, 0x01);
    CHECK(spkr_edges() == 0, "data disabled");
    iowr(0x61, 0x03);
    CHECK(spkr_edges() > 5, "speaker");
    CHECK((iord(0x61) & 0x0f) == 3, "bits 3-0 read back");
}

static void test_port92() {                                   // 4.5.3
    reset();
    isa_io[0x92] = 0x5a;
    CHECK(iord(0x92) == 0x24, "default %02x", iord(0x92));
    iowr(0x92, 0x02);
    CHECK(d->alt_a20 && d->alt_rst_n && iord(0x92) == 0x26, "A20");
    isa.clear(); rst_low_clocks = rst_pulses = 0;
    iowr(0x92, 0x03); run(40);
    CHECK(rst_pulses == 1 && rst_low_clocks == 16 && !isa.empty(),
          "ALT_RST# %d x %d", rst_pulses, rst_low_clocks);
    iowr(0x92, 0x03); run(40);
    CHECK(rst_pulses == 1, "needs a zero first");
    cfgwr(0x4f, 0x0f);
    CHECK(iord(0x92) == 0x03, "disabled: the ISA device answers");
}

static void test_nmi() {                                      // 4.5.1, 4.5.2
    reset();
    d->serr_n = 0; run(2); d->serr_n = 1; run(2);
    CHECK(!d->nmi && (iord(0x61) & 0x80), "masked at reset");
    isa.clear();
    iowr(0x70, 0x0f);
    CHECK(d->nmi && isa.size() == 1 && isa[0].cs == 1, "70h bit 7 = 0");
    iowr(0x70, 0x8f);
    CHECK(!d->nmi, "masked again");
    iowr(0x70, 0x0f);
    iowr(0x61, 0x04);
    CHECK(!d->nmi && !(iord(0x61) & 0x80), "SERR# cleared by bit 2");
    d->serr_n = 0; run(2); d->serr_n = 1;
    CHECK(!d->nmi, "held off");
    d->iochk_n = 0; run(2); d->iochk_n = 1; run(2);
    CHECK(d->nmi && (iord(0x61) & 0x40), "IOCHK#");
    iowr(0x61, 0x08);
    CHECK(!d->nmi && !(iord(0x61) & 0x40), "cleared by bit 3");
}

static void test_bios_timer() {                               // 4.3.4, 5.7.2
    reset();
    isa_io[0x78] = 0x99;
    CHECK(iord(0x78) == 0x99, "disabled: the address is on ISA");
    cfgwr(0x80, 0x0079, 2);
    isa.clear();
    iowr(0x78, 0x1234, 2);
    const uint32_t first = iord(0x78, 2);
    CHECK(first <= 0x1234 && first >= 0x1232, "count %x", first);
    run(3200);
    const uint32_t later = iord(0x78, 2);
    CHECK(first - later >= 99 && first - later <= 102, "1 per 32 clocks: %u",
          first - later);
    CHECK(pci(2, 0x78).result == OK && iord(0x7a, 2) == 0 && isa.empty(),
          "dword access, never on ISA");
    CHECK(cfgrd(0x06, 2) == 0x0200, "no abort");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    test_config();
    test_decode_timing();
    test_byte_rules();
    test_isa_forward();
    test_memory();
    test_page_registers();
    test_dma();
    test_interrupts();
    test_coprocessor_and_mouse();
    test_timer_and_port61();
    test_port92();
    test_nmi();
    test_bios_timer();
    std::printf("%s: %d checks, %d failures\n", failures ? "FAIL" : "PASS",
                checks, failures);
    d.reset();                             // before Verilator's context goes
    return failures != 0;
}
