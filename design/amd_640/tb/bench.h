// Unit bench: the two chips side by side with a behavioural PCI bus on which
// the AMD-645 is device 7, reached through its transaction ports.
#pragma once
#include "Vtb_chipset.h"
#include "bench_base.h"

struct Bench : BenchT<Vtb_chipset> {
    // ---- PCI target side -------------------------------------------
    enum Pci { IDLE, DECODE, RESPOND } pci = IDLE;
    uint32_t pci_addr = 0, pci_data = 0;
    int pci_cmd = 0;
    int retries_left = 0;              // force this many target retries
    bool target_abort_next = false;
    uint64_t pci_cycles_seen = 0, pci_configs = 0;
    int last_cmd = -1;
    uint32_t last_addr = 0;
    std::map<uint32_t, uint8_t> pci_mem;   // memory behind device 9
    static constexpr uint32_t MEM_LO = 0xE0000000u, MEM_HI = 0xE0010000u;

    Bench() {
        step = [this] { tick(); };
        d.rst_n = 0; d.clk = 0; d.smiact_n = 1; d.pci_req_n = 0x1f;
        d.devsel_n_i = 1; d.trdy_n_i = 1; d.stop_n_i = 1;
        d.ext_frame_n = 1; d.ext_irdy_n = 1; d.inta_n = 1; d.pirq_n = 0xf;
        d.pwrbtn_n = 1; d.dma_hlda = 0; d.t_pirq_n = 0xf;
        for (int i = 0; i < 4; i++) tick();
        d.rst_n = 1;
        tick();
    }

    // One configuration access on the AMD-645's own port.
    uint32_t sb_cfg(int func, int reg, bool we, uint32_t be, uint32_t data) {
        d.cfg_func = func; d.cfg_reg = reg >> 2; d.cfg_we = we; d.cfg_be = be;
        d.cfg_wdata = data; d.cfg_req = 1;
        d.eval();
        const uint32_t r = d.cfg_rdata;
        raw_tick();
        d.cfg_req = 0;
        d.eval();
        return r;
    }

    uint8_t sb_io(uint16_t addr, bool we, uint8_t data, bool *claim = nullptr) {
        d.io_addr = addr; d.io_we = we; d.io_wdata = data; d.io_req = 1;
        for (int i = 0; i < 20; i++) {
            raw_tick();
            if (d.io_ack) break;
        }
        const uint8_t r = d.io_rdata;
        if (claim) *claim = d.io_claim;
        d.io_req = 0;
        raw_tick();
        return r;
    }

    void pci_model() {
        d.devsel_n_i = 1; d.trdy_n_i = 1; d.stop_n_i = 1;
        switch (pci) {
        case IDLE:
            if (!d.frame_n_o) {
                pci_addr = d.ad_o; pci_cmd = d.cbe_n_o; pci = DECODE;
                last_cmd = pci_cmd; last_addr = pci_addr;
                pci_cycles_seen++;
            }
            break;
        case DECODE:
        case RESPOND: {
            if (d.irdy_n_o) { pci = IDLE; break; }
            const uint32_t be = ~d.cbe_n_o & 0xf;
            const bool we = pci_cmd & 1;
            bool claim = false;
            uint32_t rd = 0xffffffffu;
            const int func = (pci_addr >> 8) & 7;
            // type 0 configuration with IDSEL = AD18: device 7, the AMD-645
            const bool is_cfg = (pci_cmd >> 1) == 5 && (pci_addr & 3) == 0
                                && (pci_addr >> 18 & 1);
            const bool is_mem = (pci_cmd >> 1) == 3 && pci_addr >= MEM_LO
                                && pci_addr < MEM_HI;
            const bool is_io = (pci_cmd >> 1) == 1;
            if (is_cfg) {
                d.cfg_func = func; d.cfg_reg = (pci_addr >> 2) & 0x3f;
                d.cfg_we = 0; d.cfg_req = 0;
                d.eval();
                claim = d.cfg_present;
            } else if (is_mem)
                claim = true;
            else if (is_io)
                claim = io_probe(pci_addr & 0xffff);
            if (!claim) break;                     // nobody: master abort
            d.devsel_n_i = 0;
            if (pci == DECODE) { pci = RESPOND; break; }   // medium DEVSEL#
            if (target_abort_next) {
                d.devsel_n_i = 1; d.stop_n_i = 0; target_abort_next = false;
                pci = IDLE; break;
            }
            if (retries_left > 0) {
                d.stop_n_i = 0; retries_left--; pci = IDLE; break;
            }
            if (is_cfg) {
                pci_configs++;
                rd = sb_cfg(func, pci_addr & 0xfc, we, be, d.ad_o);
            } else if (is_mem) {
                for (int i = 0; i < 4; i++) {
                    const uint32_t a = (pci_addr & ~3u) + i;
                    if (we && (be >> i & 1)) pci_mem[a] = d.ad_o >> (8 * i);
                    if (!we) {
                        rd &= ~(0xffu << (8 * i));
                        rd |= uint32_t(pci_mem.count(a) ? pci_mem[a] : 0) << (8 * i);
                    }
                }
            } else {
                const uint32_t base = pci_addr & 0xfffc;
                const uint32_t wd = d.ad_o;
                for (int i = 0; i < 4; i++)
                    if (be >> i & 1) {
                        const uint8_t v = sb_io(base + i, we, wd >> (8 * i));
                        rd = (rd & ~(0xffu << (8 * i))) | uint32_t(v) << (8 * i);
                    }
            }
            d.devsel_n_i = 0; d.trdy_n_i = 0; d.ad_i = rd;
            pci = IDLE;
            break;
        }
        }
    }

    // I/O ports the AMD-645 decodes positively, found by reading them.
    bool io_probe(uint32_t addr) {
        bool claim = false;
        for (int i = 0; i < 4 && !claim; i++) {
            d.io_addr = (addr & 0xfffc) + i; d.io_we = 0; d.io_req = 1;
            raw_tick(); raw_tick();
            claim = d.io_claim;
            raw_tick(); d.io_req = 0; raw_tick();
        }
        return claim;
    }

    void tick() {
        raw_tick();
        pci_model();
        d.eval();
    }
};
