// End to end: 486 bus cycles through the 82424TX and PCI into the 82378IB.
// SIO values are from its data book (design ../intel_82378ib).
#include "Vlink_top.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <memory>
#include <vector>

static std::unique_ptr<Vlink_top> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } } while (0)

#include "dram_model.h"
#include "sram_model.h"
static DramModel mem_model;
static SramModel l2;
static int pci_starts, frame_was = 1, clocks;
static uint32_t isa_written;
static std::vector<std::pair<uint32_t, uint8_t>> isa_mem;   // ISA memory writes
static int memw_was = 1;
static uint16_t isa_port;
// The device on DMA channel 2: it gives bytes while IOR# is active under AEN
// (ISA to memory) and takes them on IOW#.
static std::vector<uint8_t> dev_out, dev_in;
static size_t dev_pos;
static int ior_was = 1, iow_was = 1, eads_count;
static uint32_t eads_addr;
static uint8_t iow_data;
static bool bfm_boff, bfm_drives;
static void tick() {
    const bool dma = d->aen && d->refresh_n;
    if (dma) d->sd_i = 0xFF00 | (dev_pos < dev_out.size() ? dev_out[dev_pos] : 0xFF);
    if (dma && !d->iow_n) iow_data = d->sd_o;
    d->eval();
    if (dma && !ior_was && d->ior_n) dev_pos++;
    if (dma && !iow_was && d->iow_n) dev_in.push_back(iow_data);
    ior_was = d->ior_n;
    iow_was = d->iow_n;
    if (d->rst_n && !d->eads_n) { eads_count++; eads_addr = uint32_t(d->a_o) << 4; }
    d->pit_clk = (clocks++ >> 2) & 1;
    l2.read(*d);
    if (d->rst_n)
        d->md_i = mem_model.clock(d->ras_n, d->cas_n, d->we_n, d->ma, d->md_o);
    l2.read(*d);
    if (d->rst_n) l2.write(*d);
    if (bfm_drives && d->rst_n) CHECK(!d->hd_driven, "one driver of HD");
    bfm_boff = d->rst_n && !d->boff_n;
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    if (frame_was && !d->frame_n) pci_starts++;
    frame_was = d->frame_n;
    if (!d->iow_n) { isa_port = d->sa; isa_written = d->sd_o; }
    if (memw_was && !d->memw_n && d->refresh_n)
        isa_mem.push_back({d->sa, uint8_t(d->sd_o)});
    memw_was = d->memw_n;
}
#define BFM_SMIACT(v) (void)(v)  // tied off in link_top
#include "bfm486.h"

