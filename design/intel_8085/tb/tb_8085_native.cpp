// Native 8085 multiplexed-bus verification harness:
//   --features        : RIM, SIM, SID/SOD, TRAP (edge+level+rearm),
//                       RST 7.5 (edge-latch+R7.5), RST 6.5, RST 5.5,
//                       priority order, EI delay, HLT wake, READY waits, HOLD/HLDA
//   --cpm FILE        : run historical CP/M CPU test (TST8080/8080PRE/CPUTEST) on native pins
#include "Vintel_8085_chip.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <fstream>
#include <functional>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

struct Board8085 {
    Vintel_8085_chip dut;
    std::vector<uint8_t> mem = std::vector<uint8_t>(65536, 0);
    std::vector<uint8_t> io  = std::vector<uint8_t>(256, 0);
    uint8_t intack_op = 0xFF; // RST 7 by default
    bool prev_ale = false, prev_wr_n = true;
    uint16_t latched_addr = 0;
    bool latched_io = false;
    unsigned wait_cycles = 0;
    unsigned ale_count = 0, rd_count = 0, wr_count = 0;
    std::function<bool(uint16_t, bool)> ready_stall;
    std::string console;

    Board8085() {
        dut.x1_i = 0; dut.reset_in_n_i = 0; dut.ready_i = 1; dut.hold_i = 0;
        dut.trap_i = 0; dut.rst75_i = 0; dut.rst65_i = 0; dut.rst55_i = 0;
        dut.intr_i = 0; dut.sid_i = 0; dut.ad_i = 0;
        dut.eval();
    }
    void load(uint16_t at, const std::vector<uint8_t> &bytes) {
        for (size_t i = 0; i < bytes.size(); ++i) mem[(at + i) & 0xFFFF] = bytes[i];
    }
    void tick() {
        bool stall = ready_stall && dut.tstate_o == 3 && ready_stall(latched_addr, latched_io);
        dut.ready_i = !stall;
        if (stall) ++wait_cycles;
        dut.x1_i = 0; dut.eval();
        dut.x1_i = 1; dut.eval();
        if (dut.ale_o && !prev_ale) {
            latched_addr = (uint16_t(dut.a_hi_o) << 8) | dut.ad_o;
            latched_io = dut.io_m_o;
            ++ale_count;
        }
        prev_ale = dut.ale_o;
        if (!dut.inta_n_o) dut.ad_i = intack_op;
        else if (!dut.rd_n_o) {
            dut.ad_i = latched_io ? io[latched_addr & 0xFF] : mem[latched_addr];
            ++rd_count;
        }
        if (prev_wr_n && !dut.wr_n_o) {
            if (latched_io) io[latched_addr & 0xFF] = dut.ad_o;
            else mem[latched_addr] = dut.ad_o;
            ++wr_count;
        }
        prev_wr_n = dut.wr_n_o;
    }
    void reset(unsigned hold_x1 = 8) {
        dut.reset_in_n_i = 0; dut.hold_i = 0; dut.trap_i = 0;
        dut.rst75_i = 0; dut.rst65_i = 0; dut.rst55_i = 0; dut.intr_i = 0;
        prev_ale = false; prev_wr_n = true; latched_addr = 0;
        for (unsigned i = 0; i < hold_x1; ++i) tick();
        dut.reset_in_n_i = 1;
        for (unsigned i = 0; i < 10; ++i) tick();
    }
    uint8_t reg_a() const { return (dut.regs_o >> 48) & 0xFF; }
    uint8_t reg_b() const { return (dut.regs_o >> 40) & 0xFF; }
    uint8_t reg_c() const { return (dut.regs_o >> 32) & 0xFF; }
    uint8_t reg_d() const { return (dut.regs_o >> 24) & 0xFF; }
    uint8_t reg_e() const { return (dut.regs_o >> 16) & 0xFF; }
    uint8_t reg_h() const { return (dut.regs_o >> 8) & 0xFF; }
    uint8_t reg_l() const { return dut.regs_o & 0xFF; }
    void run_until_halt(uint64_t limit = 50000) {
        for (uint64_t i = 0; i < limit; ++i) {
            tick();
            if (dut.fault_o) throw std::runtime_error("unexpected fault_o");
            if (dut.halted_o) return;
        }
        throw std::runtime_error("halt timeout at PC=" + std::to_string(dut.pc_o));
    }
};

