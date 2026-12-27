// Checks for intel_82378ib_core. Expected values are transcribed from Intel's
// 82420 PCIset bridges data book (March 1993), section and table numbers
// noted, not derived from the RTL.
#include <cstdint>
#include <cstdio>
#include <memory>
#include <vector>
#include "Vintel_82378ib_core.h"
#include "verilated.h"

static int checks = 0, failures = 0;
#define CHECK(c, ...)                                                        \
    do { checks++;                                                           \
         if (!(c)) { failures++; std::printf("FAIL %s:%d ", __func__, __LINE__);\
                     std::printf(__VA_ARGS__); std::printf("\n"); } } while (0)

using Dut = Vintel_82378ib_core;
static std::unique_ptr<Dut> d;

static void tick() { d->clk = 0; d->eval(); d->clk = 1; d->eval(); }
static void reset() {
    d = std::make_unique<Dut>();
    d->rst_n = 0; tick(); tick(); d->rst_n = 1; d->eval();
}
static void wr(int off, uint32_t v, int n = 1) {
    d->cfg_we = 1; d->cfg_addr = off >> 2;
    d->cfg_be = ((1 << n) - 1) << (off & 3); d->cfg_wdata = v << 8 * (off & 3);
    tick(); d->cfg_we = 0; d->eval();
}
static uint32_t rd(int off, int n = 1) {
    d->cfg_addr = off >> 2; d->eval();
    const uint64_t m = (1ull << 8 * n) - 1;
    return (d->cfg_rdata >> 8 * (off & 3)) & m;
}

// Section 4.1: reset value and the bits that can be written.
static void test_registers() {
    reset();
    struct R { int off, size; uint32_t reset, rw; };
    const R regs[] = {
        {0x00, 2, 0x8086, 0}, {0x02, 2, 0x0484, 0}, {0x04, 2, 0x0007, 0},
        {0x06, 2, 0x0200, 0}, {0x40, 1, 0x20, 0x3f}, {0x41, 1, 0x00, 0x1f},
        {0x42, 1, 0x04, 0x77}, {0x44, 1, 0x00, 0x1f}, {0x45, 1, 0x10, 0xff},
        {0x46, 1, 0x0f, 0xff}, {0x47, 1, 0x00, 0xff}, {0x48, 1, 0x01, 0xff},
        {0x49, 1, 0x00, 0xff}, {0x4a, 1, 0x10, 0xff}, {0x4b, 1, 0x0f, 0xff},
        {0x4c, 1, 0x56, 0x7f}, {0x4d, 1, 0x40, 0x7f}, {0x4e, 1, 0x07, 0xff},
        {0x4f, 1, 0x4f, 0xff}, {0x54, 1, 0x00, 0xff}, {0x55, 1, 0x00, 0xff},
        {0x56, 1, 0x00, 0xff}, {0x57, 1, 0x04, 0xff}, {0x80, 2, 0x0078, 0xfffd},
    };
    for (const R &r : regs) {
        CHECK(rd(r.off, r.size) == r.reset, "%02x reset %x", r.off, rd(r.off, r.size));
        wr(r.off, 0xffffffffu, r.size);
        const uint32_t ones = (r.reset & ~r.rw) | r.rw;
        CHECK(rd(r.off, r.size) == ones, "%02x ones %x", r.off, rd(r.off, r.size));
        wr(r.off, 0, r.size);
        CHECK(rd(r.off, r.size) == (r.reset & ~r.rw), "%02x zeros %x", r.off,
              rd(r.off, r.size));
    }
    // Table 4-1: reserved offsets read zero and ignore writes.
    for (int off : {0x09, 0x3c, 0x43, 0x50, 0x53, 0x58, 0x7f, 0x82, 0xfc}) {
        wr(off, 0xff);
        CHECK(rd(off) == 0, "reserved %02x", off);
    }
    // Table 4-6: abort bits stick and are cleared by writing one.
    d->set_mabort = 1; tick(); d->set_mabort = 0;
    d->set_rtabort = 1; tick(); d->set_rtabort = 0;
    CHECK(rd(0x06, 2) == 0x3200, "status %04x", rd(0x06, 2));
    wr(0x07, 0x20);
    CHECK(rd(0x06, 2) == 0x1200, "clear MA %04x", rd(0x06, 2));
    wr(0x07, 0x10);
    CHECK(rd(0x06, 2) == 0x0200, "clear RTA %04x", rd(0x06, 2));
}

