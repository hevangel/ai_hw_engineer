// C interface to the Verilated full card (ati_ega_wonder: ATI gate array,
// IBM EGA model, ATI ROM), loaded by scripts/rom_run.py --card full through
// ctypes.
//
// Clocking: one clk = one dot. The oscillators run freely: osc14 and osc16
// clock enables pulse on every clk, also during bus cycles, so the selected
// dot clock advances whatever the CPU does. Bus cycles follow the IBM EGA
// bench (design/ibm_ega/tb/ega_tb.cpp): strobe low 3 clocks (read data
// sampled after the third), strobe high 2 clocks, 1 idle clock.
//
// Frame capture: dots are split into lines at the falling edge of
// horizontal retrace and into frames at the falling edge of vertical
// retrace (polarity set by the caller from Misc Output bits 6-7). Only dots
// with display enable are kept, as 6-bit video values; the last complete
// frame is returned by egaw_card_frame.
#include "Vati_ega_wonder.h"
#include "verilated.h"
#include <cstdint>
#include <vector>

namespace {
struct Card {
    VerilatedContext ctx;
    Vati_ega_wonder* m;
    uint64_t clocks = 0;
    int hpol = 0, vpol = 0, prev_h = 0, prev_v = 0;
    std::vector<uint8_t> line;
    std::vector<std::vector<uint8_t>> frame, last;
    uint64_t frames_done = 0;

    explicit Card(int sw, int mon, int base_3xx) : m(new Vati_ega_wonder(&ctx)) {
        m->sw_i = sw & 15;
        m->sw58_i = mon & 15;
        m->base_3xx_i = base_3xx ? 1 : 0;
        m->reset_drv_i = 0;
        m->a_i = 0; m->d_i = 0;
        idle();
        m->rst_n = 0;
        for (int i = 0; i < 4; ++i) clk();
        m->rst_n = 1;
        for (int i = 0; i < 2; ++i) clk();
    }
    ~Card() { m->final(); delete m; }
    void idle() {
        m->ior_n_i = 1; m->iow_n_i = 1; m->memr_n_i = 1; m->memw_n_i = 1; m->aen_i = 0;
    }
    void record() {
        if (!m->pix_en_o) return;
        const int h = m->hsync_o ^ hpol, v = m->vsync_o ^ vpol;
        if (prev_h && !h) {
            if (!line.empty()) frame.push_back(line);
            line.clear();
        }
        if (prev_v && !v) {
            if (!frame.empty()) { last.swap(frame); ++frames_done; }
            frame.clear();
        }
        prev_h = h; prev_v = v;
        if (m->de_o) line.push_back(m->video_o & 0x3F);
    }
    void clk() {
        m->osc14_ce_i = 1; m->osc16_ce_i = 1; m->ext_osc_ce_i = 0;
        m->clk = 0; m->eval();
        m->clk = 1; m->eval();
        ++clocks;
        record();
    }
    void write(unsigned a, unsigned d, bool io) {
        m->a_i = a; m->d_i = d & 0xFF;
        if (io) m->iow_n_i = 0; else m->memw_n_i = 0;
        clk(); clk(); clk();
        m->iow_n_i = 1; m->memw_n_i = 1;
        clk(); clk();
        idle();
        clk();
    }
    int read(unsigned a, bool io) {
        m->a_i = a;
        if (io) m->ior_n_i = 0; else m->memr_n_i = 0;
        clk(); clk(); clk();
        m->clk = 0; m->eval();
        const int v = m->d_oe_o ? (int)m->d_o : -1;
        m->ior_n_i = 1; m->memr_n_i = 1;
        clk(); clk();
        idle();
        clk();
        return v;
    }
};
}  // namespace

extern "C" {
void* egaw_card_new(int sw, int mon, int base_3xx) { return new Card(sw, mon, base_3xx); }
void egaw_card_free(void* h) { delete static_cast<Card*>(h); }

// I/O write; returns 1 if the gate array trapped it (the EGA did not see it).
int egaw_card_io_write(void* h, int port, int value) {
    Card* c = static_cast<Card*>(h);
    int trapped = 0;
    c->m->a_i = port & 0x3FF; c->m->d_i = value & 0xFF; c->m->iow_n_i = 0;
    for (int i = 0; i < 3; ++i) { c->clk(); trapped |= c->m->trap_o; }
    c->m->iow_n_i = 1;
    c->clk(); c->clk();
    c->idle();
    c->clk();
    return trapped;
}
int egaw_card_io_read(void* h, int port) { return static_cast<Card*>(h)->read(port & 0x3FF, true); }
void egaw_card_mem_write(void* h, int addr, int value) { static_cast<Card*>(h)->write(addr & 0xFFFFF, value, false); }
int egaw_card_mem_read(void* h, int addr) { return static_cast<Card*>(h)->read(addr & 0xFFFFF, false); }
void egaw_card_run(void* h, long n) { Card* c = static_cast<Card*>(h); for (long i = 0; i < n; ++i) c->clk(); }
int egaw_card_nmi(void* h) { return static_cast<Card*>(h)->m->nmi_o; }
long long egaw_card_clocks(void* h) { return (long long)static_cast<Card*>(h)->clocks; }
void egaw_card_polarity(void* h, int hpol, int vpol) {
    Card* c = static_cast<Card*>(h); c->hpol = hpol & 1; c->vpol = vpol & 1;
}
long long egaw_card_frames(void* h) { return (long long)static_cast<Card*>(h)->frames_done; }
// Last complete frame: lines, and the width of line i; copies dots into buf.
int egaw_card_frame_lines(void* h) { return (int)static_cast<Card*>(h)->last.size(); }
int egaw_card_frame_line(void* h, int i, uint8_t* buf, int max) {
    Card* c = static_cast<Card*>(h);
    if (i < 0 || i >= (int)c->last.size()) return -1;
    const auto& l = c->last[i];
    const int n = (int)l.size() < max ? (int)l.size() : max;
    for (int k = 0; k < n; ++k) buf[k] = l[k];
    return (int)l.size();
}
}
