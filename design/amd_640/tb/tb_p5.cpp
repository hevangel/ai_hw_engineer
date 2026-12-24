// Runs a PC BIOS on the Pentium core and both chips and reports what it did.
// Usage: tb_p5 <bios image> <video bios> [max clocks] [clocks per PIT input]
//              [board init image] [disk image]
// With a board init image the reset vector goes there first (tb/board_init.S);
// with a disk image the run passes when its boot code reports success.
// A small third argument shortens the firmware's timer delays.
//
// The BIOS prints through the Bochs debug ports 402h/403h, which the bench
// reads off the bus, and on the screen of the video card model. A PS/2
// keyboard model answers on the keyboard link. The run passes when the text
// screen reports that there is nothing to boot.
#include "Vtb_p5.h"
#include "ata_disk.h"
#include "bench_base.h"
#include <cstring>
#include <deque>
#include <string>

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 3) {
        std::fprintf(stderr, "usage: tb_p5 <bios> <video bios> [clocks] [pit divider]\n");
        return 2;
    }
    std::vector<uint8_t> rom(0x80000, 0xff), image;
    FILE *f = std::fopen(argv[1], "rb");
    if (!f) { std::perror(argv[1]); return 2; }
    for (int c; (c = std::fgetc(f)) != EOF;) image.push_back(c);
    std::fclose(f);
    if (argc > 5 && argv[5][0]) {
        FILE *g = std::fopen(argv[5], "rb");
        if (!g) { std::perror(argv[5]); return 2; }
        size_t at = 0xa000;
        for (int c; (c = std::fgetc(g)) != EOF; at++) {
            if (image.size() != 0x10000 || image[at]) {
                std::fprintf(stderr, "no free space at F000:A000 in this BIOS\n");
                return 2;
            }
            image[at] = c;
        }
        std::fclose(g);
        // jmp F000:A000
        const uint8_t jump[5] = {0xea, 0x00, 0xa0, 0x00, 0xf0};
        std::memcpy(&image[0xfff0], jump, 5);
    }
    static AtaDisk disk;
    disk.trace = std::getenv("ATA_TRACE") != nullptr;
    if (argc > 6) {
        FILE *g = std::fopen(argv[6], "rb");
        if (!g) { std::perror(argv[6]); return 2; }
        for (int c; (c = std::fgetc(g)) != EOF;) disk.image.push_back(c);
        std::fclose(g);
    }
    // the image ends at the top of the ROM space
    std::memcpy(&rom[rom.size() - image.size()], image.data(), image.size());
    std::vector<uint8_t> vga(0x30000, 0);      // A0000h-CFFFFh
    f = std::fopen(argv[2], "rb");
    if (!f) { std::perror(argv[2]); return 2; }
    for (size_t i = 0x20000; i < vga.size(); i++) {
        const int c = std::fgetc(f);
        vga[i] = c == EOF ? 0xff : c;
    }
    std::fclose(f);
    const uint64_t limit = argc > 3 ? std::strtoull(argv[3], nullptr, 0) : 60000000ull;

    const int pit_div = argc > 4 ? std::atoi(argv[4]) : 28;

    static BenchT<Vtb_p5> b;
    auto &d = b.d;
    d.rst_n = 0;
    for (int i = 0; i < 5; i++) b.raw_tick();
    d.rst_n = 1;

    std::string text, line, dma_text;
    std::deque<int> keys;              // bytes the keyboard will send
    std::vector<int> sent;
    uint64_t retired = 0, halted_for = 0, kbd_wait = 0;
    int pit = 0, eoi = 0;
    bool stop = false;
    while (b.cycles < limit && !stop) {
        d.pit_clk = ++pit >= pit_div;
        if (d.pit_clk) pit = 0;
        d.kbd_valid = !keys.empty() && kbd_wait > 200;
        if (d.kbd_valid) d.kbd_data = keys.front();
        d.clk = 0; d.eval();
        d.rom_data = rom[d.rom_addr];
        d.eval();
        const uint32_t off = (uint32_t(d.vga_addr) << 2) - 0xa0000;
        if (off < vga.size()) {
            uint32_t v;
            std::memcpy(&v, &vga[off], 4);
            d.vga_rdata = v;
        }
        d.eval();
        const bool vw = d.vga_we && off < 0x20000;
        const int vbe = d.vga_be;
        const uint32_t vd = d.vga_wdata;
        disk.step(d.ide_pio, d.ide_rd, d.ide_alt, d.ide_da, d.ide_dd_o);
        d.ide_dd_i = disk.read(d.ide_da, d.ide_alt);
        d.ide_irq = disk.intrq();
        d.eval();
        const bool taken = d.kbd_valid && d.kbd_ready;
        b.raw_tick();
        if (vw)
            for (int i = 0; i < 4; i++)
                if (vbe >> i & 1) vga[off + i] = vd >> (8 * i);
        if (taken) { keys.pop_front(); kbd_wait = 0; }
        kbd_wait++;
        if (d.dma_out_valid) dma_text += char(d.dma_out & 0xff);
        if (d.kbd_tx_valid) {
            sent.push_back(d.kbd_tx);
            keys.push_back(0xfa);                    // acknowledge
            if (d.kbd_tx == 0xff) keys.push_back(0xaa);      // self test passed
            if (d.kbd_tx == 0xf2) { keys.push_back(0xab); keys.push_back(0x83); }
            kbd_wait = 0;
        }
        if (d.iow_valid) {
            const int port = d.iow_port, v = d.iow_data & 0xff;
            if (port == 0x400 || port == 0x401) std::printf("[panic port %x: %04x]\n", port, d.iow_data & 0xffff);
            if (port >= 0x400 && port <= 0x403) {
                text += char(v);
                if (v == '\n') { std::printf("bios: %s\n", line.c_str()); line.clear(); }
                else line += char(v);
            }
            if (port == 0x20 && v == 0x20) eoi++;
        }
        retired += d.cpu_retire + d.cpu_retire2;
        if (d.cpu_unsupported) { std::printf("unsupported instruction at %08x\n", d.cpu_pc); stop = true; }
        if (d.cpu_shutdown) { std::printf("processor shutdown at %08x\n", d.cpu_pc); stop = true; }
        // halted with interrupts off: the firmware has given up for good
        halted_for = d.cpu_halted && !d.cpu_if ? halted_for + 1 : 0;
        if (halted_for > 1000) stop = true;
    }
    if (!line.empty()) std::printf("bios: %s\n", line.c_str());
    std::printf("clocks %llu, instructions %llu, pc %08x, halted %d, if %d\n",
                (unsigned long long)b.cycles, (unsigned long long)retired,
                d.cpu_pc, d.cpu_halted, d.cpu_if);
    std::printf("DRAM activates %llu, refreshes %llu, errors %llu; L2 lines %zu\n",
                (unsigned long long)b.activates, (unsigned long long)b.refreshes,
                (unsigned long long)b.dram_errors, b.l2_tags.size());
    if (!dma_text.empty()) std::printf("DMA read from memory: %s\n", dma_text.c_str());
    std::printf("modified lines written back: %u\n", unsigned(d.n_writeback));
    if (!disk.image.empty())
        std::printf("disk: %d commands, %d sectors read, %d written\n",
                    disk.commands, disk.reads, disk.writes);
    std::printf("keyboard commands:");
    for (int c : sent) std::printf(" %02x", c);
    std::printf("\ninterrupts ended with EOI: %d\nscreen:\n", eoi);
    std::string screen;
    for (int r = 0; r < 25; r++) {
        std::string s;
        for (int c = 0; c < 80; c++) {
            const uint8_t ch = vga[0x18000 + 2 * (80 * r + c)];
            s += ch >= 32 && ch < 127 ? char(ch) : ' ';
        }
        while (!s.empty() && s.back() == ' ') s.pop_back();
        if (!s.empty()) std::printf("  | %s\n", s.c_str());
        screen += s + "\n";
    }
    // the BIOS run ends on the screen, the snoop test on the debug port
    const bool disk_ok = screen.find("DISK BOOT PASS") != std::string::npos
                         && disk.writes == 8 && b.dram_errors == 0;
    const bool ok = !disk.image.empty() ? disk_ok : (screen.find("No bootable device") != std::string::npos
                     || (text.find("SNOOP PASS") != std::string::npos
                         && dma_text == "DIRTY!!!"))
                    && b.dram_errors == 0;
    std::printf("%s\n", ok ? "PASS: firmware reached the end of the boot sequence"
                           : "FAIL: no boot message on the screen");
    return ok ? 0 : 1;
}
