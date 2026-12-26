#include <cassert>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>
#include "Vrca_1802.h"
#include "verilated.h"

struct Ref1802 {
    uint16_t r[16]{};
    uint8_t  d = 0;
    uint8_t  df = 0;
    uint8_t  x = 0;
    uint8_t  p = 0;
    uint8_t  t = 0;
    uint8_t  q = 0;
    uint8_t  ie = 1;
    uint8_t  idle = 0;
    uint8_t  mem[65536]{};
    uint8_t  io_in_val = 0x5A;
    uint8_t  last_io_out = 0;
    uint8_t  last_io_n = 0;

    void reset_hard() {
        std::memset(r, 0, sizeof(r));
        d = df = x = p = t = q = idle = 0;
        ie = 1;
    }

    void step(uint8_t ef_active = 0) {
        if (idle) return;
        uint8_t op = mem[r[p]++];
        uint8_t hi = op >> 4;
        uint8_t lo = op & 0xF;
        uint16_t tmp = 0;
        switch (hi) {
            case 0x0:
                if (lo == 0) idle = 1;
                else d = mem[r[lo]];
                break;
            case 0x1: r[lo]++; break;
            case 0x2: r[lo]--; break;
            case 0x3: {
                bool cond = false;
                switch (lo) {
                    case 0x0: cond = true; break;
                    case 0x1: cond = q != 0; break;
                    case 0x2: cond = d == 0; break;
                    case 0x3: cond = df != 0; break;
                    case 0x4: case 0x5: case 0x6: case 0x7:
                        cond = ((ef_active >> (lo - 4)) & 1) != 0; break;
                    case 0x8: cond = false; break;
                    case 0x9: cond = q == 0; break;
                    case 0xA: cond = d != 0; break;
                    case 0xB: cond = df == 0; break;
                    case 0xC: case 0xD: case 0xE: case 0xF:
                        cond = ((ef_active >> (lo - 12)) & 1) == 0; break;
                }
                uint8_t lo_addr = mem[r[p]];
                if (cond) r[p] = (r[p] & 0xFF00) | lo_addr;
                else r[p]++;
                break;
            }
            case 0x4: d = mem[r[lo]++]; break;
            case 0x5: mem[r[lo]] = d; break;
            case 0x6:
                if (lo == 0) r[x]++;
                else if (lo <= 7) { last_io_out = mem[r[x]++]; last_io_n = lo; }
                else if (lo >= 9) { d = mem[r[x]] = io_in_val; last_io_n = lo - 8; }
                break;
            case 0x7:
                switch (lo) {
                    case 0x0: { uint8_t v = mem[r[x]++]; x = v >> 4; p = v & 0xF; ie = 1; break; }
                    case 0x1: { uint8_t v = mem[r[x]++]; x = v >> 4; p = v & 0xF; ie = 0; break; }
                    case 0x2: d = mem[r[x]++]; break;
                    case 0x3: mem[r[x]--] = d; break;
                    case 0x4: tmp = mem[r[x]] + d + df; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0x5: tmp = mem[r[x]] + (uint8_t)(~d) + df; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0x6: { uint8_t c = d & 1; d = (df << 7) | (d >> 1); df = c; break; }
                    case 0x7: tmp = d + (uint8_t)(~mem[r[x]]) + df; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0x8: mem[r[x]] = t; break;
                    case 0x9: t = (x << 4) | p; mem[r[2]--] = t; x = p; break;
                    case 0xA: q = 0; break;
                    case 0xB: q = 1; break;
                    case 0xC: tmp = d + mem[r[p]++] + df; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0xD: tmp = mem[r[p]++] + (uint8_t)(~d) + df; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0xE: { uint8_t c = (d >> 7) & 1; d = ((d << 1) | df) & 0xFF; df = c; break; }
                    case 0xF: tmp = d + (uint8_t)(~mem[r[p]++]) + df; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                }
                break;
            case 0x8: d = r[lo] & 0xFF; break;
            case 0x9: d = (r[lo] >> 8) & 0xFF; break;
            case 0xA: r[lo] = (r[lo] & 0xFF00) | d; break;
            case 0xB: r[lo] = (r[lo] & 0x00FF) | (d << 8); break;
            case 0xC:
                if (lo == 0x4) { /* NOP */ }
                else if (lo <= 0x3 || (lo >= 0x9 && lo <= 0xB)) {
                    bool cond = (lo == 0x0) || (lo == 0x1 && q) || (lo == 0x2 && d == 0) ||
                                (lo == 0x3 && df) || (lo == 0x9 && !q) || (lo == 0xA && d != 0) ||
                                (lo == 0xB && !df);
                    if (cond) {
                        uint8_t ahi = mem[r[p]++];
                        uint8_t alo = mem[r[p]++];
                        r[p] = (ahi << 8) | alo;
                    } else {
                        r[p] += 2;
                    }
                } else {
                    bool cond = (lo == 0x5 && !q) || (lo == 0x6 && d != 0) || (lo == 0x7 && !df) ||
                                (lo == 0x8) || (lo == 0xC && ie) || (lo == 0xD && q) ||
                                (lo == 0xE && d == 0) || (lo == 0xF && df);
                    if (cond) r[p] += 2;
                }
                break;
            case 0xD: p = lo; break;
            case 0xE: x = lo; break;
            case 0xF:
                switch (lo) {
                    case 0x0: d = mem[r[x]]; break;
                    case 0x1: d |= mem[r[x]]; break;
                    case 0x2: d &= mem[r[x]]; break;
                    case 0x3: d ^= mem[r[x]]; break;
                    case 0x4: tmp = mem[r[x]] + d; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0x5: tmp = mem[r[x]] + (uint8_t)(~d) + 1; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0x6: df = d & 1; d >>= 1; break;
                    case 0x7: tmp = d + (uint8_t)(~mem[r[x]]) + 1; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0x8: d = mem[r[p]++]; break;
                    case 0x9: d |= mem[r[p]++]; break;
                    case 0xA: d &= mem[r[p]++]; break;
                    case 0xB: d ^= mem[r[p]++]; break;
                    case 0xC: tmp = d + mem[r[p]++]; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0xD: tmp = mem[r[p]++] + (uint8_t)(~d) + 1; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                    case 0xE: df = (d >> 7) & 1; d = (d << 1) & 0xFF; break;
                    case 0xF: tmp = d + (uint8_t)(~mem[r[p]++]) + 1; df = (tmp >> 8) & 1; d = tmp & 0xFF; break;
                }
                break;
        }
    }
};