static void outb(uint16_t p, uint8_t v) {
    cycle(IOWR, p & ~3u, 1u << (p & 3), uint32_t(v) << 8 * (p & 3));
}
static uint8_t inb(uint16_t p) {
    return cycle(IORD, p & ~3u, 1u << (p & 3)).data[0] >> 8 * (p & 3);
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = std::make_unique<Vlink_top>();
    d->rst_n = 0; d->ads_n = 1; d->blast_n = 0; d->irq = 0; d->sd_i = 0xFFFF;
    for (int i = 0; i < 8; i++) tick();
    d->rst_n = 1;
    for (int i = 0; i < 8; i++) tick();

    // Configuration: the SIO is device 2, at C200h.
    outb(0xCF8, 0x10);
    CHECK(cycle(IORD, 0xC200, 0xF).data[0] == 0x04848086, "SIO vendor and device");
    CHECK(cycle(IORD, 0xC300, 0xF).data[0] == 0xFFFFFFFF, "empty slot");
    CHECK((inb(0xC007) & 0x20) != 0, "master abort recorded");
    cycle(IOWR, 0xC240, 0x1, 0x20);             // PCI control: INTA enable
    CHECK(inb(0xC240) == 0x20, "SIO register written and read back");

    // Interrupt controllers, programmed as a BIOS does.
    outb(0x20, 0x11); outb(0x21, 0x08); outb(0x21, 0x04); outb(0x21, 0x01);
    outb(0xA0, 0x11); outb(0xA1, 0x70); outb(0xA1, 0x02); outb(0xA1, 0x01);
    outb(0x21, 0xFB); outb(0xA1, 0xF7);         // unmask IRQ 11 and cascade
    CHECK(inb(0x21) == 0xFB && inb(0xA1) == 0xF7, "8259 masks read back");
    CHECK(!d->intr, "no interrupt yet");
    d->irq = 1u << 11;
    for (int i = 0; i < 20; i++) tick();
    CHECK(d->intr, "IRQ 11 raises INTR");
    cycle(INTA, 0x4, 0x1);
    CHECK((cycle(INTA, 0x0, 0x1).data[0] & 0xFF) == 0x73, "vector 70h + 3");

    // An ISA port nobody else claims: subtractive decode.
    int before = pci_starts;
    d->sd_i = 0x005A;
    CHECK(inb(0x300) == 0x5A, "ISA read");
    CHECK(pci_starts == before + 1, "one PCI transaction");
    outb(0x300, 0xC3);
    for (int i = 0; i < 40; i++) tick();
    CHECK(isa_port == 0x300 && (isa_written & 0xFF) == 0xC3, "ISA write");

    // The reset vector: BIOS through the SIO as a 32-bit read.
    d->sd_i = 0xEAEA;
    CHECK(cycle(CODE, 0xFFFFFFF0, 0xF).data[0] == 0xEAEAEAEA, "BIOS fetch");

    // Main memory beside the same PCI traffic: a line written and read back.
    for (int i = 0; i < 4; i++) cycle(MEMWR, 0x1000 + 4 * i, 0xF, 0x486000 + i);
    for (int i = 0; i < 4; i++)
        CHECK(cycle(MEMRD, 0x1000 + 4 * i, 0xF).data[0] == 0x486000u + i, "DRAM");
    CHECK(mem_model.errors == 0 && mem_model.accesses == 8, "DRAM timing");
    CHECK(eads_count == 0, "the processor's own writes are not snooped");

    // ISA DMA into main memory and out again: 8237 channel 2 in the SIO, PCI,
    // MEMCS#, the CDC's target, DRAM.
    auto dma = [](uint32_t addr, int count, int mode) {
        outb(0x0D, 0); outb(0xDA, 0); outb(0xD6, 0xC0); outb(0xD4, 0x00);
        outb(0x0C, 0); outb(0x04, addr & 0xFF); outb(0x04, addr >> 8 & 0xFF);
        outb(0x05, (count - 1) & 0xFF); outb(0x05, (count - 1) >> 8);
        outb(0x81, addr >> 16); outb(0x481, 0);
        outb(0x0B, mode | 2); outb(0x0A, 2);
        d->dreq = 1 << 2;
        for (int i = 0; i < 3000 && !d->tc; i++) tick();
        CHECK(d->tc, "terminal count");
        d->dreq = 0;
        for (int i = 0; i < 100; i++) tick();
    };
    cycle(IOWR, 0xC244, 0x1, 0x10);             // MEMCS# on
    dev_out = {0x11, 0x22, 0x33, 0x44, 0x55, 0x66};
    cycle(MEMWR, 0x12000, 0xF, 0xAAAAAAAA);
    cycle(MEMWR, 0x12004, 0xF, 0xAAAAAAAA);
    dma(0x12001, 6, 0x44);                      // single, write to memory
    CHECK(cycle(MEMRD, 0x12000, 0xF).data[0] == 0x332211AA, "first dword");
    CHECK(cycle(MEMRD, 0x12004, 0xF).data[0] == 0xAA665544, "second dword");
    CHECK(eads_count == 6 && eads_addr == 0x12000, "one invalidation per write");
    cycle(MEMWR, 0x12010, 0xF, 0xD4C3B2A1);
    dev_in.clear();
    dma(0x12010, 4, 0x48);                      // single, read from memory
    CHECK((dev_in == std::vector<uint8_t>{0xA1, 0xB2, 0xC3, 0xD4}), "device got");
    CHECK(eads_count == 6, "reads are not snooped");
    CHECK(mem_model.errors == 0, "DRAM timing");

    // DMA while the processor keeps reading DRAM: both are served.
    auto block = [](uint8_t fill, uint8_t page_hi) {
        dev_out = std::vector<uint8_t>(64, fill);
        dev_pos = 0;
        outb(0x0D, 0); outb(0xD6, 0xC0); outb(0xD4, 0x00); outb(0x0C, 0);
        outb(0x04, 0x00); outb(0x04, page_hi); outb(0x05, 63); outb(0x05, 0);
        outb(0x81, 0x01); outb(0x0B, 0x46); outb(0x0A, 2);
        d->dreq = 1 << 2;
    };
    block(0x5C, 0x30);
    int reads = 0, during = 0;
    for (; reads < 2000 && dev_pos < 64; reads++) {
        CHECK(cycle(MEMRD, 0x1004, 0xF).data[0] == 0x486001, "DRAM during DMA");
        during += dev_pos > 0 && dev_pos < 64;
    }
    CHECK(dev_pos >= 64 && during > 20, "reads interleave with the DMA");
    d->dreq = 0;
    for (int i = 0; i < 200; i++) tick();
    // An I/O read of the SIO during DMA is retried until the SIO frees ISA.
    block(0x5C, 0x40);
    CHECK(inb(0x21) == 0xFB, "I/O during DMA completes");
    for (int i = 0; i < 4000 && dev_pos < 64; i++) tick();
    d->dreq = 0;
    for (int i = 0; i < 200; i++) tick();
    for (int i = 0; i < 16; i++)
        CHECK(cycle(MEMRD, 0x13000 + 4 * i, 0xF).data[0] == 0x5C5C5C5C, "DMA block");
    CHECK(mem_model.errors == 0, "DRAM timing");

    // The second level cache, on as a BIOS would: 512 KB write-back (the strap), flushed
    // by INVD first (the SRAMs are random), then enabled.
    auto rd = [](uint32_t a) { return cycle(MEMRD, a, 0xF).data[0]; };
    auto wr = [](uint32_t a, uint32_t v) { cycle(MEMWR, a, 0xF, v); };
    outb(0xC052, 0x02);
    cycle(SPECIAL, 0x0, 0x2);                   // flush: walks every line
    outb(0xC052, 0x07);
    outb(0xC050, 0x04);                         // L1 on: line fills allocate
    CHECK(inb(0xC052) == 0xE7, "L2 on");
    for (int i = 0; i < 4; i++) wr(0x20000 + 4 * i, 0x100 + i);
    CHECK(rd(0x20004) == 0x101, "fill and read");
    int n = mem_model.accesses;
    CHECK(rd(0x20008) == 0x102 && mem_model.accesses == n, "hit: DRAM idle");
    wr(0x20000, 0x44332211);
    CHECK(mem_model.accesses == n, "write-back hit: DRAM idle");
    // DMA reads the dirty line out of the cache.
    dev_in.clear();
    outb(0x0D, 0); outb(0xD6, 0xC0); outb(0xD4, 0x00);
    auto run_dma = [](uint32_t addr, int count, int mode) {
        outb(0x0C, 0); outb(0x04, addr & 0xFF); outb(0x04, addr >> 8 & 0xFF);
        outb(0x05, (count - 1) & 0xFF); outb(0x05, (count - 1) >> 8);
        outb(0x81, addr >> 16); outb(0x0B, mode | 2); outb(0x0A, 2);
        d->dreq = 1 << 2;
        for (int i = 0; i < 3000 && !d->tc; i++) tick();
        CHECK(d->tc, "terminal count");
        d->dreq = 0;
        for (int i = 0; i < 100; i++) tick();
    };
    run_dma(0x20000, 4, 0x48);
    CHECK((dev_in == std::vector<uint8_t>{0x11, 0x22, 0x33, 0x44}), "dirty data");
    // DMA writes into the dirty line: processor and DRAM both see it.
    dev_out = {0x9A, 0x9B}; dev_pos = 0;
    run_dma(0x20004, 2, 0x44);
    CHECK(rd(0x20004) == 0x00009B9A && rd(0x20000) == 0x44332211, "after DMA");
    // DMA reads lines the processor keeps dirtying: each write back that forces
    // finds the processor mid-write, and backs it off.
    {
        const int before = bfm_backoffs;
        std::map<uint32_t, uint32_t> flat;
        for (uint32_t i = 0; i < 16; i++) {          // fill, then dirty
            rd(0x28000 + 4 * i);
            flat[0x28000 + 4 * i] = 0x11110000 + i;
            wr(0x28000 + 4 * i, 0x11110000 + i);
        }
        dev_in.clear();
        outb(0x0D, 0); outb(0xD6, 0xC0); outb(0xD4, 0x00); outb(0x0C, 0);
        outb(0x04, 0x00); outb(0x04, 0x80); outb(0x05, 63); outb(0x05, 0);
        outb(0x81, 0x02); outb(0x0B, 0x4A); outb(0x0A, 2);
        d->dreq = 1 << 2;
        // and writes to ISA memory among them, which the posting buffer takes
        isa_mem.clear();
        std::vector<uint8_t> posted;
        for (uint32_t i = 0; i < 6000 && dev_in.size() < 64; i++) {
            const uint32_t at = 0x28000 + 4 * (i % 16);
            flat[at] = 0x11110000 + (i % 16) + (i << 8 & 0xFF00);
            wr(at, flat[at]);
            if (i % 3 == 0) {
                const uint32_t v = 0x40302010 + 0x01010101 * (posted.size() / 4);
                wr(0xA0000, v);
                for (int b = 0; b < 4; b++) posted.push_back(v >> 8 * b);
            }
        }
        CHECK(dev_in.size() == 64, "DMA done");
        d->dreq = 0;
        for (int i = 0; i < 300; i++) tick();
        for (auto &kv : flat) CHECK(rd(kv.first) == kv.second, "after the back-offs");
        bool same = isa_mem.size() == posted.size();
        for (size_t i = 0; same && i < posted.size(); i++)
            same = isa_mem[i].second == posted[i];
        CHECK(same, "writes to ISA memory, each once and in order");
        // byte 0 of each dword never changes: the device saw it
        for (uint32_t i = 0; i < 64 && i < dev_in.size(); i += 4)
            CHECK(dev_in[i] == i / 4, "DMA read a dirty line");
        CHECK(bfm_backoffs > before, "the processor was backed off");
        std::printf("backed off %d times\n", bfm_backoffs - before);
    }
    cycle(SPECIAL, 0x0, 0x2);                   // write the line back
    outb(0xC052, 0x02);                         // L2 off
    CHECK(rd(0x20000) == 0x44332211 && rd(0x20004) == 0x00009B9A, "in DRAM");
    CHECK(mem_model.errors == 0, "DRAM timing");

    // Posting and bursts, on as a BIOS would.
    outb(0xC053, 0x0B); outb(0xC054, 0x03);
    CHECK(inb(0xC053) == 0x0B && inb(0xC054) == 0x03, "posting on");
    // Consecutive writes to ISA memory: the CDC bursts them, the SIO takes one
    // dword at a time, and all arrive in order.
    isa_mem.clear();
    for (int i = 0; i < 4; i++) wr(0xA0000 + 4 * i, 0x13121110 + 0x04040404 * i);
    CHECK(rd(0x20000) == 0x44332211, "DRAM read while the writes drain");
    d->sd_i = 0x0077;
    CHECK(inb(0x300) == 0x77, "an I/O read after the posted writes");
    bool in_order = isa_mem.size() == 16;
    for (size_t i = 0; in_order && i < isa_mem.size(); i++)
        in_order = isa_mem[i].first == 0xA0000 + i && isa_mem[i].second == 0x10 + i;
    CHECK(in_order, "sixteen ISA bytes before the read");
    // DMA while the processor posts writes and reads them back.
    block(0x6D, 0x50);
    int wrong = 0, busy_writes = 0;
    for (int i = 0; i < 3000 && dev_pos < 64; i++) {
        const uint32_t at = 0x22000 + 4 * (i % 32);
        wr(at, i);
        if (i % 3 == 0) wrong += rd(at) != uint32_t(i);
        if (i % 5 == 0) wrong += rd(0x1004) != 0x486001;
        busy_writes += dev_pos > 0 && dev_pos < 64;
    }
    CHECK(wrong == 0 && busy_writes > 20, "posted writes beside the DMA");
    d->dreq = 0;
    for (int i = 0; i < 300; i++) tick();
    for (int i = 0; i < 16; i++)
        CHECK(rd(0x15000 + 4 * i) == 0x6D6D6D6D, "DMA block, posted");
    CHECK(mem_model.errors == 0, "DRAM timing");

    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails != 0;
}
