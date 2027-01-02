// PCI-level checks of intel_82378ib: a PCI master, an expansion bus responder
// and the device inputs. Expected behaviour is from Intel's 82420 PCIset
// bridges data book (March 1993), sections noted.
#include <cstdint>
#include <cstdio>
#include <map>
#include <memory>
#include <string>
#include <vector>
#include "Vintel_82378ib.h"
#include "verilated.h"

static int checks = 0, failures = 0;
#define CHECK(c, ...)                                                        \
    do { checks++;                                                           \
         if (!(c)) { failures++; std::printf("FAIL %s:%d ", __func__, __LINE__);\
                     std::printf(__VA_ARGS__); std::printf("\n"); } } while (0)

static std::unique_ptr<Vintel_82378ib> d;

// One finished ISA command. width is the command time in PCICLKs.
struct Cycle { bool we, mem, bios; uint32_t addr; uint16_t data; unsigned cs;
               int width; bool wide, aen; int at; };
static std::vector<Cycle> isa;
static std::map<uint32_t, uint8_t> isa_io, isa_memory, pci_mem;
static bool isa_floating = false;    // script mode: an empty ISA bus
static int now_clk, pit_div, rst_low_clocks, rst_pulses;
static bool prev_rst = true;
// ISA devices: 16-bit ranges, wait states, zero wait state
static uint32_t mem16_lo, mem16_hi, io16_lo, io16_hi;
static int chrdy_low;                 // PCICLKs IOCHRDY stays low per command
static bool zerows;
// DMA device on the channel being served
static std::vector<uint16_t> dev_out, dev_in;
static size_t dev_pos;
static int tc_seen, refresh_cycles, dma_dreq_channel = -1;
static unsigned ecs_seen;            // one bit per {ECSADDR, ECSEN#} seen
static int rtcale_clocks;
static bool swapped_width;   // the device is not the width its channel number says
static bool dev_wide() { return (dma_dreq_channel >= 4) != swapped_width; }
static int tc_bad, dma_cmd_bad, smem_bad, smemw_clocks, tc_pulses;
// PCI memory target
static int pci_wait, pci_retries, pci_reads, pci_writes;
static bool pci_busy_cycle, pci_absent, host_claims;
static uint32_t pci_cycle_addr;
static bool pci_cycle_write;

static unsigned chip_selects() {
    return d->cs_rtc | d->cs_kbc << 1 | d->cs_ide << 2 | d->cs_fdc << 3
         | d->cs_com_a << 4 | d->cs_com_b << 5 | d->cs_lpt << 6
         | d->cs_port92 << 7;
}
struct Strobe { bool active; int width; Cycle c; };
static Strobe strobes[4];             // MEMR#, MEMW#, IOR#, IOW#

static uint8_t get(std::map<uint32_t, uint8_t> &m, uint32_t a) {
    return m.count(a) ? m[a] : 0xff;
}
// Drive SD and the ready lines for the present bus state, then eval.
static void isa_bus() {
    const uint32_t a = d->sa;
    const bool m16 = a >= mem16_lo && a < mem16_hi;
    const bool i16 = a >= io16_lo && a < io16_hi;
    d->memcs16_n = !m16; d->iocs16_n = !i16;
    d->zerows_n = !zerows;
    bool commanding = !(d->memr_n && d->memw_n && d->ior_n && d->iow_n);
    int longest = 0;
    for (auto &st : strobes) if (st.active) longest = std::max(longest, st.width);
    d->iochrdy = !(commanding && longest < chrdy_low);
    const bool dma = d->aen && d->refresh_n;
    uint16_t dev = 0xffff;
    if (!d->ior_n) {
        if (dma) dev = dev_pos < dev_out.size() ? dev_out[dev_pos] : 0xffff;
        else if (i16) dev = get(isa_io, a & ~1u) | get(isa_io, a | 1) << 8;
        else dev = 0xff00 | get(isa_io, a);
        if (dma && !dev_wide()) dev |= 0xff00;
    }
    if (!d->memr_n && d->refresh_n) {
        if (m16) dev = get(isa_memory, a & ~1u) | get(isa_memory, a | 1) << 8;
        else dev = 0xff00 | get(isa_memory, a);
    }
    const uint16_t drive = (d->sd_oe & 1 ? 0x00ff : 0) | (d->sd_oe & 2 ? 0xff00 : 0);
    if (isa_floating) dev = 0xffff;
    d->sd_i = (d->sd_o & drive) | (dev & ~drive);
    d->eval();
    const uint16_t drive2 = (d->sd_oe & 1 ? 0x00ff : 0) | (d->sd_oe & 2 ? 0xff00 : 0);
    d->sd_i = (d->sd_o & drive2) | (dev & ~drive2);
    d->eval();
}
static void end_strobe(int k) {
    Cycle c = strobes[k].c;
    c.width = strobes[k].width;
    const bool dma = c.aen;
    const uint16_t v = c.data;
    if (dma && !c.mem) {                       // the DMA device
        if (c.we) dev_in.push_back(dev_wide() ? v : v & 0xff);
        else dev_pos++;
    } else if (c.we) {
        auto &m = c.mem ? isa_memory : isa_io;
        if (c.wide) {                          // lanes by SA0 and SBHE#
            if (!(c.addr & 1)) m[c.addr] = v;
            if (c.cs & 0x8000) m[c.addr | 1] = v >> 8;
        } else
            m[c.addr] = v;
    }
    c.cs &= 0x7fff;
    isa.push_back(c);
}
static void isa_sample() {
    const bool on[4] = {!d->memr_n && d->refresh_n, !d->memw_n, !d->ior_n,
                        !d->iow_n};
    for (int k = 0; k < 4; k++) {
        if (on[k]) {
            Strobe &st = strobes[k];
            const bool mem = k < 2, wr = k & 1;
            const bool wide = mem ? (d->sa >= mem16_lo && d->sa < mem16_hi)
                                  : (d->sa >= io16_lo && d->sa < io16_hi);
            if (!st.active) { st.active = true; st.width = 0; }
            st.width++;
            uint16_t data = d->sd_i;
            const bool high = !d->aen && (d->sa & 1);
            if (!(wide && !(d->sa & 1) && !d->sbhe_n) && !d->aen)
                data = (high && wide) ? data >> 8 : data & 0xff;
            st.c = {wr, mem, bool(d->bios_cs), d->sa, data,
                    chip_selects() | (d->sbhe_n ? 0u : 0x8000u), 0, wide,
                    bool(d->aen), now_clk};
        } else if (strobes[k].active) {
            strobes[k].active = false;
            end_strobe(k);
        }
    }
}
// PCI memory, medium decode, one wait state.
static void pci_memory() {
    d->devsel_n_i = !host_claims; d->trdy_n_i = 1; d->stop_n_i = 1;
    if (!d->master_oe) { pci_busy_cycle = false; return; }
    if (!d->frame_n_o) {
        pci_busy_cycle = true; pci_wait = 0;
        pci_cycle_addr = d->ad_o; pci_cycle_write = d->cbe_n_o == 7;
        return;
    }
    if (!pci_busy_cycle || d->irdy_n_o || pci_absent) return;
    if (++pci_wait < 2) return;
    d->devsel_n_i = 0;
    if (pci_retries > 0) {
        d->stop_n_i = 0;
        pci_retries--; pci_busy_cycle = false;
        return;
    }
    if (pci_wait < 3) return;
    d->trdy_n_i = 0;
    const int be = ~d->cbe_n_o & 0xf;
    uint32_t v = 0;
    for (int i = 0; i < 4; i++) {
        if (pci_cycle_write && (be >> i & 1)) pci_mem[pci_cycle_addr + i] = d->ad_o >> 8 * i;
        v |= uint32_t(get(pci_mem, pci_cycle_addr + i)) << 8 * i;
    }
    if (!pci_cycle_write) d->ad_i = v;
    (pci_cycle_write ? pci_writes : pci_reads)++;
    pci_busy_cycle = false;
}
// One PCICLK; inputs were set by the caller.
static void tick() {
    d->pit_clk = (pit_div++ >> 2) & 1;
    d->clk = 0; d->eval();
    pci_memory();
    isa_bus();
    isa_sample();
    if (d->tc) tc_seen++;
    static bool prev_tc = false;
    if (d->tc && !prev_tc) tc_pulses++;
    prev_tc = d->tc;
    const bool cmd = !(d->memr_n && d->memw_n && d->ior_n && d->iow_n);
    if (d->aen && d->refresh_n && cmd) {
        // the served channel's DACK#, BALE and AEN stand with the commands
        if (dma_dreq_channel >= 0
            && (d->dack_n != (0xff ^ 1 << dma_dreq_channel) || !d->bale))
            dma_cmd_bad++;
    }
    if (d->tc && (!cmd || !d->aen)) tc_bad++;
    const int ecs = d->ecs_addr << 1 | d->ecs_en_n;
    if (ecs != 0xf) ecs_seen |= 1u << ecs;
    if (ecs == 0) rtcale_clocks++;
    if (d->smemw_n != (d->memw_n || d->sa >= 0x100000)) smem_bad++;
    if (!d->smemw_n) smemw_clocks++;
    if (dma_dreq_channel >= 0) {
        if (d->tc) d->dreq = 0;
    }
    static bool prev_ref = true;
    if (prev_ref && !d->refresh_n) refresh_cycles++;
    prev_ref = d->refresh_n;
    d->clk = 1; d->eval();
    now_clk++;
    if (!d->alt_rst_n) rst_low_clocks++;
    if (prev_rst && !d->alt_rst_n) rst_pulses++;
    prev_rst = d->alt_rst_n;
}
static void run(int n) { while (n--) tick(); }

