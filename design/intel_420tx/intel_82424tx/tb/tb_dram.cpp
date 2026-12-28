// cdc_dram against the DRAM model: random traffic checked against a flat copy,
// page mode, refresh rate and the clock counts of spec/spec.md.
#include "Vcdc_dram.h"
#include "verilated.h"
#include "dram_model.h"
#include <cstdlib>
#include <memory>

static std::unique_ptr<Vcdc_dram> d;
static DramModel m;
static int checks, fails;
static long clocks;
static uint32_t md_write, md_read;       // what MD is driven with; what MSTB# took
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } } while (0)

static void tick() {
    d->eval();
    const uint32_t md = m.clock(d->ras_n, d->cas_n, d->we_n, d->ma,
                                d->we_n ? 0xFFFFFFFFu : md_write);
    if (!d->mstb_n && d->we_n) md_read = md;
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    clocks++;
}
struct Acc { uint32_t data; int clocks; };
static Acc access(bool we, uint32_t addr, int row, unsigned be = 0xF,
                  uint32_t v = 0, bool code = false) {
    d->req = 1; d->we = we; d->code = code; d->addr = addr >> 2; d->row = row;
    d->be = be; md_write = v;
    int n = 0;
    for (;; n++) {
        d->eval();
        if (d->done) break;
        if (n > 40) { CHECK(false, "request hangs"); break; }
        tick();
    }
    Acc r{md_read, n};
    tick();
    d->req = 0;
    return r;
}
static void reset() {
    d->rst_n = 0; d->req = 0; d->page_write = 0; d->page_code = 0;
    d->page_read = 0; d->refresh_off = 0; d->cas_wait = 0; d->mhz33 = 1;
    for (int i = 0; i < 4; i++) { d->clk = 1; d->eval(); d->clk = 0; d->eval(); }
    d->rst_n = 1;
    m = DramModel();
    clocks = 0;
    for (int i = 0; i < 4; i++) tick();
}

static void test_timing() {
    reset();
    d->refresh_off = 1;
    // Closed page: address, RAS, hold, column, CAS, done.
    CHECK(access(false, 0x1000, 0).clocks == 5, "read, page mode off");
    for (int i = 0; i < 4; i++) tick();
    CHECK(access(false, 0x1004, 0).clocks == 5, "no page left open");
    d->page_read = 1;
    access(false, 0x1000, 0);
    CHECK(access(false, 0x1008, 0).clocks == 3, "page hit: column, CAS, done");
    CHECK(access(false, 0x2000, 0).clocks == 6, "page miss: one clock to close the page");
    d->cas_wait = 1;
    CHECK(access(false, 0x2004, 0).clocks == 4, "58h bit 0 adds a clock");
    d->cas_wait = 0;
    d->page_read = 0; d->page_code = 1;
    access(false, 0x3000, 1, 0xF, 0, true);
    CHECK(access(false, 0x3004, 1, 0xF, 0, true).clocks == 3, "code page mode");
    access(false, 0x3008, 1);
    CHECK(access(false, 0x300C, 1).clocks > 3, "data reads close the page");
    d->page_code = 0; d->page_write = 1;
    access(true, 0x3000, 1, 0xF, 1);
    CHECK(access(true, 0x3004, 1, 0xF, 2).clocks == 3, "write page mode");
    CHECK(m.errors == 0, "DRAM timing");
}

static void test_data(int cas_wait, int pages) {
    reset();
    d->cas_wait = cas_wait;
    d->page_write = pages & 1; d->page_code = pages >> 1 & 1;
    d->page_read = pages >> 2 & 1;
    std::map<uint32_t, uint32_t> flat;
    // Five rows of 32 MB each: the whole address is the row's.
    uint32_t base[4] = {0x0000000, 0x0001000, 0x0FFF000, 0x1234000};
    for (int i = 0; i < 3000; i++) {
        uint32_t a = base[std::rand() % 4] + 4 * (std::rand() % 16);
        int row = (a >> 25) % 5;
        a = (a & ~0u);
        if (std::rand() & 1) {
            unsigned be = 1 + std::rand() % 15;
            uint32_t v = uint32_t(std::rand()) * 2654435761u;
            access(true, a, row, be, v);
            for (int b = 0; b < 4; b++)
                if (be >> b & 1)
                    flat[a] = (flat[a] & ~(0xFFu << 8 * b)) | (v & 0xFFu << 8 * b);
        } else {
            uint32_t got = access(false, a, row, 0xF, 0, std::rand() & 1).data;
            CHECK(got == flat[a], "read back");
        }
        for (int k = std::rand() % 3; k > 0; k--) tick();
    }
    CHECK(m.errors == 0, "DRAM timing");
    long due = clocks / 520;
    CHECK(m.refreshes >= due - 1 && m.refreshes <= due + 1, "one refresh per 15.6 us");
}

static void test_refresh() {
    reset();
    for (int i = 0; i < 52000; i++) tick();
    CHECK(m.refreshes == 99 || m.refreshes == 100, "33 MHz: every 520 clocks");
    reset();
    d->mhz33 = 0;
    for (int i = 0; i < 39000; i++) tick();
    CHECK(m.refreshes == 99 || m.refreshes == 100, "25 MHz: every 390 clocks");
    reset();
    d->refresh_off = 1;
    for (int i = 0; i < 2000; i++) tick();
    CHECK(m.refreshes == 0, "55h bit 2 turns refresh off");
    reset();                             // an open page across many intervals
    d->page_read = 1;
    access(false, 0x1000, 2);
    for (int i = 0; i < 9000; i++) tick();
    CHECK(m.refreshes > 15 && m.errors == 0, "refresh closes the page");
}

// A BIOS sizes a row by writing at power-of-two offsets and looking for the
// alias. Each part width must alias where its size says.
static void test_sizing() {
    reset();
    for (int width = 9; width <= 11; width++) {
        reset();
        m.width[0] = width;
        uint32_t size = 8u << 2 * width;        // two banks of 4-byte words
        access(true, 0, 0, 0xF, 0x55AA0000u + width);
        for (uint32_t off = 8; off < size; off <<= 1) {
            access(true, off, 0, 0xF, off);
            CHECK(access(false, 0, 0).data == 0x55AA0000u + width, "no alias yet");
        }
        access(true, size, 0, 0xF, 0x12345678);
        if (width < 11)
            CHECK(access(false, 0, 0).data == 0x12345678, "wraps at its size");
    }
    reset();
    m.width[1] = 0;
    access(true, 0x40, 1, 0xF, 0);
    CHECK(access(false, 0x40, 1).data == 0xFFFFFFFF, "empty row reads ones");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = std::make_unique<Vcdc_dram>();
    std::srand(1992);
    test_timing();
    for (int w = 0; w < 2; w++)
        for (int pages = 0; pages < 8; pages++) test_data(w, pages);
    test_refresh();
    test_sizing();
    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails != 0;
}