struct Dut1802 {
    Vrca_1802 top;
    uint8_t   mem[65536]{};
    uint8_t   io_in_val = 0x5A;
    uint8_t   last_io_out = 0;
    uint8_t   last_io_n = 0;
    uint64_t  cycles = 0;

    void eval_bus() {
        top.eval();
        uint16_t a = top.addr_o;
        if (!top.mrd_n_o) {
            top.din_i = mem[a];
            if (top.sc_o == 1 && top.n_o != 0) {
                last_io_out = mem[a];
                last_io_n   = top.n_o;
            }
        } else if (!top.mwr_n_o && top.sc_o == 1 && top.n_o != 0) {
            top.din_i = io_in_val;
            last_io_n = top.n_o;
        }
        top.eval();
    }

    void tick() {
        top.clk = 0;
        eval_bus();
        // Perform memory writes at rising edge using sampled signals
        uint16_t a = top.addr_o;
        bool wr = (top.mwr_n_o == 0);
        bool is_inp = (top.sc_o == 1 && top.n_o != 0);
        uint8_t wdata = is_inp ? io_in_val : top.dout_o;

        top.clk = 1;
        top.eval();
        if (wr) {
            mem[a] = wdata;
        }
        cycles++;
    }

    void reset() {
        top.rst_n = 0;
        top.clear_n_i = 0;
        top.wait_n_i = 1;
        top.dma_in_n_i = 1;
        top.dma_out_n_i = 1;
        top.int_n_i = 1;
        top.ef_n_i = 0xF;
        top.din_i = 0;
        for (int i = 0; i < 3; i++) tick();
        top.rst_n = 1;
        top.clear_n_i = 1;
        top.wait_n_i = 1;
    }

    void step_instr(uint8_t ef_active = 0) {
        top.ef_n_i = (~ef_active) & 0xF;
        for (int guard = 0; guard < 8; guard++) {
            tick();
            if (top.dbg_instr_done_o) return;
        }
        std::fprintf(stderr, "TIMEOUT waiting for instr_done\n");
        std::abort();
    }
};