// Table 4-20: ISA master and DMA memory cycles.
static void test_isa_table() {
    struct Row { uint32_t addr; bool pci; };
    struct Case { int tom, toh, boh; std::vector<Row> rows; };
    const Case cases[] = {
        {0x7f, 0x0f, 0x10, {{0x1000000, 1}, {0xffffff, 0}, {0x800000, 0},
                            {0x7fffff, 1}, {0x100000, 1}, {0x0fffff, 0}}},
        {0x3f, 0x1f, 0x20, {{0x1000000, 1}, {0xffffff, 0}, {0x400000, 0},
                            {0x3fffff, 1}, {0x200000, 1}, {0x1fffff, 1},
                            {0x100000, 1}}},
        {0x0f, 0x0f, 0x10, {{0x1000000, 1}, {0xffffff, 0}, {0x100000, 0},
                            {0x0fffff, 0}}},
        {0xff, 0xf0, 0xf0, {{0x1000000, 1}, {0xffffff, 1}, {0xf10000, 1},
                            {0xf0ffff, 0}, {0xf00000, 0}, {0xefffff, 1},
                            {0xe10000, 1}, {0xe0ffff, 1}, {0xe00000, 1},
                            {0xdfffff, 1}}},
        {0xbf, 0x21, 0x20, {{0x1000000, 1}, {0xffffff, 0}, {0xc00000, 0},
                            {0xbfffff, 1}, {0x220000, 1}, {0x21ffff, 0},
                            {0x210000, 0}, {0x20ffff, 0}, {0x200000, 0},
                            {0x1fffff, 1}, {0x100000, 1}}},
        {0x4f, 0x47, 0x18, {{0x1000000, 1}, {0xffffff, 0}, {0x500000, 0},
                            {0x4fffff, 1}, {0x480000, 1}, {0x47ffff, 0},
                            {0x180000, 0}, {0x17ffff, 1}, {0x100000, 1}}},
    };
    reset();
    for (const Case &c : cases) {
        wr(0x48, c.tom); wr(0x4b, c.toh); wr(0x4a, c.boh);
        for (const Row &r : c.rows) {
            d->isa_addr = r.addr; d->eval();
            CHECK(d->isa_to_pci == r.pci, "48h=%02x %08x", c.tom, r.addr);
        }
    }
    // Tables 4-16 and 4-17: each block below 1 MB follows its own enable.
    reset();
    struct Blk { uint32_t lo, hi; int reg, bit; };
    std::vector<Blk> blks = {{0, 0x7ffff, 0x48, 0}, {0x80000, 0x9ffff, 0x48, 1},
                             {0xa0000, 0xbffff, 0x48, 2},
                             {0xe0000, 0xeffff, 0x48, 3}};
    for (int i = 0; i < 8; i++)
        blks.push_back({0xc0000u + 0x4000u * i, 0xc3fffu + 0x4000u * i, 0x49, i});
    for (const Blk &b : blks) {
        wr(0x48, 0); wr(0x49, 0);
        wr(b.reg, 1 << b.bit);
        for (const Blk &x : blks)
            for (uint32_t a : {x.lo, x.hi}) {
                d->isa_addr = a; d->eval();
                CHECK(d->isa_to_pci == (x.lo == b.lo), "block %05x probe %05x",
                      b.lo, a);
            }
    }
    // UBCSA bit 6 keeps E0000h-EFFFFh on ISA whatever 48h says (Table 4-16).
    wr(0x48, 0x08); wr(0x4e, 0x47);
    d->isa_addr = 0xe0000; d->eval();
    CHECK(!d->isa_to_pci, "lower BIOS stays on ISA");
}

