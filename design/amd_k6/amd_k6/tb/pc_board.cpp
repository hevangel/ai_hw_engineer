// PC/AT-compatible motherboard around the K6 pins, for DOS games.
//
//   Vtb_pc bios.bin vgabios.bin disk.img OUTPUT [options]
//     --clocks N      stop after CLK N (default 4e9)
//     --frames N      stop after N distinct mode 13h frames
//     --until TEXT    stop when TEXT is on the 80x25 text screen
//     --wt            strap WB/WT# low (write-through cache)
//     --no-na         keep NA# high (else the board gives it in half of the cycles)
//     --bf N          BF[2:0], the clock multiplier of DS table 13 (default 6: 2x)
//
// 16 MB RAM on the 64-bit bus, two 8259A, 8254, CMOS, keyboard controller,
// VGA with four planes and an ATA disk; the device models are those of the
// K5 board. Memory and I/O answer without wait states. Another master makes an
// inquiry for a recently used line through AHOLD and EADS# every 1024 clocks. Time is that
// of a 66.67 MHz CLK; the only distortion is the VGA status register, which changes on every
// read so that waits for vertical retrace stay short. The bus protocol monitor
// runs all the time and ends the run at the first violation.
#include "Vtb_pc.h"
#include "verilated.h"
#include "board.h"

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
constexpr uint32_t kClkHz = 66666667, kPitHz = 1193182;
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

struct State {
    uint64_t clk, retired, pit_base, frames, last_vga_write, snoops, hitm, faults;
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
    uint8_t parity, newest;
    uint32_t history[16];
    uint64_t last_hash, older_hash;
    uint32_t ferr_count, timer_irqs;
    uint8_t ignne;
} s;

std::vector<uint8_t> planes(4 * 65536), disk, bios, vga_bios;
std::string output;
Vtb_pc* cpu;
Board<Vtb_pc>* bus;
std::vector<uint8_t> memory_(kRam);
FILE* frame_log;

std::vector<uint8_t> load(const std::string& path) {
    std::ifstream file(path, std::ios::binary);
    if (!file) fail("cannot open " + path);
    return {std::istreambuf_iterator<char>(file), {}};
}

uint64_t pit_now() { return s.clk * kPitHz / kClkHz; }
uint8_t ram(uint32_t a) { return memory_[a]; }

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
    static const char model[] = "AMD-K6 GAME DISK     ";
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
            if (s.crtc_index == 0x0c && ram(0x449) == 0x13 && !(s.seq[4] & 8)) capture();
            break;
        case 0x402: case 0x403: case 0x500: std::fputc(data, stdout); break;  // Bochs BIOS console
        default: break;
    }
}

// ---- Bus ----

// The VGA window, and ROM and holes between it and 1 MB. Without data this only
// asks whether the address belongs here (such lines are not cached).
bool device_memory(uint32_t address, uint8_t enables, uint64_t* data, bool write) {
    if (address < 0xa0000 || (address >= 0x100000 && address < kRam)) return false;
    if (!data) return true;
    if (address >> 16 != 0xa) {
        if (address >> 16 == 0xb) return false;         // text memory is plain RAM
        if (!write) {
            *data = ~0ull;
            const uint32_t base = address & ~7u;
            if (base >= 0xc0000 && base < 0xc8000) std::memcpy(data, &vga_bios[base - 0xc0000], 8);
            else if (base >> 16 == 0xf || base >> 16 == 0xffff) std::memcpy(data, &bios[base & 0xffff], 8);
        }
        return true;
    }
    if (!write) *data = 0;
    for (int lane = 0; lane < 8; lane++) if (enables >> lane & 1) {
        const uint32_t offset = ((address & ~7u) + lane) & 0xffff;
        if (write) vga_write(offset, uint8_t(*data >> 8 * lane));
        else *data |= uint64_t(vga_read(offset, true)) << 8 * lane;
    }
    return true;
}

uint64_t port_read(uint32_t address, uint8_t enables) {
    uint64_t data = ~0ull;
    if (address == 0x1f0 && enables & 1) {
        if (enables != 3) fail("ATA data transfer that is not 16 bits wide");
        data = data << 16 | ata_word();
        ata_advance();
        return data;
    }
    for (int lane = 0; lane < 8; lane++) if (enables >> lane & 1)
        data = (data & ~(0xffull << 8 * lane)) | uint64_t(io_read((address & ~7u) + lane, true)) << 8 * lane;
    return data;
}

