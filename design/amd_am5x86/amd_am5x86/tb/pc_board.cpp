// PC/AT-compatible motherboard around the Am5x86 pins, for DOS games.
//
//   Vamd_am5x86 bios.bin vgabios.bin disk.img OUTPUT [options]
//     --clocks N      stop after CLK N (default 4e9)
//     --frames N      stop after N distinct mode 13h frames
//     --until TEXT    stop when TEXT is on the 80x25 text screen
//     --save N        write OUTPUT/state-<clk>.bin every N CLK
//     --load FILE     continue from such a file
//     --wt            strap WB/WT# low (write-through cache)
//
// 16 MB RAM, two 8259A, 8254, CMOS, keyboard controller, VGA with four planes
// and an ATA disk. Memory and I/O answer without wait states. A second bus
// master snoops recently used lines through AHOLD and EADS#. Time is that of a
// 33.33 MHz CLK; the only distortion is the VGA status register, which changes
// on every read so that waits for vertical retrace stay short.
#include "Vamd_am5x86.h"
#include "verilated_save.h"

#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <vector>

namespace {

constexpr uint32_t kRam = 16 << 20;
constexpr uint32_t kClkHz = 33333333, kPitHz = 1193182;
constexpr int kHeads = 4, kSectors = 17;

[[noreturn]] void fail(const std::string& text) {
    std::printf("FAIL: %s\n", text.c_str());
    std::exit(1);
}

struct Pic {
    uint8_t irr, isr, mask, base, init, need_icw4, read_isr, lines;
    void raise(int line, bool level) {
        const uint8_t bit = 1 << line;
        if (level && !(lines & bit)) irr |= bit;
        if (!level) irr &= ~bit;
        lines = level ? lines | bit : lines & ~bit;
    }
    int pick() const {      // highest priority request above the one in service
        for (int line = 0; line < 8; line++) {
            if (isr >> line & 1) return -1;
            if (irr & ~mask & 1 << line) return line;
        }
        return -1;
    }
    void acknowledge(int line) { irr &= ~(1 << line); isr |= 1 << line; }
    void write(int a0, uint8_t data) {
        if (!a0 && data & 0x10) {
            init = 1; need_icw4 = data & 1; irr = isr = mask = 0; read_isr = 0;
        } else if (!a0 && data & 0x08) {
            if (data & 2) read_isr = data & 1;
        } else if (!a0) {
            if ((data & 0x60) == 0x60) isr &= ~(1 << (data & 7));
            else if (data & 0x20) isr &= isr - 1;
        } else if (init == 1) { base = data & 0xf8; init = 2; }
        else if (init == 2) init = need_icw4 ? 3 : 0;
        else if (init == 3) init = 0;
        else mask = data;
    }
    uint8_t read(int a0) const { return a0 ? mask : read_isr ? isr : irr; }
};

struct Counter {            // one 8254 channel, in PIT clocks
    uint32_t reload; uint64_t start; uint16_t latch;
    uint8_t mode, access, write_high, read_high, latched, low;
    uint16_t value(uint64_t now) const {
        const uint64_t passed = now - start;
        if (mode == 3) return reload - 2 * passed % reload;
        if (mode == 2) return reload - passed % reload;
        return reload - passed;
    }
    bool out(uint64_t now) const {
        const uint64_t passed = now - start;
        if (mode == 3) return passed % reload < (reload + 1) / 2;
        if (mode == 2) return passed % reload != reload - 1;
        return passed >= reload;
    }
};

struct State {              // everything a checkpoint has to restore
    uint64_t clk, retired, pit_base, frames, last_vga_write, snoops, hitm;
    Pic master, slave;
    Counter counter[3];
    uint8_t ready, a20, cmos_index, port61, shown_dirty;
    uint8_t kbd_data[4], kbd_count, kbd_command, kbd_mode;
    uint8_t seq[32], crtc[64], gc[32], attr[32], dac[768], latch[4];
    uint8_t seq_index, crtc_index, gc_index, attr_index, attr_flip, misc, dac_mask, status;
    int dac_write, dac_read;
    uint8_t ata_count, ata_sector, ata_low, ata_high, ata_head, ata_control, ata_irq, ata_mode;
    uint8_t ata_error;
    uint32_t ata_lba, ata_left, ata_offset, sectors_read, sectors_written;
    int inta_line;
    uint8_t ahold, eads, inv, parity, newest;
    uint32_t snoop_line, history[16];
    uint64_t last_hash, older_hash;
    uint32_t ferr_count, timer_irqs;
    uint8_t ignne;
} s;

std::vector<uint8_t> ram(kRam), planes(4 * 65536), disk, bios, vga_bios;
std::string output;
Vamd_am5x86* cpu;
FILE* frame_log;

std::vector<uint8_t> load(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    if (!file) fail("cannot open " + path);
    return {std::istreambuf_iterator<char>(file), {}};
}

uint64_t pit_now() { return s.clk * kPitHz / kClkHz; }
uint32_t word(int index) { return cpu->debug_state[index]; }

// ---- VGA ----

void capture() {
    uint8_t image[64000];
    const uint32_t start = s.crtc[0x0c] << 8 | s.crtc[0x0d];
    const bool chained = s.seq[4] & 8;
    for (uint32_t i = 0; i < 64000; i++)
        image[i] = planes[(i & 3) << 16 | ((start + (chained ? i & ~3u : i / 4)) & 0xffff)];
    uint64_t hash = 1469598103934665603ull;
    for (uint8_t pixel : image) hash = (hash ^ pixel) * 1099511628211ull;
    for (uint8_t level : s.dac) hash = (hash ^ level) * 1099511628211ull;
    // Quake's disk icon alternates between two pictures while it loads.
    if (hash == s.last_hash || hash == s.older_hash) return;
    s.older_hash = s.last_hash;
    s.last_hash = hash;
    char name[64];
    std::snprintf(name, sizeof name, "/frame-%05llu.ppm", (unsigned long long)s.frames);
    std::ofstream file(output + name, std::ios::binary);
    file << "P6\n320 200\n255\n";
    for (uint8_t pixel : image)
        for (int c = 0; c < 3; c++) {
            const uint8_t level = s.dac[3 * (pixel & s.dac_mask) + c] & 63;
            file.put(char(level << 2 | level >> 4));
        }
    std::fprintf(frame_log, "%llu %llu %llu %016llx\n", (unsigned long long)s.frames,
                 (unsigned long long)s.clk, (unsigned long long)s.retired, (unsigned long long)hash);
    std::fflush(frame_log);
    s.frames++;
}

uint8_t vga_read(uint32_t offset, bool commit) {
    if (s.seq[4] & 8) return planes[(offset & 3) << 16 | (offset & 0xfffc)];
    if (commit) for (int p = 0; p < 4; p++) s.latch[p] = planes[p << 16 | offset];
    if (!(s.gc[5] & 8)) return planes[(s.gc[4] & 3) << 16 | offset];
    uint8_t match = 0xff;
    for (int p = 0; p < 4; p++)
        if (s.gc[7] >> p & 1) match &= ~(planes[p << 16 | offset] ^ (s.gc[2] >> p & 1 ? 0xff : 0));
    return match;
}

void vga_write(uint32_t offset, uint8_t data) {
    s.last_vga_write = s.clk;
    s.shown_dirty = 1;
    const bool chained = s.seq[4] & 8;
    const uint32_t lane = offset & 3;
    if (chained) offset &= 0xfffc;
    const int turn = s.gc[3] & 7;
    const uint8_t rotated = data >> turn | data << (8 - turn);
    for (int p = 0; p < 4; p++) {
        if (!(s.seq[2] >> p & 1) || (chained && lane != uint32_t(p))) continue;
        uint8_t source = rotated, mask = s.gc[8];
        const uint8_t fill = s.gc[0] >> p & 1 ? 0xff : 0;
        switch (s.gc[5] & 3) {
            case 0: if (s.gc[1] >> p & 1) source = fill; break;
            case 1: planes[p << 16 | offset] = s.latch[p]; continue;
            case 2: source = data >> p & 1 ? 0xff : 0; break;
            case 3: source = fill; mask &= rotated; break;
        }
        switch (s.gc[3] >> 3 & 3) {
            case 1: source &= s.latch[p]; break;
            case 2: source |= s.latch[p]; break;
            case 3: source ^= s.latch[p]; break;
        }
        planes[p << 16 | offset] = (source & mask) | (s.latch[p] & ~mask);
    }
}

// ---- Memory ----

bool in_vga(uint32_t address) { return address >> 16 == 0xa; }

uint8_t memory_read(uint32_t address, bool commit) {
    if (in_vga(address)) return vga_read(address & 0xffff, commit);
    if (address >= 0xc0000 && address < 0xc8000) return vga_bios[address - 0xc0000];
    if (address >> 16 == 0xf || address >> 16 == 0xffff) return bios[address & 0xffff];
    if (address >= 0xc8000 && address < 0xf0000) return 0xff;
    return address < kRam ? ram[address] : 0xff;
}

void memory_write(uint32_t address, uint8_t data) {
    if (in_vga(address)) vga_write(address & 0xffff, data);
    else if (address < 0xc0000 || (address >= 0x100000 && address < kRam)) ram[address] = data;
}

// ---- ATA, PIO only ----

void ata_command(uint8_t command) {
    if (s.ata_head & 0x10) return;
    s.ata_offset = 0;
    s.ata_error = 0;
    switch (command) {
        case 0xec: s.ata_mode = 1; s.ata_left = 1; s.ata_irq = 1; break;
        case 0x20: case 0x21: case 0x30: case 0x31:
            s.ata_left = s.ata_count ? s.ata_count : 256;
            s.ata_lba = s.ata_head & 0x40
                ? (s.ata_head & 15) << 24 | s.ata_high << 16 | s.ata_low << 8 | s.ata_sector
                : ((s.ata_high << 8 | s.ata_low) * kHeads + (s.ata_head & 15)) * kSectors + s.ata_sector - 1;
            if ((uint64_t(s.ata_lba) + s.ata_left) * 512 > disk.size()) fail("ATA access beyond the disk");
            s.ata_mode = command & 0x10 ? 3 : 2;
            s.ata_irq = s.ata_mode == 2;
            break;
        case 0x40: case 0x41: case 0x91: case 0x10: s.ata_irq = 1; break;
        default: s.ata_error = 4; s.ata_irq = 1; break;
    }
}

uint16_t identify(int index) {
    static const char model[] = "Am5x86 GAME DISK     ";
    const uint32_t total = disk.size() / 512;
    switch (index) {
        case 0: return 0x40;
        case 1: case 54: return total / (kHeads * kSectors);
        case 3: case 55: return kHeads;
        case 5: return 512;
        case 6: case 56: return kSectors;
        case 47: return 0;
        case 49: return 0x200;
        case 53: return 1;
        case 57: case 60: return total;
        case 58: case 61: return total >> 16;
        case 80: return 8;
    }
    if (index >= 27 && index < 37) return model[2 * index - 54] << 8 | model[2 * index - 53];
    return index > 36 && index < 47 ? 0x2020 : 0;
}

uint16_t ata_word() {
    if (s.ata_mode == 1) return identify(s.ata_offset / 2);
    if (s.ata_mode != 2) return 0xffff;
    const uint32_t at = s.ata_lba * 512 + s.ata_offset;
    return disk[at] | disk[at + 1] << 8;
}

void ata_advance() {
    if ((s.ata_offset += 2) < 512) return;
    s.ata_offset = 0;
    if (s.ata_mode == 2) s.sectors_read++;
    if (s.ata_mode == 3) s.sectors_written++;
    s.ata_lba++;
    const bool writing = s.ata_mode == 3;
    if (--s.ata_left == 0) s.ata_mode = 0;
    if (writing || s.ata_left) s.ata_irq = 1;
}

uint8_t ata_status() {
    return s.ata_head & 0x10 ? 0 : s.ata_control & 4 ? 0x80 : (s.ata_mode ? 0x58 : 0x50) | (s.ata_error ? 1 : 0);
}

// ---- I/O ports ----

void keyboard_reply(std::initializer_list<uint8_t> data) {
    s.kbd_count = 0;
    for (uint8_t value : data) s.kbd_data[s.kbd_count++] = value;
}

uint8_t cmos(uint8_t index) {
    switch (index & 0x7f) {
        case 0x00: return 0x03;     // 01:02:03 on 22 June 1996
        case 0x02: return 0x02;
        case 0x04: return 0x01;
        case 0x06: return 7;
        case 0x07: return 0x22;
        case 0x08: return 0x06;
        case 0x09: return 0x96;
        case 0x32: return 0x19;
        case 0x0a: return 0x26;
        case 0x0b: return 0x02;
        case 0x0d: return 0x80;
        case 0x14: return 0x02;     // x87 present
        case 0x15: return 0x80;     // 640 KB
        case 0x16: return 0x02;
        case 0x18: case 0x31: return 0x3c;      // 15 MB above 1 MB
        case 0x3d: return 0x02;     // boot from the hard disk
        case 0x3f: return 0x01;
        default: return 0;
    }
}

uint8_t io_read(uint16_t port, bool commit) {
    switch (port) {
        case 0x20: case 0x21: return s.master.read(port & 1);
        case 0xa0: case 0xa1: return s.slave.read(port & 1);
        case 0x40: case 0x41: case 0x42: {
            Counter& c = s.counter[port & 3];
            const uint16_t value = c.latched ? c.latch : c.value(pit_now());
            const bool high = c.access == 2 || (c.access == 3 && c.read_high);
            if (commit) {
                if (c.access == 3) c.read_high = !c.read_high;
                if (high || c.access != 3) c.latched = 0;
            }
            return high ? value >> 8 : value;
        }
        case 0x60: {
            const uint8_t value = s.kbd_data[0];
            if (commit && s.kbd_count) {
                s.kbd_count--;
                std::memmove(s.kbd_data, s.kbd_data + 1, 3);
            }
            return value;
        }
        case 0x61: {
            const uint8_t value = (s.port61 & 15) | (s.clk / 500 & 1 ? 0x10 : 0) |
                                  (s.counter[2].out(pit_now()) ? 0x20 : 0);
            return value;
        }
        case 0x64: return 0x14 | (s.kbd_count ? 1 : 0);
        case 0x71: return cmos(s.cmos_index);
        case 0x92: return s.a20 << 1;
        case 0x1f1: return s.ata_error;
        case 0x1f2: return s.ata_count;
        case 0x1f3: return s.ata_sector;
        case 0x1f4: return s.ata_low;
        case 0x1f5: return s.ata_high;
        case 0x1f6: return s.ata_head;
        case 0x1f7: if (commit) s.ata_irq = 0; return ata_status();
        case 0x3f6: return ata_status();
        case 0x3c0: return s.attr_index;
        case 0x3c1: return s.attr[s.attr_index & 31];
        case 0x3c4: return s.seq_index;
        case 0x3c5: return s.seq[s.seq_index & 31];
        case 0x3c6: return s.dac_mask;
        case 0x3c9: {
            const uint8_t value = s.dac[s.dac_read];
            if (commit) s.dac_read = (s.dac_read + 1) % 768;
            return value;
        }
        case 0x3cc: return s.misc;
        case 0x3ce: return s.gc_index;
        case 0x3cf: return s.gc[s.gc_index & 31];
        case 0x3d4: return s.crtc_index;
        case 0x3d5: return s.crtc[s.crtc_index & 63];
        case 0x3ba: case 0x3da: {
            const uint8_t value = s.status;
            if (commit) { s.attr_flip = 0; s.status ^= 9; }
            return value;
        }
        default: return 0xff;
    }
}

void io_write(uint16_t port, uint8_t data) {
    switch (port) {
        case 0x20: case 0x21: s.master.write(port & 1, data); break;
        case 0xa0: case 0xa1: s.slave.write(port & 1, data); break;
        case 0x40: case 0x41: case 0x42: {
            Counter& c = s.counter[port & 3];
            uint32_t count = 0;
            if (c.access == 3 && !c.write_high) { c.low = data; c.write_high = 1; break; }
            count = c.access == 3 ? data << 8 | c.low : c.access == 2 ? data << 8 : data;
            c.write_high = 0;
            c.reload = count ? count : 65536;
            c.start = pit_now();
            break;
        }
        case 0x43: {
            if (data >> 6 == 3) break;
            Counter& c = s.counter[data >> 6];
            if ((data & 0x30) == 0) {
                if (!c.latched) { c.latch = c.value(pit_now()); c.latched = 1; c.read_high = 0; }
                break;
            }
            c.access = data >> 4 & 3;
            c.mode = data >> 1 & 7;
            if (c.mode > 5) c.mode -= 4;
            c.write_high = c.read_high = c.latched = 0;
            c.start = pit_now();
            break;
        }
        case 0x60:
            if (s.kbd_command == 0x60) s.kbd_mode = data;
            else if (s.kbd_command == 0xd1) s.a20 = data >> 1 & 1;
            else if (s.kbd_command == 0) {
                if (data == 0xff) keyboard_reply({0xfa, 0xaa});
                else if (data == 0xf2) keyboard_reply({0xfa, 0xab, 0x83});
                else keyboard_reply({0xfa});
            }
            s.kbd_command = 0;
            break;
        case 0x61: s.port61 = data; break;
        case 0x64:
            s.kbd_command = 0;
            switch (data) {
                case 0x20: keyboard_reply({s.kbd_mode}); break;
                case 0xaa: keyboard_reply({0x55}); break;
                case 0xab: keyboard_reply({0x00}); break;
                case 0xd0: keyboard_reply({uint8_t(1 | s.a20 << 1)}); break;
                case 0xdd: s.a20 = 0; break;
                case 0xdf: s.a20 = 1; break;
                case 0x60: case 0xd1: case 0xd4: s.kbd_command = data; break;
                case 0xfe: fail("system reset requested");
            }
            break;
        case 0x70: s.cmos_index = data; break;
        case 0x92: s.a20 = data >> 1 & 1; if (data & 1) fail("system reset requested"); break;
        case 0xf0: s.ignne = 1; break;
        case 0x1f2: s.ata_count = data; break;
        case 0x1f3: s.ata_sector = data; break;
        case 0x1f4: s.ata_low = data; break;
        case 0x1f5: s.ata_high = data; break;
        case 0x1f6: s.ata_head = data; break;
        case 0x1f7: ata_command(data); break;
        case 0x3f6:
            s.ata_control = data;
            if (data & 4) {
                s.ata_mode = s.ata_irq = s.ata_low = s.ata_high = s.ata_head = 0;
                s.ata_count = s.ata_sector = 1;
            }
            break;
        case 0x3c0:
            if (s.attr_flip) s.attr[s.attr_index & 31] = data; else s.attr_index = data;
            s.attr_flip = !s.attr_flip;
            break;
        case 0x3c2: s.misc = data; break;
        case 0x3c4: s.seq_index = data; break;
        case 0x3c5: s.seq[s.seq_index & 31] = data; break;
        case 0x3c6: s.dac_mask = data; break;
        case 0x3c7: s.dac_read = 3 * data; break;
        case 0x3c8: s.dac_write = 3 * data; break;
        case 0x3c9: s.dac[s.dac_write] = data; s.dac_write = (s.dac_write + 1) % 768; break;
        case 0x3ce: s.gc_index = data; break;
        case 0x3cf: s.gc[s.gc_index & 31] = data; break;
        case 0x3d4: s.crtc_index = data; break;
        case 0x3d5:
            s.crtc[s.crtc_index & 63] = data;
            // Doom flips pages through the start address.
            if (s.crtc_index == 0x0c && ram[0x449] == 0x13 && !(s.seq[4] & 8)) capture();
            break;
        case 0x402: case 0x403: case 0x500: std::fputc(data, stdout); break;  // Bochs BIOS console
        default: break;
    }
}

// ---- Bus ----

uint32_t read_bus(bool commit) {
    const uint32_t address = cpu->a_o << 2;
    const unsigned lanes = ~cpu->be_n & 15;
    uint32_t data = 0xffffffff;
    auto put = [&](int lane, uint8_t value) {
        data = (data & ~(0xffu << 8 * lane)) | uint32_t(value) << 8 * lane;
    };
    if (!cpu->mio_o && !cpu->dc_o) {        // interrupt acknowledge
        if (address) return data;
        uint8_t vector;
        if (s.inta_line < 0) vector = s.master.base + 7;
        else if (s.inta_line < 8) vector = s.master.base + s.inta_line;
        else vector = s.slave.base + s.inta_line - 8;
        put(0, vector);
        return data;
    }
    if (!cpu->mio_o && address == 0x1f0 && (lanes & 3) == 3) {
        const uint16_t first = ata_word();
        put(0, first); put(1, first >> 8);
        if (commit) ata_advance();
        if (lanes != 3) fail("32-bit ATA data transfer");
        return data;
    }
    for (int lane = 0; lane < 4; lane++)
        if (cpu->mio_o || lanes >> lane & 1)
            put(lane, cpu->mio_o ? memory_read(address + lane, commit && lanes >> lane & 1)
                                 : io_read(address + lane, commit));
    return data;
}

void write_bus() {
    const uint32_t address = cpu->a_o << 2;
    const unsigned lanes = ~cpu->be_n & 15;
    if (!cpu->mio_o && !cpu->dc_o) return;  // special cycle
    if (!cpu->mio_o && address == 0x1f0 && (lanes & 3) == 3) {
        if (s.ata_mode != 3 || lanes != 3) fail("unexpected ATA data write");
        disk[s.ata_lba * 512 + s.ata_offset] = cpu->d_o;
        disk[s.ata_lba * 512 + s.ata_offset + 1] = cpu->d_o >> 8;
        ata_advance();
        return;
    }
    for (int lane = 0; lane < 4; lane++) {
        if (!(lanes >> lane & 1)) continue;
        const uint8_t data = cpu->d_o >> 8 * lane;
        if (cpu->mio_o) memory_write(address + lane, data);
        else io_write(address + lane, data);
    }
}

void acknowledge() {
    int line = s.master.pick();
    s.inta_line = line;
    if (line < 0) return;                   // spurious: vector 7, nothing in service
    s.master.acknowledge(line);
    if (line == 0) s.timer_irqs++;
    if (line != 2) return;
    line = s.slave.pick();
    s.inta_line = 8 + (line < 0 ? 7 : line);
    if (line >= 0) s.slave.acknowledge(line);
}

void drive_inputs() {
    const uint32_t address = cpu->a_o << 2;
    cpu->ken_n = !(cpu->mio_o && address < kRam && (address < 0xa0000 || address >= 0x100000));
    cpu->brdy_n = !s.ready;
    if (s.ready && !cpu->wr_o) cpu->d_i = read_bus(false);
}

void step() {
    // Pins settle before the edge; their values at the edge decide the cycle.
    drive_inputs();
    cpu->eval();
    const bool ready = s.ready;
    if (ready) {
        if (!cpu->mio_o && !cpu->dc_o && !cpu->wr_o && (cpu->a_o << 2) == 4) acknowledge();
        if (cpu->wr_o) write_bus(); else read_bus(true);
    }
    const bool start = !cpu->ads_n;
    s.ready = start || (ready && cpu->blast_n);
    if (start && cpu->mio_o && !s.ahold) s.history[s.newest = (s.newest + 1) & 15] = cpu->a_o >> 2;
    // Snoops: AHOLD, EADS# four clocks later, HITM# two clocks after that.
    switch (s.clk & 1023) {
        case 1000: s.ahold = 1; break;
        case 1004: s.eads = 1; s.snoop_line = s.history[(s.newest - 3) & 15]; s.inv = s.parity; break;
        case 1005: s.eads = 0; s.parity = !s.parity; break;
        case 1007: s.snoops++; s.hitm += !cpu->hitm_n; break;
        case 1020: s.ahold = 0; break;
    }
    if (cpu->ferr_n) s.ignne = 0;
    else if (!(s.slave.lines & 0x20)) s.ferr_count++;

    s.clk++;
    cpu->clk = cpu->core_clk = 1;
    cpu->eval();
    s.retired += cpu->retire;

    if ((s.clk & 15) == 0) s.master.raise(0, s.counter[0].reload && s.counter[0].out(pit_now()));
    s.slave.raise(6, s.ata_irq && !(s.ata_control & 2));
    s.slave.raise(5, !cpu->ferr_n && !s.ignne);
    s.master.raise(1, s.kbd_count && s.kbd_mode & 1);
    s.master.raise(2, s.slave.pick() >= 0);
    cpu->intr = s.master.pick() >= 0;
    cpu->a20m_n = s.a20;
    cpu->ignne_n = !s.ignne;
    cpu->ahold = s.ahold;
    cpu->eads_n = !s.eads;
    cpu->inv = s.inv;
    cpu->a_i = s.snoop_line;

    cpu->clk = cpu->core_clk = 0;
    cpu->eval();
    for (int phase = 0; phase < 3; phase++) {
        cpu->core_clk = 1;
        cpu->eval();
        s.retired += cpu->retire;
        cpu->core_clk = 0;
        cpu->eval();
    }
}

std::string text_screen() {
    std::string text;
    const uint32_t start = 0xb8000 + 2 * (s.crtc[0x0c] << 8 | s.crtc[0x0d]);
    for (int row = 0; row < 25; row++) {
        std::string line;
        for (int col = 0; col < 80; col++) {
            const char c = ram[(start + 2 * (80 * row + col)) & 0xfffff];
            line += c >= 32 && c < 127 ? c : ' ';
        }
        line.erase(line.find_last_not_of(' ') + 1);
        text += line + "\n";
    }
    text.erase(text.find_last_not_of('\n') + 1);
    return text;
}

void save() {
    const std::string name = output + "/state-" + std::to_string(s.clk) + ".bin";
    VerilatedSave file;
    file.open(name.c_str());
    file.write(&s, sizeof s);
    for (auto* data : {&ram, &planes, &disk}) file.write(data->data(), data->size());
    file << *cpu;
    file.close();
}

void restore(const char* name) {
    VerilatedRestore file;
    file.open(name);
    if (!file.isOpen()) fail(std::string("cannot open ") + name);
    file.read(&s, sizeof s);
    for (auto* data : {&ram, &planes, &disk}) file.read(data->data(), data->size());
    file >> *cpu;
    file.close();
}

}  // namespace

