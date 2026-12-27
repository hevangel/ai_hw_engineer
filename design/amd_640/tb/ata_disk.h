// ATA hard disk on the primary channel, written from the ATA-2 register model:
// PIO only, one drive (master). Driven once per clock with the pins.
#pragma once
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

struct AtaDisk {
    static constexpr int HEADS = 16, SPT = 63;
    std::vector<uint8_t> image;
    int reads = 0, writes = 0, commands = 0;
    bool trace = false;            // log commands and task-file accesses
    int words = 0;                 // data words since the last other access

    uint8_t feat = 0, sc = 1, sn = 1, cl = 0, ch = 0, dh = 0, ctl = 0;
    uint8_t status = 0x50, error = 1;
    std::vector<uint16_t> buf;
    size_t pos = 0;
    uint32_t lba = 0;
    int left = 0;
    bool writing = false, irq = false;
    // the cycle in progress
    bool was = false, was_rd = false, was_alt = false;
    int was_da = 0;
    uint16_t was_dd = 0;

    bool master() const { return !(dh & 0x10); }

    uint16_t read(int da, bool alt) const {
        if (image.empty() || !master()) return 0;
        if (alt) return status;
        switch (da) {
        case 0: return pos < buf.size() ? buf[pos] : 0xffff;
        case 1: return error;
        case 2: return sc;
        case 3: return sn;
        case 4: return cl;
        case 5: return ch;
        case 6: return dh;
        default: return status;
        }
    }

    void load() {                        // next sector into the buffer
        buf.assign(256, 0);
        if (size_t(lba) * 512 + 512 <= image.size())
            std::memcpy(buf.data(), &image[size_t(lba) * 512], 512);
        pos = 0;
    }
    void done(uint8_t st) { status = st; irq = true; }

    void identify() {
        buf.assign(256, 0);
        const uint32_t n = image.size() / 512, cyls = n / (HEADS * SPT);
        buf[0] = 0x0040; buf[1] = cyls; buf[3] = HEADS; buf[6] = SPT;
        // words 4 and 5 are unformatted bytes per track and per sector; real
        // drives fill them and the Bochs BIOS takes its transfer size from 5
        buf[4] = 512 * SPT; buf[5] = 512;
        auto text = [&](int at, int words, const char *s) {
            const size_t len = std::strlen(s);
            for (int i = 0; i < words; i++) {
                const int a = 2 * i < (int)len ? s[2 * i] : ' ';
                const int b = 2 * i + 1 < (int)len ? s[2 * i + 1] : ' ';
                buf[at + i] = a << 8 | b;
            }
        };
        text(10, 10, "SIM0001");
        text(27, 20, "SIMULATED DISK");
        buf[49] = 0x0200;                              // LBA
        buf[53] = 1; buf[54] = cyls; buf[55] = HEADS; buf[56] = SPT;
        buf[57] = buf[60] = n & 0xffff; buf[58] = buf[61] = n >> 16;
        buf[80] = 0x001e;
        pos = 0;
    }

    void command(int c) {
        commands++;
        error = 0;
        irq = false;
        left = sc ? sc : 256;
        lba = dh & 0x40 ? (dh & 15u) << 24 | ch << 16 | cl << 8 | sn
                        : ((ch << 8 | cl) * HEADS + (dh & 15)) * SPT + sn - 1;
        writing = false;
        if (c == 0xec) { identify(); left = 1; done(0x58); }
        else if (c == 0x20 || c == 0x21) { load(); reads++; done(0x58); }
        else if (c == 0x30 || c == 0x31) { buf.assign(256, 0); pos = 0; writing = true; status = 0x58; }
        else if (c == 0x91 || (c & 0xf0) == 0x10 || c == 0xef || c == 0x70) done(0x50);
        else { error = 4; done(0x51); }
    }

    void sector_done() {                 // the host moved 256 words
        if (writing) {
            if (size_t(lba) * 512 + 512 <= image.size())
                std::memcpy(&image[size_t(lba) * 512], buf.data(), 512);
            writes++;
        }
        lba++;
        if (--left > 0) {
            if (writing) { pos = 0; done(0x58); }
            else { load(); reads++; done(0x58); }
        } else {
            status = 0x50;
            buf.clear();
            if (writing) irq = true;
        }
    }

    void write(int da, bool alt, uint16_t v) {
        if (alt) {                                     // device control
            if ((ctl & 4) && !(v & 4)) {               // end of soft reset
                status = 0x50; error = 1; sc = sn = 1; cl = ch = 0; dh = 0;
                buf.clear(); irq = false;
            } else if (v & 4) status = 0x80;
            ctl = v;
            return;
        }
        if (da == 6) { dh = v; return; }
        // The other task-file registers are loaded whichever device is
        // selected; only data and commands belong to the selected one.
        if (!master() && (da == 0 || da == 7)) return;
        switch (da) {
        case 0:
            if (writing && pos < buf.size()) {
                buf[pos++] = v;
                if (pos == buf.size()) sector_done();
            }
            break;
        case 1: feat = v; break;
        case 2: sc = v; break;
        case 3: sn = v; break;
        case 4: cl = v; break;
        case 5: ch = v; break;
        default: command(v); break;
        }
    }

    // pio: a cycle is on the pins; rd: DIOR#, else DIOW#
    void step(bool pio, bool rd, bool alt, int da, uint16_t dd) {
        if (was && !pio && trace) {
            if (was_da == 0 && !was_alt) words++;
            else {
                if (words) std::fprintf(stderr, "ata: %d data words, pos %zu\n", words, pos);
                words = 0;
                std::fprintf(stderr, "ata: %s %s%d = %02x\n", was_rd ? "read " : "write",
                             was_alt ? "ctl" : "reg", was_da,
                             was_rd ? read(was_da, was_alt) : was_dd);
            }
        }
        if (was && !pio) {
            if (!was_rd) write(was_da, was_alt, was_dd);
            else if (!was_alt && master()) {
                if (was_da == 7) irq = false;
                if (was_da == 0 && !writing && pos < buf.size()) {
                    if (++pos == buf.size()) sector_done();
                }
            }
        }
        was = pio; was_rd = rd; was_alt = alt; was_da = da; was_dd = dd;
    }
    bool intrq() const { return irq && !(ctl & 2) && master(); }
};