void port_write(uint32_t address, uint8_t enables, uint64_t data) {
    if (address == 0x1f0 && enables & 1) {
        if (s.ata_mode != 3 || enables != 3) fail("unexpected ATA data write");
        disk[s.ata_lba * 512 + s.ata_offset] = data;
        disk[s.ata_lba * 512 + s.ata_offset + 1] = data >> 8;
        ata_advance();
        return;
    }
    for (int lane = 0; lane < 8; lane++) if (enables >> lane & 1) io_write((address & ~7u) + lane, uint8_t(data >> 8 * lane));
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

uint8_t interrupt_vector() {
    acknowledge();
    if (s.inta_line < 0) return s.master.base + 7;
    return s.inta_line < 8 ? s.master.base + s.inta_line : s.slave.base + s.inta_line - 8;
}

// One processor clock. The board acts in those that end with a rising edge of CLK
bool clock_once() {
    cpu->ce = bus->edge();
    const bool ce = cpu->ce;
    if (ce) bus->sample();
    cpu->clk = 1; cpu->eval(); cpu->clk = 0;
    if (ce) bus->drive();
    cpu->eval();
    s.retired += cpu->retired;
    s.faults += cpu->exc_v;
    return ce;
}

void step() {                           // one CLK
    while (!clock_once()) {}
    s.clk++;
    // Inquiries: for a line that was on the bus a little while ago
    if ((s.clk & 1023) == 900 && !bus->asking()) {
        bus->asks.push_back({s.history[(s.newest - 3) & 15] << 5, bool(s.parity)});
        s.parity = !s.parity;
    }
    if (cpu->ferr_n) s.ignne = 0;
    else if (!(s.slave.lines & 0x20)) s.ferr_count++;

    if ((s.clk & 15) == 0) s.master.raise(0, s.counter[0].reload && s.counter[0].out(pit_now()));
    s.slave.raise(6, s.ata_irq && !(s.ata_control & 2));
    s.slave.raise(5, !cpu->ferr_n && !s.ignne);
    s.master.raise(1, s.kbd_count && s.kbd_mode & 1);
    s.master.raise(2, s.slave.pick() >= 0);
    cpu->intr = s.master.pick() >= 0;
    cpu->a20m_n = s.a20;
    cpu->ignne_n = !s.ignne;
}

std::string text_screen() {
    std::string text;
    const uint32_t start = 0xb8000 + 2 * (s.crtc[0x0c] << 8 | s.crtc[0x0d]);
    for (int row = 0; row < 25; row++) {
        std::string line;
        for (int col = 0; col < 80; col++) {
            const char c = ram((start + 2 * (80 * row + col)) & 0xfffff);
            line += c >= 32 && c < 127 ? c : ' ';
        }
        line.erase(line.find_last_not_of(' ') + 1);
        text += line + "\n";
    }
    text.erase(text.find_last_not_of('\n') + 1);
    return text;
}

}  // namespace

