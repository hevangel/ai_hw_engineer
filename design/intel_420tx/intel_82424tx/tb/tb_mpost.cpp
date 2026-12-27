// The memory write buffer with a processor and a PCI master on a few lines:
// every processor read returns the last value written, a PCI access finds all
// earlier processor writes in memory, and both make progress.
#include "Vmpost_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <memory>

static std::unique_ptr<Vmpost_top> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    if (fails < 20) std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } \
    } while (0)

static std::map<uint32_t, uint32_t> mem, flat;    // by dword address
static int wait_ = -1, hold_for;
static bool began_held;

static uint32_t merge(uint32_t old, uint32_t v, unsigned be) {
    for (int i = 0; i < 4; i++)
        if (be >> i & 1) old = (old & ~(0xFFu << 8 * i)) | (v & 0xFFu << 8 * i);
    return old;
}

struct Req { bool on = false, we = false; uint32_t addr = 0, data = 0;
             unsigned be = 0; int age = 0; uint32_t expect = 0; };
static Req cpu, pci;
static int reads_around, posted, waited;

static void start(Req &r) {
    r.on = true; r.we = std::rand() % 2; r.age = 0;
    r.addr = std::rand() % 24;
    r.data = uint32_t(std::rand()) * 2654435761u;
    r.be = r.we ? 1 + std::rand() % 15 : 15;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::srand(82424);
    d = std::make_unique<Vmpost_top>();
    d->rst_n = 0;
    for (int i = 0; i < 2; i++) { d->clk = 1; d->eval(); d->clk = 0; d->eval(); }
    d->rst_n = 1;
    for (int clk = 0; clk < 200000; clk++) {
        if (clk % 4000 == 0) { d->post_en = clk / 4000 & 1; d->raw_en = clk / 8000 & 1; }
        if (!cpu.on && std::rand() % 2) start(cpu);
        if (!pci.on && std::rand() % 8 == 0) {
            start(pci);
            pci.addr += std::rand() % 2 ? 0 : 1000;    // shared or its own
        }
        d->h_req = cpu.on; d->h_we = cpu.we; d->h_addr = cpu.addr; d->h_be = cpu.be;
        d->h_wdata = cpu.data; d->h_row = cpu.addr & 7;
        d->t_req = pci.on; d->t_we = pci.we; d->t_addr = pci.addr; d->t_be = pci.be;
        d->t_wdata = pci.data; d->t_row = pci.addr & 7;
        if (hold_for > 0) hold_for--;
        else if (std::rand() % 60 == 0) hold_for = std::rand() % 20;
        d->hold_all = hold_for > 0;
        d->done = 0; d->eval();
        // a processor access that begins under hold does not end under it
        if (cpu.on && cpu.age == 0 && d->hold_all) began_held = true;
        if (!d->hold_all) began_held = false;
        uint32_t read = 0;
        if (d->req) {
            if (wait_ < 0) wait_ = 1 + std::rand() % 5;
            if (--wait_ <= 0) {
                d->done = 1;
                read = mem[d->addr];
                if (d->we) mem[d->addr] = merge(mem[d->addr], d->wdata, d->be);
                CHECK(d->row == (d->addr & 7), "row with its address");
                wait_ = -1;
            }
        }
        d->eval();
        if (cpu.on && d->h_done) {
            CHECK(!began_held, "nothing new starts while PCI data waits");
            if (cpu.we) {
                flat[cpu.addr] = merge(flat[cpu.addr], cpu.data, cpu.be);
                posted += !d->done || d->we == 0 || d->addr != cpu.addr;
            } else {
                CHECK(read == flat[cpu.addr], "processor reads its last write");
                reads_around += !d->empty;
            }
            cpu.on = false;
        }
        if (pci.on && d->t_done) {
            // no processor write is taken while the master waits
            CHECK(d->empty, "memory holds the processor's writes");
            if (pci.we) flat[pci.addr] = merge(flat[pci.addr], pci.data, pci.be);
            else CHECK(read == flat[pci.addr], "PCI reads them");
            pci.on = false;
        }
        CHECK(++cpu.age < 200 || !cpu.on, "processor progresses");
        CHECK(++pci.age < 200 || !pci.on, "PCI progresses");
        d->clk = 1; d->eval(); d->clk = 0; d->eval();
    }
    CHECK(posted > 1000 && reads_around > 100, "posting and reading around");
    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails != 0;
}
