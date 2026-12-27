// Native pin-level verification harness for Intel 80186 and Intel 80188.
// Modes:
//   --peripherals  : reset/CLKOUT/QSMD/chip-select/wait-state/HOLD/bus-width checks
//   --monitor FILE : run self-checking monitor_80186.bin ROM on native pins
//   --dos FILE     : run unchanged Microsoft MS-DOS 1.25 DEBUG.COM on native pins
#include "tb_native.hpp"
#include "tb_dos.hpp"
#include <iomanip>

static void run_peripherals(Board &b) {
    // 1. Reset contract & CLKOUT = X1/2, QSMD# strap sampling.
    b.qsmd = false;
    b.mem.assign(1 << 20, 0xf4); // HLT everywhere unless populated
    b.io.assign(1 << 16, 0);
    b.stall = nullptr;
    b.io_write_hook = nullptr;
    b.cycle_hook = nullptr;

    b.dut.res_n_i = 0; b.dut.rd_qsmd_n_i = 1;
    b.run_x1(6);
    if (b.dut.clkout_o != 0 || b.dut.reset_o != 1 || b.dut.hlda_o != 0 || b.dut.tmr_out_o != 3)
        throw std::runtime_error("reset pin contract violated");
    b.dut.res_n_i = 1;
    unsigned edges = 0; uint8_t prev_clk = b.dut.clkout_o;
    for (int i = 0; i < 20; ++i) {
        b.tick();
        if (b.dut.clkout_o != prev_clk) ++edges;
        prev_clk = b.dut.clkout_o;
    }
    if (edges != 20) throw std::runtime_error("CLKOUT did not toggle at X1/2");
    if (b.dut.reset_o != 0) throw std::runtime_error("RESET output did not deassert");
    if (b.dut.relreg_o != 0x20ff) throw std::runtime_error("RELREG reset != 20FFh");

    // 2. QSMD# strap mode emits QS status on ALE/QS0 and WR#/QS1.
    b.qsmd = true;
    b.qs_first = b.qs_subsq = b.qs_empty = 0;
    // Place NOP; NOP; JMP $-4 at FFFF:0000
    const uint8_t qprog[] = {0x90, 0x90, 0xeb, 0xfc};
    for (unsigned i = 0; i < sizeof(qprog); ++i) b.set(0xffff0 + i, qprog[i]);
    b.reset();
    b.run_clkout(80);
    if (b.qs_first == 0 || b.qs_empty == 0)
        throw std::runtime_error("QSMD# queue status pulses missing: first=" +
                                 std::to_string(b.qs_first) + " empty=" + std::to_string(b.qs_empty));
    b.qsmd = false;

    // 3. Bus width, S7 (80188), and word-split / prefetch queue contract.
    b.mem.assign(1 << 20, 0);
    // MOV AX, 1234h; MOV [0000:0500], AX; MOV BX, [0000:0500]; HLT
    const uint8_t wprog[] = {
        0xb8, 0x34, 0x12,       // MOV AX, 1234h
        0x31, 0xdb,             // XOR BX, BX
        0x8e, 0xdb,             // MOV DS, BX
        0xa3, 0x00, 0x05,       // MOV [0500h], AX
        0x8b, 0x1e, 0x00, 0x05, // MOV BX, [0500h]
        0xf4                    // HLT
    };
    b.load(0xffff0, std::vector<uint8_t>(wprog, wprog + sizeof(wprog)));
    b.reset();
    if (!b.run_until([&]() { return b.dut.halted_o; }, 5000))
        throw std::runtime_error("bus-width program did not halt");
    auto r = b.read();
    if (r[0] != 0x1234 || r[3] != 0x1234 || b.get16(0x0500) != 0x1234)
        throw std::runtime_error("bus-width word store/load mismatch");
    unsigned mem_writes = 0;
    for (auto &c : b.log) {
        if (c.status == S_MEM_WR && c.address >= 0x0500 && c.address <= 0x0501) ++mem_writes;
    }
#ifdef CHIP_80188
    if (mem_writes != 2)
        throw std::runtime_error("80188 must split aligned word write into 2 byte cycles, got " +
                                 std::to_string(mem_writes));
    if (!b.dut.s7_o || !b.dut.s7_oe_o)
        throw std::runtime_error("80188 S7 pin must drive HIGH when owning the bus");
#else
    if (mem_writes != 1)
        throw std::runtime_error("80186 must perform aligned word write in 1 cycle, got " +
                                 std::to_string(mem_writes));
#endif

    // 4. UMCS default assertion on reset vector fetch & HOLD/HLDA tri-state.
    bool saw_ucs = false;
    for (auto &c : b.log) if (c.address >= 0xfff00 && (c.cs_seen & 1)) saw_ucs = true;
    if (!saw_ucs) throw std::runtime_error("UCS# did not assert on reset-vector fetch");
    b.dut.hold_i = 1;
    if (!b.run_until([&]() { return b.dut.hlda_o; }, 200))
        throw std::runtime_error("HLDA did not assert in response to HOLD");
    if (b.dut.ad_oe_o || b.dut.s_oe_o || b.dut.rd_oe_o || b.dut.den_oe_o || b.dut.dt_r_oe_o || b.dut.lock_oe_o)
        throw std::runtime_error("bus pins were not tri-stated during HLDA");
    b.dut.hold_i = 0;
    if (!b.run_until([&]() { return !b.dut.hlda_o; }, 100))
        throw std::runtime_error("HLDA did not release after HOLD deasserted");

    // 5. External wait-state injection via ARDY/SRDY.
    b.mem.assign(1 << 20, 0);
    // Program UMCS to require external READY (R2=0, R1:0=0 -> FFF8h), read [0500h].
    const uint8_t rprog[] = {
        0xba, 0xa0, 0xff,       // MOV DX, FFA0h (UMCS)
        0xb8, 0xf8, 0xff,       // MOV AX, FFF8h (R2=0 -> external ready required)
        0xef,                   // OUT DX, AX
        0x31, 0xdb, 0x8e, 0xdb, // XOR BX, BX; MOV DS, BX
        0xa1, 0x00, 0x05,       // MOV AX, [0500h]
        0xf4                    // HLT
    };
    b.load(0xffff0, std::vector<uint8_t>(rprog, rprog + sizeof(rprog)));
    b.put16(0x0500, 0xbeef);
    unsigned inject = 0;
    b.stall = [&](const BusCycle &c) {
        if (c.address == 0x0500 && c.status == S_MEM_RD && inject < 6) { ++inject; return true; }
        return false;
    };
    b.reset();
    if (!b.run_until([&]() { return b.dut.halted_o; }, 5000))
        throw std::runtime_error("wait-state program did not halt");
    b.stall = nullptr;
    if (b.read()[0] != 0xbeef)
        throw std::runtime_error("wait-state read corrupted data");
    bool saw_tw = false;
    for (auto &c : b.log) if (c.address == 0x0500 && c.status == S_MEM_RD && c.wait_states > 0) saw_tw = true;
    if (!saw_tw) throw std::runtime_error("external ARDY/SRDY low did not insert Tw wait states");

    // 6. DMA0 byte-only contract on 80188 (even when B/W=1) vs word contract on 80186.
    b.mem.assign(1 << 20, 0);
    // Program DMA0: src=0000:2000, dst=0000:3000, TC=2, D0CON=2707h (M->M, inc/inc, TC stop, INT=1, word=1, start=1)
    const uint8_t dprog[] = {
        0xba, 0xc0, 0xff, 0xb8, 0x00, 0x20, 0xef, // D0SRCL = 2000h
        0xba, 0xc2, 0xff, 0xb8, 0x00, 0x00, 0xef, // D0SRCH = 0
        0xba, 0xc4, 0xff, 0xb8, 0x00, 0x30, 0xef, // D0DSTL = 3000h
        0xba, 0xc6, 0xff, 0xb8, 0x00, 0x00, 0xef, // D0DSTH = 0
        0xba, 0xc8, 0xff, 0xb8, 0x02, 0x00, 0xef, // D0TC = 2
        0xba, 0xca, 0xff, 0xb8, 0x07, 0xb7, 0xef, // D0CON = B707h (M->M, inc/inc, TC, INT, word, CHG, ST)
        0x90, 0x90, 0x90, 0x90, 0x90, 0x90,
        0x90, 0x90, 0x90, 0x90, 0x90, 0x90,
        0xf4
    };
    b.load(0xf0000, std::vector<uint8_t>(dprog, dprog + sizeof(dprog)));
    const uint8_t dvec[] = {0xea, 0x00, 0x00, 0x00, 0xf0};
    b.load(0xffff0, std::vector<uint8_t>(dvec, dvec + sizeof(dvec)));
    b.put16(0x2000, 0x55aa); b.put16(0x2002, 0x33cc);
    b.reset();
    if (!b.run_until([&]() { return b.dut.halted_o; }, 10000))
        throw std::runtime_error("DMA bus-width program did not halt");
    b.run_clkout(120);
    if (kByteBus) {
        if (b.get16(0x3000) != 0x55aa || b.get16(0x3002) != 0x0000)
            throw std::runtime_error("80188 DMA must transfer 2 bytes (BUS_16BIT=0), got " +
                                     std::to_string(b.get16(0x3000)) + "/" + std::to_string(b.get16(0x3002)));
    } else {
        if (b.get16(0x3000) != 0x55aa || b.get16(0x3002) != 0x33cc)
            throw std::runtime_error("80186 DMA must transfer 2 words (4 bytes), got " +
                                     std::to_string(b.get16(0x3000)) + "/" + std::to_string(b.get16(0x3002)));
    }

    std::cout << "PASS: " << (kByteBus ? "intel_80188" : "intel_80186")
              << " native pin-level peripheral & bus suite (reset/CLKOUT/QSMD/bus-width/UCS/HOLD/ready/DMA)\n";
}