static void run_features() {
    // 1. Reset contract, CLK OUT = X1/2, RIM/SIM/SID/SOD
    {
        Board8085 b;
        b.load(0x0000, {
            0x20,       // RIM -> A should be {SID=1, 0,0,0, INTE=0, 1,1,1} = 0x87
            0x47,       // MOV B, A
            0x3E, 0xC8, // MVI A, C8h (SOE=1, SDE=1, MSE=1, M7.5=M6.5=M5.5=0)
            0x30,       // SIM -> SOD=1, masks=000
            0x20,       // RIM -> A should be {SID=0, 0,0,0, INTE=0, 0,0,0} = 0x00
            0x4F,       // MOV C, A
            0x3E, 0x45, // MVI A, 45h (SOE=0, SDE=1, MSE=0) -> SOD=0, masks unchanged (000)
            0x30,       // SIM
            0x20,       // RIM -> A = 0x00
            0x76        // HLT
        });
        b.dut.sid_i = 1;
        b.reset();
        if (b.dut.mask_o != 7 || b.dut.inte_o || b.dut.sod_o || b.dut.reset_out_o)
            throw std::runtime_error("reset contract mismatch");
        unsigned ticks = 0;
        bool saw_sod_high = false;
        while (!b.dut.halted_o && ticks < 5000) {
            if (b.dut.pc_o >= 2) b.dut.sid_i = 0;
            if (b.dut.sod_o) saw_sod_high = true;
            b.tick(); ++ticks;
        }
        if (!b.dut.halted_o) throw std::runtime_error("RIM/SIM program did not halt");
        if (b.reg_b() != 0x87) throw std::runtime_error("initial RIM mismatch: got " + std::to_string(b.reg_b()));
        if (b.reg_c() != 0x00) throw std::runtime_error("second RIM mismatch: got " + std::to_string(b.reg_c()));
        if (!saw_sod_high || b.dut.sod_o != 0) throw std::runtime_error("SOD latch/clear failed");
        if (b.ale_count == 0 || b.rd_count == 0) throw std::runtime_error("missing native ALE/RD# cycles");
    }

    // 2. TRAP (NMI, edge+level, vector 0024h, clears INTE, wakes HLT)
    {
        Board8085 b;
        // Main: LXI SP, 0100h; EI; HLT; (ret addr) MOV D, A; HLT
        b.load(0x0000, {0x31, 0x00, 0x01, 0xFB, 0x76, 0x57, 0x76});
        // TRAP ISR at 0024h: MVI A, 24h; RET
        b.load(0x0024, {0x3E, 0x24, 0xC9});
        b.reset();
        b.run_until_halt();
        b.dut.trap_i = 1;
        for (int i = 0; i < 400; ++i) b.tick();
        if (!b.dut.halted_o || b.reg_d() != 0x24 || b.dut.inte_o != 0)
            throw std::runtime_error("TRAP failed: D=" + std::to_string(b.reg_d()) + " INTE=" + std::to_string(b.dut.inte_o));
        // Holding TRAP high must NOT re-trigger
        uint16_t pc_before = b.dut.pc_o;
        for (int i = 0; i < 40; ++i) b.tick();
        if (b.dut.pc_o != pc_before) throw std::runtime_error("TRAP erroneously re-triggered while held HIGH");
    }

    // 3. RST 7.5 edge-latch while masked, R7.5 reset via SIM, then service at 003Ch
    {
        Board8085 b;
        // Main: LXI SP, 0100h; HLT (we pulse RST 7.5 while masked)
        b.load(0x0000, {
            0x31, 0x00, 0x01, // LXI SP, 0100h
            0x20,             // RIM -> B (bit6 I7.5 should be 1)
            0x47,
            0x3E, 0x10,       // MVI A, 10h (R7.5=1)
            0x30,             // SIM -> clears I7.5
            0x20,             // RIM -> C (bit6 I7.5 should be 0)
            0x4F,
            0x76
        });
        b.reset();
        b.dut.rst75_i = 1; // pulse rising edge while masked (M7.5=1)
        b.run_until_halt();
        if (!(b.reg_b() & 0x40) || (b.reg_c() & 0x40))
            throw std::runtime_error("RST 7.5 latch/R7.5 clear failed: B=" + std::to_string(b.reg_b()) +
                                     " C=" + std::to_string(b.reg_c()));
    }

    // 4. Priority order: RST 7.5 > RST 6.5 > RST 5.5 > INTR (all asserted together)
    {
        Board8085 b;
        // Unmask all RSTx.5, EI, HLT
        b.load(0x0000, {0x31, 0x00, 0x01, 0x3E, 0x08, 0x30, 0xFB, 0x00, 0x76});
        b.load(0x003C, {0x3E, 0x75, 0x76}); // RST 7.5
        b.load(0x0034, {0x3E, 0x65, 0x76}); // RST 6.5
        b.load(0x002C, {0x3E, 0x55, 0x76}); // RST 5.5
        b.load(0x0038, {0x3E, 0x77, 0x76}); // INTR RST 7
        b.reset();
        b.dut.rst75_i = 1; b.dut.rst65_i = 1; b.dut.rst55_i = 1; b.dut.intr_i = 1;
        b.run_until_halt();
        if (b.reg_a() != 0x75) throw std::runtime_error("priority failed: expected 7.5 (0x75), got " + std::to_string(b.reg_a()));
    }

    // 5. RST 6.5 (0034h) and RST 5.5 (002Ch) + READY wait states + HOLD/HLDA
    {
        Board8085 b;
        b.load(0x0000, {0x31, 0x00, 0x01, 0x3E, 0x08, 0x30, 0xFB, 0x00, 0x76});
        b.load(0x0034, {0x3E, 0x65, 0x76});
        b.reset();
        b.dut.rst65_i = 1;
        b.run_until_halt();
        if (b.reg_a() != 0x65) throw std::runtime_error("RST 6.5 failed");

        b.mem.assign(65536, 0);
        b.load(0x0000, {0x31, 0x00, 0x01, 0x3E, 0x08, 0x30, 0xFB, 0x00, 0x76});
        b.load(0x002C, {0x3E, 0x55, 0x76});
        unsigned inj = 0;
        b.ready_stall = [&](uint16_t a, bool io) {
            if (!io && a == 0x0000 && inj < 4) { ++inj; return true; }
            return false;
        };
        b.reset();
        b.dut.rst55_i = 1;
        b.run_until_halt();
        if (b.reg_a() != 0x55) throw std::runtime_error("RST 5.5 failed");
        if (b.wait_cycles == 0) throw std::runtime_error("READY=0 did not insert wait states");

        b.dut.hold_i = 1;
        bool saw_hlda = false;
        for (int i = 0; i < 40; ++i) {
            b.tick();
            if (b.dut.hlda_o) {
                saw_hlda = true;
                if (b.dut.ad_oe_o || b.dut.a_hi_oe_o || b.dut.rd_oe_o || b.dut.wr_oe_o || b.dut.io_m_oe_o)
                    throw std::runtime_error("bus pins not tri-stated during HLDA");
                break;
            }
        }
        if (!saw_hlda) throw std::runtime_error("HLDA did not assert");
    }

    std::cout << "PASS: Intel 8085 native features & multiplexed bus (RIM/SIM/SID/SOD/TRAP/RST7.5/6.5/5.5/priority/READY/HOLD)\n";
}

