// Both chips on one PCI bus (amd640_chipset): every access goes through the
// real pins of the two chips. The bench supplies DRAM, L2 SRAM, two IDE
// drives, an ISA DMA device and one external PCI master.
#include "Vamd640_chipset.h"
#include "bench_base.h"
#include "udma_drive.h"
#include "usb_dev.h"
#include <cstring>

static int checks = 0, failures = 0;
#define CHECK(c, ...) do { checks++; if (!(c)) { failures++; \
    std::printf("FAIL %s:%d: ", __FILE__, __LINE__); std::printf(__VA_ARGS__); \
    std::printf("\n"); } } while (0)

struct Drive {
    std::vector<uint16_t> give, got;    // to memory, from memory
    size_t pos = 0, want = 0;
};

struct Sys : BenchT<Vamd640_chipset> {
    Drive drive[2];
    UsbDev *usb = nullptr;
    UdmaDrive *udma = nullptr;          // replaces drive 0
    Sys() {
        d.rst_n = 0; d.clk = 0; d.smiact_n = 1; d.pci_req_n = 0xf;
        d.snoop_done = 1;
        d.ext_frame_n = 1; d.ext_irdy_n = 1; d.ext_devsel_n = 1;
        d.ext_trdy_n = 1; d.ext_stop_n = 1; d.ext_cbe_n = 0xf;
        d.inta_n = 1; d.pirq_n = 0xf; d.pwrbtn_n = 1;
        step = [this] { tick(); };
        for (int i = 0; i < 4; i++) tick();
        d.rst_n = 1;
        tick();
    }
    void tick() {
        uint32_t dd = 0;
        int rq = 0;
        for (int c = 0; c < 2; c++) {
            Drive &v = drive[c];
            if (v.pos < v.want) rq |= 1 << c;
            if (v.pos < v.give.size()) dd |= uint32_t(v.give[v.pos]) << 16 * c;
        }
        if (udma) {
            d.eval();
            static uint16_t udd = 0;
            int q = 0, rdy = 0;
            udma->step(d.ide_dmack & 1, d.ide_dior & 1, d.ide_diow & 1,
                       d.ide_dd_o, udd, q, rdy);
            d.ide_iordy = rdy;
            rq = q;
            dd = udd;
        }
        d.ide_dmarq = rq;
        d.ide_dd_i = dd;
        if (usb) usb->step(d);
        d.eval();
        const int rd = d.ide_dior & d.ide_dmack, wr = d.ide_diow & d.ide_dmack;
        const uint32_t out = d.ide_dd_o;
        raw_tick();
        if (udma) return;
        for (int c = 0; c < 2; c++) {
            if (wr >> c & 1) drive[c].got.push_back(out >> 16 * c);
            if ((rd | wr) >> c & 1) drive[c].pos++;
        }
    }

    void iow(int port, int v) { outp(port, v, 1); }
    int ior(int port) { return inp(port, 1); }
    uint32_t mem32(uint32_t a) {
        const uint64_t r = cpu(false, false, a & ~7u, 0x0f << (a & 4), 0);
        return r >> (8 * (a & 4));
    }
    void mem32w(uint32_t a, uint32_t v) {
        cpu(false, true, a & ~7u, 0x0f << (a & 4), uint64_t(v) << (8 * (a & 4)));
    }
    // DRAM as a second observer sees it, bypassing the L2: true if any cell
    // holds the quadword.
    bool in_dram(uint64_t v) const {
        for (auto &c : cells)
            if (c.second.first == v) return true;
        return false;
    }

    // ---- external PCI master on REQ1# ------------------------------
    // Returns the number of data phases completed.
    int master(int cmd, uint32_t addr, std::vector<uint32_t> &data, int n,
               int be = 0xf) {
        d.pci_req_n = 0xe;
        int done = 0;
        for (int i = 0; i < 200; i++) {
            tick();
            if (!(d.pci_gnt_n & 1) && d.pci_frame_n && d.pci_irdy_n) break;
        }
        CHECK(!(d.pci_gnt_n & 1), "no grant");
        d.ext_frame_n = 0; d.ext_cbe_n = cmd; d.ext_ad = addr; d.ext_ad_oe = 1;
        tick();
        d.pci_req_n = 0xf;
        const bool we = cmd & 1;
        bool claimed = false, stop = false;
        while (done < n && !stop) {
            d.ext_irdy_n = 0;
            d.ext_frame_n = done == n - 1;
            d.ext_cbe_n = ~be & 0xf;
            d.ext_ad_oe = we;
            if (we) d.ext_ad = data[done];
            int wait = 0;
            for (;; wait++) {
                d.eval();
                claimed |= !d.pci_devsel_n;
                if (!d.pci_trdy_n) {
                    if (!we) data.push_back(d.pci_ad);
                    stop = !d.pci_stop_n;
                    tick();
                    done++;
                    break;
                }
                if (!d.pci_stop_n || (!claimed && wait > 6) || wait > 500) {
                    stop = true;
                    break;
                }
                tick();
            }
        }
        d.ext_frame_n = 1; d.ext_irdy_n = 0; tick();
        d.ext_irdy_n = 1; d.ext_ad_oe = 0; d.ext_cbe_n = 0xf;
        for (int i = 0; i < 3; i++) tick();
        return done;
    }
};