// Sections 4.1.9-4.1.12 and 4.1.21-4.1.23: MEMCS#.
static void test_memcs() {
    reset();
    auto cs = [](uint32_t a, bool w) {
        d->pci_addr = a; d->pci_write = w; d->eval(); return int(d->memcs);
    };
    CHECK(!cs(0, false), "off at reset");
    wr(0x44, 0x10);
    CHECK(cs(0, 0) && cs(0x7ffff, 1) && !cs(0x80000, 0) && !cs(0xa0000, 0)
          && !cs(0xc0000, 0) && !cs(0xf0000, 0), "master enable alone");
    CHECK(cs(0x100000, 0) && cs(0x1fffff, 0) && !cs(0x200000, 0), "47h=0");
    wr(0x47, 0x03);                                     // top 8 MB
    CHECK(cs(0x7fffff, 0) && !cs(0x800000, 0), "top of memory");
    wr(0x45, 0x20); wr(0x46, 0x2f);                     // hole 2 MB - 3 MB
    CHECK(cs(0x1fffff, 0) && !cs(0x200000, 0) && !cs(0x2fffff, 1)
          && cs(0x300000, 0), "hole");
    wr(0x47, 0xff);
    CHECK(cs(0x1fffffff, 0) && !cs(0x20000000, 0), "512 MB");
    wr(0x44, 0x11);
    CHECK(cs(0x80000, 0) && !cs(0x80000, 1), "512-640K read");
    wr(0x44, 0x1a);
    CHECK(!cs(0x9ffff, 0) && cs(0x9ffff, 1) && cs(0xfffff, 1)
          && !cs(0xf0000, 0), "write enables");
    // twelve 16 KB segments from C0000h: RE and WE pairs in 54h-56h
    for (int seg = 0; seg < 12; seg++)
        for (int we = 0; we < 2; we++) {
            wr(0x54, 0); wr(0x55, 0); wr(0x56, 0);
            wr(0x54 + seg / 4, 1 << (2 * (seg % 4) + we));
            for (int other = 0; other < 12; other++) {
                const uint32_t a = 0xc0000 + 0x4000 * other;
                CHECK(cs(a, 0) == (other == seg && !we)
                      && cs(a + 0x3fff, 1) == (other == seg && we),
                      "segment %d we %d probe %d", seg, we, other);
            }
        }
    wr(0x44, 0x0f);
    CHECK(!cs(0, 0) && !cs(0x100000, 0), "master disable");
}

// Sections 4.1.18, 4.1.19: BIOS ranges and aliases.
static void test_bios() {
    reset();
    auto hit = [](uint32_t a) {
        d->pci_addr = a; d->eval(); return d->bios_hit ? 1 + d->bios_positive : 0;
    };
    for (uint32_t a : {0xf0000u, 0xfffffu, 0xffff0000u, 0xfffffff0u,
                       0xffef0000u, 0xffefffffu})
        CHECK(hit(a) == 2, "upper %08x positive at reset", a);
    for (uint32_t a : {0xe0000u, 0xfffe0000u, 0xfff80000u, 0xd0000u, 0x1f0000u})
        CHECK(hit(a) == 0, "%08x not BIOS at reset", a);
    wr(0x4d, 0x00);
    CHECK(hit(0xf0000) == 1, "subtractive without 4Dh bit 6");
    wr(0x4d, 0x40); wr(0x44, 0x10);
    CHECK(hit(0xf0000) == 1, "subtractive with MEMCS#");
    wr(0x44, 0); wr(0x4e, 0x47);
    for (uint32_t a : {0xe0000u, 0xeffffu, 0xfffe0000u, 0xffee0000u})
        CHECK(hit(a) == 2, "lower %08x", a);
    wr(0x4e, 0x87);
    for (uint32_t a : {0xfff80000u, 0xfffdffffu})
        CHECK(hit(a) == 2, "extended %08x", a);
    CHECK(hit(0xfff7ffff) == 0 && hit(0xfffe0000) == 0, "extended bounds");
}

