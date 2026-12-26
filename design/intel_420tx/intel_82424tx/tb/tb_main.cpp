// Testbench of the 82424TX register and decode core. Expected values are typed
// from the sources named in spec/spec.md, not computed from the RTL.
#include "Vintel_82424tx_core.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <memory>
#include <string>

static std::unique_ptr<Vintel_82424tx_core> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } } while (0)

static void tick() { d->clk = 1; d->eval(); d->clk = 0; d->eval(); }
static void reset() {
    d->rst_n = 0; d->io_req = 0; d->ev_target_abort = 0; d->ev_master_abort = 0; d->ev_shutdown = 0;
    d->smiact = 0; d->mem_we = 0; d->mem_code = 0; d->mem_addr = 0;
    tick(); tick(); d->rst_n = 1; tick();
}
struct Io { bool claim, fwd; uint8_t data; uint32_t ad; };
static Io io(bool we, uint16_t port, uint8_t v = 0) {
    d->io_req = 1; d->io_we = we; d->io_addr = port; d->io_wdata = v; d->eval();
    Io r{bool(d->io_claim), bool(d->cfg_fwd), uint8_t(d->io_rdata), d->cfg_ad};
    tick(); d->io_req = 0; d->eval();
    return r;
}
static void outb(uint16_t p, uint8_t v) { io(true, p, v); }
static uint8_t inb(uint16_t p) { return io(false, p).data; }
static void open_cfg() { outb(0xCF8, 0x10); }
static void cw(uint8_t off, uint8_t v) { outb(0xC000 | off, v); }
static uint8_t cr(uint8_t off) { return inb(0xC000 | off); }

struct Dec { bool dram; int row; bool cache; };
static Dec mem(uint32_t a, bool we = false, bool code = false, bool smm = false) {
    d->mem_addr = a; d->mem_we = we; d->mem_code = code; d->smiact = smm; d->eval();
    return {bool(d->mem_to_dram), int(d->mem_row), bool(d->mem_cacheable)};
}

static void test_config_access() {                      // 82434LX 3.1, 3.2.1
    reset();
    CHECK(inb(0xCF8) == 0 && inb(0xCFA) == 0 && inb(0xCF9) == 0, "reset values");
    Io r = io(false, 0xC000);
    CHECK(!r.claim && !r.fwd, "space closed: C000h is ordinary I/O");
    outb(0xCF8, 0x1F);
    CHECK(inb(0xCF8) == 0x1E, "key and function, bit 0 reserved");
    r = io(false, 0xC000);
    CHECK(r.claim && !r.fwd && r.data == 0x86, "own registers at C0xxh");
    // Type 0: device 3, function 7, register 44h selects AD19.
    r = io(false, 0xC344);
    CHECK(!r.claim && r.fwd, "other devices are forwarded");
    CHECK(r.ad == ((1u << 19) | (7u << 8) | 0x44), "type 0 address");
    outb(0xCF8, 0x10);
    CHECK(io(false, 0xCF04).ad == ((1u << 31) | 0x04), "device 15 is AD31");
    CHECK(io(false, 0xC1FE).ad == ((1u << 17) | 0xFC), "device 1, dword address");
    outb(0xCFA, 0x02);
    CHECK(io(false, 0xC508).ad == ((2u << 16) | (5u << 11) | 0x08 | 1), "type 1 address");
    CHECK(io(false, 0xC000).claim, "own registers stay with a bus number set");
    outb(0xCF8, 0x0E);
    CHECK(!io(false, 0xC000).claim, "key 0 closes the space");
}

static void test_turbo_reset() {                        // 82434LX 3.1.3
    reset();
    outb(0xCF9, 0x01);
    CHECK(d->deturbo && !d->cpurst_req && !d->init_req, "deturbo only");
    outb(0xCF9, 0x04);
    CHECK(d->init_req && !d->cpurst_req, "0 to 1 on RCPU without SHRE: INIT");
    tick();
    CHECK(!d->init_req, "a pulse");
    outb(0xCF9, 0x04);
    CHECK(!d->init_req, "no new edge");
    outb(0xCF9, 0x02);
    outb(0xCF9, 0x06);
    CHECK(d->cpurst_req && !d->init_req && inb(0xCF9) == 0x06, "hard reset");
}