static void setup(Sys &b) {
    for (int i = 0; i < 6; i++) b.pci_write(0, 0, 0x5a + i, 4 * (i + 1));
}
static void l2_on(Sys &b, bool write_through = false, int size = 0) {
    b.pci_write(0, 0, 0x51, size);
    b.pci_write(0, 0, 0x52, 0x02 | write_through);
    b.pci_write(0, 0, 0x50, 0x80);
}

static void test_pci_bus(Sys &b) {
    const std::map<int, uint32_t> ids = {{0, 0x15951106}, {7 * 8, 0x05861106},
        {7 * 8 + 1, 0x05711106}, {7 * 8 + 2, 0x30381106}, {7 * 8 + 3, 0x30401106}};
    for (int dev = 0; dev < 21; dev++)
        for (int fn = 0; fn < 4; fn++) {
            const uint32_t want = ids.count(dev * 8 + fn) ? ids.at(dev * 8 + fn) : ~0u;
            CHECK(b.pci_read(dev, fn, 0) == want, "ID at %d.%d", dev, fn);
        }
    b.pci_write(7, 1, 0x3c, 0x0b);
    CHECK(b.pci_read(7, 1, 0x3c, 1) == 0x0b, "config write over PCI");
    // Legacy I/O reaches the ISA side by subtractive decode, byte by byte.
    b.iow(0x70, 0x20); b.iow(0x71, 0x5a);
    CHECK(b.ior(0x71) == 0x5a, "CMOS over PCI");
    b.outp(0x80, 0x44332211u, 4);
    CHECK(b.inp(0x80, 4) == 0x44332211u, "dword I/O is four byte cycles");
    CHECK(b.ior(0x300) == 0xff, "unused port");
}

static void prd(Sys &b, uint32_t table, uint32_t buf, int bytes) {
    b.mem32w(table, buf);
    b.mem32w(table + 4, 0x80000000u | bytes);
}
static void start_dma(Sys &b, uint32_t table, bool to_mem) {
    for (int i = 0; i < 4; i++) b.iow(0xf004 + i, table >> 8 * i);
    b.iow(0xf002, 0x66);
    b.iow(0xf000, to_mem ? 0x09 : 0x01);
}
static void finish_dma(Sys &b) {
    for (int i = 0; i < 3000 && (b.ior(0xf002) & 1); i++) b.tick();
    CHECK((b.ior(0xf002) & 1) == 0, "bus master still active");
    b.iow(0xf000, 0);
}

