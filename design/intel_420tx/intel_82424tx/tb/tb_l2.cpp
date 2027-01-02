// cdc_l2 against SRAMs full of random bits and a DRAM model: random processor
// and PCI accesses on addresses that collide in the cache, in every size and
// policy, with flushes. A flat copy of memory says what every read must return
// and, after a flush, what DRAM must hold.
#include "Vcdc_l2.h"
#include "sram_model.h"
#include "verilated.h"
#include <cstdio>
#include <map>
#include <memory>

static std::unique_ptr<Vcdc_l2> d;
static SramModel *sram;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    if (fails < 20) std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } \
    } while (0)

static std::map<uint32_t, uint32_t> dram, flat;    // by dword address
static int wait_ = -1, m_reads, m_writes;
static bool done_seen;
static uint32_t cpu_data, pci_data, md;   // on HD, in the 82423TX, from DRAM
static uint32_t hit_data;                 // what a hit left on HD
static bool hit_before;

static uint32_t hd() {
    return !d->coe_n ? sram->q : d->hd_mem ? md : cpu_data;
}
static const uint32_t RAM_TOP = 0x0A000000;        // 160 MB

static uint32_t init_word(uint32_t a) { return a * 0x9E3779B1u ^ 0x5A5A5A5Au; }
static uint32_t &mem(std::map<uint32_t, uint32_t> &m, uint32_t a) {
    auto it = m.find(a);
    if (it == m.end()) it = m.emplace(a, init_word(a)).first;
    return it->second;
}
static uint32_t merge(uint32_t old, uint32_t v, unsigned be) {
    for (int i = 0; i < 4; i++)
        if (be >> i & 1) old = (old & ~(0xFFu << 8 * i)) | (v & 0xFFu << 8 * i);
    return old;
}

// One clock. Returns true when the request or flush ended in it.
static bool tick(uint32_t *got = nullptr) {
    d->m_done = 0;
    sram->read_tags(*d);
    d->v_ok = d->v_addr < RAM_TOP;
    d->v_row = d->v_addr >> 25;
    sram->read_tags(*d);
    if (d->m_req) {
        // DRAM never answers a read in its first clock; a write may be posted
        if (wait_ < 0) wait_ = (d->m_we ? 1 : 2) + std::rand() % 4;
        if (--wait_ <= 0) {
            d->m_done = 1;
            uint32_t a = d->m_addr;
            if (d->m_we) {
                CHECK(a < RAM_TOP / 4, "DRAM write outside memory");
                sram->read_tags(*d);
                CHECK(!d->m_thru || !d->wb_busy, "a line written back is not PCI's");
                mem(dram, a) = merge(mem(dram, a),
                                     d->m_thru ? pci_data : hd(), d->m_be);
                CHECK(d->m_row == (a >> 23), "row of the address written");
                m_writes++;
            } else {
                md = mem(dram, a);
                m_reads++;
            }
            wait_ = -1;
        }
    }
    sram->read_tags(*d);
    bool end = d->done || d->flush_done;
    done_seen = d->done;
    // a hit is read from HD, which the SRAMs hold a clock longer
    CHECK(!(d->hd_mem && !d->coe_n), "one driver of HD");
    if (hit_before) CHECK(!d->coe_n && sram->q == hit_data, "hit data held");
    hit_before = d->done && !d->we && !d->coe_n;
    if (hit_before) hit_data = sram->q;
    if (got && d->done) *got = d->thru || d->coe_n ? md : sram->q;   // PCI: not HD
    sram->write_hd(*d, hd());
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    return end;
}

struct Acc { bool pci, we, alloc; uint32_t addr; unsigned be; uint32_t wdata; };

static int run(const Acc &a, uint32_t *got) {
    d->req = 1; d->we = a.we; d->code = 0; d->alloc = a.alloc; d->thru = a.pci;
    d->addr = a.addr >> 2; d->row = a.addr >> 25; d->be = a.be;
    (a.pci ? pci_data : cpu_data) = a.wdata;
    int n = 1;
    while (!tick(got)) if (++n > 100) { CHECK(false, "request hangs"); break; }
    d->req = 0;
    return n;
}

static void access(const Acc &a) {
    uint32_t got = 0, w = a.addr >> 2;
    run(a, &got);
    if (a.we) mem(flat, w) = merge(mem(flat, w), a.wdata, a.be);
    if (a.we && a.pci) {
        unsigned m = 0;
        for (int i = 0; i < 4; i++) if (a.be >> i & 1) m |= 0xFFu << 8 * i;
        CHECK((mem(dram, w) & m) == (a.wdata & m), "a PCI write is in DRAM");
    }
    if (!a.we) CHECK(got == mem(flat, w), "read returns the last value written");
    for (int i = std::rand() % 3; i > 0; i--) tick();
}

// A flush, with PCI masters breaking in.
static void flush(bool pci_during) {
    d->flush_req = 1;
    int n = 0;
    for (;;) {
        d->req = 0;
        if (pci_during && std::rand() % 2000 == 0) {
            uint32_t addr = (std::rand() % 16) * 0x10000 + 4 * (std::rand() % 64);
            Acc a{true, bool(std::rand() & 1), false, addr, 0xF, uint32_t(std::rand())};
            d->req = 1; d->we = a.we; d->thru = 1; d->alloc = 0; d->addr = addr >> 2;
            d->row = addr >> 25; d->be = a.be; pci_data = a.wdata;
            uint32_t got = 0;
            int k = 0;
            do {
                tick(&got);
                if (++k > 200) { CHECK(false, "PCI hangs in a flush"); break; }
            } while (!done_seen);
            if (a.we) mem(flat, addr >> 2) = a.wdata;
            else CHECK(got == mem(flat, addr >> 2), "PCI read during a flush");
            d->req = 0;
        }
        if (tick()) break;
        if (++n > 2000000) { CHECK(false, "flush hangs"); break; }
    }
    d->flush_req = 0;
    tick();
}

