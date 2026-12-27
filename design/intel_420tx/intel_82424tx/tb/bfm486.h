// Intel486 bus master (data sheet 9.2 and 10.2: ADS#, BRDY#, KEN#, BLAST#,
// burst order). The including testbench provides d, tick() and CHECK.
#pragma once
#ifndef BFM_SMIACT
#define BFM_SMIACT(v) (d->smiact_n = (v))
#endif
enum Kind { INTA = 0, SPECIAL = 1, IORD = 2, IOWR = 3, CODE = 4, MEMRD = 6, MEMWR = 7 };
struct Res { std::vector<uint32_t> data; bool ken; int clocks; };

// One bus cycle. A read for which KEN# is sampled low becomes a line fill.
static Res cycle(Kind k, uint32_t addr, unsigned be, uint32_t wdata = 0,
                 bool smm = false) {
    Res res{{}, false, 0};
    d->ads_n = 0; d->m_io_n = k >> 2 & 1; d->d_c_n = k >> 1 & 1; d->w_r_n = k & 1;
    d->a = addr >> 2; d->be_n = ~be & 0xF; BFM_SMIACT(!smm); d->blast_n = 1;
    CHECK(d->brdy_n == 1, "no ready outside a cycle");
    tick();
    d->ads_n = 1; d->a = 0x3FFFFFFF; d->be_n = 0;   // sampled with ADS# only
    d->a = addr >> 2; d->be_n = ~be & 0xF;
    d->d_i = wdata;
    bool ken_before = false, read = k == CODE || k == MEMRD;
    int total = 1;
    for (int n = 0; n < total; n++) {
        for (;;) {
            d->eval();
            if (!d->brdy_n) break;
            ken_before = !d->ken_n;
            tick();
            if (++res.clocks > 100000) { CHECK(false, "cycle hangs"); return res; }
        }
        if (n == 0 && read && ken_before) { total = 4; res.ken = true; }
        res.data.push_back(d->d_o);
        d->blast_n = n + 1 < total;
        tick();                                  // the ready clock ends
        ++res.clocks;
        CHECK(d->brdy_n == 1, "BRDY# is one clock per transfer");
        if (n + 1 < total) {                     // 486 burst order
            d->a = (addr ^ (4u * (n + 1))) >> 2;
            d->be_n = 0;
        }
    }
    return res;
}