// Programmed I/O: one strobe per cycle on the IDE bus, 16 bits on the data
// register, DMACK# negated throughout.
static void test_ide_pio(Sys &b) {
    struct Cycle { int ch, rd, da, alt, dd; };
    std::vector<Cycle> seen;
    int was = 0;
    b.step = [&] {
        b.d.eval();
        const int now = b.d.ide_pio;
        if (now && !was) {
            const int c = now & 2 ? 1 : 0;
            CHECK(now != 3 && !(b.d.ide_dmack >> c & 1), "one channel, no DMACK#");
            const int rd = b.d.ide_dior >> c & 1, wr = b.d.ide_diow >> c & 1;
            CHECK(rd != wr, "one strobe");
            seen.push_back({c, rd, b.d.ide_da, b.d.ide_alt,
                            int(b.d.ide_dd_o >> 16 * c & 0xffff)});
        }
        was = now;
        b.drive[0].want = b.drive[0].pos = 0;
        b.d.ide_dd_i = 0xbeef1234;
        b.raw_tick();
    };
    CHECK(b.inp(0x1f7, 1) == 0xff && seen.empty(), "channel off at reset");
    b.pci_write(7, 1, 0x40, 0x03);
    b.pci_write(7, 1, 0x04, 0x05);
    b.outp(0x1f2, 0x5a, 1);
    b.outp(0x1f0, 0xc0de, 2);
    CHECK(b.inp(0x1f0, 2) == 0x1234, "16-bit read");
    CHECK(b.inp(0x1f7, 1) == 0x34, "status");
    CHECK(b.inp(0x3f6, 1) == 0x34, "alternate status");
    CHECK(b.inp(0x170, 2) == 0xbeef, "secondary data");
    CHECK(b.inp(0x1f0, 4) == 0x12341234u, "dword read is two cycles");
    b.outp(0x170, 0xaabbccdd, 4);
    const Cycle want[] = {{0, 0, 2, 0, 0x005a}, {0, 0, 0, 0, 0xc0de},
                          {0, 1, 0, 0, -1},     {0, 1, 7, 0, -1},
                          {0, 1, 6, 1, -1},     {1, 1, 0, 0, -1},
                          {0, 1, 0, 0, -1},     {0, 1, 0, 0, -1},
                          {1, 0, 0, 0, 0xccdd}, {1, 0, 0, 0, 0xaabb}};
    CHECK(seen.size() == 10, "cycles: %zu", seen.size());
    for (size_t i = 0; i < seen.size() && i < 10; i++) {
        const Cycle &g = seen[i], &w = want[i];
        CHECK(g.ch == w.ch && g.rd == w.rd && g.da == w.da && g.alt == w.alt
                  && (w.dd < 0 || g.dd == w.dd),
              "cycle %zu: ch %d rd %d da %d alt %d dd %04x", i, g.ch, g.rd,
              g.da, g.alt, g.dd);
    }
    b.step = [&b] { b.tick(); };
}

static void test_ide_dma(Sys &b) {
    setup(b);
    b.pci_write(7, 1, 0x20, 0xf000, 2);
    b.pci_write(7, 1, 0x04, 0x05);
    for (int cache = 0; cache < 3; cache++) {
        if (cache) l2_on(b, cache == 2);
        const uint32_t table = 0x1000, buf = 0x20000 + cache * 0x1000;
        // Fill lines (allocate them in the L2), then let the drive overwrite.
        for (int i = 0; i < 32; i++) b.mem32w(buf + 4 * i, 0x11110000u + i);
        for (int i = 0; i < 32; i++) b.mem32(buf + 4 * i);
        prd(b, table, buf, 128);
        Drive &v = b.drive[0];
        v = Drive();
        for (int i = 0; i < 64; i++) v.give.push_back(0x4000 + 16 * cache + i);
        v.want = 64;
        start_dma(b, table, true);
        finish_dma(b);
        int bad = 0;
        for (int i = 0; i < 32; i++)
            bad += b.mem32(buf + 4 * i)
                   != (uint32_t(v.give[2 * i + 1]) << 16 | v.give[2 * i]);
        CHECK(bad == 0, "cache mode %d, disk to memory: %d stale", cache, bad);
        // Dirty data in a write-back cache must reach the drive.
        for (int i = 0; i < 32; i++) b.mem32w(buf + 4 * i, 0xabc00000u + 64 * cache + i);
        if (cache == 1)
            CHECK(!b.in_dram(0xabc00041abc00040ull), "line not dirty in L2");
        v = Drive();
        v.want = 64;
        start_dma(b, table, false);
        finish_dma(b);
        bad = v.got.size() != 64;
        for (int i = 0; i < 32 && !bad; i++)
            bad += (uint32_t(v.got[2 * i + 1]) << 16 | v.got[2 * i])
                   != 0xabc00000u + 64 * cache + i;
        CHECK(bad == 0, "cache mode %d, memory to disk (%zu words)", cache, v.got.size());
    }
    // Bus mastering is gated by the function 1 command register.
    b.pci_write(7, 1, 0x04, 0x01);
    b.drive[0] = Drive();
    prd(b, 0x1000, 0x30000, 8);
    start_dma(b, 0x1000, false);
    for (int i = 0; i < 500; i++) b.tick();
    CHECK(b.drive[0].got.empty() && (b.ior(0xf002) & 1), "DMA ran without bus master enable");
    b.iow(0xf000, 0);
}