int main(int argc, char** argv) {
    if (argc < 5) fail("usage: bios vgabios disk output [options]");
    setvbuf(stdout, nullptr, _IOLBF, 0);
    bios = load(argv[1]);
    vga_bios = load(argv[2]);
    disk = load(argv[3]);
    output = argv[4];
    if (bios.size() != 65536 || vga_bios.size() != 32768) fail("wrong ROM size");
    uint64_t clocks = 4000000000ull, frames = ~0ull, save_every = 0;
    std::string until;
    const char* checkpoint = nullptr;
    bool write_through = false;
    for (int i = 5; i < argc; i++) {
        const std::string option = argv[i];
        if (option == "--wt") { write_through = true; continue; }
        if (++i == argc) fail("missing value for " + option);
        if (option == "--clocks") clocks = std::strtoull(argv[i], nullptr, 0);
        else if (option == "--frames") frames = std::strtoull(argv[i], nullptr, 0);
        else if (option == "--save") save_every = std::strtoull(argv[i], nullptr, 0);
        else if (option == "--until") until = argv[i];
        else if (option == "--load") checkpoint = argv[i];
        else fail("unknown option " + option);
    }
    frame_log = std::fopen((output + "/frames.txt").c_str(), checkpoint ? "a" : "w");
    if (!frame_log) fail("cannot write to " + output);

    cpu = new Vamd_am5x86;
    if (checkpoint) restore(checkpoint);
    else {
        std::memset(&s, 0, sizeof s);
        s.a20 = 1;
        s.dac_mask = 0xff;
        s.ata_count = s.ata_sector = 1;
        s.ata_control = 2;
        s.master.mask = s.slave.mask = 0xff;
        for (Counter& c : s.counter) { c.reload = 65536; c.mode = 3; c.access = 3; }
        cpu->wb_wt_n = !write_through;
        cpu->up_n = cpu->smi_n = cpu->stpclk_n = cpu->flush_n = cpu->boff_n = 1;
        cpu->bs8_n = cpu->bs16_n = cpu->ready_n = cpu->brdy_n = 1;
        cpu->ignne_n = cpu->a20m_n = cpu->eads_n = 1;
        for (int i = 0; i < 4; i++) step();
        cpu->rst_n = 1;
        s.retired = 0;
    }

    const auto began = std::chrono::steady_clock::now();
    const uint64_t first = s.clk;
    std::string shown, reason = "clock limit";
    while (s.clk < clocks) {
        step();
        if (cpu->shutdown) { reason = "processor shutdown"; break; }
        // A chained mode 13h picture is complete once its writes pause.
        if (s.shown_dirty && s.clk - s.last_vga_write > 20000) {
            s.shown_dirty = 0;
            if (ram[0x449] == 0x13 && s.seq[4] & 8) capture();
        }
        if (s.frames >= frames) { reason = "frame limit"; break; }
        if (save_every && s.clk % save_every == 0) save();
        if (s.clk % 5000000 == 0 || (!until.empty() && s.clk % 100000 == 0)) {
            const std::string text = ram[0x449] == 3 ? text_screen() : "";
            if (s.clk % 5000000 == 0) {
                const double seconds = std::chrono::duration<double>(
                    std::chrono::steady_clock::now() - began).count();
                std::printf("CLK %llu retired %llu pc %08x cr0 %08x mode %02x sectors %u irq0 %u "
                            "frames %llu snoops %llu/%llu (%.0f CLK/s)\n",
                            (unsigned long long)s.clk, (unsigned long long)s.retired,
                            word(17) + word(8), word(34), ram[0x449], s.sectors_read, s.timer_irqs,
                            (unsigned long long)s.frames, (unsigned long long)s.hitm,
                            (unsigned long long)s.snoops, (s.clk - first) / seconds);
                if (!text.empty() && text != shown) std::printf("---- screen\n%s\n----\n", (shown = text).c_str());
            }
            if (!until.empty() && text.find(until) != std::string::npos) { reason = "text found"; break; }
        }
    }
    if (ram[0x449] == 3) std::printf("---- screen\n%s\n----\n", text_screen().c_str());
    std::printf("Stopped: %s at CLK %llu, %llu instructions, %llu frames, %u sectors read, %u written, "
                "%llu of %llu snoops answered with HITM#, %u FERR#\n", reason.c_str(),
                (unsigned long long)s.clk, (unsigned long long)s.retired, (unsigned long long)s.frames,
                s.sectors_read, s.sectors_written, (unsigned long long)s.hitm,
                (unsigned long long)s.snoops, s.ferr_count);
    std::fclose(frame_log);
    return reason == "processor shutdown" || (reason == "clock limit" && (frames != ~0ull || !until.empty()));
}