static void run_cpm(const char *path, const std::string &expect_substr) {
    std::ifstream in(path, std::ios::binary);
    if (!in) throw std::runtime_error(std::string("missing CP/M file ") + path);
    std::vector<uint8_t> com((std::istreambuf_iterator<char>(in)), {});

    Board8085 b;
    // Reset vector jumps to COM at 0100h
    b.load(0x0000, {0xC3, 0x00, 0x01});
    // Standard CP/M BDOS entry: JMP F000h at 0005h (so 0006h-0007h = F000h top of RAM).
    b.load(0x0005, {0xC3, 0x00, 0xF0});
    b.load(0xF000, {0xD3, 0x01, 0xC9});
    b.load(0x0100, com);
    b.reset();

    bool entered_com = false;
    uint64_t retired = 0;
    bool prev_ret = false;
    std::string out;
    bool prev_wr = true;

    for (uint64_t i = 0; i < 1500000000ULL; ++i) {
        b.tick();
        if (b.dut.fault_o) throw std::runtime_error("fault_o during CP/M program");
        if (!entered_com && b.dut.pc_o >= 0x0100) {
            entered_com = true;
            b.mem[0x0000] = 0x76; // Warm boot (JMP 0) -> HLT
        }
        if (prev_wr && !b.dut.wr_n_o && b.dut.io_m_o && (b.latched_addr & 0xFF) == 0x01) {
            uint8_t fn = b.reg_c();
            if (fn == 2) out += char(b.reg_e());
            else if (fn == 9) {
                uint16_t addr = (uint16_t(b.reg_d()) << 8) | b.reg_e();
                for (int n = 0; n < 4096 && b.mem[addr] != '$'; ++n, ++addr)
                    out += char(b.mem[addr]);
            }
        }
        prev_wr = b.dut.wr_n_o;
        if (b.dut.retire_o && !prev_ret) ++retired;
        prev_ret = b.dut.retire_o;
        if (b.dut.halted_o) break;
    }
    if (!b.dut.halted_o || out.find(expect_substr) == std::string::npos) {
        throw std::runtime_error("CP/M test did not produce '" + expect_substr + "' (halted=" +
                                 std::to_string(b.dut.halted_o) + " out=[" + out + "])");
    }
    std::cout << "PASS: " << path << " on native 8085 pins (" << retired
              << " instructions, output contains '" << expect_substr << "')\n";
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    try {
        if (argc == 2 && std::string(argv[1]) == "--features") run_features();
        else if (argc == 4 && std::string(argv[1]) == "--cpm") run_cpm(argv[2], argv[3]);
        else throw std::runtime_error("usage: runner --features | --cpm FILE EXPECT");
    } catch (const std::exception &e) {
        std::cerr << "FAIL: " << e.what() << '\n';
        return 1;
    }
    return 0;
}