static void same_memory() {
    for (auto &kv : flat) CHECK(mem(dram, kv.first) == kv.second, "DRAM after flush");
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::srand(82424);
    d = std::make_unique<Vcdc_l2>();
    sram = new SramModel;
    d->rst_n = 0; tick(); tick(); d->rst_n = 1;

    for (int round = 0; round < 48; round++) {
        unsigned size = round % 4, wb = round >> 2 & 1, fast = round >> 3 & 1;
        // Change the policy only on a flushed cache, as software must.
        d->scc = 0x20 | size << 6 | wb << 1 | fast << 2;
        flush(false);                                // invalidates it all
        same_memory();
        d->scc = d->scc | 1;
        uint32_t span = 0x10000u << size;
        for (int i = 0; i < 4000; i++) {
            // a few lines, each with several tags, some above the cached range
            uint32_t addr = 4 * (std::rand() % 32)
                            + span * (std::rand() % 5)
                            + (std::rand() % 2 ? 0 : span / 2);
            if (std::rand() % 40 == 0) addr += span * 512;   // beyond the tags
            if (addr >= RAM_TOP) addr %= RAM_TOP;
            bool pci = std::rand() % 4 == 0, we = std::rand() % 3 == 0;
            access({pci, we, !pci && !we && std::rand() % 4 != 0, addr,
                    we ? unsigned(std::rand() % 15 + 1) : 0xFu,
                    uint32_t(std::rand()) * 40503u});
        }
        flush(round % 4 == 1);
        same_memory();
    }

    // Behaviour that the random traffic does not pin down.
    d->scc = 0x20 | 0x80 | 2; flush(false); d->scc |= 1;      // 256 KB, WB
    uint32_t got;
    int r0 = m_reads;
    run({false, false, true, 0x1000, 0xF, 0}, &got);
    CHECK(m_reads == r0 + 4, "a miss fills a line");
    tick();                              // the clock a hit's data stays on HD
    int n = run({false, false, true, 0x1004, 0xF, 0}, &got);
    CHECK(m_reads == r0 + 4 && n == 3, "a hit, 3-1-1-1 setting");
    d->scc |= 4;
    tick();
    n = run({false, false, true, 0x1008, 0xF, 0}, &got);
    CHECK(n == 2, "a hit, 2-1-1-1 setting");
    int w0 = m_writes;
    run({false, true, false, 0x1008, 0xF, 1}, &got);
    mem(flat, 0x1008 >> 2) = 1;
    CHECK(m_writes == w0, "a write-back hit stays in the cache");
    run({false, false, true, 0x41000, 0xF, 0}, &got);
    CHECK(m_writes == w0 + 4, "a dirty line is written back on replacement");
    r0 = m_reads;
    run({true, false, false, 0x81000, 0xF, 0}, &got);
    run({true, false, false, 0x81000, 0xF, 0}, &got);
    CHECK(m_reads == r0 + 2, "PCI reads do not allocate");
    r0 = m_reads;
    run({false, false, true, 0xB0000, 0xF, 0}, &got);
    run({false, false, true, 0xB0000, 0xF, 0}, &got);
    CHECK(m_reads == r0 + 2, "SMRAM is not cached");
    // a PCI master and a dirty line: written back, never read from the SRAMs
    d->scc = 0x20 | 0x80 | 2; flush(false); d->scc |= 1;
    run({false, false, true, 0x3000, 0xF, 0}, &got);
    run({false, true, false, 0x3004, 0xF, 0x1234}, &got);
    mem(flat, 0x3004 >> 2) = 0x1234;
    w0 = m_writes; r0 = m_reads;
    run({true, false, false, 0x3004, 0xF, 0}, &got);
    CHECK(got == 0x1234 && m_writes == w0 + 4 && m_reads == r0 + 1,
          "PCI read of a dirty line: write back, then DRAM");
    w0 = m_writes; r0 = m_reads;
    run({false, false, true, 0x3004, 0xF, 0}, &got);
    CHECK(got == 0x1234 && m_reads == r0, "the line stays, clean");
    run({true, false, false, 0x3004, 0xF, 0}, &got);
    CHECK(m_writes == w0 && m_reads == r0 + 1, "a clean line costs one read");
    run({true, true, false, 0x3008, 0xF, 0x5678}, &got);
    mem(flat, 0x3008 >> 2) = 0x5678;
    CHECK(m_writes == w0 + 1, "PCI write of a clean line");
    r0 = m_reads;
    run({false, false, true, 0x3008, 0xF, 0}, &got);
    CHECK(got == 0x5678 && m_reads == r0 + 4, "which was invalidated");

    d->scc = 0x80; r0 = m_reads;                              // not present
    run({false, false, true, 0x2000, 0xF, 0}, &got);
    CHECK(m_reads == r0 + 1, "no SRAM, straight to DRAM");
    d->flush_req = 1; n = 0;
    while (!tick()) n++;
    d->flush_req = 0;
    CHECK(n == 0, "no SRAM, nothing to flush");

    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    delete sram;
    d.reset();
    return fails != 0;
}
