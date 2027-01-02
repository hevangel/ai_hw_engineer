// Fast page mode DRAM array as the controller drives it, checked clock by clock
// against 70 ns part limits at 30 ns per clock: tRP 50 ns (2 clocks), tRAS 70
// ns to 100 us (3 to 3333), tRCD 20 ns, tRAC 70 ns (data no earlier than the
// third clock of RAS), tCP 10 ns, CAS before RAS refresh. Rows may hold parts
// with 9, 10 or 11 multiplexed address bits, or nothing.
#pragma once
#include <cstdint>
#include <cstdio>
#include <map>

struct DramModel {
    int width[5] = {11, 11, 11, 11, 11};   // 0: empty row
    std::map<uint64_t, uint32_t> cells;
    int errors = 0, refreshes = 0, accesses = 0;
    unsigned ras = 0x1F, cas = 0xFF;       // previous clock
    long now = 0, ras_fall[5] = {0}, ras_rise[5] = {-10, -10, -10, -10, -10};
    unsigned row_addr[5] = {0};
    bool refreshing = false;

    void err(const char *what) {
        if (errors++ < 10) std::printf("DRAM clock %ld: %s\n", now, what);
    }
    // Call once per clock with the pins of that clock; returns the data bus.
    uint32_t clock(unsigned r, unsigned c, bool we_n, unsigned ma, uint32_t md) {
        uint32_t out = 0xFFFFFFFF;
        now++;
        bool cbr = false;
        for (int i = 0; i < 5; i++) {
            bool was = !(ras >> i & 1), is = !(r >> i & 1);
            if (!was && is) {
                if (now - ras_rise[i] < 2) err("RAS precharge too short");
                ras_fall[i] = now;
                row_addr[i] = ma;
                if (c != 0xFF) { cbr = true; if (cas == 0xFF) err("no CAS setup"); }
            }
            if (was && !is) {
                if (now - ras_fall[i] < 3) err("RAS pulse too short");
                ras_rise[i] = now;
            }
            if (is && now - ras_fall[i] > 3333) err("RAS low over 100 us");
        }
        if (cbr) { refreshing = true; refreshes++; if (r != 0) err("partial refresh"); }
        if (r == 0x1F) refreshing = false;
        if (!refreshing && c != 0xFF && r != 0x1F) {
            int row = -1;
            for (int i = 0; i < 5; i++)
                if (!(r >> i & 1)) { if (row >= 0) err("two rows"); row = i; }
            int bank = (c & 0x0F) == 0x0F;       // 1: CAS[7:4]
            unsigned lanes = ~(bank ? c >> 4 : c) & 0xF;
            if ((c & 0x0F) != 0x0F && (c >> 4) != 0x0F) err("both banks");
            if (cas == 0xFF) {                   // CAS falls
                accesses++;
                if (now - ras_fall[row] < 2) err("tRCD or tRAC");
            } else {
                err("CAS held over a clock");
            }
            if (width[row]) {
                unsigned mask = (1u << width[row]) - 1;
                uint64_t at = uint64_t(row) << 32 | uint64_t(bank) << 31
                              | uint64_t(row_addr[row] & mask) << 12 | (ma & mask);
                auto it = cells.find(at);
                uint32_t v = it == cells.end() ? 0 : it->second;
                if (!we_n) {
                    for (int b = 0; b < 4; b++)
                        if (lanes >> b & 1)
                            v = (v & ~(0xFFu << 8 * b)) | (md & 0xFFu << 8 * b);
                    cells[at] = v;
                } else {
                    out = v;
                }
            }
        }
        ras = r;
        cas = c;
        return out;
    }
};