// Table 5-19 and sections 4.1.19, 4.1.20, 4.1.24, 4.1.25: I/O decode.
enum { RTC = 1, KBC = 2, IDE = 4, FDC = 8, COMA = 16, COMB = 32, LPT = 64,
       P92 = 128, PAGE = 256, RAM = 512, TIMER = 1024, SG = 2048 };
static int io(int a, bool w = false) {
    d->io_addr = a; d->io_write = w; d->eval();
    return d->cs_rtc * RTC | d->cs_kbc * KBC | d->cs_ide * IDE | d->cs_fdc * FDC
         | d->cs_com_a * COMA | d->cs_com_b * COMB | d->cs_lpt * LPT
         | d->cs_port92 * P92 | d->cs_cfg_page * PAGE | d->cs_cfg_ram * RAM
         | d->cs_bios_timer * TIMER | d->cs_sg * SG;
}
static void test_io() {
    reset();                               // 4Eh=07h, 4Fh=4Fh
    for (int a = 0x70; a < 0x78; a++) CHECK(io(a) == RTC, "rtc %x", a);
    for (int a : {0x60, 0x62, 0x64, 0x66}) CHECK(io(a) == KBC, "kbc %x", a);
    CHECK(io(0x61) == 0, "port 61h is not the keyboard");
    for (int a = 0x3f2; a <= 0x3f7; a++) CHECK(io(a) == FDC, "fdc %x", a);
    CHECK(io(0x3f0) == 0 && io(0x3f1) == 0, "3F0h needs bit 3");
    CHECK(io(0x92) == P92, "port 92h");
    for (int a = 0x3bc; a <= 0x3bf; a++) CHECK(io(a) == LPT, "lpt1 %x", a);
    CHECK(io(0x3f8) == 0 && io(0x1f0) == 0 && io(0x800) == 0, "disabled");
    wr(0x4e, 0x1f);
    CHECK(io(0x3f0) == FDC && io(0x3f1) == FDC, "bit 3");
    for (int a = 0x1f0; a <= 0x1f7; a++) CHECK(io(a) == IDE, "ide %x", a);
    CHECK(io(0x3f6) == IDE && io(0x3f7) == IDE, "ide wins 3F6h/3F7h");
    wr(0x4e, 0x3f);
    CHECK(io(0x170) == IDE && io(0x376) == IDE && io(0x370) == FDC
          && io(0x1f0) == 0 && io(0x3f0) == 0, "secondary");
    wr(0x4f, 0x90);                        // A=COM1, B=COM1, LPT2
    CHECK(io(0x3f8) == COMA, "same address: port B off");
    CHECK(io(0x378) == LPT && io(0x37f) == LPT && io(0x3bc) == 0, "lpt2");
    wr(0x4f, 0xa4);                        // A=COM1, B=COM2, LPT3, cfg RAM
    CHECK(io(0x3ff) == COMA && io(0x2f8) == COMB && io(0x278) == LPT, "com/lpt3");
    CHECK(io(0x800) == RAM && io(0x8ff) == RAM && io(0x900) == 0, "cfg ram");
    CHECK(io(0xc00, true) == PAGE && io(0xc00, false) == 0, "page is write only");
    CHECK(io(0x92) == 0, "port 92h off");
    wr(0x4f, 0xf0);
    CHECK(io(0x378) == 0 && io(0x3bc) == 0, "lpt off");
    CHECK(io(0x78) == 0, "timer off at reset");
    wr(0x80, 0x0079, 2);
    CHECK(io(0x78) == TIMER && io(0x7b) == TIMER && io(0x7c) == 0, "timer");
    wr(0x80, 0x1231, 2);
    CHECK(io(0x1230) == TIMER && io(0x78) == 0, "relocated timer");
    CHECK(io(0x410) == SG && io(0x43f) == SG && io(0x40b) == 0 && io(0x440) == 0,
          "scatter/gather");
    wr(0x57, 0x0a);
    CHECK(io(0xa10) == SG && io(0x410) == 0, "relocated S/G");
}