static void reset() {
    d = std::make_unique<Vintel_82378ib>();
    isa.clear(); isa_io.clear(); isa_memory.clear(); pci_mem.clear();
    mem16_lo = mem16_hi = io16_lo = io16_hi = 0; chrdy_low = 0; zerows = false;
    dev_out.clear(); dev_in.clear(); dev_pos = 0; tc_seen = refresh_cycles = 0;
    tc_bad = dma_cmd_bad = smem_bad = smemw_clocks = tc_pulses = 0;
    d->memack_n = 0; d->master_n = 1; d->sbhe_n_i = 1; d->memr_n_i = d->memw_n_i = 1;
    d->ior_n_i = d->iow_n_i = 1; d->sa_i = 0; d->eop_i = 0;
    dma_dreq_channel = -1; swapped_width = false; pci_retries = pci_reads = pci_writes = 0;
    pci_busy_cycle = pci_absent = host_claims = false;
    for (auto &s : strobes) s.active = false;
    d->frame_n_i = d->irdy_n_i = d->devsel_n_i = 1;
    d->lock_n_i = d->refresh_n_i = 1;
    d->trdy_n_i = d->stop_n_i = 1;
    d->serr_n = d->iochk_n = 1;
    d->req0_n = d->req1_n = d->cpureq_n = 1;
    d->irq8_n = 1; d->ferr_irq13 = 1; d->irq = 0; d->dreq = 0; d->idsel = 0;
    d->memcs16_n = d->iocs16_n = d->iochrdy = d->zerows_n = 1; d->sd_i = 0xffff;
    d->rst_n = 0; run(4); d->rst_n = 1; run(2);
    rst_low_clocks = rst_pulses = 0;
}

// ---- PCI master --------------------------------------------------------
enum Result { OK, MASTER_ABORT, TARGET_ABORT, RETRY };
struct Pci { Result result; uint32_t data; int devsel; };   // clocks to DEVSEL#