static void test_isa_dma(Sys &b) {
    setup(b);
    l2_on(b);
    auto run = [&](int dreq_bit, int words, uint16_t base, std::vector<uint16_t> &got) {
        b.d.dreq = 1 << dreq_bit;
        int n = 0;
        bool was = false;
        for (int i = 0; i < 4000 && n < words; i++) {
            b.d.isa_dd_i = base + n;
            b.d.eval();
            b.d.dma_hlda = b.d.dma_hrq;
            b.d.eval();
            const bool strobe = !b.d.dma_iow_n || !b.d.dma_ior_n;
            const uint16_t out = b.d.isa_dd_o;
            const bool write_to_dev = !b.d.dma_iow_n;
            b.tick();
            if (was && !strobe) n++;
            if (write_to_dev) { if ((int)got.size() == n) got.push_back(out); else got[n] = out; }
            was = strobe;
        }
        b.d.dreq = 0; b.d.dma_hlda = 0;
        for (int i = 0; i < 20; i++) b.tick();
        return n;
    };
    // Channel 2, device to memory: 6 bytes at 0x45671.
    b.iow(0x0d, 0); b.iow(0xd6, 0xc0); b.iow(0xd4, 0x00);
    auto prog8 = [&](int mode) {
        b.iow(0x0c, 0); b.iow(0x04, 0x71); b.iow(0x04, 0x56);
        b.iow(0x05, 5); b.iow(0x05, 0); b.iow(0x81, 0x04);
        b.iow(0x0b, mode); b.iow(0x0a, 0x02);
    };
    std::vector<uint16_t> got;
    b.mem32w(0x45670, 0xffffffffu); b.mem32w(0x45674, 0xffffffffu);
    prog8(0x46);
    CHECK(run(2, 6, 0x0030, got) == 6, "8-bit write transfers");
    CHECK(b.mem32(0x45670) == 0x323130ffu && b.mem32(0x45674) == 0xff353433u,
          "8-bit DMA to memory: %08x %08x", b.mem32(0x45670), b.mem32(0x45674));
    // Memory to device from the same buffer.
    got.clear();
    prog8(0x4a);
    CHECK(run(2, 6, 0, got) == 6 && got.size() >= 6, "8-bit read transfers");
    for (size_t i = 0; i < 6 && i < got.size(); i++)
        CHECK((got[i] & 0xff) == 0x30 + i, "device byte %zu = %02x", i, got[i]);
    // Channel 5: 16-bit, 4 words at 0x61000.
    b.iow(0xd8, 0); b.iow(0xc4, 0x00); b.iow(0xc4, 0x08); b.iow(0xc6, 3); b.iow(0xc6, 0);
    b.iow(0x8b, 0x06); b.iow(0xd6, 0x45); b.iow(0xd4, 0x01);
    got.clear();
    CHECK(run(5, 4, 0x7700, got) == 4, "16-bit transfers");
    CHECK(b.mem32(0x61000) == 0x77017700u && b.mem32(0x61004) == 0x77037702u,
          "16-bit DMA: %08x %08x", b.mem32(0x61000), b.mem32(0x61004));
}

static void test_master(Sys &b) {
    setup(b);
    l2_on(b);
    std::vector<uint32_t> w, r;
    for (int i = 0; i < 16; i++) w.push_back(0x5a000000u + i);
    CHECK(b.master(7, 0x50000, w, 16) == 16, "burst write");
    for (int i = 0; i < 16; i++)
        CHECK(b.mem32(0x50000 + 4 * i) == w[i], "processor sees dword %d", i);
    // The processor dirties the lines; the master must see the new data.
    for (int i = 0; i < 16; i++) b.mem32w(0x50000 + 4 * i, 0xc0de0000u + i);
    CHECK(b.master(6, 0x50000, r, 16) == 16, "burst read");
    for (int i = 0; i < 16 && i < (int)r.size(); i++)
        CHECK(r[i] == 0xc0de0000u + i, "master read %d = %08x", i, r[i]);
    // Byte enables.
    std::vector<uint32_t> one = {0x12345678u};
    b.master(7, 0x50004, one, 1, 0x4);
    CHECK(b.mem32(0x50004) == 0xc0340001u, "partial write %08x", b.mem32(0x50004));
    // Outside DRAM nobody answers; a burst over the end is disconnected.
    r.clear();
    CHECK(b.master(6, 0x40000000u, r, 1) == 0, "claimed an address above DRAM");
    r.clear();
    CHECK(b.master(6, 0x06000000u - 8, r, 4) == 2, "burst past the end: %zu", r.size());
    // Cache-line-wrap ordering is disconnected after one phase.
    r.clear();
    CHECK(b.master(6, 0x50002, r, 4) == 1, "non-linear burst");
    // VGA hole stays on PCI for masters too.
    r.clear();
    CHECK(b.master(6, 0xa0000, r, 1) == 0, "claimed the VGA window");
}