// Section 5.2.2. Requesters: SIO=0, REQ0#=1, CPUREQ#=2, REQ1#=3.
static void idle(int n) { d->frame = 0; d->irdy = 0; for (int i = 0; i < n; i++) tick(); }
static int who() {
    for (int i = 0; i < 4; i++) if (d->arb_gnt == 1 << i) return i;
    return d->arb_gnt ? -2 : -1;
}
static void test_arbiter_fixed() {                        // Table 5-2
    const int order[8][4] = {{0, 1, 2, 3}, {1, 0, 2, 3}, {0, 1, 3, 2},
                             {1, 0, 3, 2}, {2, 3, 0, 1}, {2, 3, 1, 0},
                             {3, 2, 0, 1}, {3, 2, 1, 0}};
    for (int mode = 0; mode < 8; mode++) {
        reset();
        wr(0x42, mode);
        int req = 0xf;
        for (int k = 0; k < 4; k++) {
            d->arb_req = req; idle(3);
            CHECK(who() == order[mode][k], "mode %d place %d: %d", mode, k, who());
            req &= ~(1 << order[mode][k]);
        }
        d->arb_req = 0; idle(3);
        CHECK(who() == -1, "no request");
    }
    reset();
    idle(3);
    wr(0x41, 0x04);
    idle(3);
    CHECK(who() == 2, "parked on the CPU");
}
static void transaction() {
    d->frame = 1; tick(); d->irdy = 1; d->frame = 0; tick(); idle(3);
}
static void test_arbiter_rotate() {                       // Table 5-3
    reset();
    wr(0x42, 0x00);
    wr(0x42, 0x70);                        // all banks rotate, from mode 0
    d->arb_req = 0xf; idle(3);
    // SIOGNT#, CPUGNT#, GNT0#, GNT1#, then again
    const int seq[] = {0, 2, 1, 3, 0, 2, 1, 3, 0, 2, 1, 3};
    for (int i = 0; i < 12; i++) {
        CHECK(who() == seq[i], "step %d: %d", i, who());
        transaction();
    }
    // Moving the grant on an idle bus leaves one clock without any.
    reset();
    d->arb_req = 1; idle(3);
    CHECK(who() == 0, "SIO alone");
    d->arb_req = 2; tick();
    CHECK(who() == -1, "gap");
    tick();
    CHECK(who() == 1, "REQ0 after the gap");
}

// Section 5.7.2: one count per 8 SYSCLKs, frozen at zero.
static void test_timer() {
    auto measure = [](int counts) {
        const int at = d->timer_count;
        while (d->timer_count == at) tick();
        int clocks = 0;
        for (int i = 0; i < counts; i++) {
            const int v = d->timer_count;
            while (d->timer_count == v) { tick(); clocks++; }
        }
        return clocks;
    };
    auto load = [](int v, int be) {
        d->timer_we = be; d->timer_wdata = v; tick(); d->timer_we = 0;
    };
    reset();
    load(0x0105, 3);
    CHECK(d->timer_count == 0x0105, "load");
    CHECK(measure(10) == 320, "PCICLK/4 then /8");
    load(0x77, 1);
    CHECK((d->timer_count & 0xff) == 0x77 && d->timer_count >> 8 == 0, "low byte");
    wr(0x4d, 0x41);                        // divide by 3
    load(100, 3);
    CHECK(measure(10) == 240, "PCICLK/3 then /8");
    load(3, 3);
    for (int i = 0; i < 1000; i++) tick();
    CHECK(d->timer_count == 0, "frozen at zero");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    test_registers();
    test_isa_table();
    test_memcs();
    test_bios();
    test_io();
    test_arbiter_fixed();
    test_arbiter_rotate();
    test_timer();
    std::printf("%s: %d checks, %d failures\n", failures ? "FAIL" : "PASS",
                checks, failures);
    d.reset();                             // before Verilator's context goes
    return failures != 0;
}
