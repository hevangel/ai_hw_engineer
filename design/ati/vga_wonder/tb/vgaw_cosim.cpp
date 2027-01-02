// C interface to the Verilated ati_vga_wonder card, loaded by
// scripts/cosim.py through ctypes. One clk = one dot; the three oscillator
// enables pulse on every clk. Bus cycles as design/ibm_vga/tb/vga_tb.cpp.
// A frame is the set of display-enabled dots between vertical retraces,
// split into lines at horizontal retrace; each dot is r | g<<6 | b<<12.
#include "Vati_vga_wonder.h"
#include "verilated.h"
#include <cstdint>
#include <vector>

namespace {
struct Card {
    VerilatedContext ctx;
    Vati_vga_wonder* m;
    int hpol = 0, vpol = 0, prev_h = 0, prev_v = 0;
    std::vector<uint32_t> line;
    std::vector<std::vector<uint32_t>> frame, last, fields[2];
    long long frames_done = 0;

    explicit Card(int mem) : m(new Vati_vga_wonder(&ctx)) {
#ifdef ATI_PLUS                              // design/ati/vga_wonder_plus
        m->mem_size_i = mem & 3;
#else
        m->mem_512k_i = mem ? 1 : 0;
#endif
        m->load_i = 7;                       // colour monitor
        m->reset_drv_i = 0; m->a_i = 0; m->d_i = 0; m->ee_do_i = 1;
        m->mouse_en_i = 1; m->mouse_sec_i = 0;
#ifndef ATI_PLUS
        m->mouse_irq_sel_i = 8;
#endif
        m->mouse_xq_i = 0; m->mouse_yq_i = 0; m->mouse_button_n_i = 7;
        idle();
        m->rst_n = 0;
        for (int i = 0; i < 4; ++i) clk();
        m->rst_n = 1;
        for (int i = 0; i < 2; ++i) clk();
    }
    ~Card() { m->final(); delete m; }
    void idle() { m->ior_n_i = 1; m->iow_n_i = 1; m->memr_n_i = 1; m->memw_n_i = 1; m->aen_i = 0; }
    void record() {
        if (!m->pix_en_o) return;
        const int h = m->hsync_o ^ hpol, v = m->vsync_o ^ vpol;
        if (prev_h && !h) { if (!line.empty()) frame.push_back(line); line.clear(); }
        if (prev_v && !v) {
            if (!frame.empty()) { last.swap(frame); fields[m->field_o & 1] = last; ++frames_done; }
            frame.clear();
        }
        prev_h = h; prev_v = v;
        if (m->de_o) line.push_back(m->r_o | (m->g_o << 6) | (m->b_o << 12));
    }
    void clk() {
        m->dot_ce_i = 1;
        m->clk = 0; m->eval();
        m->clk = 1; m->eval();
        record();
    }
    void write(unsigned a, unsigned d, bool io) {
        m->a_i = a; m->d_i = d & 0xFF;
        if (io) m->iow_n_i = 0; else m->memw_n_i = 0;
        clk(); clk(); clk();
        m->iow_n_i = 1; m->memw_n_i = 1;
        clk(); clk(); idle(); clk();
    }
    int read(unsigned a, bool io) {
        m->a_i = a;
        if (io) m->ior_n_i = 0; else m->memr_n_i = 0;
        clk(); clk(); clk();
        m->clk = 0; m->eval();
        const int v = m->d_oe_o ? (int)m->d_o : -1;
        m->ior_n_i = 1; m->memr_n_i = 1;
        clk(); clk(); idle(); clk();
        return v;
    }
};
Card* C(void* h) { return static_cast<Card*>(h); }
}  // namespace

extern "C" {
void* vgaw_new(int mem512) { return new Card(mem512); }
void vgaw_io_write(void* h, int p, int v) { C(h)->write(p & 0xFFFF, v, true); }
int vgaw_io_read(void* h, int p) { return C(h)->read(p & 0xFFFF, true); }
void vgaw_mem_write(void* h, int a, int v) { C(h)->write(a & 0xFFFFF, v, false); }
int vgaw_mem_read(void* h, int a) { return C(h)->read(a & 0xFFFFF, false); }
void vgaw_run(void* h, long n) { for (long i = 0; i < n; ++i) C(h)->clk(); }
void vgaw_mouse(void* h, int xq, int yq, int btn_n, int en, int sec) {
    auto* m = C(h)->m;
    m->mouse_xq_i = xq & 3; m->mouse_yq_i = yq & 3; m->mouse_button_n_i = btn_n & 7;
    m->mouse_en_i = en & 1; m->mouse_sec_i = sec & 1;
}
int vgaw_mouse_irqs(void* h, int clocks) {
    int n = 0;
    for (int i = 0; i < clocks; ++i) { C(h)->clk(); n += C(h)->m->mouse_irq_o; }
    return n;
}
int vgaw_clock(void* h) { return (C(h)->m->clk_sel_o << 2) | C(h)->m->clk_div_o; }
int vgaw_ee_pins(void* h) { auto* m = C(h)->m; return (m->ee_cs_o << 3) | (m->ee_sk_o << 1) | m->ee_di_o; }
void vgaw_ee_do(void* h, int v) { C(h)->m->ee_do_i = v & 1; }
void vgaw_polarity(void* h, int hp, int vp) { C(h)->hpol = hp & 1; C(h)->vpol = vp & 1; }
long long vgaw_frames(void* h) { return C(h)->frames_done; }
// weave the last even and odd fields into `last`
void vgaw_weave(void* h) {
    Card* c = C(h);
    std::vector<std::vector<uint32_t>> w;
    for (size_t i = 0; i < c->fields[0].size() && i < c->fields[1].size(); ++i) {
        w.push_back(c->fields[0][i]); w.push_back(c->fields[1][i]);
    }
    c->last.swap(w);
}
int vgaw_field(void* h) { return C(h)->m->field_o; }
int vgaw_frame_lines(void* h) { return (int)C(h)->last.size(); }
int vgaw_frame_line(void* h, int i, uint32_t* buf, int max) {
    auto& f = C(h)->last;
    if (i < 0 || i >= (int)f.size()) return -1;
    const int n = (int)f[i].size() < max ? (int)f[i].size() : max;
    for (int k = 0; k < n; ++k) buf[k] = f[i][k];
    return (int)f[i].size();
}
}