static void check_state(const Dut1802& dut, const Ref1802& ref, const char* label, int step) {
    bool ok = (dut.top.dbg_d_o    == ref.d) &&
              (dut.top.dbg_df_o   == ref.df) &&
              (dut.top.dbg_x_o    == ref.x) &&
              (dut.top.dbg_p_o    == ref.p) &&
              (dut.top.dbg_t_o    == ref.t) &&
              (dut.top.dbg_ie_o   == ref.ie) &&
              (dut.top.dbg_rp_o   == ref.r[ref.p]) &&
              (dut.top.q_o        == ref.q) &&
              (dut.top.dbg_idle_o == ref.idle);
    if (!ok) {
        std::fprintf(stderr,
            "MISMATCH [%s] step=%d:\n"
            "  DUT: P=%X X=%X R[P]=%04X D=%02X DF=%d T=%02X Q=%d IE=%d IDLE=%d\n"
            "  REF: P=%X X=%X R[P]=%04X D=%02X DF=%d T=%02X Q=%d IE=%d IDLE=%d\n",
            label, step,
            dut.top.dbg_p_o, dut.top.dbg_x_o, dut.top.dbg_rp_o, dut.top.dbg_d_o,
            dut.top.dbg_df_o, dut.top.dbg_t_o, dut.top.q_o, dut.top.dbg_ie_o, dut.top.dbg_idle_o,
            ref.p, ref.x, ref.r[ref.p], ref.d,
            ref.df, ref.t, ref.q, ref.ie, ref.idle);
        std::abort();
    }
}

static void run_lockstep(const char* name, const std::vector<uint8_t>& prog, int max_steps,
                         uint8_t ef_active = 0) {
    Dut1802 dut;
    Ref1802 ref;
    for (size_t i = 0; i < prog.size(); i++) {
        dut.mem[i] = prog[i];
        ref.mem[i] = prog[i];
    }
    dut.reset();
    ref.reset_hard();
    for (int s = 0; s < max_steps; s++) {
        if (ref.idle) break;
        dut.step_instr(ef_active);
        ref.step(ef_active);
        check_state(dut, ref, name, s);
    }
}

