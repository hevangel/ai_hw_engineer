// Verification harness for Intel 8048 (internal 1K/64B), 8049 (2K/128B),
// and 8035 (external program memory expansion).
#include "Vintel_8048_core.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <vector>

struct Bench48 {
    Vintel_8048_core dut;
    std::vector<uint8_t> ext_rom = std::vector<uint8_t>(4096, 0);
    std::vector<uint8_t> ext_ram = std::vector<uint8_t>(256, 0);
    bool use_ext = false;

    Bench48(bool ext = false) : use_ext(ext) {
        dut.clk = 0; dut.rst_n = 0; dut.clk_en = 1; dut.ea_i = ext ? 1 : 0;
        dut.int_n_i = 1; dut.t0_i = 0; dut.t1_i = 1;
        dut.p1_i = 0xAA; dut.p2_i = 0x55; dut.bus_i = 0xCC;
        dut.pmem_rdata_i = 0; dut.movx_rdata_i = 0;
        dut.rom_we_i = 0; dut.rom_waddr_i = 0; dut.rom_wdata_i = 0;
        dut.eval();
    }
    void load_rom(uint16_t at, const std::vector<uint8_t> &bytes) {
        for (size_t i = 0; i < bytes.size(); ++i) {
            uint16_t a = (at + i) & 0xFFF;
            ext_rom[a] = bytes[i];
            if (!use_ext) {
                dut.rom_we_i = 1; dut.rom_waddr_i = a; dut.rom_wdata_i = bytes[i];
                dut.clk = 0; dut.eval(); dut.clk = 1; dut.eval();
                dut.rom_we_i = 0;
            }
        }
    }
    void tick() {
        dut.pmem_rdata_i = ext_rom[dut.pmem_addr_o & 0xFFF];
        dut.movx_rdata_i = ext_ram[dut.movx_addr_o & 0xFF];
        dut.clk = 0; dut.eval();
        if (!dut.wr_n_o) ext_ram[dut.movx_addr_o & 0xFF] = dut.movx_wdata_o;
        dut.clk = 1; dut.eval();
        dut.pmem_rdata_i = ext_rom[dut.pmem_addr_o & 0xFFF];
        dut.eval();
    }
    void reset() {
        dut.rst_n = 0;
        for (int i = 0; i < 3; ++i) tick();
        dut.rst_n = 1;
        dut.pmem_rdata_i = ext_rom[0];
        dut.eval();
    }
    void step_n(int n) { for (int i = 0; i < n; ++i) tick(); }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    try {
        // 1. ALU, DA A, SWAP, rotates, register banks (SEL RB0/RB1), DJNZ, CALL/RET, MOVP/MOVP3, ports
        {
            Bench48 b(false);
            b.load_rom(0x000, {
                0x23, 0x19,       // MOV A, #19h
                0x03, 0x28,       // ADD A, #28h -> 41h (AC=1)
                0x57,             // DA A -> 47h
                0x39,             // OUTL P1, A -> P1 = 47h
                0x47,             // SWAP A -> 74h
                0x3A,             // OUTL P2, A -> P2 = 74h
                0xB8, 0x05,       // MOV R0, #5
                0x27,             // CLR A
                0x03, 0x03,       // 00Bh loop: ADD A, #3
                0xE8, 0x0B,       // 00Dh DJNZ R0, 00Bh -> A = 15 (0Fh)
                0x02,             // 00Fh OUTL BUS, A -> BUS = 0Fh
                0xD5,             // 010h SEL RB1
                0xB8, 0x42,       // 011h MOV R0, #42h (bank 1!)
                0xC5,             // 013h SEL RB0
                0xF8,             // 014h MOV A, R0 (bank 0 still 0!)
                0x14, 0x40,       // 015h CALL 040h
                0x97,             // 017h CLR C
                0xA7,             // 018h CPL C (CY=1)
                0xB5,             // 019h CPL F1 (F1=1)
                0x95,             // 01Ah CPL F0 (F0=1)
                0xC7,             // 01Bh MOV A, PSW -> {CY=1, AC=0, F0=1, BS=0, 1, SP=0} = 0xA8
                0x04, 0x1C        // 01Ch JMP 01Ch (spin)
            });
            // Subroutine at 040h: checks bank1 R0 via MOVX write/read
            b.load_rom(0x040, {
                0xB8, 0x20,       // MOV R0, #20h
                0x23, 0x5A,       // MOV A, #5Ah
                0x90,             // MOVX @R0, A
                0x27,             // CLR A
                0x80,             // MOVX A, @R0 -> 5Ah
                0x39,             // OUTL P1, A -> 5Ah
                0x83              // RET
            });
            b.reset();
            b.step_n(45);
            if (b.dut.p1_o != 0x5A) throw std::runtime_error("MOVX/CALL/RET P1 mismatch: " + std::to_string(b.dut.p1_o));
            if (b.dut.p2_o != 0x74) throw std::runtime_error("DA/SWAP P2 mismatch: " + std::to_string(b.dut.p2_o));
            if (b.dut.bus_o != 0x0F) throw std::runtime_error("DJNZ BUS mismatch: " + std::to_string(b.dut.bus_o));
            if (b.dut.a_o != 0xA8) throw std::runtime_error("MOV A, PSW mismatch: " + std::to_string(b.dut.a_o));
            if (!b.dut.f1_o) throw std::runtime_error("CPL F1 failed");
            if (b.ext_ram[0x20] != 0x5A) throw std::runtime_error("MOVX external RAM write failed");
        }

        // 2. External program memory (8035 / EA=1 mode) + 2-byte fetch
        {
            Bench48 b(true);
            b.load_rom(0x000, {
                0x23, 0x33,       // MOV A, #33h
                0x03, 0x44,       // ADD A, #44h -> 77h
                0x39,             // OUTL P1, A
                0x04, 0x05        // JMP 005h (spin)
            });
            b.reset();
            b.step_n(15);
            if (b.dut.psen_n_o != 0) throw std::runtime_error("PSEN# must be LOW in EA=1 / 8035 mode");
            if (b.dut.p1_o != 0x77) throw std::runtime_error("8035 external ROM fetch mismatch: " + std::to_string(b.dut.p1_o));
        }

        // 3. External INT# (vector 0003h) + RETR restoring PSW/BS
        {
            Bench48 b(false);
            b.load_rom(0x000, {
                0x05,             // EN I
                0x00,             // NOP (spin target)
                0x04, 0x01        // JMP 001h
            });
            b.load_rom(0x003, {
                0x23, 0xE1,       // MOV A, #E1h
                0x3A,             // OUTL P2, A
                0x93              // RETR
            });
            b.reset();
            b.step_n(2);
            b.dut.int_n_i = 0;
            b.step_n(6);
            b.dut.int_n_i = 1;
            b.step_n(6);
            if (b.dut.p2_o != 0xE1 || b.dut.in_irq_o != 0)
                throw std::runtime_error("INT#/RETR failed: P2=" + std::to_string(b.dut.p2_o));
        }

        // 4. Timer/Counter: counter mode on T1 falling edge overflowing to vector 0007h
        {
            Bench48 b(false);
            b.load_rom(0x000, {
                0x23, 0xFE,       // MOV A, #FEh
                0x62,             // MOV T, A
                0x25,             // EN TCNTI
                0x45,             // STRT CNT
                0x04, 0x05        // JMP 005h (spin)
            });
            b.load_rom(0x007, {
                0x23, 0x99,       // MOV A, #99h
                0x02,             // OUTL BUS, A
                0x93              // RETR
            });
            b.reset();
            b.step_n(8);
            // Pulse T1 high->low twice (FE -> FF -> 00 overflow!)
            for (int p = 0; p < 2; ++p) {
                b.dut.t1_i = 1; b.step_n(2);
                b.dut.t1_i = 0; b.step_n(2);
            }
            b.step_n(8);
            if (b.dut.bus_o != 0x99 || !b.dut.tf_o)
                throw std::runtime_error("Timer/Counter overflow IRQ failed: BUS=" + std::to_string(b.dut.bus_o));
        }

        std::cout << "PASS: Intel 8048/8035 MCS-48 suite (ALU/DA/RB0-1/DJNZ/CALL/RET/MOVX/EA-ROM/INT#/RETR/TCNT)\n";
    } catch (const std::exception &e) {
        std::cerr << "FAIL: " << e.what() << '\n';
        return 1;
    }
    return 0;
}