static Pci pci(int cmd, uint32_t addr, uint32_t wdata = 0, int be = 0xf,
               bool idsel = false) {
    Pci r{MASTER_ABORT, 0xffffffffu, 0};
    // wait for the bus: the SIO may own it for DMA or a descriptor
    for (int i = 0; i < 200 && (d->master_oe || !d->siognt_n); i++) tick();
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
        if (!d->devsel_n_o && !d->stop_n_o) {
            r.result = RETRY; tick(); break;
        }
        if (!r.devsel && clock > 12) break;
        tick();
    }
    d->irdy_n_i = 1; d->cbe_n_i = 0xf;
    run(3);
    return r;
}
// naturally aligned I/O access of n bytes
// The target retries while DMA or a descriptor fetch has the chip.
static Pci io_retried(int cmd, int a, uint32_t v, int be) {
    Pci r = pci(cmd, a, v, be);
    for (int i = 0; i < 100 && r.result == RETRY; i++) r = pci(cmd, a, v, be);
    return r;
}
static Pci iowr(int a, uint32_t v, int n = 1) {
    return io_retried(3, a, v << 8 * (a & 3), ((1 << n) - 1) << (a & 3));
}
static uint32_t iord(int a, int n = 1) {
    const Pci r = io_retried(2, a, 0, ((1 << n) - 1) << (a & 3));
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
    host_claims = true;
    CHECK(pci(2, 0x300, 0, 1).result == MASTER_ABORT && isa.empty(), "claimed");
    host_claims = false;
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
        int seen = 0, first = -1;
        d->frame_n_i = 0; d->ad_i = a; d->cbe_n_i = 6; tick();
        d->frame_n_i = 1; d->irdy_n_i = 0; d->cbe_n_i = 0;
        host_claims = true;                 // the host bridge claims it
        for (int i = 0; i < 4; i++) {
            d->eval();
            if (!d->memcs_n) { seen++; if (first < 0) first = i; }
            tick();
        }
        d->irdy_n_i = 1; host_claims = false; run(3);
        // one clock, the first after the address phase (figure 5-49)
        CHECK(!seen || (seen == 1 && first == 0), "MEMCS# timing %d %d", seen, first);
        return seen != 0;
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

// Request a channel and run until its terminal count.
static void dma_run(int ch, int clocks = 4000) {
    dma_dreq_channel = ch; tc_seen = 0;
    d->dreq = 1 << ch;
    for (int i = 0; i < clocks && !tc_seen; i++) tick();
    d->dreq = 0; run(60);
}
static void dma_setup(int ch, uint32_t addr, int count, int mode) {
    const int page[8] = {0x87, 0x83, 0x81, 0x82, 0, 0x8b, 0x89, 0x8a};
    const int c = ch & 3;
    if (ch < 4) {
        iowr(0x0c, 0); iowr(c * 2, addr & 0xff); iowr(c * 2, addr >> 8 & 0xff);
        iowr(c * 2 + 1, (count - 1) & 0xff); iowr(c * 2 + 1, (count - 1) >> 8);
    } else {                                   // word address and count
        iowr(0xd8, 0); iowr(0xc0 + c * 4, addr >> 1 & 0xff);
        iowr(0xc0 + c * 4, addr >> 9 & 0xff);
        iowr(0xc2 + c * 4, (count - 1) & 0xff);
        iowr(0xc2 + c * 4, (count - 1) >> 8);
    }
    iowr(page[ch], addr >> 16 & 0xff);
    iowr(page[ch] + 0x400, addr >> 24);
    iowr(ch < 4 ? 0x0b : 0xd6, mode | c);
    iowr(ch < 4 ? 0x0a : 0xd4, c);
}
static void dma_init() {
    iowr(0x0d, 0); iowr(0xda, 0);
    iowr(0xd6, 0xc0); iowr(0xd4, 0x00);       // channel 4 cascade
}
enum { WRITE_MEM = 0x44, READ_MEM = 0x48 };   // single mode

static void test_mask_readback() {                            // 4.2.6
    reset();
    CHECK(iord(0x0f) == 0x0f && iord(0xde) == 0x0f, "masks read set after reset");
    iowr(0x0f, 0x05); iowr(0xde, 0x0a);
    CHECK(iord(0x0f) == 0x05 && iord(0xde) == 0x0a, "write all, read back");
    iowr(0x0a, 0x05); iowr(0xd4, 0x03);
    CHECK(iord(0x0f) == 0x07 && iord(0xde) == 0x02, "single mask bits read back");
    iowr(0x0e, 0); iowr(0xda, 0);
    CHECK(iord(0x0f) == 0x00 && iord(0xde) == 0x0f, "clear mask and master clear");
}

static void test_dma_to_pci() {                               // 5.4, 5.5
    reset(); dma_init();
    dev_out = {0x11, 0x22, 0x33, 0x44, 0x55};
    isa.clear();
    dma_setup(2, 0x012ffe, 5, WRITE_MEM);
    dma_run(2);
    for (int i = 0; i < 5; i++)
        CHECK(pci_mem[0x012ffe + i] == 0x11 * (i + 1), "byte %d: %02x", i,
              pci_mem[0x012ffe + i]);
    CHECK(pci_writes == 5 && pci_mem.size() == 5, "byte enables only");
    CHECK(tc_seen && (iord(0x08) & 0x04), "terminal count");
    CHECK(tc_pulses == 1 && !tc_bad && !dma_cmd_bad, "TC %d/%d, DACK# %d",
          tc_pulses, tc_bad, dma_cmd_bad);

    for (int i = 0; i < 4; i++) pci_mem[0x020001 + i] = 0xc0 + i;
    dev_in.clear();
    dma_setup(1, 0x020001, 4, READ_MEM);
    dma_run(1);
    CHECK((dev_in == std::vector<uint16_t>{0xc0, 0xc1, 0xc2, 0xc3}),
          "device got %zu", dev_in.size());

    // 16-bit channel, above 16 MB through the high page register
    reset(); dma_init();
    dev_out = {0xbeef, 0x1234};
    dma_setup(5, 0x12345678, 2, WRITE_MEM);
    dma_run(5);
    const uint32_t a = 0x12345678;
    CHECK(pci_mem[a] == 0xef && pci_mem[a + 1] == 0xbe && pci_mem[a + 2] == 0x34
          && pci_mem[a + 3] == 0x12 && pci_mem.size() == 4, "words");
}

static void test_dma_to_isa() {                               // Table 5-6
    // 0A0000h is not forwarded by the default ISA address decoder
    reset(); dma_init();
    dev_out = {0x5a, 0xa5};
    isa.clear();
    dma_setup(3, 0x0a0000, 2, WRITE_MEM);
    dma_run(3);
    CHECK(isa_memory[0xa0000] == 0x5a && isa_memory[0xa0001] == 0xa5
          && pci_writes == 0, "8-bit memory");
    CHECK(smemw_clocks > 0 && !smem_bad && !tc_bad && !dma_cmd_bad,
          "SMEMW# below 1 MB");
    // 16-bit memory with an 8-bit device: odd bytes are swapped
    mem16_lo = 0xa0000; mem16_hi = 0xb0000;
    dev_out = {0x01, 0x02, 0x03}; dev_pos = 0;
    dma_setup(3, 0x0a0100, 3, WRITE_MEM);
    dma_run(3);
    CHECK(isa_memory[0xa0100] == 1 && isa_memory[0xa0101] == 2
          && isa_memory[0xa0102] == 3, "%02x %02x %02x", isa_memory[0xa0100],
          isa_memory[0xa0101], isa_memory[0xa0102]);
    dev_in.clear();
    dma_setup(0, 0x0a0101, 2, READ_MEM);
    dma_run(0);
    CHECK((dev_in == std::vector<uint16_t>{2, 3}), "read with swap");
    // 8 SYSCLKs a transfer in demand mode (5.4.4.1)
    mem16_lo = mem16_hi = 0;
    dev_out.assign(8, 0x77); dev_pos = 0; isa.clear();
    dma_setup(3, 0x0a0200, 8, 0x04);
    dma_run(3);
    std::vector<int> starts;
    for (auto &c : isa) if (c.aen && !c.mem) starts.push_back(c.at - c.width);
    CHECK(starts.size() == 8, "cycles %zu", starts.size());
    if (starts.size() == 8)
        CHECK(starts[4] - starts[3] == 32, "period %d", starts[4] - starts[3]);
    // IOCHRDY stretches the cycle
    chrdy_low = 48; dev_pos = 0; isa.clear();
    dma_setup(3, 0x0a0300, 2, 0x04);
    dma_run(3);
    CHECK(!isa.empty() && isa[0].width >= 48, "wait states");
}

static void test_dma_bus_rules() {
    reset(); dma_init();
    // while DMA owns ISA, PCI cycles other than configuration are retried
    dev_out.assign(64, 0x99);
    dma_setup(2, 0x0a0000, 64, 0x84);          // block mode
    dma_dreq_channel = 2; d->dreq = 1 << 2;
    run(80);
    CHECK(pci(2, 0x300, 0, 1).result == RETRY, "ISA read retried");
    CHECK(pci(2, 0x21, 0, 2).result == RETRY, "register read retried");
    CHECK(cfgrd(0x00, 2) == 0x8086, "configuration still answers");
    CHECK(!d->siognt_n || d->gnt0_n, "no other grant conflict");
    d->dreq = 0; run(3000);
    CHECK(iord(0x300) == 0xff, "answers again");
    // a target retry and then a master abort on the DMA's PCI cycle
    reset(); dma_init();
    dev_out = {0x42};
    pci_retries = 2;
    dma_setup(2, 0x001000, 1, WRITE_MEM);
    dma_run(2);
    CHECK(pci_mem[0x1000] == 0x42 && pci_retries == 0, "retried until done");
    dev_out = {0x43}; dev_pos = 0; pci_absent = true;
    dma_setup(2, 0x002000, 1, WRITE_MEM);
    dma_run(2);
    CHECK(tc_seen && (cfgrd(0x06, 2) & 0x2000), "master abort status %04x",
          cfgrd(0x06, 2));
}

static void pic_init();
static void eoi();
// Compatibility-mode setup: the high page is never written.
static void dma_low(int ch, uint32_t addr, int count, int mode) {
    const int page[8] = {0x87, 0x83, 0x81, 0x82, 0, 0x8b, 0x89, 0x8a};
    dma_setup(ch, addr, count, mode);
    iowr(page[ch], addr >> 16 & 0xff);          // clears the high page again
}
static std::string pci_bytes(uint32_t a, int n) {
    std::string r;
    for (int i = 0; i < n; i++) r += char(get(pci_mem, a + i));
    return r;
}
static void feed(const std::string &bytes) {
    dev_out.clear(); dev_pos = 0;
    for (char c : bytes) dev_out.push_back(uint8_t(c));
}

static void test_extended_addressing() {                      // 5.4.6.1
    reset(); dma_init();
    feed("abcd");
    dma_setup(2, 0x0100fffe, 4, WRITE_MEM);                  // high page last
    dma_run(2);
    CHECK(pci_bytes(0x0100fffe, 4) == "abcd", "carry through 64 KB");
    CHECK(iord(0x81) == 0x01 && iord(0x481) == 0x01, "page registers moved");
    feed("efgh");
    dma_low(2, 0x0001fffe, 4, WRITE_MEM);
    dma_run(2);
    CHECK(pci_bytes(0x0001fffe, 2) == "ef" && pci_bytes(0x00010000, 2) == "gh"
          && get(pci_mem, 0x00020000) == 0xff, "compatibility mode wraps");
    feed("ij");                                    // decrement through 64 KB
    dma_setup(2, 0x01010000, 2, WRITE_MEM | 0x20);
    dma_run(2);
    CHECK(pci_mem[0x01010000] == 'i' && pci_mem[0x0100ffff] == 'j', "borrow");
    // 16-bit channel: 128 KB
    dev_out = {0x3231, 0x3433}; dev_pos = 0;
    dma_setup(5, 0x0101fffe, 2, WRITE_MEM);
    dma_run(5);
    CHECK(pci_bytes(0x0101fffe, 4) == "1234", "carry through 128 KB");
    // autoinitialise restores the pages
    feed("klmn");
    dma_setup(2, 0x0300ffff, 2, WRITE_MEM | 0x10);
    dma_run(2);
    CHECK(iord(0x81) == 0x00 && iord(0x481) == 0x03, "pages restored");
    dma_run(2);
    CHECK(pci_bytes(0x0300ffff, 2) == "mn", "second pass at the same address");
}

static void test_extended_modes() {                           // 4.2.3
    // PCICLKs from one IOR# to the next in a demand transfer
    auto period = [](int ext, uint32_t addr) {
        reset(); dma_init();
        iowr(0x40b, ext | 3);
        dev_out.assign(8, 0x5c);
        dma_setup(3, addr, 8, 0x04);
        isa.clear();
        dma_run(3);
        std::vector<int> starts;
        for (auto &c : isa)
            if (c.aen && !c.mem) starts.push_back(c.at - c.width);
        CHECK(starts.size() == 8 && get(pci_mem, addr + 7) == (addr < 0x100000 && addr >= 0xa0000 ? 0xff : 0x5c),
              "ext %02x: %zu cycles", ext, starts.size());
        return starts.size() == 8 ? starts[6] - starts[5] : -1;
    };
    const int compat = period(0x00, 0x20000), a = period(0x10, 0x20000),
              b = period(0x20, 0x20000), f = period(0x30, 0x20000);
    CHECK(a < compat && b < a && f < b, "periods %d %d %d %d", compat, a, b, f);
    CHECK(period(0x30, 0xa0000) == 32, "ISA memory keeps compatible timing");

    // an 8-bit device on channel 5, a 16-bit one on channel 2
    reset(); dma_init();
    iowr(0x4d6, 0x00 | 1);
    feed("pqr");
    dma_setup(1, 0, 1, WRITE_MEM);                     // any controller 1 use
    iowr(0xd8, 0); iowr(0xc4, 0x01); iowr(0xc4, 0x00);
    iowr(0xc6, 2); iowr(0xc6, 0); iowr(0x8b, 0x04);
    iowr(0xd6, WRITE_MEM | 1); iowr(0xd4, 1);
    dma_run(5);
    CHECK(pci_bytes(0x040001, 3) == "pqr", "byte transfers on channel 5");
    reset(); dma_init();
    iowr(0x40b, 0x04 | 2);
    dev_out = {0x7473}; dev_pos = 0;
    dma_setup(2, 0x0a, 1, WRITE_MEM);                  // address shifted
    iowr(0x0c, 0); iowr(0x04, 0x05); iowr(0x04, 0x00);
    iowr(0x81, 0x05);
    swapped_width = true;
    dma_run(2);
    // the low page's bit 0 is not used when the address is shifted
    CHECK(pci_bytes(0x04000a, 2) == "st", "word transfer on channel 2: %zu %x",
          pci_mem.size(), pci_mem.empty() ? 0 : pci_mem.begin()->first);

    // EOP as an input ends the transfer and is not driven
    reset(); dma_init();
    iowr(0x40b, 0x40 | 2);
    dev_out.assign(64, 0x66);
    dma_setup(2, 0x30000, 64, 0x04);                   // demand
    dma_dreq_channel = 2; d->dreq = 1 << 2;
    for (int i = 0; i < 2000 && pci_writes < 3; i++) tick();
    d->eop_i = 1;
    for (int i = 0; i < 400 && pci_writes < 8; i++) tick();
    d->eop_i = 0; d->dreq = 0; run(60);
    CHECK(pci_writes >= 3 && pci_writes <= 5 && (iord(0x0f) & 4) && !tc_seen,
          "EOP in: %d writes, mask %02x, tc %d", pci_writes, iord(0x0f), tc_seen);
}

// A descriptor table in PCI memory (5.4.10).
static void sg_table(uint32_t at, const std::vector<std::pair<uint32_t, uint32_t>> &e) {
    for (const auto &d_ : e) {
        for (int i = 0; i < 4; i++) {
            pci_mem[at + i] = d_.first >> 8 * i;
            pci_mem[at + 4 + i] = d_.second >> 8 * i;
        }
        at += 8;
    }
}
static const uint32_t EOL = 0x80000000u;
static void sg_start(int ch, uint32_t table, int mode, int command,
                     int base = 0x400) {
    iowr(base + 0x20 + 4 * ch, table, 4);
    iowr(ch < 4 ? 0x0b : 0xd6, mode | (ch & 3));
    iowr(base + 0x10 + ch, command);
    iowr(ch < 4 ? 0x0a : 0xd4, ch & 3);
}

static void test_scatter_gather() {                   // 4.2.15-4.2.18, 5.4.10
    reset(); dma_init(); pic_init();
    d->ferr_irq13 = 0; run(2); eoi();                  // IRQ13 input idle
    sg_table(0x3000, {{0x020000, 2}, {0x03000100, 0}, {0x00040000, EOL | 3}});
    feed("ABCDEFGH");
    sg_start(2, 0x3000, WRITE_MEM, 0x01);
    CHECK((iord(0x41a) & 0x05) == 0x05, "active, buffer loaded %02x", iord(0x41a));
    dma_run(2, 8000);
    CHECK(pci_bytes(0x020000, 3) == "ABC" && pci_bytes(0x03000100, 1) == "D"
          && pci_bytes(0x040000, 4) == "EFGH", "three buffers");
    CHECK(tc_pulses == 1 && !tc_bad, "one TC, at the end of the list: %d",
          tc_pulses);
    CHECK(iord(0x41a) == 0x80, "status %02x", iord(0x41a));
    CHECK((iord(0x0f) & 4) && iord(0x428, 4) == 0x3018 && iord(0x40a) == 0,
          "masked, pointer %x", iord(0x428, 4));

    // IRQ13 instead of EOP, for a memory-to-device transfer
    for (int i = 0; i < 4; i++) pci_mem[0x50000 + i] = 0x90 + i;
    sg_table(0x3100, {{0x050000, 1}, {0x050002, EOL | 1}});
    dev_in.clear(); tc_pulses = 0;
    sg_start(1, 0x3100, READ_MEM, 0xc1 ^ 0x80);        // bit 6, bit 7 clear
    dma_run(1, 3000);
    CHECK((dev_in == std::vector<uint16_t>{0x90, 0x91, 0x92, 0x93}),
          "device got %zu", dev_in.size());
    CHECK(tc_pulses == 0 && iord(0x40a) == 0x02 && iord(0x419) == 0xa0,
          "IRQ13 %02x %02x, tc %d", iord(0x40a), iord(0x419), tc_pulses);
    { const bool up = d->intr; const int v = inta();
      CHECK(up && v == 0x75, "interrupt 13: %d %02x", up, v); }
    iowr(0x411, 0x00);                                 // no operation
    CHECK(iord(0x40a) == 0x02, "still pending");
    iowr(0x411, 0x02);                                 // stop
    CHECK(iord(0x40a) == 0 && !(iord(0x419) & 1), "cleared");
    eoi();

    // 16-bit channel, at the relocated registers; stop part way
    cfgwr(0x57, 0x0c);
    sg_table(0x3200, {{0x060000, 1}, {0x070000, EOL | 63}});
    dev_out = {0x3130, 0x3332}; dev_out.resize(66, 0x2e2e); dev_pos = 0;
    tc_pulses = 0;
    sg_start(5, 0x3200, WRITE_MEM, 0x41 | 0x80, 0xc00);
    dma_dreq_channel = 5; d->dreq = 1 << 5;
    for (int i = 0; i < 6000 && get(pci_mem, 0x070004) == 0xff; i++) tick();
    CHECK(pci_bytes(0x060000, 4) == "0123", "first buffer of words");
    d->dreq = 0; run(100);
    iowr(0xc15, 0x02);
    CHECK(!(iord(0xc1d) & 0x0d) && (iord(0xde) & 2), "stopped and masked %02x",
          iord(0xc1d));
    CHECK(get(pci_mem, 0x070070) == 0xff && !tc_pulses, "did not finish");

    // software's byte pointer survives a reload
    reset(); dma_init();
    iowr(0x0c, 0); iowr(0x00, 0x34);                    // low byte only
    sg_table(0x3300, {{0x080000, EOL | 1}});
    iowr(0x42c, 0x3300, 4); iowr(0x413, 0x01);
    run(200);
    CHECK((iord(0x41b) & 0x04) != 0, "loaded");
    iowr(0x00, 0x12);                                   // high byte of channel 0
    iowr(0x0c, 0);
    CHECK(iord(0x00) == 0x34 && iord(0x00) == 0x12, "pointer preserved");
}

static void test_line_buffer() {                              // 5.6.1, 5.6.3
    // single transaction mode: one PCI cycle a byte
    reset(); dma_init();
    feed("0123456789abcdef");
    dma_setup(2, 0x20000, 16, WRITE_MEM);
    dma_run(2, 8000);
    CHECK(pci_bytes(0x20000, 16) == "0123456789abcdef" && pci_writes == 16,
          "single: %d writes", pci_writes);
    // 8-byte mode: two dword cycles a line, partial lines at the ends.
    // Demand mode keeps DACK#: the buffer is flushed when it goes away.
    cfgwr(0x40, 0x21);
    pci_writes = 0; feed("ABCDEFGHIJKLMNOP");
    dma_setup(2, 0x21000, 16, 0x04);
    dma_run(2, 8000);
    CHECK(pci_bytes(0x21000, 16) == "ABCDEFGHIJKLMNOP" && pci_writes == 4,
          "gathered: %d writes", pci_writes);
    pci_writes = 0; feed("qrstu");
    dma_setup(2, 0x22006, 5, 0x04);
    dma_run(2);
    CHECK(pci_bytes(0x22006, 5) == "qrstu" && pci_writes == 2
          && get(pci_mem, 0x22005) == 0xff && get(pci_mem, 0x2200b) == 0xff,
          "unaligned: %d writes", pci_writes);
    for (int i = 0; i < 16; i++) pci_mem[0x23000 + i] = 'a' + i;
    pci_reads = 0; dev_in.clear();
    dma_setup(1, 0x23000, 16, 0x08);
    dma_run(1, 8000);
    CHECK(dev_in.size() == 16 && dev_in[0] == 'a' && dev_in[15] == 'p'
          && pci_reads == 4, "prefetched: %d reads", pci_reads);

    // single mode drops DACK# after each byte, which flushes each byte
    pci_writes = 0; feed("vwxy");
    dma_setup(2, 0x22800, 4, WRITE_MEM);
    dma_run(2);
    CHECK(pci_bytes(0x22800, 4) == "vwxy" && pci_writes == 4,
          "single mode: %d writes", pci_writes);

    // a PCI write makes the prefetched bytes stale
    for (int i = 0; i < 8; i++) pci_mem[0x24000 + i] = '1' + i;
    dev_in.clear();
    dma_setup(1, 0x24000, 8, 0x08);                    // demand
    dma_dreq_channel = 1; d->dreq = 1 << 1;
    for (int i = 0; i < 2000 && dev_in.size() < 2; i++) tick();
    d->dreq = 0; run(200);
    const size_t had = dev_in.size();
    for (int i = 0; i < 8; i++) pci_mem[0x24000 + i] = 'A' + i;
    iowr(0x80, 0);
    dma_run(1);
    CHECK(had < 6 && dev_in.size() == 8 && dev_in[had - 1] == '0' + had
          && dev_in[had] == 'A' + had, "refetched after %zu", had);
}

static void test_posted_write() {                             // 5.6.2
    reset();
    mem16_lo = 0xc0000; mem16_hi = 0xd0000; chrdy_low = 120;
    auto timed = [](uint32_t a, uint32_t v) {
        const int t = now_clk;
        const Pci r = pci(7, a, v, 0xf);
        CHECK(r.result == OK, "write %d", r.result);
        return now_clk - t;
    };
    const int held = timed(0x000c0000, 0x44332211);
    CHECK(held > 200, "not posted: %d clocks", held);
    cfgwr(0x40, 0x24);
    isa.clear();
    const int posted = timed(0x000c0010, 0x88776655);
    CHECK(posted < 20 && isa.empty(), "posted: %d clocks", posted);
    CHECK(pci(6, 0x000c0010, 0, 3).result == RETRY, "retried while full");
    CHECK(pci(7, 0x000c0020, 0, 0xf).result == RETRY, "one dword deep");
    CHECK(pci(2, 0x300, 0, 1).result == RETRY, "I/O too");
    CHECK(cfgrd(0x00, 2) == 0x8086, "configuration answers");
    run(400);
    CHECK(isa_memory[0xc0010] == 0x55 && isa_memory[0xc0013] == 0x88
          && isa.size() == 2, "written: %zu cycles", isa.size());
    chrdy_low = 0;
    CHECK(pci(6, 0x000c0010, 0, 0xf).data == 0x88776655u, "read back");
    // odd bytes of an 8-bit device
    mem16_lo = mem16_hi = 0;
    CHECK(pci(7, 0x000c0020, 0x00bb0000 | 0xaa00, 0x6).result == OK, "bytes");
    run(400);
    CHECK(isa_memory[0xc0021] == 0xaa && isa_memory[0xc0022] == 0xbb
          && !isa_memory.count(0xc0020) && !isa_memory.count(0xc0023), "lanes");
}

// An ISA bus master: bus request through a cascade channel, then cycles.
static uint16_t master_sd;            // what the SIO drove at the end
static int master_wait;               // PCICLKs IOCHRDY was low
static void take_bus(int ch) {
    const int c = ch & 3;
    iowr(ch < 4 ? 0x0b : 0xd6, 0xc0 | c);
    iowr(ch < 4 ? 0x0a : 0xd4, c);
    d->dreq = 1 << ch;
    for (int i = 0; i < 200 && (d->dack_n >> ch & 1); i++) tick();
    CHECK(!(d->dack_n >> ch & 1), "no DACK%d#", ch);
    d->master_n = 0; run(2);
}
static void leave_bus() {
    d->memack_n = 0; d->master_n = 1; d->dreq = 0; run(100);
}
// kind: 0 MEMR#, 1 MEMW#, 2 IOR#, 3 IOW#
static void master_cycle(int kind, uint32_t a, bool sbhe, uint16_t data = 0) {
    d->sa_i = a; d->sbhe_n_i = !sbhe; d->sd_i = data;
    run(1);
    d->memr_n_i = kind != 0; d->memw_n_i = kind != 1;
    d->ior_n_i = kind != 2; d->iow_n_i = kind != 3;
    master_wait = 0;
    const uint16_t keep = data;
    auto drive = [&] {
        const uint16_t m = (d->sd_oe & 1 ? 0x00ff : 0) | (d->sd_oe & 2 ? 0xff00 : 0);
        d->sd_i = (d->sd_o & m) | ((kind & 1 ? keep : 0xffff) & ~m);
    };
    for (int i = 0; i < 400; i++) {
        d->clk = 0; d->eval(); drive(); d->eval();
        const int ecs = d->ecs_addr << 1 | d->ecs_en_n;
        if (ecs != 0xf) ecs_seen |= 1u << ecs;
        if (d->iochrdy_o && i > 0) break;
        master_wait += !d->iochrdy_o;
        pci_memory();
        d->clk = 1; d->eval(); now_clk++;
    }
    CHECK(d->iochrdy_o, "cycle never ended: %d %06x", kind, a);
    master_sd = d->sd_i;
    d->memr_n_i = d->memw_n_i = d->ior_n_i = d->iow_n_i = 1;
    run(2);
}

static uint8_t master_cycle_read(int kind, uint32_t a) {
    master_cycle(kind, a, false);
    return master_sd & 0xff;
}

static void test_isa_master() {                               // 5.3.3
    reset(); dma_init(); pic_init();
    take_bus(5);
    CHECK(d->isa_master && !d->aen && d->bale, "bus owned by the master");
    CHECK(pci(2, 0x300, 0, 1).result == RETRY, "PCI cycles retried");
    d->sa_i = 0x020000; d->eval();
    CHECK(!d->memcs16_o_n, "MEMCS16# for PCI memory");
    d->sa_i = 0x0a0000; d->eval();
    CHECK(d->memcs16_o_n, "not for ISA memory");

    master_cycle(1, 0x020000, true, 0xbeef);
    CHECK(master_wait > 0, "extended");
    master_cycle(1, 0x020003, true, 0x7700);          // high byte
    master_cycle(1, 0x020002, false, 0x0066);         // low byte
    master_cycle(1, 0x020005, false, 0x0055);         // an 8-bit master
    run(60);                                     // posted by the buffer
    CHECK(pci_bytes(0x020000, 6) == "\xef\xbe\x66\x77\xff\x55",
          "master writes");
    master_cycle(0, 0x020000, true);
    CHECK(master_sd == 0xbeef, "read word %04x", master_sd);
    master_cycle(0, 0x020002, true);
    CHECK(master_sd == 0x7766, "read word %04x", master_sd);
    master_cycle(0, 0x020001, true);
    CHECK((master_sd >> 8) == 0xbe, "read high byte %04x", master_sd);
    master_cycle(0, 0x020005, false);
    CHECK((master_sd & 0xff) == 0x55, "8-bit master, odd %04x", master_sd);

    // memory the SIO does not forward is left to the ISA slave
    pci_writes = 0; mem16_lo = 0; mem16_hi = 0;
    master_cycle(1, 0x0a0000, false, 0x12);
    CHECK(master_wait == 0 && pci_writes == 0, "ISA memory");
    d->sa_i = 0x0a0000; d->memw_n_i = 0; d->eval();
    CHECK(!d->smemw_n && d->smemr_n, "SMEMW# below 1 MB");
    d->memw_n_i = 1; d->eval();

    // a 16-bit master and an 8-bit slave: the SIO swaps the odd byte
    d->sa_i = 0x0a0001; d->sbhe_n_i = 0; d->memw_n_i = 0; d->sd_i = 0xab00;
    d->eval();
    CHECK(d->sd_oe == 1 && (d->sd_o & 0xff) == 0xab, "swap down");
    d->memw_n_i = 1; d->memr_n_i = 0; d->sd_i = 0x00cd; d->eval();
    CHECK(d->sd_oe == 2 && (d->sd_o >> 8) == 0xcd, "swap up");
    d->memr_n_i = 1; d->eval();

    // registers of the SIO
    master_cycle(3, 0x21, false, 0x5a);               // interrupt mask
    master_cycle(2, 0x21, true);
    CHECK((master_sd >> 8) == 0x5a, "mask read back %04x", master_sd);
    master_cycle(3, 0x81, true, 0x3c00);              // page, high lane
    master_cycle(2, 0x81, false);
    CHECK((master_sd & 0xff) == 0x3c, "page %04x", master_sd);
    master_cycle(2, 0x300, false);
    CHECK(master_wait == 0, "other I/O is not ours");
    master_cycle(3, 0x70, false, 0x0f);
    CHECK(master_wait == 0 || master_wait < 3, "snooped");
    leave_bus();
    CHECK(!d->isa_master && d->dack_n == 0xff, "released");
    CHECK(iord(0x81) == 0x3c && iord(0x21) == 0x5a, "registers from PCI");

    // the line buffer in 8-byte mode, a channel of the first controller
    reset(); dma_init();
    cfgwr(0x40, 0x22);
    take_bus(1);
    pci_writes = 0;
    for (int i = 0; i < 8; i++)
        master_cycle(1, 0x030000 + 2 * i, true, 0x0201 + 0x0202 * i);
    run(60);
    for (int i = 0; i < 16; i++)
        CHECK(pci_mem[0x030000 + i] == i + 1, "byte %d: %d", i, pci_mem[0x030000 + i]);
    CHECK(pci_writes == 4, "gathered: %d", pci_writes);
    pci_reads = 0;
    for (int i = 0; i < 8; i++) {
        master_cycle(0, 0x030000 + 2 * i, true);
        CHECK(master_sd == 0x0201 + 0x0202 * i, "word %d: %04x", i, master_sd);
    }
    CHECK(pci_reads == 4, "prefetched: %d", pci_reads);
    pci_writes = 0;
    master_cycle(1, 0x031000, true, 0x1111);
    CHECK(pci_writes == 0, "held");
    leave_bus();
    CHECK(pci_writes == 1 && pci_mem[0x031001] == 0x11, "flushed on release");
}

static void test_parity_and_flush() {                         // 5.1.5, 5.2.3
    // PAR one clock after read data: even over AD and C/BE#
    reset();
    iowr(0x81, 0x5a);
    int seen = 0;
    d->frame_n_i = 0; d->ad_i = 0x81; d->cbe_n_i = 2; tick();
    d->frame_n_i = 1; d->irdy_n_i = 0; d->cbe_n_i = 0xd;
    for (int i = 0; i < 20 && !seen; i++) {
        d->clk = 0; d->eval();
        if (!d->trdy_n_o) {
            const uint32_t x = d->ad_o ^ 0xd;
            tick();
            CHECK(d->par_oe && d->par_o == (__builtin_popcount(x) & 1),
                  "parity of %08x", x);
            seen = 1;
        } else
            tick();
    }
    CHECK(seen, "no data");
    d->irdy_n_i = 1; run(3);
    CHECK(d->bus_park_oe && d->par_oe && !d->par_o, "idle bus driven low");

    // DMA waits for MEMACK#
    reset(); dma_init();
    d->memack_n = 1;
    feed("Z");
    dma_setup(2, 0x1000, 1, WRITE_MEM);
    CHECK(d->flshreq_n && d->memreq_n, "idle");
    dma_dreq_channel = 2; d->dreq = 1 << 2; run(100);
    CHECK(!d->flshreq_n && d->memreq_n && d->dack_n == 0xff && !pci_writes,
          "flush asked, not granted");
    d->memack_n = 0; run(400);
    CHECK(pci_mem[0x1000] == 'Z' && d->flshreq_n, "then served");
    cfgwr(0x41, 0x01);                                 // guaranteed access
    d->memack_n = 1; feed("Y");
    dma_setup(2, 0x1001, 1, WRITE_MEM);
    d->dreq = 1 << 2; run(100);
    CHECK(!d->flshreq_n && !d->memreq_n, "MEMREQ# in GAT mode");
    d->memack_n = 0; run(400);
    CHECK(pci_mem[0x1001] == 'Y' && d->memreq_n, "released");

    // UBUSOE#: utility bus cycles, and floppy DMA once the DOR enables it
    reset(); dma_init();
    auto low_during = [](auto &&f) {
        int n = 0;
        isa.clear();
        f();
        for (auto &c : isa) n += c.cs != 0;
        return n;
    };
    CHECK(d->ubusoe_n, "idle");
    CHECK(low_during([] { iord(0x60); }) == 1, "keyboard controller");
    auto watch = [](int ch) {
        bool low = false;
        dma_dreq_channel = ch; tc_seen = 0; d->dreq = 1 << ch;
        for (int i = 0; i < 1000 && !tc_seen; i++) { tick(); low |= !d->ubusoe_n; }
        d->dreq = 0; run(60);
        return low;
    };
    dev_out = {1, 2}; dev_pos = 0;
    dma_setup(2, 0x2000, 1, WRITE_MEM);
    CHECK(!watch(2), "DACK2# ignored");
    iowr(0x3f2, 0x08);
    dma_setup(2, 0x2000, 1, WRITE_MEM);
    CHECK(watch(2), "floppy on the utility bus");
}

// ---- arbitration, by-bytes DMA, ISA masters, chip selects ---------------
// A cycle by an outside master whose outside target answers with a retry.
static void foreign_retry() {
    d->frame_n_i = 0; d->ad_i = 0x80000000u; d->cbe_n_i = 6; tick();
    d->frame_n_i = 1; d->irdy_n_i = 0; d->cbe_n_i = 0;
    d->devsel_n_i = 0; host_claims = true;
    d->clk = 0; d->eval();
    d->stop_n_i = 0; d->eval(); d->clk = 1; d->eval();
    d->stop_n_i = 1; d->irdy_n_i = 1; d->devsel_n_i = 1; d->cbe_n_i = 0xf;
    host_claims = false;
}
static int clocks_until_grant(int limit = 200) {       // to CPUGNT#
    int n = 0;
    while (d->cpugnt_n && n < limit) { tick(); n++; }
    return n;
}

static void test_retry_masking() {                            // 5.2.4
    // Retried by the SIO: masked until the reason has passed, then RESUME#.
    reset(); dma_init();
    take_bus(5);
    d->cpureq_n = 0; run(5);
    CHECK(!d->cpugnt_n, "CPU granted");
    CHECK(pci(2, 0x21, 0, 2).result == RETRY, "retried while ISA is taken");
    run(20);
    CHECK(d->cpugnt_n, "request masked");
    d->req0_n = 0; run(5);
    CHECK(!d->gnt0_n, "others still served");
    d->req0_n = 1;
    leave_bus();
    CHECK(!d->cpugnt_n, "unmasked once the condition passed");

    // Retried by another target: the master retry timer.
    for (int i = 0; i < 4; i++) {
        const int mrt = i, expect = i == 0 ? 0 : 8 << i;
        reset();
        cfgwr(0x41, mrt << 3);
        d->cpureq_n = 0; d->req0_n = 0; run(10);
        CHECK(!d->cpugnt_n, "CPU first");
        foreign_retry();
        if (mrt == 0) {
            run(3);
            CHECK(!d->cpugnt_n, "timer off");
            continue;
        }
        run(3);
        CHECK(d->cpugnt_n && !d->gnt0_n, "masked");
        const int n = 3 + clocks_until_grant();
        CHECK(n >= expect - 1 && n <= expect + 4, "mrt %d: %d", expect, n);
    }
    reset();                                   // nobody else: no point waiting
    cfgwr(0x41, 3 << 3);
    d->cpureq_n = 0; run(10);
    foreign_retry();
    d->cpureq_n = 1; run(2); d->cpureq_n = 0;
    CHECK(clocks_until_grant() <= 4, "lone master not held");
}

// CPU cycle to an SIO register with LOCK#; deassert: LOCK# away at address.
static Result locked_read(bool owner) {
    Result r = MASTER_ABORT;
    d->lock_n_i = owner;
    d->frame_n_i = 0; d->ad_i = 0x21; d->cbe_n_i = 2; tick();
    d->lock_n_i = 0;
    d->frame_n_i = 1; d->irdy_n_i = 0; d->cbe_n_i = 0xd;
    for (int i = 0; i < 20; i++) {
        d->clk = 0; d->eval();
        if (!d->trdy_n_o) { r = OK; tick(); break; }
        if (!d->devsel_n_o && !d->stop_n_o) { r = RETRY; tick(); break; }
        tick();
    }
    d->irdy_n_i = 1; d->cbe_n_i = 0xf; run(3);
    return r;
}

static void test_lock() {                                     // 5.2.2.3, 5.2.6
    for (int bus = 0; bus < 2; bus++) {
        reset();
        cfgwr(0x41, bus << 1);
        d->cpureq_n = 0; run(5);
        CHECK(locked_read(true) == OK, "lock taken");
        d->req0_n = 0; run(10);
        CHECK(!d->cpugnt_n, "the locking master comes first");
        d->cpureq_n = 1; run(10);
        CHECK(d->gnt0_n == (bus != 0), "bus lock %d", bus);
        // the SIO is a locked resource for everyone else
        CHECK(locked_read(false) == RETRY, "other master retried");
        d->cpureq_n = 0; run(40);
        CHECK(locked_read(true) == OK, "owner gets in again");
        d->lock_n_i = 1; run(5);
        d->cpureq_n = 1; run(5);
        CHECK(!d->gnt0_n, "released");
        CHECK(locked_read(false) == OK, "free again");
    }
}

static void test_external_arbiter_and_park() {                // 5.2.5, 5.2.7
    reset();
    CHECK(d->bus_park_oe, "central resource drives the idle bus");
    cfgwr(0x41, 0x04); run(4);
    CHECK(!d->cpugnt_n && !d->bus_park_oe, "parked on the CPU instead");

    reset();
    d->rst_n = 0; d->cpureq_n = 0; run(4); d->rst_n = 1; run(4);
    CHECK(d->cpugnt_n && d->gnt0_n && d->gnt1_n && !d->bus_park_oe,
          "internal arbiter off");
    d->cpureq_n = 1;
    d->dreq = 1 << 5;
    iowr(0xd6, 0xc1); iowr(0xd4, 0x00); iowr(0xd4, 0x01); run(20);
    d->memack_n = 0; run(40);
    CHECK(!(d->dack_n >> 5 & 1), "cascade granted");
    CHECK(pci(2, 0x21, 0, 2).result == RETRY, "retried");
    d->dreq = 0;
    int resumes = 0;
    for (int i = 0; i < 40; i++) { tick(); resumes += !d->gnt1_n; }
    CHECK(resumes == 1, "RESUME# pulse %d", resumes);
    // SIOREQ# on GNT0#, SIOGNT# on REQ0#
    d->req0_n = 1;
    dma_init(); feed("q");
    dma_setup(2, 0x1000, 1, WRITE_MEM);
    dma_dreq_channel = 2; d->dreq = 1 << 2; run(200);
    CHECK(!d->gnt0_n && !pci_writes, "waits for SIOGNT#");
    d->req0_n = 0; run(200);
    CHECK(pci_mem[0x1000] == 'q' && d->gnt0_n, "served");
}

static void test_guaranteed_access() {                        // 5.2.3.2
    reset(); dma_init();
    cfgwr(0x41, 0x01);
    d->req0_n = 0; run(10);                    // another master owns the bus
    feed("g");
    dma_setup(2, 0x1000, 1, WRITE_MEM);
    d->frame_n_i = 0; d->ad_i = 0x80000000u; d->cbe_n_i = 6; tick();
    d->frame_n_i = 1; d->irdy_n_i = 0; host_claims = true;
    dma_dreq_channel = 2; d->dreq = 1 << 2; run(100);
    CHECK(d->dack_n == 0xff, "no DACK# before the PCI bus is owned");
    d->irdy_n_i = 1; host_claims = false; d->cbe_n_i = 0xf;
    bool stolen = false, seen = false;
    for (int i = 0; i < 600; i++) {
        tick();
        if (!(d->dack_n >> 2 & 1)) {
            seen = true; stolen |= d->siognt_n;
            d->cpureq_n = 0;                   // outranks the SIO
        }
    }
    CHECK(seen && !stolen, "grant held for the whole service");
    CHECK(!d->cpugnt_n, "then given to the CPU");
}

static void refresh_every(int n) {
    iowr(0x43, 0x74); iowr(0x41, n); iowr(0x41, 0);
}

static void test_isa_arbitration() {                          // 5.4.5
    const std::string text(64, 'r');
    // type F demand and block transfers give way to refresh within 32 SYSCLKs
    for (int mode : {0x04, 0x84, 0xc4}) {              // demand, block, cascade
        if (mode == 0xc4) break;
        for (int timing : {0, 3}) {
            reset(); dma_init();
            iowr(0x40b, timing << 4 | 2);
            feed(text);
            dma_setup(2, 0x3000, 64, mode);
            refresh_every(4);
            refresh_cycles = 0;
            dma_dreq_channel = 2; d->dreq = 1 << 2;
            for (int i = 0; i < 20 && d->dack_n == 0xff; i++) run(10);
            int gaps = 0, during = 0;
            bool held = true;
            for (int i = 0; i < 20000 && !tc_seen; i++) {
                // a block transfer needs no DREQ# to come back
                if (mode == 0x84 && !(d->dack_n >> 2 & 1)) d->dreq = 0;
                tick();
                const bool h = !(d->dack_n >> 2 & 1);
                gaps += held && !h; held = h;
                during += !d->refresh_n;
            }
            run(60); d->dreq = 0;
            CHECK(tc_seen && pci_bytes(0x3000, 64) == text,
                  "mode %x timing %d complete", mode, timing);
            if (timing == 3)
                CHECK(gaps >= 2 && refresh_cycles >= 1, "preempted %d, %d",
                      gaps, refresh_cycles);
            else
                CHECK(gaps <= 1 && during == 0, "compatible holds: %d", gaps);
        }
    }
    // another channel's request preempts too, and the higher one is served
    reset(); dma_init();
    iowr(0x40b, 3 << 4 | 2);
    feed(std::string(400, 's'));
    dma_setup(0, 0x6000, 4, WRITE_MEM);
    dma_setup(2, 0x4000, 400, 0x04);
    dma_dreq_channel = 2; d->dreq = 1 << 2; run(100);
    dma_dreq_channel = -1; d->dreq |= 1;
    bool other = false;
    for (int i = 0; i < 600 && !other; i++) { tick(); other = !(d->dack_n & 1); }
    CHECK(other && !tc_seen, "channel 0 served before channel 2 finished");
    d->dreq = 0; run(100);

    // a retried PCI master gets its turn before DMA resumes
    reset(); dma_init();
    iowr(0x40b, 3 << 4 | 2);
    feed(std::string(400, 'p'));
    dma_setup(2, 0x4000, 400, 0x04);
    dma_dreq_channel = 2; d->dreq = 1 << 2; run(100);
    CHECK(pci(2, 0x300, 0, 1).result == RETRY, "DMA has the bus");
    Pci r{RETRY, 0, 0};
    for (int i = 0; i < 200 && r.result == RETRY && !tc_seen; i++)
        r = pci(2, 0x300, 0, 1);
    CHECK(r.result == OK && !tc_seen, "PCI served between DMA services");
    for (int i = 0; i < 20000 && !tc_seen; i++) tick();
    d->dreq = 0; run(60);
    CHECK(pci_bytes(0x4000, 400) == std::string(400, 'p'), "DMA complete");
}

static void test_request_latency() {                          // 5.4.4.5
    // PCICLKs from DREQ to DACK#; SYSCLK is four of them
    auto latency = [](int ch, int timing, int phase) {
        reset(); dma_init();
        iowr(ch < 4 ? 0x40b : 0x4d6,
             timing << 4 | (ch < 4 ? 0 : 1) << 2 | (ch & 3));
        dma_setup(ch, 0x4000, 4, WRITE_MEM & ~3 | (ch & 3));
        run(phase);
        dma_dreq_channel = ch; tc_seen = 0; d->dreq = 1 << ch;
        int n = 0;
        while (n < 300 && (d->dack_n >> ch & 1)) { tick(); n++; }
        for (int i = 0; i < 4000 && !tc_seen; i++) tick();
        d->dreq = 0; run(60);
        return n;
    };
    for (int ch : {0, 2, 5})
        for (int phase = 0; phase < 4; phase++) {
            const int slow = latency(ch, 0, phase), fast = latency(ch, 3, phase);
            CHECK(slow - fast >= 32 && slow - fast <= 36,
                  "channel %d phase %d: %d against %d", ch, phase, slow, fast);
        }
    for (int timing : {1, 2})
        CHECK(latency(2, timing, 0) < 32, "type %d is not held back", timing);

    // a request withdrawn early is forgotten, and the count starts again
    reset(); dma_init();
    dma_setup(2, 0x4000, 4, WRITE_MEM);
    dma_dreq_channel = -1;
    bool acked = false;
    for (int i = 0; i < 6; i++) {
        d->dreq = 1 << 2;
        for (int j = 0; j < 28; j++) { tick(); acked |= d->dack_n != 0xff; }
        d->dreq = 0; run(4);
    }
    CHECK(!acked, "no DACK# for short requests");

    // a software request is not delayed
    reset(); dma_init();
    dma_setup(2, 0x4000, 4, 0x84 | 2);
    dma_dreq_channel = -1; tc_seen = 0;
    iowr(0x09, 0x04 | 2);
    int n = 0;
    while (n < 300 && (d->dack_n >> 2 & 1)) { tick(); n++; }
    CHECK(n < 16, "software request after %d", n);
    for (int i = 0; i < 4000 && !tc_seen; i++) tick();
    run(60);

    // a masked channel's DREQ does not preempt another service
    reset(); dma_init();
    iowr(0x40b, 3 << 4 | 2);
    feed(std::string(100, 'm'));
    dma_setup(2, 0x4000, 100, 0x04 | 2);
    dma_dreq_channel = 2; d->dreq = 1 << 2; run(100);
    dma_dreq_channel = -1; d->dreq |= 1;          // channel 0 stays masked
    int gaps = 0; bool held = true;
    for (int i = 0; i < 20000 && !tc_seen; i++) {
        tick();
        const bool h = !(d->dack_n >> 2 & 1);
        gaps += held && !h; held = h;
    }
    CHECK(tc_seen && gaps <= 1, "not preempted: %d", gaps);
    d->dreq = 0; run(60);
}

static void test_count_by_bytes() {                           // 4.2.3, 5.4.6.2
    for (int start : {0, 1})
        for (int len = 1; len <= 6; len++) {
            reset(); dma_init();
            swapped_width = true;              // channel 2 with a 16-bit device
            iowr(0x40b, 0x0c | 2);
            // the device presents each word; the lanes pick the bytes
            dev_out.clear(); dev_pos = 0;
            std::string want;
            const uint32_t base = 0x5000 + start;
            for (uint32_t a = base; a < base + len;) {
                const bool two = !(a & 1) && base + len - a >= 2;
                const char lo = char('a' + (a - base)), hi = char('a' + (a - base + 1));
                uint16_t w = two ? uint8_t(lo) | uint8_t(hi) << 8
                             : (a & 1 ? uint8_t(lo) << 8 : uint8_t(lo));
                dev_out.push_back(w);
                want += lo; if (two) want += hi;
                a += two ? 2 : 1;
            }
            dma_setup(2, base, len, WRITE_MEM);
            dma_run(2, 20000);
            CHECK(tc_seen && pci_bytes(base, len) == want,
                  "start %d len %d: %s", start, len, pci_bytes(base, len).c_str());
            CHECK(get(pci_mem, base - 1) == 0xff && get(pci_mem, base + len) == 0xff,
                  "neighbours %d %d", start, len);
            iowr(0x0c, 0);
            uint32_t ad = iord(0x04); ad |= iord(0x04) << 8;
            CHECK(ad == base + len, "address %x, %d %d", ad, start, len);
            uint32_t cn = iord(0x05); cn |= iord(0x05) << 8;
            CHECK(cn == 0xffff, "count %x", cn);
        }
    // and it carries through 64 KB in 32-bit mode
    reset(); dma_init(); swapped_width = true;
    iowr(0x40b, 0x0c | 2);
    dev_out = {0x6261, 0x6463}; dev_pos = 0;
    dma_setup(2, 0x0100fffe, 4, WRITE_MEM);
    dma_run(2, 20000);
    CHECK(pci_bytes(0x0100fffe, 4) == "abcd", "carry");
}

static void test_isa_master_registers() {                     // 5.3.3.1
    reset(); dma_init();
    take_bus(5);
    master_cycle(3, 0x0c, false, 0);
    master_cycle(3, 0x02, false, 0x34); master_cycle(3, 0x02, false, 0x12);
    master_cycle(3, 0x0c, false, 0);
    uint16_t lo = master_cycle_read(2, 0x02), hi = master_cycle_read(2, 0x02);
    CHECK(lo == 0x34 && hi == 0x12, "DMA 1 address %x %x", lo, hi);
    master_cycle(3, 0x87, false, 0x56);
    CHECK(master_cycle_read(2, 0x87) == 0x56, "page register");
    CHECK(master_cycle_read(2, 0xde) == 0x0c, "DMA 2 masks");
    master_cycle(3, 0x420, false, 0x78); master_cycle(3, 0x421, false, 0x9a);
    CHECK(master_cycle_read(2, 0x421) == 0x9a, "scatter/gather pointer");
    master_cycle(3, 0x4f, false, 0);           // not an SIO address
    leave_bus();
    CHECK(iord(0x420, 4) == 0x9a78, "pointer %x", iord(0x420, 4));

    // cascade through controller 1: it can be programmed while cascading
    reset(); dma_init();
    iowr(0x0b, 0xc1);
    take_bus(1);
    master_cycle(3, 0x0c, false, 0);
    master_cycle(3, 0x04, false, 0xcd); master_cycle(3, 0x04, false, 0xab);
    leave_bus();
    iowr(0x0c, 0);
    uint32_t v = iord(0x04); v |= iord(0x04) << 8;
    CHECK(v == 0xabcd, "%x", v);

    // REFRESH# pulled by the master
    reset(); dma_init();
    take_bus(5);
    refresh_cycles = 0;
    int reads = 0;
    d->refresh_n_i = 0;
    for (int i = 0; i < 60; i++) {
        tick();
        if (!d->refresh_n && !d->memr_n) reads++;
    }
    CHECK(refresh_cycles == 1 && reads, "one refresh: %d %d", refresh_cycles, reads);
    CHECK(!d->isa_master == 0, "pins back with the master");
    d->refresh_n_i = 1; run(10);
    d->refresh_n_i = 0; run(60); d->refresh_n_i = 1; run(10);
    CHECK(refresh_cycles == 2, "again");
    leave_bus();

    // BIOSCS# for a master's BIOS read
    reset(); dma_init();
    take_bus(5);
    ecs_seen = 0;
    master_cycle(0, 0x0f0000, true);
    CHECK(ecs_seen == 1u << 6, "BIOSCS# %x", ecs_seen);
    ecs_seen = 0;
    master_cycle(0, 0x0d0000, true);
    CHECK(ecs_seen == 0, "not BIOS");
}

static void test_chip_selects() {                             // table 5-28
    auto code = [](int a2a1a0, int en_n) { return 1u << (a2a1a0 << 1 | en_n); };
    reset();
    cfgwr(0x4e, 0xdf);                         // BIOS, IDE, floppy, KBC, RTC
    cfgwr(0x4f, 0xc4);                         // COM1, COM2, LPT1, config RAM
    struct { int addr; bool write; unsigned want; } const t[] = {
        {0x70, false, 0},           {0x71, false, code(1, 0)},
        {0x60, false, code(2, 0)},  {0x64, true, code(2, 0)},
        {0x3f0, false, code(4, 0)}, {0x3f4, false, code(4, 0)},
        {0x1f0, false, code(5, 0)}, {0x3f6, false, code(6, 0)},
        {0x3f7, false, code(6, 0)}, {0x0c00, true, code(1, 1)},
        {0x0800, false, code(2, 1)},{0x3f8, false, code(3, 1)},
        {0x2f8, false, code(4, 1)}, {0x3bc, false, code(5, 1)},
        {0x300, false, 0}};
    for (auto &c : t) {
        ecs_seen = 0;
        if (c.write) iowr(c.addr, 0); else iord(c.addr);
        CHECK(ecs_seen == c.want, "%x: %x, not %x", c.addr, ecs_seen, c.want);
        CHECK(d->ecs_en_n && d->ecs_addr == 7, "idle after %x", c.addr);
    }
    ecs_seen = 0; rtcale_clocks = 0;
    iowr(0x70, 0x0f);
    CHECK(ecs_seen == code(0, 0), "RTCALE# %x", ecs_seen);
    CHECK(rtcale_clocks >= 5 && rtcale_clocks <= 8, "two SYSCLKs: %d", rtcale_clocks);
    ecs_seen = 0;
    pci(6, 0xfffffff0u);
    CHECK(ecs_seen == code(3, 0), "BIOSCS# %x", ecs_seen);
}

static void test_isa_timing() {                               // 5.3.2, 4.1.17
    reset();
    auto width = [](int port, int n) {
        isa.clear(); iord(port, n);
        return isa.empty() ? -1 : isa.back().width;
    };
    CHECK(width(0x300, 1) == 20, "8-bit: 6 SYSCLK, command 20: %d", width(0x300, 1));
    io16_lo = 0x1f0; io16_hi = 0x1f8;
    isa_io[0x1f0] = 0x34; isa_io[0x1f1] = 0x12;
    isa.clear();
    CHECK(iord(0x1f0, 2) == 0x1234 && isa.size() == 1 && isa[0].width == 8,
          "one 16-bit cycle, %zu", isa.size());
    iowr(0x1f0, 0xcafe, 2);
    CHECK(isa_io[0x1f0] == 0xfe && isa_io[0x1f1] == 0xca && isa.size() == 2,
          "16-bit write");
    isa.clear();
    CHECK(iord(0x1f1) == 0xca, "odd byte on SD15-8");
    mem16_lo = 0xc0000; mem16_hi = 0xd0000;
    isa.clear();
    pci(7, 0x000c0000, 0x44332211, 0xf);
    CHECK(isa.size() == 2 && isa_memory[0xc0003] == 0x44 && isa[0].width == 8,
          "dword to 16-bit memory: %zu", isa.size());
    zerows = true;
    CHECK(width(0x300, 1) == 8, "compressed 8-bit: 3 SYSCLK: %d", width(0x300, 1));
    CHECK(width(0x1f0, 2) == 8, "16-bit I/O ignores ZEROWS#");
    isa.clear(); pci(6, 0x000c0000, 0, 3);
    CHECK(isa[0].width == 4, "compressed 16-bit memory: %d", isa[0].width);
    zerows = false; chrdy_low = 40;
    CHECK(width(0x300, 1) >= 40, "IOCHRDY");
    chrdy_low = 0;
    // recovery: command end to the next command, back to back
    auto gap = [](int icrt) {
        cfgwr(0x4c, icrt);
        isa.clear(); iord(0x300); iord(0x300);
        return isa[1].at - isa[1].width - isa[0].at;
    };
    const int off = gap(0x00), most = gap(0x40), def = gap(0x56);
    CHECK(off >= 16 && most >= 48 && def >= 24 && off < def && def < most,
          "recovery %d %d %d", off, def, most);
    // SYSCLK divide by 3
    cfgwr(0x4d, 0x41);
    CHECK(width(0x300, 1) == 15, "divide by 3: %d", width(0x300, 1));
}

static void test_refresh() {                                  // 5.4.9
    reset(); dma_init();
    iowr(0x43, 0x54); iowr(0x41, 18);
    refresh_cycles = 0; run(2000);
    CHECK(refresh_cycles >= 10, "cycles %d", refresh_cycles);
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

// The same command language as oracle/oracle.c, one command per stdin line.
static void script() {
    isa_floating = true;
    reset();
    char line[128], op[4];
    unsigned a, b;
    while (std::fgets(line, sizeof(line), stdin)) {
        a = b = 0;
        if (std::sscanf(line, "%3s %x %x", op, &a, &b) < 2) continue;
        const std::string o = op;
        if (o == "cr") std::printf("%02x\n", cfgrd(a));
        else if (o == "cw") cfgwr(a, b);
        else if (o == "r") std::printf("%02x\n", iord(a));
        else if (o == "rw") std::printf("%04x\n", iord(a, 2));
        else if (o == "w") iowr(a, b);
        else if (o == "ww") iowr(a, b, 2);
        else if (o == "t") run(int(a * 100ull / 3));   // microseconds at 33.3 MHz
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc > 1 && std::string(argv[1]) == "script") {
        script();
        d.reset();
        return 0;
    }
    test_config();
    test_decode_timing();
    test_byte_rules();
    test_isa_forward();
    test_memory();
    test_page_registers();
    test_mask_readback();
    test_dma_to_pci();
    test_dma_to_isa();
    test_dma_bus_rules();
    test_extended_addressing();
    test_extended_modes();
    test_scatter_gather();
    test_line_buffer();
    test_posted_write();
    test_isa_master();
    test_parity_and_flush();
    test_retry_masking();
    test_lock();
    test_external_arbiter_and_park();
    test_guaranteed_access();
    test_isa_arbitration();
    test_request_latency();
    test_count_by_bytes();
    test_isa_master_registers();
    test_chip_selects();
    test_isa_timing();
    test_refresh();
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