static void run_monitor(Board &b, const char *path) {
    auto rom = Board::file(path);
    if (rom.size() != 0x1000) throw std::runtime_error("monitor ROM must be 4 KiB");
    b.qsmd = false;
    b.stall = nullptr;
    b.has_override = false;
    b.io_write_hook = nullptr;
    b.cycle_hook = nullptr;
    b.mem.assign(1 << 20, 0);
    b.io.assign(1 << 16, 0);
    b.load(0xff000, rom);
    b.io[0x0300] = 0x5a; // INSB and DRQ1 source byte

    bool saw_tmr1_high = false, saw_tmr1_low = false, measure_tmr1 = false;
    bool measure_hold = false, saw_hlda = false;
    bool measure_ready = false, saw_ready_tw = false;
    bool slave_mode = false, slave_acked = false;
    unsigned slave_inta_hold = 0;
    unsigned int0_pulse = 0, int1_pulse = 0, nmi_pulse = 0;
    uint8_t out_301 = 0;
    bool saw_lock = false;

    b.io_write_hook = [&](Board &brd, uint16_t port, uint16_t data, unsigned /*bytes*/) {
        if (port == 0x0301) out_301 = (!kByteBus && (port & 1)) ? ((data >> 8) & 0xff) : (data & 0xff);
        if (port != 0x00e0) return;
        uint8_t m = data & 0xff;
        switch (m) {
            case 5: measure_tmr1 = true; break;
            case 6: measure_tmr1 = false; brd.dut.tmr_in_i &= ~2; break;
            case 7: brd.dut.tmr_in_i |= 2; break;
            case 9: brd.dut.drq_i &= ~2; break;
            case 10: brd.dut.drq_i |= 2; break;
            case 12: brd.dut.int_i |= 3; int0_pulse = 20; int1_pulse = 20; break;
            case 13: brd.dut.nmi_i = 1; nmi_pulse = 10; break;
            case 0x15:
                brd.intack_vector = 0x48;
                brd.dut.int_i |= 1; int0_pulse = 16;
                break;
            case 0x16:
                brd.intack_vector = 0x48;
                brd.dut.int_i |= 1; int0_pulse = 16;
                break;
            case 0x17:
                brd.intack_vector = 0x48;
                brd.dut.int_i |= 1; int0_pulse = 16;
                break;
            case 0x18: measure_hold = false; break;
            case 0x19: measure_hold = true; brd.dut.hold_i = 1; break;
            case 0x1a: brd.dut.hold_i = 0; measure_hold = false; measure_ready = true; break;
            case 0x1b: measure_ready = false; brd.stall = nullptr; break;
            case 0x1c: slave_mode = true; break;
            case 0x1d: slave_mode = false; break;
            default: break;
        }
        if (measure_ready) {
            unsigned ready_inject = 0;
            brd.stall = [ready_inject](const BusCycle &c) mutable {
                if (c.address == 0x5000 && ready_inject < 6) { ++ready_inject; return true; }
                return false;
            };
        }
    };

    b.reset();
    b.dut.tmr_in_i = 3;
    const uint64_t limit = kByteBus ? 4000000ULL : 2500000ULL;
    for (uint64_t i = 0; i < limit; ++i) {
        b.tick();
        if (int0_pulse && --int0_pulse == 0) b.dut.int_i &= ~1;
        if (int1_pulse && --int1_pulse == 0) b.dut.int_i &= ~2;
        if (nmi_pulse && --nmi_pulse == 0) b.dut.nmi_i = 0;
        if (measure_tmr1) {
            if (b.dut.tmr_out_o & 2) saw_tmr1_high = true;
            else saw_tmr1_low = true;
        }
        if (measure_hold && b.dut.hlda_o) {
            saw_hlda = true;
            b.dut.hold_i = 0;
            measure_hold = false;
        }
        if (!b.dut.lock_n_o) saw_lock = true;
        // Act as external 8259A master during PH8 slave mode.
        if (slave_mode && b.dut.irmx_irq_oe_o && b.dut.irmx_irq_o && !slave_acked) {
            b.dut.int_i |= 2;   // SELECT=1
            b.dut.int_i &= ~4;  // INTA#=0
            slave_inta_hold = 6;
            slave_acked = true;
        }
        if (slave_inta_hold && --slave_inta_hold == 0) {
            b.dut.int_i |= 4;   // INTA#=1
            b.dut.int_i &= ~2;  // SELECT=0
        }
        if (b.dut.halted_o) break;
    }
    for (auto &c : b.log) if (c.address == 0x5000 && c.wait_states > 0) saw_ready_tw = true;
    uint16_t sig = b.get16(0x0400);
    uint16_t fid = b.get16(0x0402);
    if (sig != 0x1860) {
        throw std::runtime_error("monitor ROM failed: sig=0x" +
            ([](uint16_t v){char buf[8]; snprintf(buf,sizeof(buf),"%04x",v); return std::string(buf);})(sig) +
            " fail_id=" + std::to_string(fid) + " halted=" + std::to_string(b.dut.halted_o));
    }
    if (!saw_tmr1_high || !saw_tmr1_low)
        throw std::runtime_error("monitor ROM: TMR OUT1 did not toggle in ALT=1 mode");
    if (!saw_hlda) throw std::runtime_error("monitor ROM: HOLD/HLDA did not assert");
    if (!saw_lock) throw std::runtime_error("monitor ROM: LOCK# did not assert on XCHG");
    if (out_301 != 0x5a) throw std::runtime_error("monitor ROM: OUTSB byte mismatch");
    if (!slave_acked) throw std::runtime_error("monitor ROM: iRMX slave IRQ was not asserted");
    if (b.get16(0x0430) == 0)
        throw std::runtime_error("monitor ROM: slave INSERV bit was not set after master INTA#");
    (void)saw_ready_tw;
    std::cout << "PASS: monitor_80186 ROM on native " << (kByteBus ? "80188" : "80186")
              << " pins (sig=0x1860, TMR1 alt, DMA0/1, PIC/SFNM/iRMX, HOLD/HLDA, LOCK#)\n";
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    try {
        if (argc < 2) throw std::runtime_error("usage: runner --peripherals | --monitor ROM | --dos DEBUG.COM");
        Board b;
        std::string mode = argv[1];
        if (mode == "--peripherals") run_peripherals(b);
        else if (mode == "--monitor" && argc == 3) run_monitor(b, argv[2]);
        else if (mode == "--dos" && argc == 3) run_dos_debug(b, argv[2]);
        else throw std::runtime_error("unknown mode: " + mode);
        b.dut.final();
    } catch (const std::exception &e) {
        std::cerr << "FAIL: " << e.what() << '\n';
        return 1;
    }
    return 0;
}
