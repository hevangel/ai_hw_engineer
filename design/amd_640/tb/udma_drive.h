#pragma once
#include <cstdint>
#include <vector>

// ---- Ultra DMA drive, written from the ATA/ATAPI-4 protocol ----------
static uint16_t ata_crc(uint16_t c, uint16_t w) {
    for (int k = 15; k >= 0; k--)
        c = (c << 1) ^ ((((c >> 15) ^ (w >> k)) & 1) ? 0x1021 : 0);
    return c;
}
struct UdmaDrive {
    bool to_mem = true;
    std::vector<uint16_t> give, got;
    size_t pos = 0, total = 0;
    int pause_at = -1;             // end the burst early after this many words
    int rate = 2;                  // clocks per strobe edge
    int timer = 0, extra = 0, strobe = 1, bursts = 0, idle = 0;
    bool req = false, acked = false, last_h = true;
    uint16_t crc = 0x4aba, host_crc = 0, last_dd = 0;
    int crc_errors = 0;

    // inputs seen this clock, outputs for the next
    void step(bool dmack, bool dior, bool stop, uint16_t dd_o, uint16_t &dd_i,
              int &dmarq, int &iordy) {
        const size_t sent = to_mem ? pos : got.size();
        if (!acked && dmack) { acked = true; crc = 0x4aba; bursts++; extra = 2; timer = rate; last_h = dior; }
        if (acked && !dmack) {                           // burst over: CRC
            host_crc = last_dd;
            crc_errors += host_crc != crc;
            acked = false;
            idle = 6;
        }
        if (idle) idle--;
        const bool more = sent < total;
        if (!acked) req = more && !idle;
        if (stop) req = false;
        if (acked && !stop && pause_at >= 0 && (int)sent == pause_at) {
            req = false; pause_at = -1;
        }
        if (acked && dmack) {
            if (to_mem) {
                if (timer) timer--;
                // after HDMARDY drops up to two more words may still arrive
                const bool may = dior || extra > 0;
                if (req && !stop && !timer && may && more) {
                    if (!dior) extra--; else extra = 2;
                    dd_i = give[pos++];
                    crc = ata_crc(crc, dd_i);
                    strobe ^= 1;
                    timer = rate;
                }
                if (!more) req = false;
            } else {
                if (!stop && bool(dior) != last_h) {
                    got.push_back(dd_o);
                    crc = ata_crc(crc, dd_o);
                }
                last_h = dior;
            }
        }
        last_dd = dd_o;
        dmarq = req;
        static int tick = 0;
        iordy = to_mem ? strobe : (++tick % 11 > 3);     // DDMARDY pauses
    }
};

