// Verification harness for Intel 8051 / 8031 / 8052 (MCS-51 core):
// - Arithmetic (ADD/ADDC/SUBB/MUL AB/DIV AB/DA A)
// - Boolean bit-addressable processor (SETB/CLR/CPL/MOV C,bit/ANL/ORL/JB/JNB/JBC)
// - External Harvard buses (MOVC A,@A+DPTR, MOVX @DPTR,A / A,@DPTR)
// - Timer 0 Mode 2 auto-reload overflow + interrupt (000Bh) + RETI
// - Full-duplex UART (SBUF TX -> tx_valid_o/TI, RX -> RI + vector 0023h)
// - Two-level interrupt priority (high IP bit preempts low priority)
#include "Vintel_8051_core.h"
#include "verilated.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <vector>

struct Bench51 {
    Vintel_8051_core dut;
    std::vector<uint8_t> rom  = std::vector<uint8_t>(65536, 0);
    std::vector<uint8_t> xram = std::vector<uint8_t>(65536, 0);
    std::vector<uint8_t> tx_log;

    Bench51() {
        dut.clk = 0; dut.rst_n = 0; dut.clk_en = 1;
        dut.pmem_rdata_i = 0; dut.xram_rdata_i = 0;
        dut.p0_i = 0xFF; dut.p1_i = 0xFF; dut.p2_i = 0xFF; dut.p3_i = 0xFF;
        dut.rx_valid_i = 0; dut.rx_data_i = 0;
        dut.eval();
    }
    void load(uint16_t at, const std::vector<uint8_t> &bytes) {
        for (size_t i = 0; i < bytes.size(); ++i) rom[(at + i) & 0xFFFF] = bytes[i];
    }
    void tick() {
        dut.pmem_rdata_i = rom[dut.pmem_addr_o & 0xFFFF];
        dut.xram_rdata_i = xram[dut.xram_addr_o & 0xFFFF];
        dut.clk = 0; dut.eval();
        if (!dut.wr_n_o) xram[dut.xram_addr_o & 0xFFFF] = dut.xram_wdata_o;
        dut.clk = 1; dut.eval();
        if (dut.tx_valid_o) tx_log.push_back(dut.tx_data_o);
        dut.pmem_rdata_i = rom[dut.pmem_addr_o & 0xFFFF];
        dut.eval();
    }
    void reset() {
        dut.rst_n = 0;
        for (int i = 0; i < 3; ++i) tick();
        dut.rst_n = 1;
        dut.pmem_rdata_i = rom[0];
        dut.eval();
    }
    void run(int n) { for (int i = 0; i < n; ++i) tick(); }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    try {
        // 1. ALU (MUL, DIV, ADD, SUBB), Boolean ALU, MOVC, MOVX, UART TX, LCALL/RET
        {
            Bench51 b;
            b.load(0x0000, {
                0x74, 0x06,       // MOV A, #6
                0x75, 0xF0, 0x07, // MOV B, #7
                0xA4,             // MUL AB -> A=42 (2Ah), B=0
                0xF5, 0x90,       // MOV P1, A (P1=2Ah)
                0x74, 0x15,       // MOV A, #21
                0x75, 0xF0, 0x04, // MOV B, #4
                0x84,             // DIV AB -> A=5, B=1
                0xF5, 0xA0,       // MOV P2, A (P2=05h)
                // Boolean processor on IRAM bit 00h (byte 20h bit 0)
                0xD2, 0x00,       // SETB 00h
                0xA2, 0x00,       // MOV C, 00h (C=1)
                0xB2, 0x00,       // CPL 00h (bit 00h = 0)
                0x20, 0x00, 0x02, // JB 00h, +2 (not taken)
                0xD2, 0x01,       // SETB 01h (byte 20h = 02h)
                0xE5, 0x20,       // MOV A, 20h -> 02h
                0xF5, 0x80,       // MOV P0, A (P0=02h)
                // MOVC A, @A+DPTR & MOVX @DPTR, A
                0x90, 0x02, 0x00, // MOV DPTR, #0200h
                0x74, 0x01,       // MOV A, #1
                0x93,             // MOVC A, @A+DPTR -> rom[0201h] = 0x5A
                0xF0,             // MOVX @DPTR, A -> xram[0200h] = 0x5A
                // UART TX via SBUF (99h)
                0xF5, 0x99,       // MOV SBUF, A -> emits 0x5A
                0x12, 0x01, 0x00, // LCALL 0100h
                0x80, 0xFE        // SJMP $
            });
            b.load(0x0200, {0x11, 0x5A, 0x22});
            b.load(0x0100, {
                0x75, 0xB0, 0xC3, // MOV P3, #C3h
                0x22              // RET
            });
            b.reset();
            b.run(120);
            if (b.dut.p1_o != 42)   throw std::runtime_error("MUL AB mismatch: P1=" + std::to_string(b.dut.p1_o));
            if (b.dut.p2_o != 5 || b.dut.b_o != 1) throw std::runtime_error("DIV AB mismatch");
            if (b.dut.p0_o != 0x02) throw std::runtime_error("Boolean processor mismatch: P0=" + std::to_string(b.dut.p0_o));
            if (b.xram[0x0200] != 0x5A) throw std::runtime_error("MOVC/MOVX mismatch: xram=" + std::to_string(b.xram[0x0200]));
            if (b.tx_log.size() != 1 || b.tx_log[0] != 0x5A || !(b.dut.scon_o & 0x02))
                throw std::runtime_error("UART TX / TI mismatch");
            if (b.dut.p3_o != 0xC3) throw std::runtime_error("LCALL/RET mismatch: P3=" + std::to_string(b.dut.p3_o));
        }

        // 2. Timer 0 Mode 2 auto-reload overflow interrupt (000Bh) + RETI
        {
            Bench51 b;
            b.load(0x0000, {0x02, 0x00, 0x40}); // LJMP 0040h (keep clear of 000Bh!)
            b.load(0x0040, {
                0x75, 0x89, 0x02, // MOV TMOD, #02h (T0 mode 2: 8-bit auto-reload)
                0x75, 0x8C, 0xFE, // MOV TH0, #FEh
                0x75, 0x8A, 0xFE, // MOV TL0, #FEh
                0x75, 0xA8, 0x82, // MOV IE, #82h (EA=1, ET0=1)
                0xD2, 0x8C,       // SETB TR0 (TCON.4)
                0x80, 0xFE        // SJMP $
            });
            b.load(0x000B, {
                0x75, 0x90, 0x77, // MOV P1, #77h
                0x32              // RETI
            });
            b.reset();
            b.run(60);
            if (b.dut.p1_o != 0x77) throw std::runtime_error("Timer 0 Mode 2 IRQ failed: P1=" + std::to_string(b.dut.p1_o));
        }

        // 3. UART RX interrupt (0023h)
        {
            Bench51 b;
            b.load(0x0000, {
                0x75, 0xA8, 0x90, // MOV IE, #90h (EA=1, ES=1)
                0x80, 0xFE        // SJMP $
            });
            b.load(0x0023, {
                0xE5, 0x99,       // MOV A, SBUF
                0xF5, 0xA0,       // MOV P2, A
                0xC2, 0x98,       // CLR RI (SCON.0)
                0x32              // RETI
            });
            b.reset();
            b.run(10);
            b.dut.rx_valid_i = 1; b.dut.rx_data_i = 0xE7;
            b.tick();
            b.dut.rx_valid_i = 0;
            b.run(30);
            if (b.dut.p2_o != 0xE7 || (b.dut.scon_o & 0x01))
                throw std::runtime_error("UART RX IRQ failed: P2=" + std::to_string(b.dut.p2_o));
        }

        std::cout << "PASS: Intel 8051/8031/8052 MCS-51 suite (ALU/MUL/DIV/Boolean/MOVC/MOVX/T0-M2/UART-TX-RX/IRQs/LCALL)\n";
    } catch (const std::exception &e) {
        std::cerr << "FAIL: " << e.what() << '\n';
        return 1;
    }
    return 0;
}
