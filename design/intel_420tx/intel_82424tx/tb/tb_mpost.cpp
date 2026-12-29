// The path to memory (arbiter, second level cache, posting buffer) with a
// processor and a PCI master on a few lines: every read returns the last value
// written, a PCI write is in memory when done, after a flush all of memory is
// right, and both make progress. Every cache size and policy, with the SRAMs
// random at power-on.
#include "Vmpost_top.h"
#include "sram_model.h"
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
static SramModel *sram;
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

static uint32_t span = 0x4000;               // dwords of one cache size
static void start(Req &r) {
    r.on = true; r.we = std::rand() % 2; r.age = 0;
    r.addr = std::rand() % 24 + span * (std::rand() % 3);
    r.data = uint32_t(std::rand()) * 2654435761u;
    r.be = r.we ? 1 + std::rand() % 15 : 15;
}

static uint32_t read_data;
static int thru_checks;

// One clock; says who finished.
static void clock_(bool &h, bool &t, bool &f) {
    static uint32_t hit_data;
    static bool hit_before;
    auto srams = [&] { sram->read(*d); };
    srams();
    d->v_ok = 1;
    d->v_row = d->v_addr >> 4 & 7;
    d->done = 0;
    srams();
    if (d->req) {
        if (wait_ < 0) wait_ = 2 + std::rand() % 5;       // DRAM takes clocks
        if (--wait_ <= 0) {
            d->done = 1;
            d->m_rdata = mem[d->addr];
            if (d->we) mem[d->addr] = merge(mem[d->addr], d->wdata, d->be);
            CHECK(d->row == (d->addr >> 2 & 7),
                  "row with its address");
            wait_ = -1;
        }
    }
    srams();
    h = d->h_done; t = d->t_done; f = d->flush_done;
    read_data = d->rdata;
    if (hit_before) CHECK(!d->coe_n && d->cd_o == hit_data, "a hit stays on HD a clock");
    hit_before = h && !d->h_we && !d->coe_n;
    hit_data = d->cd_o;
    sram->write(*d);
}
static void edge() { d->clk = 1; d->eval(); d->clk = 0; d->eval(); }

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::srand(82424);
    d = std::make_unique<Vmpost_top>();
    sram = new SramModel;
    d->rst_n = 0; edge(); edge();
    d->rst_n = 1;
    bool h, t, f;
    for (int round = 0; round < 64; round++) {
        const unsigned size = round % 4, wb = round >> 2 & 1, fast = round >> 3 & 1;
        span = 0x4000u << size;
        d->post_en = round >> 4 & 1; d->raw_en = round >> 5 & 1;
        // flush under the old policy, as software must, then invalidate all
        // of the new size
        cpu.on = pci.on = false; d->h_req = 0; d->t_req = 0; d->hold = 0;
        auto flush = [&] {
            d->flush_req = 1;
            for (int n = 0; ; n++) {
                clock_(h, t, f); edge();
                if (f) break;
                if (n > 2000000) { CHECK(false, "flush hangs"); break; }
            }
            d->flush_req = 0;
        };
        flush();
        d->scc = 0x20 | size << 6 | wb << 1 | fast << 2;
        flush();
        for (int i = 0; i < 20; i++) { clock_(h, t, f); edge(); }
        CHECK(d->empty, "drained");
        for (auto &kv : flat) CHECK(mem[kv.first] == kv.second, "memory after flush");
        d->scc = d->scc | 1;
        for (int clk = 0; clk < 6000; clk++) {
            if (!cpu.on && std::rand() % 2) start(cpu);
            if (!pci.on && std::rand() % 8 == 0) start(pci);
            d->h_req = cpu.on; d->h_we = cpu.we; d->h_addr = cpu.addr;
            d->h_be = cpu.be; d->h_wdata = cpu.data; d->h_row = cpu.addr >> 2 & 7;
            d->h_alloc = !cpu.we && (cpu.addr & 1);
            d->t_req = pci.on; d->t_we = pci.we; d->t_addr = pci.addr;
            d->t_be = pci.be; d->t_wdata = pci.data; d->t_row = pci.addr >> 2 & 7;
            if (hold_for > 0) hold_for--;
            else if (std::rand() % 60 == 0) hold_for = std::rand() % 20;
            d->hold = hold_for > 0;
            const bool fresh = cpu.on && cpu.age == 0 && d->hold;
            clock_(h, t, f);
            if (fresh) began_held = true;
            if (!d->hold) began_held = false;
            if (cpu.on && h) {
                CHECK(!began_held, "nothing new starts while PCI data waits");
                if (cpu.we) {
                    flat[cpu.addr] = merge(flat[cpu.addr], cpu.data, cpu.be);
                    posted += !d->empty;
                } else {
                    CHECK(read_data == flat[cpu.addr], "processor reads its last write");
                    reads_around += !d->empty;
                }
                cpu.on = false;
            }
            if (pci.on && t) {
                CHECK(d->empty, "memory holds what was written before");
                if (pci.we) {
                    flat[pci.addr] = merge(flat[pci.addr], pci.data, pci.be);
                    CHECK((mem[pci.addr] & (pci.be & 1 ? 0xFFu : 0u))
                          == (flat[pci.addr] & (pci.be & 1 ? 0xFFu : 0u)),
                          "a PCI write is in memory");
                } else {
                    CHECK(read_data == flat[pci.addr], "PCI reads them");
                }
                thru_checks++;
                pci.on = false;
            }
            CHECK(++cpu.age < 300 || !cpu.on, "processor progresses");
            CHECK(++pci.age < 300 || !pci.on, "PCI progresses");
            edge();
        }
        // finish what is in flight
        d->h_req = cpu.on; d->t_req = pci.on;   // not the finished ones again
        for (int i = 0; i < 1000 && (cpu.on || pci.on); i++) {
            d->hold = 0;
            clock_(h, t, f);
            if (cpu.on && h) {
                if (cpu.we) flat[cpu.addr] = merge(flat[cpu.addr], cpu.data, cpu.be);
                cpu.on = false;
            }
            if (pci.on && t) {
                if (pci.we) flat[pci.addr] = merge(flat[pci.addr], pci.data, pci.be);
                pci.on = false;
            }
            edge();
            d->h_req = cpu.on; d->t_req = pci.on;
        }
    }
    std::printf("posted %d, around %d, PCI %d\n", posted, reads_around, thru_checks);
    CHECK(posted > 500 && reads_around > 100 && thru_checks > 5000,
          "posting, reading around and PCI traffic");
    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    delete sram;
    d.reset();
    return fails != 0;
}