int main(int argc, char** argv) {
    if (argc < 5) fail("usage: bios vgabios disk output [options]");
    Verilated::commandArgs(argc, argv);
    setvbuf(stdout, nullptr, _IOLBF, 0);
    bios = load(argv[1]);
    vga_bios = load(argv[2]);
    disk = load(argv[3]);
    output = argv[4];
    if (bios.size() != 65536 || vga_bios.size() != 32768) fail("wrong ROM size");
    uint64_t clocks = 4000000000ull, frames = ~0ull;
    std::string until;
    bool write_through = false, pipelined = true;
    int bf = 6;
    for (int i = 5; i < argc; i++) {
        const std::string option = argv[i];
        if (option[0] == '+') continue;     // for the simulator
        if (option == "--wt") { write_through = true; continue; }
        if (option == "--no-na") { pipelined = false; continue; }
        if (++i == argc) fail("missing value for " + option);
        if (option == "--clocks") clocks = std::strtoull(argv[i], nullptr, 0);
        else if (option == "--frames") frames = std::strtoull(argv[i], nullptr, 0);
        else if (option == "--until") until = argv[i];
        else if (option == "--bf") bf = std::atoi(argv[i]);
        else fail("unknown option " + option);
    }
    frame_log = std::fopen((output + "/frames.txt").c_str(), "w");
    if (!frame_log) fail("cannot write to " + output);

    cpu = new Vtb_pc;
    bus = new Board<Vtb_pc>(*cpu);
    bus->na = pipelined ? 2 : 0;
    bus->mon.count = true;                  // a locked operand across doublewords has two writes
    bool shutdown = false;
    // RAM below 16 Mbytes but for the VGA window and the ROMs, which are not cached
    bus->ken = [](uint32_t a) { return !device_memory(a, 0, nullptr, false) && a < kRam; };
    bus->wb = [write_through](uint32_t a) { return !write_through && !device_memory(a, 0, nullptr, false); };
    bus->read = [](uint32_t a, const Board<Vtb_pc>::Cycle& c) -> uint64_t {
        uint64_t data = ~0ull;
        // The bus model asks for four quadwords of every cycle: a device is read once
        if (!c.mio && a != c.a) return data;
        if (c.mio && !c.burst && a != c.a) return data;
        if (!c.mio && !c.dc) return c.be == 1 ? interrupt_vector() : 0;     // the second of the two acknowledge cycles
        if (!c.mio) return port_read(a, c.be);
        if (device_memory(a, c.be, &data, false)) return data;
        if (a < kRam) std::memcpy(&data, &memory_[a], 8);
        return data;
    };
    bus->write = [](uint32_t a, uint8_t be, uint64_t d) {
        if (device_memory(a, be, &d, true)) return;
        if (a < kRam) for (int i = 0; i < 8; i++) if (be >> i & 1) memory_[a + i] = d >> 8 * i;
    };
    // I/O writes and special cycles have no memory behind them
    bus->ended = [&](Board<Vtb_pc>::Cycle& c) {
        if (c.mio || !c.wr) return;
        if (c.dc) port_write(c.a, c.be, c.d[0]);
        else if (c.be == 1) shutdown = true;
    };
    bus->started = [](Board<Vtb_pc>::Cycle& c) {
        if (c.mio && c.cache && !(c.wr && c.inquiry)) s.history[s.newest = (s.newest + 1) & 15] = c.a >> 5;
    };
    bus->answered = [](uint32_t, bool, bool, bool hitm) { s.snoops++; s.hitm += hitm; };
    {
        std::memset(&s, 0, sizeof s);
        s.a20 = 1;
        s.dac_mask = 0xff;
        s.ata_count = s.ata_sector = 1;
        s.ata_control = 2;
        s.master.mask = s.slave.mask = 0xff;
        for (Counter& c : s.counter) { c.reload = 65536; c.mode = 3; c.access = 3; }
        bus->reset();
        cpu->flush_n = cpu->smi_n = cpu->stpclk_n = cpu->ignne_n = cpu->a20m_n = 1;
        cpu->nmi = cpu->init = cpu->intr = 0;
        cpu->bf = bf;
        cpu->reset = 1;
        for (int i = 0; i < 80; i++) clock_once();
        cpu->reset = 0;
        s.retired = 0;
    }

    const auto began = std::chrono::steady_clock::now();
    const uint64_t first = s.clk;
    std::string shown, reason = "clock limit";
    while (s.clk < clocks) {
        step();
        if (bus->mon.errors) fail("bus protocol violation");
        if (shutdown) { reason = "processor shutdown"; break; }
        // A chained mode 13h picture is complete once its writes pause.
        if (s.shown_dirty && s.clk - s.last_vga_write > 20000) {
            s.shown_dirty = 0;
            if (ram(0x449) == 0x13 && s.seq[4] & 8) capture();
        }
        if (s.frames >= frames) { reason = "frame limit"; break; }
        if (s.clk % 5000000 == 0 || (!until.empty() && s.clk % 100000 == 0)) {
            const std::string text = ram(0x449) == 3 ? text_screen() : "";
            if (s.clk % 5000000 == 0) {
                const double seconds = std::chrono::duration<double>(
                    std::chrono::steady_clock::now() - began).count();
                std::printf("CLK %llu retired %llu pc %08x cr0 %08x mode %02x sectors %u irq0 %u "
                            "frames %llu snoops %llu/%llu (%.0f CLK/s)\n",
                            (unsigned long long)s.clk, (unsigned long long)s.retired,
                            cpu->ipc, cpu->cr0, ram(0x449), s.sectors_read, s.timer_irqs,
                            (unsigned long long)s.frames, (unsigned long long)s.hitm,
                            (unsigned long long)s.snoops, (s.clk - first) / seconds);
                if (!text.empty() && text != shown) std::printf("---- screen\n%s\n----\n", (shown = text).c_str());
            }
            if (!until.empty() && text.find(until) != std::string::npos) { reason = "text found"; break; }
        }
    }
    if (ram(0x449) == 3) std::printf("---- screen\n%s\n----\n", text_screen().c_str());
    std::printf("Stopped: %s at CLK %llu, %llu instructions, %llu frames, %u sectors read, %u written, "
                "%llu of %llu snoops answered with HITM#, %u FERR#\n", reason.c_str(),
                (unsigned long long)s.clk, (unsigned long long)s.retired, (unsigned long long)s.frames,
                s.sectors_read, s.sectors_written, (unsigned long long)s.hitm,
                (unsigned long long)s.snoops, s.ferr_count);
    std::fclose(frame_log);
    return reason == "processor shutdown" || (reason == "clock limit" && (frames != ~0ull || !until.empty()));
}
