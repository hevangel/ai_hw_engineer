// Shared by both benches: clock, DRAM and L2 SRAM models and processor-side
// accessors. `step` is one clock including whatever surrounds the chips.
#pragma once
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <functional>
#include <map>
#include <tuple>
#include <vector>

template <class Model>
struct BenchT {
    Model d;
    uint64_t cycles = 0;

    // ---- DRAM: cells addressed by what appears on the pins ----------
    std::map<std::tuple<int, int, int>, std::pair<uint64_t, uint8_t>> cells;
    int row[6] = {0}, ras_was = 0x3f;
    bool sel_valid = false;
    std::tuple<int, int, int> sel;
    uint64_t refreshes = 0, bank_accesses[6] = {0};
    bool sdram_mode = false;
    bool in_refresh = false;
    uint64_t activates = 0, precharges = 0, dram_errors = 0;
    bool open[6] = {false};
    // L2 tag and data SRAM
    std::map<int, uint16_t> l2_tags;
    std::map<int, uint64_t> l2_data;

    static int low_bank(int ras) {
        for (int b = 0; b < 6; b++)
            if (!(ras >> b & 1)) return b;
        return -1;
    }

    void dram_model() {
        const int ras = d.ras_n;
        const bool sr = !d.sras_n, sc = !d.scas_n;
        if (ras == 0 && (sr || !sdram_mode)) {
            if (!in_refresh) {
                refreshes++; in_refresh = true;
                for (bool o : open) dram_errors += o;
            }
        } else
            in_refresh = false;
        if (ras != 0) {
            const int b = low_bank(ras);
            if (sdram_mode) {
                if (sr && !sc && b >= 0) {
                    if (!d.we_n) { precharges++; open[b] = false; }
                    else {
                        dram_errors += open[b];
                        open[b] = true; row[b] = d.ma; activates++;
                    }
                }
                if (sc && !sr && b >= 0) {
                    dram_errors += !open[b];
                    sel = {b, row[b], d.ma & ~(1 << 10)};
                    sel_valid = true;
                    if (!d.we_n) store();
                    if (d.ma >> 10 & 1) open[b] = false;        // auto precharge
                    bank_accesses[b]++;
                }
            } else if (b >= 0) {
                if (ras_was >> b & 1) { row[b] = d.ma; activates++; }
                if (d.cas_n != 0xff) {
                    sel = {b, row[b], d.ma};
                    if (!sel_valid) bank_accesses[b]++;
                    sel_valid = true;
                    if (!d.we_n) store();
                }
            }
        } else
            sel_valid = false;
        ras_was = ras;
        uint64_t v = 0;
        uint8_t c = 0;
        if (cells.count(sel)) { v = cells[sel].first; c = cells[sel].second; }
        d.md_i = v;
        d.md_check_i = c;
    }

    void store() {
        auto &cell = cells[sel];
        for (int i = 0; i < 8; i++)
            if (!(d.cas_n >> i & 1)) {
                cell.first &= ~(0xffULL << (8 * i));
                cell.first |= d.md_o & (0xffULL << (8 * i));
            }
        cell.second = d.md_check_o;
    }

    void raw_tick() {
        d.clk = 0; d.eval();
        dram_model();
        d.l2_tag_rdata = l2_tags[d.l2_tag_index];
        d.l2_data_rdata = l2_data[d.l2_data_index];
        d.eval();
        const bool tw = d.l2_tag_we;
        const int ti = d.l2_tag_index, di = d.l2_data_index, dw = d.l2_data_we;
        const uint16_t tv = d.l2_tag_wdata;
        const uint64_t dv = d.l2_data_wdata;
        d.clk = 1; d.eval();
        if (tw) l2_tags[ti] = tv;
        for (int i = 0; i < 8; i++)
            if (dw >> i & 1)
                l2_data[di] = (l2_data[di] & ~(0xffULL << 8 * i)) | (dv & (0xffULL << 8 * i));
        cycles++;
    }

    // One clock including whatever surrounds the chips.
    std::function<void()> step;

    // ---- processor side --------------------------------------------
    bool boff = false;
    uint64_t cpu(bool io, bool we, uint32_t addr, uint8_t be, uint64_t data) {
        d.host_io = io; d.host_we = we; d.host_addr = addr >> 3;
        d.host_be = be; d.host_wdata = data; d.host_req = 1;
        for (int i = 0; i < 20000; i++) {
            step();
            if (d.host_ack) {
                const uint64_t r = d.host_rdata;
                boff = d.host_boff;
                d.host_req = 0;
                step();
                return r;
            }
        }
        std::fprintf(stderr, "processor cycle hung at %08x\n", addr);
        std::exit(1);
    }

    static uint8_t lanes(uint32_t addr, int n) { return ((1 << n) - 1) << (addr & 7); }
    void outp(uint16_t port, uint32_t v, int n = 1) {
        cpu(true, true, port, lanes(port, n), uint64_t(v) << (8 * (port & 7)));
    }
    uint32_t inp(uint16_t port, int n = 1) {
        const uint64_t r = cpu(true, false, port, lanes(port, n), 0);
        return uint32_t(r >> (8 * (port & 7))) & (n == 4 ? ~0u : (1u << (8 * n)) - 1);
    }
    static uint32_t cfg_address(int bus, int dev, int fn, int reg) {
        return 0x80000000u | bus << 16 | dev << 11 | fn << 8 | (reg & 0xfc);
    }
    uint32_t pci_read(int dev, int fn, int reg, int n = 4) {
        outp(0xcf8, cfg_address(0, dev, fn, reg), 4);
        return inp(0xcfc + (reg & 3), n);
    }
    void pci_write(int dev, int fn, int reg, uint32_t v, int n = 1) {
        outp(0xcf8, cfg_address(0, dev, fn, reg), 4);
        outp(0xcfc + (reg & 3), v, n);
    }
    void mem_write(uint32_t a, uint64_t v, uint8_t be = 0xff) {
        cpu(false, true, a, be, v);
    }
    uint64_t mem_read(uint32_t a) { return cpu(false, false, a, 0xff, 0); }
};
