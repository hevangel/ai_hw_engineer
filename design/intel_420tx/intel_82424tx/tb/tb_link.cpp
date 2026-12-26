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
static DramModel mem_model;
static int pci_starts, frame_was = 1, clocks;
static uint32_t isa_written;
static uint16_t isa_port;
static void tick() {
    d->pit_clk = (clocks++ >> 2) & 1;
    d->eval();
    if (d->rst_n)
        d->md_i = mem_model.clock(d->ras_n, d->cas_n, d->we_n, d->ma, d->md_o);
    d->eval();
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    if (frame_was && !d->frame_n) pci_starts++;
    frame_was = d->frame_n;
    if (!d->iow_n) { isa_port = d->sa; isa_written = d->sd_o; }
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

    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails != 0;
}