// Offset, reset value, value after writing 00h, value after writing FFh.
struct Reg { uint8_t off, rst, zero, ones; };
static const Reg regs[] = {
    {0x00, 0x86, 0x86, 0x86}, {0x01, 0x80, 0x80, 0x80}, {0x02, 0x83, 0x83, 0x83},
    {0x03, 0x04, 0x04, 0x04}, {0x04, 0x06, 0x04, 0x46}, {0x05, 0x00, 0x00, 0x01},
    {0x06, 0x40, 0x40, 0x40}, {0x07, 0x02, 0x02, 0x02}, {0x08, 0x00, 0x00, 0x00},
    {0x09, 0x00, 0x00, 0x00}, {0x0A, 0x00, 0x00, 0x00}, {0x0B, 0x06, 0x06, 0x06},
    {0x0D, 0x20, 0x00, 0xF0}, {0x50, 0x40, 0x40, 0x45}, {0x51, 0x80, 0x00, 0xC0},
    {0x52, 0xE0, 0xE0, 0xFF}, {0x53, 0x00, 0x00, 0x0B}, {0x54, 0x00, 0x00, 0x07},
    {0x55, 0x00, 0x00, 0xFF}, {0x56, 0x00, 0x00, 0xFF}, {0x58, 0x00, 0x00, 0x01},
    {0x59, 0x0F, 0x00, 0x77}, {0x5A, 0x00, 0x00, 0x77}, {0x5F, 0x00, 0x00, 0x77},
    {0x60, 0x02, 0x00, 0xFF}, {0x64, 0x02, 0x00, 0xFF}, {0x65, 0x00, 0x00, 0x00},
    {0x70, 0x00, 0x00, 0xC7}, {0x71, 0x00, 0x00, 0x00}, {0x80, 0x00, 0x00, 0x00},
};

static void test_registers() {
    for (const Reg &r : regs) {
        reset(); open_cfg();
        const uint8_t a = cr(r.off); cw(r.off, 0x00);
        const uint8_t b = cr(r.off); cw(r.off, 0xFF);
        const uint8_t c = cr(r.off);
        const bool ok = a == r.rst && b == r.zero && c == r.ones;
        if (!ok) std::printf("  reg %02x: %02x %02x %02x\n", r.off, a, b, c);
        CHECK(ok, "reset, write 00h, write FFh");
    }
}

static void test_status() {                             // 82434LX 3.2.5
    reset(); open_cfg();
    d->ev_master_abort = 1; tick(); d->ev_master_abort = 0;
    d->ev_target_abort = 1; tick(); d->ev_target_abort = 0;
    CHECK(cr(0x07) == 0x32, "both aborts recorded");
    cw(0x07, 0x20);
    CHECK(cr(0x07) == 0x12, "writing 1 clears that bit only");
    cw(0x07, 0x10);
    CHECK(cr(0x07) == 0x02, "all clear");
}

static void test_smram_lock() {
    reset(); open_cfg();
    cw(0x57, 0x48);
    CHECK(cr(0x57) == 0x48, "open and enabled");
    cw(0x57, 0x58);
    CHECK(cr(0x57) == 0x18, "locking closes the open bit");
    cw(0x57, 0x60);
    CHECK(cr(0x57) == 0x38, "locked: only the close bit changes");
    cw(0x57, 0x00);
    CHECK(cr(0x57) == 0x18, "still locked");
    reset(); open_cfg();
    CHECK(cr(0x57) == 0x00, "reset unlocks");
}

// DRAM rows of 4, 4, 0, 8 and 16 MB.
static void populate() {
    cw(0x60, 4); cw(0x61, 8); cw(0x62, 8); cw(0x63, 16); cw(0x64, 32);
}

static void test_rows() {                               // 82434LX 3.2.20
    reset(); open_cfg(); populate();
    struct { uint32_t a; bool dram; int row; } t[] = {
        {0x00000000, true, 0}, {0x003FFFFF, true, 0}, {0x00400000, true, 1},
        {0x007FFFFF, true, 1}, {0x00800000, true, 3}, {0x00FFFFFF, true, 3},
        {0x01000000, true, 4}, {0x01FFFFFF, true, 4}, {0x02000000, false, 0},
        {0x10000000, false, 0}, {0xFFFF0000, false, 0},
    };
    for (auto &x : t) {
        const Dec m = mem(x.a);
        CHECK(m.dram == x.dram && (!x.dram || m.row == x.row), "row select");
    }
    cw(0x64, 160);
    CHECK(mem(0x09FFFFFF).dram && !mem(0x0A000000).dram, "160 MB top");
}

