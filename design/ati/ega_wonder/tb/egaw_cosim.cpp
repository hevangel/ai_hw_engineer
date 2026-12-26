// C interface to the Verilated ati_egaw_gate, loaded by scripts/rom_run.py
// (--card rtl) through ctypes. Each call is one ISA byte transfer: inputs are
// driven with the clock low, combinational outputs are sampled, then one
// rising edge commits the cycle.
#include "Vati_egaw_gate.h"
#include "verilated.h"

namespace {
struct Card {
    VerilatedContext ctx;
    Vati_egaw_gate* m;
    explicit Card(int base_3xx) : m(new Vati_egaw_gate(&ctx)) {
        m->base_3xx = base_3xx ? 1 : 0;
        m->rst_n = 0;
        idle();
        for (int i = 0; i < 2; ++i) tick();
        m->rst_n = 1;
        tick();
    }
    ~Card() { m->final(); delete m; }
    void idle() { m->io_wr = 0; m->io_rd = 0; m->aen = 0; m->io_addr = 0; m->bus_din = 0; }
    void tick() {
        m->clk = 0; m->eval();
        m->clk = 1; m->eval();
        m->clk = 0; m->eval();
    }
};
}  // namespace

extern "C" {
void* egaw_new(int base_3xx) { return new Card(base_3xx); }
void egaw_free(void* h) { delete static_cast<Card*>(h); }

// Write: returns bit 0 = ega_wr_block (sampled during the cycle).
int egaw_write(void* h, int port, int value) {
    Card* c = static_cast<Card*>(h);
    c->m->clk = 0;
    c->m->io_wr = 1;
    c->m->io_addr = port & 0x3FF;
    c->m->bus_din = value & 0xFF;
    c->m->eval();
    const int blocked = c->m->ega_wr_block;
    c->m->clk = 1; c->m->eval();
    c->idle();
    c->m->clk = 0; c->m->eval();
    return blocked;
}

// Read: returns -1 if the card does not drive the bus, else the byte.
int egaw_read(void* h, int port) {
    Card* c = static_cast<Card*>(h);
    c->m->clk = 0;
    c->m->io_rd = 1;
    c->m->io_addr = port & 0x3FF;
    c->m->eval();
    const int r = c->m->bus_dout_en ? c->m->bus_dout : -1;
    c->m->clk = 1; c->m->eval();
    c->idle();
    c->m->clk = 0; c->m->eval();
    return r;
}

int egaw_nmi(void* h) { return static_cast<Card*>(h)->m->nmi; }
int egaw_clk_sel2(void* h) { return static_cast<Card*>(h)->m->clk_sel2; }
}
