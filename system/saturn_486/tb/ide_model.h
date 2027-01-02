// An ATA disk on the ISA bus at 1F0-1F7h and 3F6h: device 0 only, PIO, the
// commands a PC BIOS and DOS use. The image is held in memory.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

struct IdeModel {
    static constexpr int HEADS = 16, SPT = 63;
    std::vector<uint8_t> disk;
    uint8_t count = 1, sector = 1, head = 0, cyl_lo = 0, cyl_hi = 0, control = 0;
    enum { Idle, Identify, Read, Write } state = Idle;
    bool pending = false;       // interrupt
    long lba = 0, left = 0, sectors_read = 0, sectors_written = 0;
    int word = 0;

    bool present() const { return !disk.empty(); }
    static bool is_port(unsigned p) { return (p >= 0x1F0 && p <= 0x1F7) || p == 0x3F6; }
    bool slave() const { return head & 0x10; }
    uint8_t status() const {
        if (control & 4) return 0x80;           // busy while held in reset
        return slave() ? 0 : state == Idle ? 0x50 : 0x58;
    }
    bool irq() const { return pending && !(control & 2); }

    uint16_t identify(int i) const {
        const uint32_t sectors = disk.size() / 512;
        switch (i) {
        case 0: return 0x0040;
        case 1: return sectors / (HEADS * SPT);
        case 3: return HEADS;
        case 5: return 512;      // bytes per sector: Bochs sizes transfers by it
        case 6: return SPT;
        case 27: return 'i' << 8 | 'd';
        case 28: return 'e' << 8 | ' ';
        case 49: return 0x0200;                 // LBA
        case 60: return sectors & 0xFFFF;
        case 61: return sectors >> 16;
        case 80: return 0x0008;
        default: return i >= 29 && i <= 46 ? 0x2020 : 0;
        }
    }
    void next_word() {
        if (++word < 256) return;
        word = 0;
        if (state == Read) sectors_read++;
        if (state == Write) sectors_written++;
        if (state == Write) pending = true;
        if (state == Identify || --left == 0) { state = Idle; return; }
        lba++;
        if (state == Read) pending = true;
    }
    uint16_t read(unsigned p) {
        if (p == 0x3F6) return status();
        switch (p & 7) {
        case 0: {
            uint16_t v = 0xFFFF;
            if (state == Identify) v = identify(word);
            else if (state == Read) v = disk[lba * 512 + 2 * word]
                                        | disk[lba * 512 + 2 * word + 1] << 8;
            else return v;
            next_word();
            return v;
        }
        case 1: return 0;                       // no error
        case 2: return count;
        case 3: return sector;
        case 4: return cyl_lo;
        case 5: return cyl_hi;
        case 6: return head;
        default: pending = false; return status();
        }
    }
    void command(uint8_t c) {
        if (slave()) return;
        word = 0;
        pending = true;
        state = Idle;
        if (c == 0xEC) { state = Identify; return; }
        if (c != 0x20 && c != 0x21 && c != 0x30 && c != 0x31) return;
        left = count ? count : 256;
        lba = head & 0x40 ? long(head & 0xF) << 24 | cyl_hi << 16 | cyl_lo << 8 | sector
              : (long(cyl_hi << 8 | cyl_lo) * HEADS + (head & 0xF)) * SPT + sector - 1;
        if (lba < 0 || size_t(lba + left) * 512 > disk.size()) {
            std::printf("disk access beyond the end: %ld+%ld\n", lba, left);
            std::exit(1);
        }
        state = c < 0x30 ? Read : Write;
        if (state == Write) pending = false;
    }
    void write(unsigned p, uint16_t v) {
        if (p == 0x3F6) {
            control = v;
            if (v & 4) { state = Idle; pending = false; head = 0; count = sector = 1;
                         cyl_lo = cyl_hi = 0; }
            return;
        }
        switch (p & 7) {
        case 0:
            if (state != Write) return;
            disk[lba * 512 + 2 * word] = v;
            disk[lba * 512 + 2 * word + 1] = v >> 8;
            next_word();
            break;
        case 2: count = v; break;
        case 3: sector = v; break;
        case 4: cyl_lo = v; break;
        case 5: cyl_hi = v; break;
        case 6: head = v; break;
        case 7: command(v); break;
        default: break;
        }
    }
};