// Random traffic from the processor with each page mode, memory type and ECC,
// with refresh running; the DRAM model checks the row protocol.
static void test_pages(Sys *&bp) {
    uint64_t cost[2] = {0, 0};
    for (int type : {0, 1, 3})
        for (int mode : {0, 2, 3})
            for (int ecc = 0; ecc < 2; ecc++) {
                delete bp; bp = new Sys;
                Sys &b = *bp;
                setup(b);
                b.sdram_mode = type == 3;
                b.pci_write(0, 0, 0x60, type * 0x15);
                b.pci_write(0, 0, 0x65, mode << 6);
                b.pci_write(0, 0, 0x6e, ecc ? 0x87 : 0);
                b.pci_write(0, 0, 0x6a, 0x04);
                b.pci_write(0, 0, 0x6b, 0x80);
                std::map<uint32_t, uint32_t> shadow;
                uint32_t rnd = 7 + type * 100 + mode;
                int bad = 0;
                for (int n = 0; n < 600; n++) {
                    rnd = rnd * 1103515245u + 12345u;
                    // three banks, a few pages each
                    const uint32_t a = 0x100000 + (rnd >> 8 & 2) * 0x800000
                                       + (rnd >> 16 & 3) * 0x10000 + (rnd >> 20 & 0x3c);
                    if (rnd >> 30 & 1) { b.mem32w(a, rnd); shadow[a] = rnd; }
                    else if (shadow.count(a)) bad += b.mem32(a) != shadow[a];
                    if (n % 97 == 0) for (int i = 0; i < 20; i++) b.tick();
                }
                for (auto &s : shadow) bad += b.mem32(s.first) != s.second;
                CHECK(bad == 0, "type %d mode %d ecc %d: %d wrong", type, mode, ecc, bad);
                CHECK(b.dram_errors == 0, "type %d mode %d: %llu row protocol errors",
                      type, mode, (unsigned long long)b.dram_errors);
                CHECK(b.refreshes > 100, "refresh starved: %llu",
                      (unsigned long long)b.refreshes);
                // Sixty reads in one page.
                b.pci_write(0, 0, 0x6a, 0x00);
                b.mem32(0x100000);
                const uint64_t a0 = b.activates, c0 = b.cycles;
                for (int i = 0; i < 60; i++) b.mem32(0x100000 + 8 * (i & 7));
                const uint64_t acts = b.activates - a0;
                if (mode) CHECK(acts == 0, "open page reactivated %llu times",
                                (unsigned long long)acts);
                else CHECK(acts == 60, "closed page activations %llu",
                           (unsigned long long)acts);
                if (type == 1 && !ecc && mode != 3) cost[mode != 0] = b.cycles - c0;
                // Mode 3 closes the page after eight idle clocks.
                const uint64_t p0 = b.precharges, a1 = b.activates;
                for (int i = 0; i < 40; i++) b.tick();
                b.mem32(0x100000);
                if (mode == 3) CHECK(b.activates == a1 + 1, "idle page not closed");
                if (mode == 2) CHECK(b.activates == a1 && b.precharges == p0, "page dropped");
            }
    CHECK(cost[1] < cost[0], "open page not faster: %llu vs %llu",
          (unsigned long long)cost[1], (unsigned long long)cost[0]);
    std::printf("  EDO, 60 same-page reads: %llu clocks closed, %llu open\n",
                (unsigned long long)cost[0], (unsigned long long)cost[1]);
}

#include "tb_system_more.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Sys *b = new Sys;
    if (argc > 1 && !std::strcmp(argv[1], "xlate")) { dump_translation(*b); return 0; }
    struct T { const char *name; std::function<void()> run; };
    auto fresh = [&] { delete b; b = new Sys; };
    const T tests[] = {
        {"pci_bus", [&] { fresh(); test_pci_bus(*b); }},
        {"ide_dma", [&] { fresh(); test_ide_dma(*b); }},
        {"isa_dma", [&] { fresh(); test_isa_dma(*b); }},
        {"pci_master", [&] { fresh(); test_master(*b); }},
        {"page_modes", [&] { test_pages(b); }},
#include "tb_system_list.h"
    };
    for (const T &t : tests) {
        const int c0 = checks, f0 = failures;
        t.run();
        std::printf("%-14s %4d checks, %d failed\n", t.name, checks - c0, failures - f0);
    }
    std::printf("%s: %d checks, %d failures\n", failures ? "FAIL" : "PASS", checks, failures);
    return failures != 0;
}
