// cdc_pci against a PCI target model that varies its DEVSEL# speed, wait
// states and termination, and an arbiter that grants late.
#include "Vcdc_pci.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <memory>

static std::unique_ptr<Vcdc_pci> d;
static int checks, fails;
#define CHECK(c, what) do { checks++; if (!(c)) { fails++; \
    std::printf("FAIL %s:%d %s\n", __func__, __LINE__, what); } } while (0)

enum End { DATA, DISCONNECT, RETRY, TABORT, NODEV };

static void run(End end, unsigned speed, unsigned waits, unsigned cmd,
                uint32_t addr, unsigned be) {
    bool write = cmd & 1;
    int retries = end == RETRY ? 1 + std::rand() % 3 : 0;
    int attempts = 0, grant_wait = std::rand() % 4, off = 0;
    bool in_data = false, ad_driven = false;
    uint32_t par_of = 0;
    int clk = 0;
    d->req = 1; d->cmd = cmd; d->addr = addr; d->be = be;
    const bool dp_write = write && cmd != 0x1;   // the 82423TX drives AD
    int drops = 0;
    for (int guard = 0; guard < 200; guard++) {
        d->devsel_n_i = 1; d->trdy_n_i = 1; d->stop_n_i = 1;
        d->gnt_n = !(grant_wait == 0);
        d->frame_n_i = 1; d->irdy_n_i = 1;
        d->pcidp = std::rand() & 1;
        d->eval();
        bool frame = d->frame_oe && !d->frame_n_o;
        bool irdy = d->irdy_oe && !d->irdy_n_o;
        d->frame_n_i = !frame; d->irdy_n_i = !irdy;
        if (irdy) {
            CHECK(!frame, "FRAME# off in the only data phase");
            CHECK(d->cbe_oe && d->cbe_n_o == (~be & 0xF), "byte enables");
            if (cmd == 0x1) CHECK(d->ad_oe && d->ad_o == 0 && d->pstb_n, "message");
            else CHECK(!d->ad_oe && !d->pstb_n && bool(d->pw_r_n) == write,
                       "data phase through the 82423TX");
            unsigned n = clk++;          // 0 = first clock after the address
            bool last_try = attempts > retries;
            End e = end == RETRY && last_try ? DATA : end;
            if (e != NODEV && n >= speed) {
                d->devsel_n_i = 0;
                if (n >= speed + waits) {
                    if (e == DATA || e == DISCONNECT) {
                        d->trdy_n_i = 0; d->stop_n_i = e != DISCONNECT;
                    } else if (e == RETRY) {
                        d->stop_n_i = 0;
                    } else if (e == TABORT && n > speed) {
                        d->devsel_n_i = 1; d->stop_n_i = 0;
                    }
                }
            }
        }
        d->eval();
        if (frame) {
            CHECK(!in_data, "one address phase per attempt");
            CHECK(!d->gnt_n, "started while granted");
            CHECK(d->ad_o == addr && d->ad_oe && d->cbe_n_o == cmd, "address phase");
            attempts++; clk = 0; in_data = true;
        }
        if (!irdy && !frame) in_data = false;
        if (ad_driven) CHECK(d->par_oe && d->par_o == (par_of & 1), "even parity");
        const bool dp_drive = dp_write && !d->pstb_n;
        ad_driven = d->ad_oe || dp_drive;
        par_of = (dp_drive ? d->pcidp : __builtin_parity(d->ad_o))
                 ^ __builtin_parity(unsigned(d->cbe_n_o));
        if (!d->pstb_n && !irdy) {
            CHECK(dp_write, "PSTB# off the data phase only to drop");
            drops++;
        }
        // After a retry REQ# stays off two clocks or more before it returns.
        if (!d->req_n && off && attempts) CHECK(off >= 2, "REQ# back-off");
        off = d->req_n ? off + 1 : 0;
        if (d->done) {
            CHECK(attempts == 1 + retries, "retried until it ends");
            CHECK(bool(d->mabort) == (end == NODEV), "master abort");
            CHECK(bool(d->tabort) == (end == TABORT), "target abort");
            CHECK(drops == (dp_write && (end == NODEV || end == TABORT)),
                  "data dropped after an abort");
            d->req = 0;
            d->clk = 1; d->eval(); d->clk = 0; d->eval();
            CHECK(!d->done, "done is one clock");
            return;
        }
        if (grant_wait) grant_wait--;
        d->clk = 1; d->eval(); d->clk = 0; d->eval();
    }
    CHECK(false, "transaction hangs");
    d->req = 0;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = std::make_unique<Vcdc_pci>();
    d->rst_n = 0; d->req = 0; d->gnt_n = 1; d->frame_n_i = 1; d->irdy_n_i = 1;
    for (int i = 0; i < 2; i++) { d->clk = 1; d->eval(); d->clk = 0; d->eval(); }
    d->rst_n = 1;
    // Parked: a granted idle master drives AD and C/BE#.
    d->gnt_n = 0; d->eval();
    CHECK(d->ad_oe && d->cbe_oe && !d->frame_oe && d->req_n, "parking");
    d->gnt_n = 1; d->eval();
    CHECK(!d->ad_oe && !d->cbe_oe, "not granted: released");
    std::srand(420);
    const unsigned cmds[] = {0x0, 0x1, 0x2, 0x3, 0x6, 0x7, 0xA, 0xB};
    for (int i = 0; i < 4000; i++) {
        End end = End(std::rand() % 5);
        // speeds 0-3: fast, medium, slow, subtractive DEVSEL#
        run(end, std::rand() % 4, std::rand() % 6, cmds[std::rand() % 8],
            uint32_t(std::rand()) << 2, std::rand() % 16);
    }
    d->final();
    std::printf("%s: %d checks, %d failures\n", fails ? "FAIL" : "PASS", checks, fails);
    d.reset();
    return fails != 0;
}
