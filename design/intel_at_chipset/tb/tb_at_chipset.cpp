// Integrated verification harness for the Intel 82230 + 82231 AT-compatible chipset pair.
#include "Vintel_82230.h"
#include "Vintel_82231.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>

struct Chipset {
    Vintel_82230 c30;
    Vintel_82231 c31;

    Chipset() {
        c30.clk=0; c30.rst_n=0; c30.sready_n_i=1; c30.aready_n_i=1;
        c30.s0_n_i=1; c30.s1_n_i=1; c30.m_io_i=1; c30.cod_inta_n_i=1;
        c30.io_rd_i=0; c30.io_wr_i=0; c30.io_addr_i=0; c30.io_wdata_i=0;
        c30.irq_i=0; c30.nmi_in_i=0; c30.coproc_err_n_i=1; c30.inta_ack_n_i=1;

        c31.clk=0; c31.rst_n=0; c31.pit_clk_i=0; c31.ch2_gate_ext_i=1;
        c31.io_rd_i=0; c31.io_wr_i=0; c31.io_addr_i=0; c31.io_wdata_i=0;
        c31.dreq_i=0; c31.hlda_i=0; c31.dma_ready_i=1;
    }
    void tick(bool pit_clk = false) {
        c31.pit_clk_i = pit_clk;
        // Connect PIT CH0 output directly to 82230 Master IRQ0!
        c30.irq_i = (c30.irq_i & ~1u) | (c31.pit_out_o & 1u);
        c30.clk=0; c31.clk=0; c30.eval(); c31.eval();
        c30.clk=1; c31.clk=1; c30.eval(); c31.eval();
    }
    void reset() {
        c30.rst_n=0; c31.rst_n=0;
        for (int i=0; i<4; ++i) tick();
        c30.rst_n=1; c31.rst_n=1;
        for (int i=0; i<2; ++i) tick();
    }
    void iowr(uint16_t addr, uint8_t val) {
        c30.io_addr_i = addr; c30.io_wdata_i = val; c30.io_wr_i = 1;
        c31.io_addr_i = addr; c31.io_wdata_i = val; c31.io_wr_i = 1;
        tick();
        c30.io_wr_i = 0; c31.io_wr_i = 0;
        tick();
    }
    uint8_t iord(uint16_t addr) {
        c30.io_addr_i = addr; c30.io_rd_i = 1;
        c31.io_addr_i = addr; c31.io_rd_i = 1;
        c30.eval(); c31.eval();
        uint8_t v = c30.io_hit_o ? c30.io_rdata_o : (c31.io_hit_o ? c31.io_rdata_o : 0xFF);
        tick();
        c30.io_rd_i = 0; c31.io_rd_i = 0;
        tick();
        return v;
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    try {
        Chipset s;
        s.reset();

        // 1. 82230 bus decode (MRDC#, MWTC#, IORC#, IOWC#, INTA#) & ready
        s.c30.m_io_i=1; s.c30.cod_inta_n_i=1; s.c30.s1_n_i=0; s.c30.s0_n_i=1; s.c30.eval();
        if (s.c30.mrdc_n_o != 0 || s.c30.mwtc_n_o != 1) throw std::runtime_error("MRDC# decode failed");
        s.c30.s1_n_i=1; s.c30.s0_n_i=0; s.c30.eval();
        if (s.c30.mwtc_n_o != 0 || s.c30.mrdc_n_o != 1) throw std::runtime_error("MWTC# decode failed");
        s.c30.m_io_i=0; s.c30.s1_n_i=0; s.c30.s0_n_i=1; s.c30.eval();
        if (s.c30.iorc_n_o != 0 || s.c30.iowc_n_o != 1) throw std::runtime_error("IORC# decode failed");
        s.c30.s1_n_i=1; s.c30.s0_n_i=0; s.c30.eval();
        if (s.c30.iowc_n_o != 0 || s.c30.iorc_n_o != 1) throw std::runtime_error("IOWC# decode failed");
        s.c30.cod_inta_n_i=0; s.c30.eval();
        if (s.c30.inta_n_o != 0) throw std::runtime_error("INTA# decode failed");
        s.c30.s1_n_i=1; s.c30.s0_n_i=1; s.c30.cod_inta_n_i=1;

        // 2. 82230 CMOS/RTC (70h/71h) + VRT + NMI mask
        if (!s.c30.nmi_mask_o || s.c30.nmi_o) throw std::runtime_error("NMI must be masked on reset");
        s.c30.nmi_in_i = 1; s.tick();
        if (s.c30.nmi_o) throw std::runtime_error("NMI leaked while masked");
        s.iowr(0x70, 0x0D); // unmask NMI, select reg 0Dh
        if (s.c30.nmi_mask_o || !s.c30.nmi_o) throw std::runtime_error("NMI unmask failed");
        if (!(s.iord(0x71) & 0x80)) throw std::runtime_error("CMOS reg 0Dh VRT bit must be 1");
        s.iowr(0x70, 0x10); s.iowr(0x71, 0xA5);
        if (s.iord(0x71) != 0xA5) throw std::runtime_error("CMOS RAM R/W mismatch");

        // 3. 82230 Dual 8259A PIC master/slave cascade + 80287 ERROR# -> IRQ13 -> port F0h clear
        s.iowr(0x20, 0x11); s.iowr(0x21, 0x08); s.iowr(0x21, 0x04); s.iowr(0x21, 0x01); s.iowr(0x21, 0xFB); // Master: unmask IRQ2 only
        s.iowr(0xA0, 0x11); s.iowr(0xA1, 0x70); s.iowr(0xA1, 0x02); s.iowr(0xA1, 0x01); s.iowr(0xA1, 0xDF); // Slave: unmask IRQ13 (IR5)
        s.c30.coproc_err_n_i = 0; s.tick();
        s.c30.coproc_err_n_i = 1;
        for (int i=0; i<4; ++i) s.tick();
        if (!s.c30.coproc_irq13_o || !s.c30.int_o)
            throw std::runtime_error("80287 ERROR# -> IRQ13 -> Master INT cascade failed");
        s.iowr(0xF0, 0x00); // clear coproc IRQ13
        if (s.c30.coproc_irq13_o) throw std::runtime_error("Port F0h did not clear IRQ13 latch");

        // 4. 82231 DMA page registers & Port 61h speaker gate
        for (uint16_t p = 0x80; p <= 0x8F; ++p) s.iowr(p, uint8_t(p ^ 0x5A));
        for (uint16_t p = 0x80; p <= 0x8F; ++p) {
            if (s.iord(p) != uint8_t(p ^ 0x5A))
                throw std::runtime_error("DMA page register mismatch at " + std::to_string(p));
        }

        // 5. 82231 PIT CH0 -> 82230 IRQ0, CH1 -> refresh toggle, CH2 -> speaker gate
        s.iowr(0x43, 0x36); s.iowr(0x40, 0x04); s.iowr(0x40, 0x00); // CH0 mode 3 count 4
        s.iowr(0x43, 0x54); s.iowr(0x41, 0x02); // CH1 mode 2 count 2 (refresh)
        s.iowr(0x43, 0xB6); s.iowr(0x42, 0x04); s.iowr(0x42, 0x00); // CH2 mode 3 count 4
        s.iowr(0x61, 0x03); // enable CH2 gate + speaker data
        bool saw_spk = false, saw_ref_toggle = false;
        uint8_t p61_init = s.iord(0x61) & 0x10;
        for (int i=0; i<20; ++i) {
            s.tick(false);
            s.tick(true);
            if (s.c31.speaker_out_o) saw_spk = true;
            if ((s.iord(0x61) & 0x10) != p61_init) saw_ref_toggle = true;
        }
        if (!saw_spk) throw std::runtime_error("Port 61h speaker output never asserted");
        if (!saw_ref_toggle) throw std::runtime_error("Port 61h refresh toggle did not flip from PIT CH1");

        // 6. 82231 Master DMA DREQ1 -> HRQ assertion
        s.iowr(0x0A, 0x01); // unmask DMA channel 1
        s.c31.dreq_i = 0x02;
        for (int i=0; i<6; ++i) s.tick();
        if (!s.c31.hrq_o) throw std::runtime_error("DMA1 DREQ did not assert HRQ");

        std::cout << "PASS: Intel 82230 + 82231 AT-compatible chipset integration suite (bus decode, CMOS/NMI, dual 8259A cascade, 80287 IRQ13/F0h, DMA pages, PIT/refresh/speaker, DMA HRQ)\n";
    } catch (const std::exception &e) {
        std::cerr << "FAIL: " << e.what() << '\n';
        return 1;
    }
    return 0;
}