int main() {
    // Test 1: Comprehensive ALU, shifts, pointers, register file, stack, branches, skips, IO
    {
        std::vector<uint8_t> prog = {
            0xF8, 0x00,       // LDI 00
            0xB2,             // PHI R2
            0xF8, 0x80,       // LDI 80
            0xA2,             // PLO R2  (R2 = 0080h stack/data)
            0xE2,             // SEX R2
            0xF8, 0x15,       // LDI 15h
            0x52,             // STR R2  (M[0080]=15h)
            0xF8, 0x20,       // LDI 20h
            0xF4,             // ADD     (D=35h, DF=0)
            0xFC, 0xF0,       // ADI F0h (D=25h, DF=1)
            0x74,             // ADC     (D=3Bh, DF=0)
            0x7C, 0x05,       // ADCI 05 (D=40h, DF=0)
            0xF5,             // SD      (15h - 40h = D5h, DF=0)
            0x75,             // SDB     (15h - D5h - 1 = 3Fh, DF=0)
            0xFF, 0x10,       // SMI 10h (D=2Fh, DF=1)
            0x7F, 0x0F,       // SMBI 0F (D=20h, DF=1)
            0xFD, 0x50,       // SDI 50h (50h - 20h = 30h, DF=1)
            0x7D, 0x30,       // SDBI 30 (30h - 30h = 00h, DF=1)
            0xF8, 0x81,       // LDI 81h
            0xFE,             // SHL     (D=02h, DF=1)
            0x76,             // SHRC    (D=81h, DF=0)
            0xF6,             // SHR     (D=40h, DF=1)
            0x7E,             // SHLC    (D=81h, DF=0)
            0xF9, 0x0F,       // ORI 0Fh (D=8Fh)
            0xFA, 0x3C,       // ANI 3Ch (D=0Ch)
            0xFB, 0x55,       // XRI 55h (D=59h)
            0x73,             // STXD    (M[0080]=59h, R2=007Fh)
            0x60,             // IRX     (R2=0080h)
            0x72,             // LDXA    (D=59h, R2=0081h)
            0x22,             // DEC R2  (R2=0080h)
            0x12,             // INC R2  (R2=0081h)
            0x92,             // GHI R2  (D=00h)
            0x82,             // GLO R2  (D=81h)
            0x7B,             // SEQ     (Q=1)
            0x31, 0x3E,       // BQ  +   (taken -> 003Eh)
            0xF8, 0xEE,       // (skipped)
            0x7A,             // REQ     (Q=0) at 003Eh
            0x38, 0xAA,       // NBR AA  (skip 1 byte)
            0xC8, 0xDE, 0xAD, // LSKP    (skip 2 bytes)
            0xC0, 0x00, 0x50, // LBR 0050h
            0x00,             // (padding)
        };
        prog.resize(0x58, 0xC4); // NOP fill
        prog[0x50] = 0xC4;       // NOP
        prog[0x51] = 0x61;       // OUT 1
        prog[0x52] = 0x69;       // INP 1
        prog[0x53] = 0x79;       // MARK
        prog[0x54] = 0x78;       // SAV
        prog[0x55] = 0x68;       // undef 68h (NOP)
        prog[0x56] = 0x00;       // IDL
        run_lockstep("isa_full", prog, 80, 0x01);
        std::printf("PASS: Test 1 — Full ISA lockstep oracle (ALU, SD/SM/SDB/SMB, shifts, branches, skips, IO, MARK/SAV, IDL)\n");
    }

    // Test 2: COSMAC Elf-style Q-LED blink + loop counter using BNZ and EF1
    {
        std::vector<uint8_t> prog = {
            0xF8, 0x05,       // LDI 05h (loop 5 times)
            0xA3,             // PLO R3
            0x7B,             // loop (0003h): SEQ
            0x7A,             // REQ
            0x23,             // DEC R3
            0x83,             // GLO R3
            0x3A, 0x03,       // BNZ 03h
            0x34, 0x0C,       // B1 0Ch (EF1 asserted -> skip trap)
            0x00,             // trap IDL (skipped)
            0x7B,             // 000Ch: SEQ (done marker)
            0x00              // IDL
        };
        run_lockstep("cosmac_elf_blink", prog, 60, 0x01);
        std::printf("PASS: Test 2 — COSMAC Elf Q-blink loop + EF1 branch\n");
    }

    // Test 3: LOAD mode + DMA-IN + DMA-OUT + Interrupt entry/RET
    {
        Dut1802 dut;
        dut.reset();
        // Enter LOAD mode (clear_n=0, wait_n=0) and DMA-IN a tiny program at 0x0000
        dut.top.clear_n_i = 0;
        dut.top.wait_n_i  = 0;
        const uint8_t elf_prog[] = {
            0xF8, 0x00, 0xB1, 0xF8, 0x20, 0xA1, // R1 = 0020h (ISR)
            0xF8, 0x00, 0xB2, 0xF8, 0x40, 0xA2, // R2 = 0040h (stack)
            0x00                                 // IDL (wait for INT)
        };
        for (uint8_t b : elf_prog) {
            dut.top.dma_in_n_i = 0;
            dut.top.din_i = b;
            dut.tick();
        }
        dut.top.dma_in_n_i = 1;
        assert(dut.top.dbg_r0_o == sizeof(elf_prog));
        assert(dut.mem[0] == 0xF8 && dut.mem[12] == 0x00);

        // Place ISR at 0x0020: SEQ; 0x70 RET
        dut.mem[0x20] = 0x7B; // SEQ
        dut.mem[0x21] = 0x70; // RET
        dut.mem[0x40] = 0x00; // return to X=0, P=0

        // Reset (clear_n=0, wait_n=1) -> R0=0, IE=1, then RUN
        dut.top.clear_n_i = 0;
        dut.top.wait_n_i  = 1;
        dut.tick();
        dut.top.clear_n_i = 1;
        dut.top.wait_n_i  = 1;

        for (int i = 0; i < 10; i++) {
            dut.step_instr();
            if (dut.top.dbg_idle_o) break;
        }
        assert(dut.top.dbg_idle_o == 1);

        // Trigger interrupt (active-low int_n_i)
        dut.top.int_n_i = 0;
        for (int i = 0; i < 4; i++) {
            dut.tick();
            if (dut.top.dbg_p_o == 1) break;
        }
        dut.top.int_n_i = 1;
        assert(dut.top.dbg_p_o == 1 && dut.top.dbg_x_o == 2 && dut.top.dbg_ie_o == 0);
        // Execute ISR (SEQ, then RET)
        dut.step_instr(); // SEQ
        assert(dut.top.q_o == 1);
        dut.step_instr(); // RET
        assert(dut.top.dbg_p_o == 0 && dut.top.dbg_x_o == 0 && dut.top.dbg_ie_o == 1);

        // Verify DMA-OUT increments R0 and drives bus read
        uint16_t r0_before = dut.top.dbg_r0_o;
        dut.top.dma_out_n_i = 0;
        for (int i = 0; i < 4; i++) {
            dut.tick();
            if (dut.top.dbg_r0_o == r0_before + 1) break;
        }
        dut.top.dma_out_n_i = 1;
        assert(dut.top.dbg_r0_o == r0_before + 1);
        std::printf("PASS: Test 3 — LOAD mode DMA-IN, INT entry/ISR/RET, and DMA-OUT\n");
    }

    std::printf("ALL RCA CDP1802 tests PASSED\n");
    return 0;
}