static void test_pam() {                                // 82434LX 3.2.19
    reset(); open_cfg(); populate(); cw(0x50, 0x04);
    CHECK(mem(0x00000000).dram && mem(0x0007FFFF).cache, "base memory");
    CHECK(mem(0x00080000).dram && mem(0x0009FFFF).cache, "512-640K is on");
    CHECK(!mem(0x000A0000).dram && !mem(0x000BFFFF, true).dram, "video is PCI");
    CHECK(!mem(0x000C0000).dram && !mem(0x000F0000).dram, "ROM area is PCI");
    CHECK(mem(0x00100000).dram, "extended memory");

    // Each segment with its register and nibble.
    struct { uint32_t base, size; uint8_t reg; int shift; } seg[] = {
        {0x80000, 0x20000, 0x59, 0}, {0xF0000, 0x10000, 0x59, 4},
        {0xC0000, 0x4000, 0x5A, 0}, {0xC4000, 0x4000, 0x5A, 4},
        {0xC8000, 0x4000, 0x5B, 0}, {0xCC000, 0x4000, 0x5B, 4},
        {0xD0000, 0x4000, 0x5C, 0}, {0xD4000, 0x4000, 0x5C, 4},
        {0xD8000, 0x4000, 0x5D, 0}, {0xDC000, 0x4000, 0x5D, 4},
        {0xE0000, 0x4000, 0x5E, 0}, {0xE4000, 0x4000, 0x5E, 4},
        {0xE8000, 0x4000, 0x5F, 0}, {0xEC000, 0x4000, 0x5F, 4},
    };
    for (auto &s : seg) {
        for (int i = 0; i < 7; i++) cw(0x59 + i, 0);
        cw(s.reg, 0x1 << s.shift);                      // read only
        CHECK(mem(s.base).dram && !mem(s.base, true).dram, "read only");
        CHECK(mem(s.base + s.size - 1).dram, "to the end of the segment");
        for (auto &o : seg)
            if (o.base != s.base) CHECK(!mem(o.base).dram, "no other segment");
        cw(s.reg, 0x2 << s.shift);                      // write only
        CHECK(!mem(s.base).dram && mem(s.base, true).dram, "write only");
        CHECK(!mem(s.base, true).cache, "writes are never line fills");
        cw(s.reg, 0x3 << s.shift);
        CHECK(mem(s.base).dram && mem(s.base, true).dram && !mem(s.base).cache,
              "read/write, not cacheable");
        cw(s.reg, 0x7 << s.shift);
        CHECK(mem(s.base).cache && mem(s.base, false, true).cache, "cacheable");
        cw(s.reg, 0x5 << s.shift);                      // protected, cacheable
        CHECK(mem(s.base, false, true).cache && !mem(s.base).cache,
              "cached for code reads only");
    }
    cw(0x50, 0x00);
    CHECK(!mem(0x1000).cache && mem(0x1000).dram, "FLCE off: no KEN#");
}

static void test_smram() {                              // 82434LX 3.2.24
    reset(); open_cfg(); populate(); cw(0x50, 0x04);
    cw(0x57, 0x08);                                     // enabled, not open
    CHECK(!mem(0xA0000).dram, "outside SMM: the frame buffer");
    CHECK(mem(0xA0000, false, false, true).dram, "SMM data");
    CHECK(mem(0xBFFFF, true, false, true).dram, "SMM write");
    CHECK(!mem(0xA0000, false, true, true).cache, "never cached");
    cw(0x57, 0x28);                                     // close
    CHECK(!mem(0xA0000, false, false, true).dram, "closed: data to PCI");
    CHECK(mem(0xA0000, false, true, true).dram, "closed: code from SMRAM");
    cw(0x57, 0x48);                                     // open
    CHECK(mem(0xA0000).dram && mem(0xA0000, true).dram, "open for POST");
    cw(0x57, 0x40);                                     // open without enable
    CHECK(!mem(0xA0000).dram, "disabled SMRAM has no effect");
}

// The command language of oracle/oracle.c, for oracle/diff.py.
static void script() {
    reset(); open_cfg();
    char line[64], op[4];
    unsigned a, b;
    while (std::fgets(line, sizeof(line), stdin)) {
        a = b = 0;
        if (std::sscanf(line, "%3s %x %x", op, &a, &b) < 1) continue;
        const std::string o = op;
        if (o == "cr") std::printf("%02x\n", cr(a));
        else if (o == "cw") cw(a, b);
        else if (o == "m") {            // 80000h-FFFFFh, 16 KB pieces: rw
            for (uint32_t x = 0x80000; x < 0x100000; x += 0x4000)
                std::printf("%d", mem(x).dram * 2 + mem(x, true).dram);
            std::printf("\n");
        }
    }
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = std::make_unique<Vintel_82424tx_core>();
    if (argc > 1 && std::string(argv[1]) == "script") {
        script(); d.reset(); return 0;
    }
    test_config_access();
    test_turbo_reset();
    test_registers();
    test_status();
    test_smram_lock();
    test_rows();
    test_pam();
    test_smram();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails ? 1 : 0;
}
