// The board around the chips: DRAM, cache SRAMs, the BIOS and VGA ROMs, and
// behavioural models of the VGA, CMOS clock and keyboard controller on ISA.
// Boots the pinned Bochs BIOS and reports what reaches the screen.
//   +bios=<64 KB image> [+vga=<32 KB image>] [+cycles=N] [+trace] [+history]
//   +screen=<text> and +debug=<text>: what must appear in VGA text memory and
//   on the BIOS debug ports; the run ends when both have.
//   +disk=<image>: an ATA disk, and CMOS set to boot from it.
#include "Vsaturn_486.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <memory>
#include <string>
#include <vector>

#include "dram_model.h"
#include "ide_model.h"
#include "sram_model.h"

static std::unique_ptr<Vsaturn_486> d;
static DramModel dram;
static IdeModel ide;
static SramModel sram;
static std::vector<uint8_t> bios, vga;
static uint8_t vram[0x20000];
static std::string debug_text;
static long cycles;
static bool trace, chipset, cached;
static std::map<unsigned, long> unclaimed;   // I/O ports nothing models

// ---- ISA devices --------------------------------------------------------
static uint8_t cmos_index, vga_regs[4][32], vga_index[4], attr_index, misc;
static bool attr_data, retrace, kbc_a20 = true;
// A test device on DMA channel 2, for the set-up firmware: a write to E0h asks
// for a transfer. It gives the bytes i ^ 5Ch and sums those it is given (E1h).
static bool dma_wanted;
static unsigned dma_given, dma_taken;
static uint8_t dma_sum, dma_latch;
static std::deque<uint8_t> kbc_out;
static uint8_t kbc_cmd, kbc_mode;

static uint8_t cmos(uint8_t i) {      // 01:02:03, VGA, cold start
    switch (i) {
    case 0x00: return 0x03;
    case 0x02: return 0x02;
    case 0x04: return 0x01;
    case 0x14: return 0x02;
    case 0x3D: return ide.present() ? 0x02 : 0x00;   // boot the hard disk
    case 0x3F: return ide.present() ? 0x01 : 0x00;   // no floppy signature wait
    default: return 0x00;
    }
}

static uint8_t io_read(uint16_t p) {
    switch (p) {
    case 0x60: {
        uint8_t v = kbc_out.empty() ? 0 : kbc_out.front();
        if (!kbc_out.empty()) kbc_out.pop_front();
        return v;
    }
    case 0x64: return kbc_out.empty() ? 0x04 : 0x05;
    case 0x71: return cmos(cmos_index);
    case 0x3C1: return vga_regs[0][attr_index];
    case 0x3C5: return vga_regs[1][vga_index[1]];
    case 0x3CC: return misc;
    case 0x3CF: return vga_regs[2][vga_index[2]];
    case 0x3B5: case 0x3D5: return vga_regs[3][vga_index[3]];
    case 0x3BA: case 0x3DA:
        attr_data = false; retrace = !retrace;
        return retrace ? 0x09 : 0x00;
    case 0x3C6: return 0xFF;
    case 0xE1: return dma_sum;
    default: unclaimed[p]++; return 0xFF;
    }
}

static void io_write(uint16_t p, uint8_t v) {
    switch (p) {
    case 0xE0: dma_wanted = true; dma_given = dma_taken = 0; dma_sum = 0; break;
    case 0x60:
        if (kbc_cmd == 0x60) kbc_mode = v;
        else if (kbc_cmd == 0xD1) kbc_a20 = v >> 1 & 1;
        else if (v == 0xFF) { kbc_out = {0xFA, 0xAA}; }
        else kbc_out = {0xFA};
        kbc_cmd = 0;
        break;
    case 0x64:
        kbc_cmd = v;
        if (v == 0xAA) kbc_out = {0x55};
        else if (v == 0xAB) kbc_out = {0x00};
        else if (v == 0x20) kbc_out = {kbc_mode};
        break;
    case 0x70: cmos_index = v & 0x7F; break;
    case 0x3C0:
        if (attr_data) vga_regs[0][attr_index] = v;
        else attr_index = v & 0x1F;
        attr_data = !attr_data;
        break;
    case 0x3C2: misc = v; break;
    case 0x3C4: vga_index[1] = v & 0x1F; break;
    case 0x3C5: vga_regs[1][vga_index[1]] = v; break;
    case 0x3CE: vga_index[2] = v & 0x1F; break;
    case 0x3CF: vga_regs[2][vga_index[2]] = v; break;
    case 0x3B4: case 0x3D4: vga_index[3] = v & 0x1F; break;
    case 0x3B5: case 0x3D5: vga_regs[3][vga_index[3]] = v; break;
    case 0x80:
        if (trace && v) std::printf("[%ld] POST %02x\n", cycles, v);
        break;
    case 0x402: case 0x403: case 0x500:
        debug_text += char(v);
        std::putchar(v);
        break;
    default: unclaimed[p]++; break;
    }
}

