// Intel486 bus master (data sheet 9.2 and 10.2: ADS#, BRDY#, KEN#, BLAST#,
// burst order, BOFF#). The including testbench provides d, tick() and CHECK;
// its tick() sets bfm_boff to BOFF# as sampled at the clock edge, and may check
// bfm_drives, set while the processor drives the data bus.
//
// BOFF# drops the transfer under way: the processor floats its buses from the
// next clock and, a clock after BOFF# is gone, runs that transfer and the ones
// left again from ADS#. While floated, and in the ADS# clock, the data bus here
// carries garbage, so data taken then shows.
#pragma once
#ifndef BFM_SMIACT
#define BFM_SMIACT(v) (d->smiact_n = (v))
#endif
enum Kind { INTA = 0, SPECIAL = 1, IORD = 2, IOWR = 3, CODE = 4, MEMRD = 6, MEMWR = 7 };
struct Res { std::vector<uint32_t> data; bool ken; int clocks; };
static int bfm_backoffs;

// One bus cycle. A read for which KEN# is sampled low becomes a line fill.
static Res cycle(Kind k, uint32_t addr, unsigned be, uint32_t wdata = 0,
                 bool smm = false) {
    Res res{{}, false, 0};
    bool ken_before = false, read = k == CODE || k == MEMRD;
    const bool write = k == IOWR || k == MEMWR;
    int total = 1;
    bool issue = true;                           // ADS# is due
    for (int n = 0; n < total; n++) {
        for (;;) {
            if (issue) {
                d->ads_n = 0; d->m_io_n = k >> 2 & 1; d->d_c_n = k >> 1 & 1;
                d->w_r_n = k & 1;
                d->a = (addr ^ (4u * n)) >> 2; d->be_n = n ? 0 : ~be & 0xF;
                BFM_SMIACT(!smm); d->blast_n = 1;
                d->d_i = 0xBADC0FFE;
                CHECK(d->brdy_n == 1, "no ready outside a cycle");
                tick();
                d->ads_n = 1;
                d->d_i = wdata;
                issue = false;
                if (!bfm_boff) continue;
            } else {
                d->eval();
                if (!d->brdy_n) break;
                ken_before = !d->ken_n;
                bfm_drives = write;
                tick();
                bfm_drives = false;
                if (++res.clocks > 100000) { CHECK(false, "cycle hangs"); return res; }
                if (!bfm_boff) continue;
            }
            // backed off
            ++bfm_backoffs;
            d->d_i = 0xBADC0FFE;
            for (int i = 0; bfm_boff && i < 100000; i++) tick();
            CHECK(!bfm_boff, "BOFF# ends");
            issue = true;
        }
        d->eval();
        if (n == 0 && read && ken_before) { total = 4; res.ken = true; }
        res.data.push_back(d->d_o);
        d->blast_n = n + 1 < total;
        bfm_drives = write;
        tick();                                  // the ready clock ends
        bfm_drives = false;
        CHECK(!bfm_boff, "no BOFF# with BRDY#");
        ++res.clocks;
        CHECK(d->brdy_n == 1, "BRDY# is one clock per transfer");
        if (n + 1 < total) {                     // 486 burst order
            d->a = (addr ^ (4u * (n + 1))) >> 2;
            d->be_n = 0;
        }
    }
    return res;
}
