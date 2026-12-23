// Runs tb/x87_traps.s on i386_sys with an 80387: on the core's transaction
// port, or (BUS_SX) on the pins of the 386 SX with the 80387SX, whose BUSY#
// follows the opcode one clock later. A blocked store has no operand, so the
// CPU must leave the instruction when BUSY# goes inactive without PEREQ
// (escaped defect of GitHub issue 601).
#include "Vi386_sys.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <vector>

static std::vector<uint8_t> mem(1 << 24);
static Vi386_sys *d;
static uint32_t lfsr = 0xACE1u;
static unsigned rnd() { lfsr = (lfsr >> 1) ^ (-(lfsr & 1u) & 0xB400u); return lfsr; }

#ifdef BUS_SX
static bool on = false, t2 = false, npx = false;
static uint32_t addr = 0;
static unsigned wait_states = 0;
static void tick() {
    d->clk = 0;
    d->eval();
    if (!d->ads_n) {
        on = true; t2 = false;
        addr = uint32_t(d->a_o) << 1;
        npx = !d->mio_o && (addr & 0x800000u);
        wait_states = rnd() % 3;
    } else if (on) t2 = true;
    bool ready = false;
    if (on && t2) {
        if (npx) ready = !d->npx_readyo_n;      // the 80387SX ends its own cycles
        else if (wait_states == 0) ready = true;
        else --wait_states;
    }
    d->ready_n = !ready;
    d->d_i = uint16_t(mem[addr] | (mem[(addr + 1) & 0xFFFFFF] << 8));
    d->eval();
    if (ready && d->wr_o && d->mio_o && d->dc_o) {
        if (!d->ble_n) mem[addr] = uint8_t(d->d_o);
        if (!d->bhe_n) mem[addr + 1] = uint8_t(d->d_o >> 8);
    }
    if (ready) on = false;
    d->clk = 1;
    d->eval();
}
#else
static void tick() {
    d->clk = 0;
    d->npx_wr_i = 0; d->npx_rd_i = 0;
    d->eval();
    bool ack = d->req_o && (rnd() & 1);
    bool npx = d->io_o && (d->addr_o & 0x80000000u);
    d->ack_i = ack;
    if (npx) {
        d->npx_cmd_i = !(d->addr_o & 4);
        d->npx_wdata_i = d->wdata_o;
        d->npx_wr_i = ack && d->we_o;
        d->npx_rd_i = ack && !d->we_o;
        d->eval();
        d->rdata_i = d->npx_cmd_i ? d->npx_stat_o : d->npx_rdata_o;
    } else {
        uint32_t v = 0;
        for (unsigned k = 0; k < d->size_o; ++k) v |= uint32_t(mem[(d->addr_o + k) & 0xFFFFFF]) << (8 * k);
        d->rdata_i = v;
    }
    d->eval();
    if (ack && d->we_o && !d->io_o && !d->special_o)
        for (unsigned k = 0; k < d->size_o; ++k) mem[(d->addr_o + k) & 0xFFFFFF] = uint8_t(d->wdata_o >> (8 * k));
    d->clk = 1;
    d->eval();
}
#endif

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc != 4) { fprintf(stderr, "usage: %s program.bin entry pass (hex)\n", argv[0]); return 2; }
    FILE *file = fopen(argv[1], "rb");
    if (!file) { perror(argv[1]); return 2; }
    size_t length = fread(&mem[0x1000], 1, 0x4000, file);
    fclose(file);
    uint32_t entry = uint32_t(strtoul(argv[2], nullptr, 16)), pass = uint32_t(strtoul(argv[3], nullptr, 16));
    const uint8_t jump[5] = {0xEA, uint8_t(entry), uint8_t(entry >> 8), 0, 0};
    for (unsigned i = 0; i < 5; ++i) mem[0xFFFFF0 + i] = jump[i];
    d = new Vi386_sys;
    d->cp_present_i = 1; d->cp_errpin_i = 1;
#ifdef BUS_SX
    d->ready_n = 1; d->na_n = 1; d->hold = 0;
#endif
    d->rst_n = 0;
    for (int i = 0; i < 40; ++i) tick();
    d->rst_n = 1;
    long cycles = 0;
    while (!d->halted_o && !d->shutdown_o && cycles < 2000000) { tick(); ++cycles; }
    uint32_t eip = d->dbg_state_o[8];
    bool ok = length && d->halted_o && eip == pass + 1;
    printf("%s: blocked x87 stores, check %d, %d traps, EIP %x, %ld clocks\n", ok ? "PASS" : "FAIL",
           mem[0x5f0], mem[0x5f2], eip, cycles);
    delete d;
    return ok ? 0 : 1;
}