static uint8_t isa_mem_read(uint32_t a) {
    if (a >= 0xA0000 && a < 0xC0000) return vram[a - 0xA0000];
    if (a >= 0xC0000 && a < 0xC8000 && !vga.empty()) return vga[a - 0xC0000];
    return 0xFF;
}

static bool iow_was = true, memw_was = true, io_cycle;
static uint16_t read_value;
static uint32_t wr_addr;
static uint16_t wr_data;
static std::map<uint16_t, long> io_count;
static std::deque<std::string> history;    // the last instructions, +history
static bool keep_history, left_rom;

static void follow() {
    if (!d->retire) return;
    char line[64];
    std::snprintf(line, sizeof line, "%ld %08x+%08x", cycles, d->cs_base, d->eip);
    history.push_back(line);
    if (history.size() > 60) history.pop_front();
    if (d->cs_base == 0 && !left_rom) {
        left_rom = true;
        for (auto &h : history) std::puts(h.c_str());
    }
}

static bool ior_seen = true, dma_ior_was = true, dma_iow_was = true;

static void isa_before() {
    const bool cpu_cycle = !d->aen && d->refresh_n;
    const bool disk = ide.present() && IdeModel::is_port(d->sa);
    d->iocs16_n = !(disk && d->sa == 0x1F0);
    if (cpu_cycle && !d->ior_n && ior_seen) {       // reads act once
        read_value = disk ? ide.read(d->sa) : io_read(d->sa) * 0x0101;
        if (disk && d->sa != 0x1F0) read_value *= 0x0101;
        io_count[d->sa]++;
    }
    ior_seen = d->ior_n;
    if (!d->memr_n)
        read_value = (d->bios_cs ? bios[d->sa & 0xFFFF] : isa_mem_read(d->sa))
                     * 0x0101;
    d->sd_i = !d->ior_n || !d->memr_n ? read_value : 0xFFFF;
    if (ide.irq()) d->irq |= 1 << 14;
    else d->irq &= ~(1 << 14);
    const bool dma = d->aen && d->refresh_n;
    if (dma && !d->ior_n) d->sd_i = 0xFF00 | uint8_t(dma_given ^ 0x5C);
    if (dma && !d->iow_n) dma_latch = d->sd_o;
    d->dreq = dma_wanted ? 1 << 2 : 0;
}

static void isa_after() {       // writes take effect as the command ends
    const bool dma = d->aen && d->refresh_n;
    if (dma && d->ior_n && !dma_ior_was) dma_given++;
    if (dma && d->iow_n && !dma_iow_was) { dma_sum += dma_latch; dma_taken++; }
    if (dma && d->tc) dma_wanted = false;
    dma_ior_was = !dma || d->ior_n;
    dma_iow_was = !dma || d->iow_n;
    if (!d->iow_n || !d->memw_n) {
        wr_addr = d->sa; wr_data = d->sd_o; io_cycle = !d->iow_n;
    }
    if (d->iow_n && !iow_was && !dma) {
        if (ide.present() && IdeModel::is_port(wr_addr)) ide.write(wr_addr, wr_data);
        else io_write(wr_addr, wr_data);
    }
    if (d->memw_n && !memw_was && wr_addr >= 0xA0000 && wr_addr < 0xC0000)
        vram[wr_addr - 0xA0000] = wr_data;
    iow_was = d->iow_n; memw_was = d->memw_n;
}

// What the chips did, seen from outside, whatever the software says.
static long bursts, snoops, l2_writes;
static long backoff_clocks, hd_clashes;
static void watch() {
    if (!d->rst_n) return;
    // a data transfer with FRAME# held: the master meant to send more
    if (!d->pci_irdy_n && !d->pci_trdy_n && !d->pci_frame_n) bursts++;
    if (!d->snoop_n) snoops++;
    if (d->rst_n && !d->backoff_n) backoff_clocks++;
    if (d->rst_n && d->hd_clash) hd_clashes++;
}

static void tick() {
    d->pit_clk = (cycles % 28) < 14;
    d->kbc_a20 = kbc_a20;
    isa_before();
    sram.read(*d);
    if (d->rst_n)
        d->md_i = dram.clock(d->ras_n, d->cas_n, d->we_n, d->ma, d->md_o);
    sram.read(*d);
    if (d->rst_n) sram.write(*d);
    if (d->rst_n && d->cwe_n != 0xF) l2_writes++;
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
    isa_after();
    watch();
    if (keep_history) follow();
    cycles++;
}

static std::string screen() {
    std::string out;
    for (int y = 0; y < 25; y++) {
        std::string line;
        for (int x = 0; x < 80; x++) {
            const char c = vram[0x18000 + 2 * (80 * y + x)];
            line += c >= 32 && c < 127 ? c : ' ';
        }
        while (!line.empty() && line.back() == ' ') line.pop_back();
        if (!line.empty()) out += line + "\n";
    }
    return out;
}

