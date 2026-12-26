// cdc_target against a PCI master model: every memory command and others, MEMCS#
// one or two clocks after FRAME# or never, late IRDY#, bursts, byte enables,
// with DRAM, decoder and snoop models answering after random waits.
#include "Vcdc_target.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <map>
#include <memory>

static std::unique_ptr<Vcdc_target> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } } while (0)

static std::map<uint32_t, uint32_t> dram;
static int dram_wait = -1, snoop_wait = -1, writes_done, snoops;
static uint32_t snooped;

static void tick() {
    d->dram_done = 0; d->snoop_done = 0;
    d->dec_to_dram = (d->dec_addr >> 28) == 0;     // the decoder: below 256 MB
    d->dec_row = 0;
    d->eval();
    if (d->dram_req) {
        if (dram_wait < 0) dram_wait = std::rand() % 8;
        if (dram_wait == 0) {
            uint32_t &v = dram[d->dram_addr];
            if (d->dram_we) {
                for (int i = 0; i < 4; i++)
                    if (d->dram_be >> i & 1)
                        v = (v & ~(0xFFu << 8 * i)) | (d->dram_wdata & 0xFFu << 8 * i);
                writes_done++;
            }
            d->dram_rdata = v;
            d->dram_done = 1;
            dram_wait = -1;
        } else {
            dram_wait--;
        }
    }
    if (d->snoop_req) {
        if (snoop_wait < 0) snoop_wait = std::rand() % 8;
        if (snoop_wait == 0) {
            d->snoop_done = 1; snoops++; snooped = d->snoop_addr << 4;
            snoop_wait = -1;
        } else {
            snoop_wait--;
        }
    }
    d->eval();
    d->clk = 1; d->eval(); d->clk = 0; d->eval();
}

// One transaction as a master runs it. memcs: the clock after the address phase
// in which MEMCS# is asserted (1 or 2), or 0 for never. Returns false on master
// abort.
static bool pci(unsigned cmd, uint32_t addr, unsigned be, uint32_t &data,
                int memcs, int irdy_late, bool burst, bool own = false) {
    bool write = cmd & 1;
    d->own_cycle = own;
    d->frame_n_i = 0; d->irdy_n_i = 1; d->ad_i = addr; d->cbe_n_i = cmd;
    d->memcs_n = 1; d->eval();
    CHECK(!d->tgt_oe && !d->ad_oe, "quiet in the address phase");
    tick();
    bool irdy = false, moved = false, claimed = false;
    int writes_before = writes_done, snoops_before = snoops;
    for (int clk = 1; clk < 80; clk++) {
        if (clk > irdy_late) irdy = true;
        bool frame = burst ? !moved : !irdy;       // a burst keeps FRAME#
        d->frame_n_i = !frame; d->irdy_n_i = !irdy;
        d->ad_i = write ? data : 0xDEADBEEF; d->cbe_n_i = ~be & 0xF;
        d->memcs_n = !(clk == memcs);
        d->eval();
        if (!d->devsel_n_o) {
            CHECK(d->tgt_oe, "DEVSEL# driven");
            CHECK(clk >= 3, "slow DEVSEL#");
            claimed = true;
        }
        if (!claimed && clk == 5) break;           // master abort
        if (irdy && !d->trdy_n_o) {
            CHECK(!d->devsel_n_o, "TRDY# with DEVSEL#");
            if (write) {
                CHECK(be == 0 || writes_done == writes_before + 1, "written first");
                CHECK(be == 0 || (snoops == snoops_before + 1
                                  && snooped == (addr & ~15u)), "line dropped");
            } else {
                CHECK(d->ad_oe, "read data driven");
                data = d->ad_o;
                CHECK(snoops == snoops_before, "no snoop on a read");
            }
            CHECK(bool(!d->stop_n_o) == burst, "a burst is disconnected");
            moved = true;
            tick();
            break;
        }
        CHECK(!d->ad_oe || !write, "AD released for a write");
        tick();
    }
    // End of the transaction: FRAME# off with IRDY# on, then both off.
    d->frame_n_i = 1; d->irdy_n_i = !(burst && moved); d->memcs_n = 1;
    if (burst && moved) {
        d->eval();
        CHECK(!d->stop_n_o && !d->devsel_n_o && d->trdy_n_o, "STOP# held");
        tick();
        d->irdy_n_i = 1;
    }
    d->eval();
    if (claimed) {
        tick();                                    // the turn-off clock
        d->eval();
        CHECK(d->devsel_n_o && d->trdy_n_o && d->stop_n_o, "driven high");
    }
    for (int i = 0; i < 3; i++) tick();
    CHECK(!d->tgt_oe && !d->ad_oe, "released");
    CHECK(claimed == moved, "a claimed cycle moves data");
    return claimed;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = std::make_unique<Vcdc_target>();
    d->rst_n = 0; d->frame_n_i = 1; d->irdy_n_i = 1; d->memcs_n = 1; d->enable = 1;
    for (int i = 0; i < 2; i++) { d->clk = 1; d->eval(); d->clk = 0; d->eval(); }
    d->rst_n = 1;
    std::srand(82424);
    const unsigned mem_cmds[] = {0x6, 0x7, 0xC, 0xE, 0xF};
    std::map<uint32_t, uint32_t> flat;
    for (int i = 0; i < 3000; i++) {
        unsigned cmd = mem_cmds[std::rand() % 5];
        uint32_t addr = 4 * (std::rand() % 64);
        unsigned be = std::rand() % 16;
        uint32_t v = uint32_t(std::rand()) * 2654435761u, data = v;
        bool ok = pci(cmd, addr, be, data, 1 + std::rand() % 2, std::rand() % 5,
                      std::rand() % 4 == 0);
        CHECK(ok, "claimed");
        if (cmd & 1) {
            for (int b = 0; b < 4; b++)
                if (be >> b & 1)
                    flat[addr] = (flat[addr] & ~(0xFFu << 8 * b)) | (v & 0xFFu << 8 * b);
            CHECK(dram[addr >> 2] == flat[addr], "memory contents");
        } else {
            CHECK(data == flat[addr], "read back");
        }
    }
    uint32_t data = 0;
    int w = writes_done;
    CHECK(!pci(0x7, 0x100, 0xF, data, 0, 0, false), "no MEMCS#: not ours");
    CHECK(!pci(0x7, 0x40000000, 0xF, data, 1, 0, false), "not DRAM: not ours");
    for (unsigned cmd : {0x0u, 0x1u, 0x2u, 0x3u, 0xAu, 0xBu})
        CHECK(!pci(cmd, 0x100, 0xF, data, 1, 0, false), "not a memory command");
    CHECK(!pci(0x7, 0x100, 0xF, data, 1, 0, false, true), "our own cycle");
    d->enable = 0;
    CHECK(!pci(0x7, 0x100, 0xF, data, 1, 0, false), "PCICMD bit 1 off");
    CHECK(writes_done == w, "memory untouched");
    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails != 0;
}