static std::vector<uint8_t> load(const char *path, size_t size) {
    std::ifstream f(path, std::ios::binary);
    std::vector<uint8_t> v((std::istreambuf_iterator<char>(f)), {});
    if (v.size() != size) {
        std::fprintf(stderr, "%s: expected %zu bytes\n", path, size);
        std::exit(2);
    }
    return v;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::setvbuf(stdout, nullptr, _IOLBF, 4096);   // progress shows at once
    std::srand(486);
    long limit = 200000000;
    std::string on_screen, on_debug;
    for (int i = 1; i < argc; i++) {
        if (!std::strncmp(argv[i], "+bios=", 6)) bios = load(argv[i] + 6, 65536);
        if (!std::strncmp(argv[i], "+vga=", 5)) vga = load(argv[i] + 5, 32768);
        if (!std::strncmp(argv[i], "+cycles=", 8)) limit = std::atol(argv[i] + 8);
        if (!std::strncmp(argv[i], "+disk=", 6)) {
            std::ifstream f(argv[i] + 6, std::ios::binary);
            ide.disk.assign(std::istreambuf_iterator<char>(f), {});
            if (ide.disk.empty() || ide.disk.size() % 512) {
                std::fprintf(stderr, "%s: not a disk image\n", argv[i] + 6);
                return 2;
            }
        }
        if (!std::strncmp(argv[i], "+screen=", 8)) on_screen = argv[i] + 8;
        if (!std::strncmp(argv[i], "+debug=", 7)) on_debug = argv[i] + 7;
        if (!std::strcmp(argv[i], "+trace")) trace = true;
        if (!std::strcmp(argv[i], "+history")) keep_history = true;
        if (!std::strncmp(argv[i], "+dram=", 6)) {   // address bits per row
            const char *p = argv[i] + 6;
            for (int row = 0; row < 5; row++) {
                char *end;
                dram.width[row] = std::strtol(p, &end, 10);
                p = *end == ',' ? end + 1 : end;
            }
        }
        if (!std::strcmp(argv[i], "+chipset")) chipset = true;
        if (!std::strcmp(argv[i], "+cached")) cached = true;
    }
    if (bios.empty()) { std::fprintf(stderr, "+bios=<image> needed\n"); return 2; }
    d = std::make_unique<Vsaturn_486>();
    d->rst_n = 0; d->irq = 0; d->irq8_n = 1; d->sd_i = 0xFFFF;
    for (int i = 0; i < 16; i++) tick();
    d->rst_n = 1;
    bool found = false;
    while (cycles < limit && !d->shutdown && !found) {
        tick();
        if (cycles % 100000 == 0) {
            found = !(on_screen.empty() && on_debug.empty())
                    && screen().find(on_screen) != std::string::npos
                    && debug_text.find(on_debug) != std::string::npos;
            if (trace && cycles % 2000000 == 0)
            {
                std::string s = screen();
                if (!s.empty()) s.pop_back();
                std::printf("[%ld] at %08x+%08x dram %d disk %ld | %s\n", cycles,
                            d->cs_base, d->eip, dram.accesses, ide.sectors_read,
                            s.substr(s.rfind('\n') + 1).c_str());
            }
        }
    }
    std::printf("\n---- screen ----\n%s----\n", screen().c_str());
    std::printf("clocks %ld, DRAM accesses %d, DRAM errors %d, at %08x+%08x%s%s\n",
                cycles, dram.accesses, dram.errors, d->cs_base, d->eip,
                d->halted ? ", halted" : "", d->shutdown ? ", shutdown" : "");
    std::printf("PCI bursts %ld, snoops %ld, L2 SRAM writes %ld, DMA bytes %u/%u\n",
                bursts, snoops, l2_writes, dma_given, dma_taken);
    if (ide.present())
        std::printf("disk sectors read %ld, written %ld\n", ide.sectors_read,
                    ide.sectors_written);
    std::printf("BOFF# clocks %ld, HD clashes %ld\n", backoff_clocks, hd_clashes);
    std::printf("unmodelled ports:");
    for (auto &p : unclaimed) std::printf(" %x(%ld)", p.first, p.second);
    std::printf("\n");
    d->final();
    d.reset();
    bool ok = (on_screen.empty() && on_debug.empty()) || found;
    // +chipset: the features the set-up firmware turns on were really used
    if (chipset)
        ok = ok && bursts > 0 && snoops >= 64 && l2_writes > 1000
             && dma_given == 0 && dma_taken == 64 && backoff_clocks > 0;
    // +cached: the boot stub configured the chip set and it stayed that way
    if (cached) ok = ok && l2_writes > 100000;
    ok = ok && !dram.errors && !hd_clashes;
    std::printf("%s\n", ok ? "PASS" : "FAIL");
    return !ok;
}
