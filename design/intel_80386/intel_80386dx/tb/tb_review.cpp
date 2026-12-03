// Directed pin-level regression bench for the 386DX and 386SX tops
// covering the review findings:
//   T1 (P2, Findings 1 & 3): NMI through a task gate + IRET (NT=1) x3,
//       and CALL to a 386 TSS + IRET (busy bits, back link, NT, NMI unmask).
//   T2 (P7a, Finding 2): 386DX BS16# upper-half write duplication and
//       16-bit read data lanes (D15-D0 only, upper lanes poisoned).
//   T3 (P1, Finding 4): TF=1 single-step trap between REP MOVSB iterations
//       (CX = 3, 2, 1 returning to REP, then CX = 0; RF = 0).
//   T4 (P7b, Finding 5): LOCK# asserted continuously across XCHG mem and
//       LOCK INC mem (read, gap, write) and refuses HOLD (DX and SX).
//   T5 (P5, Finding 7): Shutdown special cycle on the pins (BE0# low) and
//       NMI wake-up from shutdown.
//   T6 (P3, Finding 8): WAIT and ESC with BUSY# low interrupted by INTR.
//   T7 (P4, Finding 9): MOV to/from TR6 and TR7 (CPL 0, #GP at CPL 3, #UD
//       for invalid TR index).
//   T8 (P6, Finding 10): CR0.ET at reset from cp_present_i, TSS in LDT
//       rejected with #GP(sel), and 286 TSS zero-extending EFLAGS[31:16].
#ifdef BUS_SX
#include "Vintel_80386sx.h"
using Dut = Vintel_80386sx;
#else
#include "Vintel_80386dx.h"
using Dut = Vintel_80386dx;
#endif
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

static constexpr uint32_t MEMSZ = 1u << 20;   // 1 MB physical RAM
static std::vector<uint8_t> mem(MEMSZ);
static Dut *dut;

static int total_checks = 0;
static int total_fails = 0;

static void chk(const char *tag, uint32_t got, uint32_t exp) {
    ++total_checks;
    if (got != exp) {
        ++total_fails;
        printf("FAIL %-36s got 0x%08x expected 0x%08x\n", tag, got, exp);
    }
}

static uint32_t f(int idx) { return dut->dbg_state_o[idx]; }

static void w8(uint32_t a, uint8_t v)  { mem[a & (MEMSZ - 1)] = v; }
static void w16(uint32_t a, uint16_t v) { w8(a, v & 0xFF); w8(a + 1, v >> 8); }
static void w32(uint32_t a, uint32_t v) { w16(a, v & 0xFFFF); w16(a + 2, v >> 16); }
static uint8_t  r8(uint32_t a)  { return mem[a & (MEMSZ - 1)]; }
static uint16_t r16(uint32_t a) { return uint16_t(r8(a)) | (uint16_t(r8(a + 1)) << 8); }
static uint32_t r32(uint32_t a) { return uint32_t(r16(a)) | (uint32_t(r16(a + 2)) << 16); }

// 64-bit descriptor writer.
static void wdesc(uint32_t a, uint32_t base, uint32_t lim, uint16_t attr) {
    uint32_t lo = (lim & 0xFFFFu) | ((base & 0xFFFFu) << 16);
    uint32_t hi = ((base >> 16) & 0xFFu) | (uint32_t(attr & 0xFFu) << 8) |
                  (lim & 0xF0000u) | (uint32_t((attr >> 8) & 0xF0u) << 16) |
                  (base & 0xFF000000u);
    w32(a, lo);
    w32(a + 4, hi);
}

// 64-bit gate descriptor writer.
static void wgate(uint32_t a, uint16_t sel, uint32_t off, uint8_t type_attr, uint8_t param = 0) {
    uint32_t lo = (off & 0xFFFFu) | (uint32_t(sel) << 16);
    uint32_t hi = uint32_t(param & 0x1Fu) | (uint32_t(type_attr) << 8) | (off & 0xFFFF0000u);
    w32(a, lo);
    w32(a + 4, hi);
}

// Pin-level responder state.
struct PinBus {
    bool cyc_on = false, cyc_t2 = false;
    uint32_t addr = 0;
    unsigned be = 0;
    bool io = false, wr = false, inta = false, special = false, bs16 = false;
    // Config / observation
    uint32_t bs16_lo = 0, bs16_hi = 0;   // [lo, hi) responds with BS16#
    uint8_t  inta_vec = 0x20;
    bool     assert_hold_on_lock = false;
    // Counters / records
    int inta_count = 0;
    int special_count = 0;
    uint32_t last_special_addr = 0xFFFFFFFFu;
    unsigned last_special_be = 0;
    int dup_writes = 0;
    int dup_errors = 0;
    uint32_t last_dup_do = 0;
    // LOCK# tracking
    bool saw_lock_rd = false;
    bool saw_lock_wr = false;
    bool lock_dropped_between = false;
    bool hlda_during_lock = false;
    bool hlda_after_lock = false;
    bool lock_active_prev = false;
    bool lock_seen_rd = false;
    bool lock_done = false;
    bool in_lock_window = false;
};

static PinBus bus;

static void reset_bus() { bus = PinBus(); }

static void tick() {
    dut->clk = 0;
    dut->eval();

    bool locked_now = !dut->lock_n;
    if (bus.assert_hold_on_lock) {
        if (locked_now) bus.in_lock_window = true;
        dut->hold = bus.in_lock_window && !bus.hlda_after_lock ? 1 : 0;
    }

    if (!dut->ads_n) {
#ifdef BUS_SX
        bus.addr = uint32_t(dut->a_o) << 1;
        bus.be = ((!dut->ble_n) ? 1u : 0u) | ((!dut->bhe_n) ? 2u : 0u);
#else
        bus.addr = uint32_t(dut->a_o) << 2;
        bus.be = (~dut->be_n) & 0xFu;
#endif
        bus.io = !dut->mio_o;
        bus.wr = dut->wr_o;
        bus.inta = !dut->mio_o && !dut->dc_o && !dut->wr_o;
        bus.special = dut->mio_o && !dut->dc_o && dut->wr_o;
#ifndef BUS_SX
        bus.bs16 = !bus.io && !bus.inta && !bus.special &&
                   bus.addr >= bus.bs16_lo && bus.addr < bus.bs16_hi;
#endif
        bus.cyc_on = true;
        bus.cyc_t2 = false;
        if (bus.inta) ++bus.inta_count;
        if (bus.special) {
            ++bus.special_count;
            bus.last_special_addr = bus.addr;
            bus.last_special_be = bus.be;
        }
        if (locked_now && !bus.inta && !bus.io && !bus.special && dut->dc_o) {
            if (!bus.wr) { bus.saw_lock_rd = true; bus.lock_seen_rd = true; }
            else if (bus.lock_seen_rd) { bus.saw_lock_wr = true; bus.lock_done = true; }
        }
    } else if (bus.cyc_on && !bus.cyc_t2) {
        bus.cyc_t2 = true;
    }

    if (bus.lock_seen_rd && !bus.lock_done && !locked_now)
        bus.lock_dropped_between = true;
    if (locked_now && dut->hlda)
        bus.hlda_during_lock = true;
    if (!locked_now && bus.lock_done && dut->hlda)
        bus.hlda_after_lock = true;

    bool ready = bus.cyc_on && bus.cyc_t2;
    uint32_t din = 0;
    if (ready && !bus.wr) {
#ifdef BUS_SX
        for (unsigned k = 0; k < 2; ++k) {
            if (!(bus.be >> k & 1u)) continue;
            uint8_t v = bus.inta ? (k == 0 ? bus.inta_vec : 0) :
                        bus.io ? 0xFF : r8(bus.addr + k);
            din |= uint32_t(v) << (8 * k);
        }
#else
        if (bus.bs16) {
            // 16-bit device behind BS16# (HRM 3.1.9): drives D15-D0 only,
            // with D31-D16 poisoned to 0xFFFF.
            unsigned hi_only = !(bus.be & 3u);
            din = 0xFFFF0000u;
            for (unsigned k = 0; k < 4; ++k) {
                if (!(bus.be >> k & 1u)) continue;
                if (!hi_only && k >= 2) continue;
                uint8_t v = r8(bus.addr + k);
                unsigned lane = hi_only ? (k - 2) : k;
                din |= uint32_t(v) << (8 * lane);
            }
        } else {
            for (unsigned k = 0; k < 4; ++k) {
                if (!(bus.be >> k & 1u)) continue;
                uint8_t v = bus.inta ? (k == 0 ? bus.inta_vec : 0) :
                            bus.io ? 0xFF : r8(bus.addr + k);
                din |= uint32_t(v) << (8 * k);
            }
        }
#endif
    }

    dut->ready_n = !ready;
    dut->d_i = din;
    dut->na_n = 1;
#ifndef BUS_SX
    dut->bs16_n = !(ready && bus.bs16);
#endif
    dut->eval();

    if (ready && bus.wr && !bus.io && !bus.special) {
        unsigned lanes = bus.be;
        uint32_t wd = dut->d_o;
#ifdef BUS_SX
        for (unsigned k = 0; k < 2; ++k) {
            if (!(lanes >> k & 1u)) continue;
            w8(bus.addr + k, uint8_t(wd >> (8 * k)));
        }
#else
        if (bus.bs16 && (lanes & 3u) && (lanes & 0xCu)) lanes &= 3u;
        if (!(lanes & 3u)) {
            ++bus.dup_writes;
            bus.last_dup_do = wd;
            if ((wd & 0xFFFFu) != (wd >> 16)) ++bus.dup_errors;
            if (bus.bs16) wd = (wd & 0xFFFFu) * 0x10001u;
        }
        for (unsigned k = 0; k < 4; ++k) {
            if (!(lanes >> k & 1u)) continue;
            w8(bus.addr + k, uint8_t(wd >> (8 * k)));
        }
#endif
    }

    if (ready) bus.cyc_on = false;

    dut->clk = 1;
    dut->eval();
}

static void reset_dut(int cp_present = 0) {
    std::fill(mem.begin(), mem.end(), 0);
    reset_bus();
    dut->cp_present_i = cp_present;
    dut->pereq_i = 0;
    dut->busy_n = 1;
    dut->error_n = 1;
    dut->intr_i = 0;
    dut->nmi_i = 0;
    dut->rep_stop_i = 0;
    dut->dbg_load_i = 0;
    dut->pf_flush_i = 0;
    dut->hold = 0;
    dut->na_n = 1;
    dut->ready_n = 1;
    dut->d_i = 0;
#ifndef BUS_SX
    dut->bs16_n = 1;
#endif
    dut->rst_n = 0;
    for (int i = 0; i < 4; ++i) tick();
    dut->rst_n = 1;
}

static void load(int idx, uint32_t v) {
    dut->dbg_load_i = 1;
    dut->dbg_idx_i = idx;
    dut->dbg_data_i = v;
    dut->pf_flush_i = 1;
    tick();
    dut->dbg_load_i = 0;
    dut->pf_flush_i = 0;
}

static int run_boundaries(int n, int max_clks = 50000) {
    for (int c = 0; c < max_clks; ++c) {
        tick();
        if (dut->boundary_o && --n == 0) return 0;
    }
    return 1;
}

static void setup_real_mode(uint16_t cs = 0x0100, uint32_t eip = 0, uint16_t ds = 0, uint16_t ss = 0, uint32_t esp = 0x4000) {
    run_boundaries(1);
    load(34, 0);        // CR0 = 0
    load(9, 0x0002);    // EFLAGS
    load(8, eip);
    load(4, esp);
    uint16_t sels[6] = {ds, cs, ss, ds, ds, ds};
    for (int s = 0; s < 6; ++s) {
        load(10 + s, sels[s]);
        load(16 + s, uint32_t(sels[s]) << 4);
        load(22 + s, 0xFFFF);
        load(28 + s, 0x10093);
    }
    load(56, 0);
}

#ifndef BUS_SX
// Helper to enter 32-bit protected mode with flat code(0x08)/data(0x10),
// TSS0(0x18), TSS1(0x20), optional 286 TSS2(0x28), LDT(0x30).
static void setup_pm32(uint32_t gdt_base, uint32_t idt_base, uint16_t idt_lim,
                       uint32_t tss0, uint32_t tss1, uint32_t eip, uint32_t esp = 0x8000) {
    run_boundaries(1);
    wdesc(gdt_base + 0x08, 0, 0xFFFFF, 0xC09B);   // 0x08: 32-bit code DPL 0
    wdesc(gdt_base + 0x10, 0, 0xFFFFF, 0xC093);   // 0x10: 32-bit data DPL 0
    wdesc(gdt_base + 0x18, tss0, 0x67, 0x008B);   // 0x18: busy 386 TSS0
    wdesc(gdt_base + 0x20, tss1, 0x67, 0x0089);   // 0x20: available 386 TSS1
    load(34, 0x00000001);   // CR0.PE = 1
    load(37, gdt_base); load(38, 0x7F);
    load(39, idt_base); load(40, idt_lim);
    load(44, 0x18); load(45, tss0); load(46, 0x67); load(47, 0x1008B);
    load(11, 0x08); load(17, 0); load(23, 0xFFFFFFFF); load(29, 0x1C09B);
    for (int s : {0, 2, 3, 4, 5}) {
        load(10 + s, 0x10); load(16 + s, 0); load(22 + s, 0xFFFFFFFF); load(28 + s, 0x1C093);
    }
    load(8, eip);
    load(4, esp);
    load(9, 0x0002);
    load(56, 0);
}

// T1 (P2, Findings 1 & 3): NMI through task gate + IRET (x3) & CALL TSS + IRET
static void test_task_iret_and_nmi() {
    int f0 = total_fails;
    reset_dut();
    const uint32_t GDT = 0x1000, IDT = 0x2000, TSS0 = 0x3000, TSS1 = 0x3100;
    const uint32_t CODE0 = 0x4000, CODE1 = 0x4100, CNT = 0x5000;
    setup_pm32(GDT, IDT, 0xFF, TSS0, TSS1, CODE0);

    // IDT[2] = task gate to TSS1 (0x20), P=1 DPL=0 type=5 -> 0x85.
    wgate(IDT + 2 * 8, 0x20, 0, 0x85);

    // Populate TSS1 (386): EIP=CODE1, EFLAGS=2, ESP=0x9000, ES/CS/SS/DS/FS/GS.
    w32(TSS1 + 0x20, CODE1);
    w32(TSS1 + 0x24, 0x0002);
    w32(TSS1 + 0x38, 0x9000);
    w16(TSS1 + 0x48, 0x10); w16(TSS1 + 0x4C, 0x08); w16(TSS1 + 0x50, 0x10);
    w16(TSS1 + 0x54, 0x10); w16(TSS1 + 0x58, 0x10); w16(TSS1 + 0x5C, 0x10);

    // Task 0 code: NOP; NOP; JMP -2 (infinite loop at CODE0)
    w8(CODE0 + 0, 0x90); w8(CODE0 + 1, 0x90);
    w8(CODE0 + 2, 0xEB); w8(CODE0 + 3, 0xFC);

    // Task 1 (NMI handler) code:
    //   INC DWORD [CNT]      : FF 05 <CNT>
    //   IRET                 : CF
    //   JMP CODE1            : EB F7  (so next NMI restarts at INC!)
    w8(CODE1 + 0, 0xFF); w8(CODE1 + 1, 0x05); w32(CODE1 + 2, CNT);
    w8(CODE1 + 6, 0xCF);
    w8(CODE1 + 7, 0xEB); w8(CODE1 + 8, 0xF7);

    // Deliver 3 NMI pulses, waiting for each to run handler and IRET back to task 0.
    for (int pulse = 1; pulse <= 3; ++pulse) {
        dut->nmi_i = 1; tick(); tick(); dut->nmi_i = 0;
        bool returned = false;
        for (int c = 0; c < 40000; ++c) {
            tick();
            if (dut->boundary_o && f(44) == 0x18 && r32(CNT) == uint32_t(pulse)) {
                returned = true;
                break;
            }
        }
        chk("T1:NMI_returned", returned ? 1 : 0, 1);
        chk("T1:NMI_shutdown", dut->shutdown_o, 0);
        chk("T1:NMI_count", r32(CNT), uint32_t(pulse));
        chk("T1:TSS0_busy_after_iret", r8(GDT + 0x18 + 5) & 0x0F, 0x0B);
        chk("T1:TSS1_avail_after_iret", r8(GDT + 0x20 + 5) & 0x0F, 0x09);
        chk("T1:NT_clear_in_task0", (f(9) >> 14) & 1, 0);
    }

    // Now test CALL FAR 0x20:0 followed by IRET.
    // Reuse TSS1: CODE1 now records back-link and EFLAGS, then IRETs.
    reset_dut();
    setup_pm32(GDT, IDT, 0xFF, TSS0, TSS1, CODE0);
    w32(TSS1 + 0x20, CODE1); w32(TSS1 + 0x24, 0x0002); w32(TSS1 + 0x38, 0x9000);
    w16(TSS1 + 0x48, 0x10); w16(TSS1 + 0x4C, 0x08); w16(TSS1 + 0x50, 0x10);
    w16(TSS1 + 0x54, 0x10); w16(TSS1 + 0x58, 0x10); w16(TSS1 + 0x5C, 0x10);

    // Task 0: CALL FAR 0x0020:0x00000000 (9A 00 00 00 00 20 00), MOV EAX, 0x12345678, HLT
    w8(CODE0 + 0, 0x9A); w32(CODE0 + 1, 0); w16(CODE0 + 5, 0x0020);
    w8(CODE0 + 7, 0xB8); w32(CODE0 + 8, 0x12345678);
    w8(CODE0 + 12, 0xF4);

    // Task 1: PUSHFD (9C); POP DWORD [CNT] (8F 05 <CNT>); IRET (CF)
    w8(CODE1 + 0, 0x9C);
    w8(CODE1 + 1, 0x8F); w8(CODE1 + 2, 0x05); w32(CODE1 + 3, CNT);
    w8(CODE1 + 7, 0xCF);

    bool halted = false;
    for (int c = 0; c < 40000; ++c) {
        tick();
        if (dut->halted_o) { halted = true; break; }
    }
    chk("T1:CALL_TSS_halted", halted ? 1 : 0, 1);
    chk("T1:CALL_TSS_eax", f(0), 0x12345678);
    chk("T1:CALL_TSS_backlink", r16(TSS1 + 0), 0x0018);
    chk("T1:CALL_TSS_callee_NT", (r32(CNT) >> 14) & 1, 1);
    chk("T1:CALL_TSS0_busy", r8(GDT + 0x18 + 5) & 0x0F, 0x0B);
    chk("T1:CALL_TSS1_avail", r8(GDT + 0x20 + 5) & 0x0F, 0x09);
    printf("T1 (task IRET & NMI unmask): %d failures\n", total_fails - f0);
}

// T2 (P7a, Finding 2): 386DX BS16# upper-half write duplication & read lanes
static void test_bs16_lanes() {
    int f0 = total_fails;
    reset_dut();
    setup_real_mode(0x0100, 0x0000);
    // 0x2000..0x2010 is a 16-bit device behind BS16#.
    bus.bs16_lo = 0x2000;
    bus.bs16_hi = 0x2010;
    w16(0x2002, 0xBEEF);       // word at A1=1
    w32(0x2004, 0x12345678);   // dword at aligned address

    // Code at 0x1000:
    //   MOV WORD [0x200A], 0x1234    (C7 06 0A 20 34 12)  -> write at A1=1
    //   MOV BX, [0x2002]             (8B 1E 02 20)        -> word read at A1=1 (0xBEEF)
    //   MOV EAX, [0x2004]            (66 A1 04 20)        -> dword read (0x12345678)
    //   MOV CL, [0x2006]             (8A 0E 06 20)        -> byte read at A1:0=2 (0x34)
    //   MOV CH, [0x2007]             (8A 2E 07 20)        -> byte read at A1:0=3 (0x12)
    //   HLT                          (F4)
    uint32_t p = 0x1000;
    w8(p++, 0xC7); w8(p++, 0x06); w16(p, 0x200A); p += 2; w16(p, 0x1234); p += 2;
    w8(p++, 0x8B); w8(p++, 0x1E); w16(p, 0x2002); p += 2;
    w8(p++, 0x66); w8(p++, 0xA1); w16(p, 0x2004); p += 2;
    w8(p++, 0x8A); w8(p++, 0x0E); w16(p, 0x2006); p += 2;
    w8(p++, 0x8A); w8(p++, 0x2E); w16(p, 0x2007); p += 2;
    w8(p++, 0xF4);

    for (int c = 0; c < 20000 && !dut->halted_o; ++c) tick();
    chk("T2:BS16_halted", dut->halted_o, 1);
    chk("T2:BS16_dup_writes", bus.dup_writes > 0 ? 1 : 0, 1);
    chk("T2:BS16_dup_errors", bus.dup_errors, 0);
    chk("T2:BS16_dup_do", bus.last_dup_do, 0x12341234u);
    chk("T2:BS16_wr_mem", r16(0x200A), 0x1234u);
    chk("T2:BS16_word_rd_A1", f(3) & 0xFFFFu, 0xBEEFu);
    chk("T2:BS16_dword_rd", f(0), 0x12345678u);
    chk("T2:BS16_byte_rd_2_3", f(1) & 0xFFFFu, 0x1234u);
    printf("T2 (DX BS16# read/write lanes): %d failures\n", total_fails - f0);
}

// T3 (P1, Finding 4): TF=1 single-step over REP MOVSB with CX=4
static void test_tf_rep_movsb() {
    int f0 = total_fails;
    reset_dut();
    setup_real_mode(0x0100, 0x0000);
    // IVT[1] (#DB) -> 0000:0500
    w16(4, 0x0500); w16(6, 0x0000);

    // #DB handler at 0x0500:
    //   Logs (saved_IP, CX, saved_FLAGS) into [0x6000 + 8*idx], increments idx at [0x5FF0].
    //   PUSH BP; MOV BP, SP; PUSH AX; PUSH BX
    //   MOV BX, [0x5FF0]
    //   MOV AX, [BP+2]       ; saved IP
    //   MOV [BX+0x6000], AX
    //   MOV [BX+0x6002], CX
    //   MOV AX, [BP+6]       ; saved FLAGS
    //   MOV [BX+0x6004], AX
    //   ADD WORD [0x5FF0], 8
    //   POP BX; POP AX; POP BP; IRET
    uint32_t h = 0x0500;
    const uint8_t handler[] = {
        0x55, 0x89, 0xE5, 0x50, 0x53,
        0x8B, 0x1E, 0xF0, 0x5F,
        0x8B, 0x46, 0x02,
        0x89, 0x87, 0x00, 0x60,
        0x89, 0x8F, 0x02, 0x60,
        0x8B, 0x46, 0x06,
        0x89, 0x87, 0x04, 0x60,
        0x83, 0x06, 0xF0, 0x5F, 0x08,
        0x5B, 0x58, 0x5D, 0xCF
    };
    for (uint8_t b : handler) w8(h++, b);

    // Source bytes at 0x3000..0x3003
    w8(0x3000, 0xA1); w8(0x3001, 0xB2); w8(0x3002, 0xC3); w8(0x3003, 0xD4);
    load(6, 0x3000);   // ESI
    load(7, 0x3100);   // EDI
    load(1, 4);        // ECX = 4
    load(9, 0x0102);   // TF = 1

    // Code at 0x1000 (CS=0x100, IP=0): NOP (90) so S_BOUND latches TF=1
    // into db_bs before REP MOVSB (IP=1), then REP MOVSB (F3 A4); HLT (F4).
    w8(0x1000, 0x90); w8(0x1001, 0xF3); w8(0x1002, 0xA4); w8(0x1003, 0xF4);

    for (int c = 0; c < 40000 && !dut->halted_o; ++c) tick();
    chk("T3:TF_REP_halted", dut->halted_o, 1);
    chk("T3:TF_REP_trap_count", r16(0x5FF0) / 8, 4);
    // Traps 0..2: CX = 3, 2, 1 with IP = 1 (at REP); Trap 3: CX = 0 with IP = 3 (after REP)
    for (int i = 0; i < 4; ++i) {
        uint16_t ip = r16(0x6000 + 8 * i);
        uint16_t cx = r16(0x6002 + 8 * i);
        chk("T3:TF_REP_ip", ip, i < 3 ? 1u : 3u);
        chk("T3:TF_REP_cx", cx, uint32_t(3 - i));
    }
    chk("T3:TF_REP_data", r32(0x3100), 0xD4C3B2A1u);
    printf("T3 (TF single-step over REP MOVSB): %d failures\n", total_fails - f0);
}
#endif

// T4 (P7b, Finding 5): LOCK# across XCHG mem and LOCK INC mem + HOLD refusal
static void test_lock_and_hold() {
    int f0 = total_fails;
    for (int mode = 0; mode < 2; ++mode) {
        reset_dut();
        setup_real_mode(0x0100, 0x0000);
        w16(0x2000, 0x0041);
        load(0, 0x1234);   // AX
        bus.assert_hold_on_lock = true;

        // Code at 0x1000:
        //   mode 0: XCHG [0x2000], AX (87 06 00 20); HLT (F4)
        //   mode 1: LOCK INC WORD [0x2000] (F0 FF 06 00 20); HLT (F4)
        uint32_t p = 0x1000;
        if (mode == 0) {
            w8(p++, 0x87); w8(p++, 0x06); w16(p, 0x2000); p += 2;
        } else {
            w8(p++, 0xF0); w8(p++, 0xFF); w8(p++, 0x06); w16(p, 0x2000); p += 2;
        }
        w8(p++, 0xF4);

        for (int c = 0; c < 20000 && !dut->halted_o; ++c) tick();
        chk(mode == 0 ? "T4:XCHG_halted" : "T4:LOCK_INC_halted", dut->halted_o, 1);
        chk(mode == 0 ? "T4:XCHG_lock_rd" : "T4:LOCK_INC_lock_rd", bus.saw_lock_rd ? 1 : 0, 1);
        chk(mode == 0 ? "T4:XCHG_lock_wr" : "T4:LOCK_INC_lock_wr", bus.saw_lock_wr ? 1 : 0, 1);
        chk(mode == 0 ? "T4:XCHG_lock_cont" : "T4:LOCK_INC_lock_cont", bus.lock_dropped_between ? 1 : 0, 0);
        chk(mode == 0 ? "T4:XCHG_no_hlda_in_lock" : "T4:LOCK_INC_no_hlda_in_lock", bus.hlda_during_lock ? 1 : 0, 0);
        chk(mode == 0 ? "T4:XCHG_hlda_after_lock" : "T4:LOCK_INC_hlda_after_lock", bus.hlda_after_lock ? 1 : 0, 1);
        if (mode == 0) {
            chk("T4:XCHG_mem", r16(0x2000), 0x1234u);
            chk("T4:XCHG_ax", f(0) & 0xFFFFu, 0x0041u);
        } else {
            chk("T4:LOCK_INC_mem", r16(0x2000), 0x0042u);
        }
    }
    printf("T4 (LOCK# across RMW & HOLD refusal): %d failures\n", total_fails - f0);
}

#ifndef BUS_SX
// T5 (P5, Finding 7): Shutdown bus cycle (BE0# low) and NMI wake-up
static void test_shutdown_and_nmi_wakeup() {
    int f0 = total_fails;
    reset_dut();
    const uint32_t GDT = 0x1000, IDT = 0x2000, TSS0 = 0x3000, TSS1 = 0x3100;
    const uint32_t CODE = 0x4000, NMI_H = 0x4200, MARK = 0x5000;
    // IDT limit = 0x17: vectors 0..2 valid; vectors 3, 8, 13 out of bounds!
    setup_pm32(GDT, IDT, 0x17, TSS0, TSS1, CODE);
    // Install valid 32-bit interrupt gate for vector 2 (NMI) -> 0x08:NMI_H
    wgate(IDT + 2 * 8, 0x08, NMI_H, 0x8E);

    // Code at CODE: INT3 (CC) -> #GP -> #DF -> SHUTDOWN
    w8(CODE, 0xCC);
    // NMI handler at NMI_H: MOV DWORD [MARK], 0xCAFEBABE; HLT
    w8(NMI_H + 0, 0xC7); w8(NMI_H + 1, 0x05); w32(NMI_H + 2, MARK); w32(NMI_H + 6, 0xCAFEBABEu);
    w8(NMI_H + 10, 0xF4);

    bool sd = false;
    for (int c = 0; c < 20000; ++c) {
        tick();
        if (dut->shutdown_o) { sd = true; break; }
    }
    chk("T5:entered_shutdown", sd ? 1 : 0, 1);
    chk("T5:shutdown_special_cnt", bus.special_count, 1);
    chk("T5:shutdown_special_addr", bus.last_special_addr, 0);
    chk("T5:shutdown_special_be0", bus.last_special_be, 0x1u);

    // Pulse NMI: core must leave shutdown and run vector 2 handler!
    dut->nmi_i = 1; tick(); tick(); dut->nmi_i = 0;
    bool woke = false;
    for (int c = 0; c < 20000; ++c) {
        tick();
        if (dut->halted_o) { woke = true; break; }
    }
    chk("T5:NMI_woke_shutdown", woke ? 1 : 0, 1);
    chk("T5:shutdown_cleared", dut->shutdown_o, 0);
    chk("T5:NMI_handler_ran", r32(MARK), 0xCAFEBABEu);
    printf("T5 (shutdown bus cycle & NMI wake-up): %d failures\n", total_fails - f0);
}

// T6 (P3, Finding 8): WAIT and ESC with BUSY# low interrupted by INTR
static void test_busy_wait_interruptible() {
    int f0 = total_fails;
    for (int mode = 0; mode < 2; ++mode) {
        reset_dut(1);   // cp_present_i = 1
        setup_real_mode(0x0100, 0x0000);
        // IVT[0x20] -> 0000:0600
        w16(0x20 * 4, 0x0600); w16(0x20 * 4 + 2, 0x0000);
        bus.inta_vec = 0x20;

        // ISR at 0x0600: record return IP into [0x5000], increment [0x5004], IRET
        //   PUSH BP; MOV BP, SP; PUSH AX; MOV AX, [BP+2]; MOV [0x5000], AX;
        //   INC WORD [0x5004]; POP AX; POP BP; IRET
        uint32_t h = 0x0600;
        const uint8_t isr[] = {
            0x55, 0x89, 0xE5, 0x50,
            0x8B, 0x46, 0x02,
            0xA3, 0x00, 0x50,
            0xFF, 0x06, 0x04, 0x50,
            0x58, 0x5D, 0xCF
        };
        for (uint8_t b : isr) w8(h++, b);

        // Code at 0x1000:
        //   mode 0: WAIT (9B); MOV AX, 0x7777 (B8 77 77); HLT (F4)
        //   mode 1: FNOP (D9 D0); MOV AX, 0x7777 (B8 77 77); HLT (F4)
        uint32_t p = 0x1000;
        if (mode == 0) { w8(p++, 0x9B); }
        else           { w8(p++, 0xD9); w8(p++, 0xD0); }
        w8(p++, 0xB8); w16(p, 0x7777); p += 2;
        w8(p++, 0xF4);

        load(9, 0x0202);   // IF = 1
        dut->busy_n = 0;   // BUSY# asserted low

        // Let core reach WAIT/ESC and spin on BUSY#
        for (int c = 0; c < 40; ++c) tick();
        // Raise INTR while BUSY# is still low!
        dut->intr_i = 1;
        bool got_inta = false;
        for (int c = 0; c < 500; ++c) {
            tick();
            if (bus.inta_count >= 2) {
                got_inta = true;
                dut->intr_i = 0;
                break;
            }
        }
        chk(mode == 0 ? "T6:WAIT_inta_while_busy" : "T6:ESC_inta_while_busy", got_inta ? 1 : 0, 1);

        // Wait for ISR to run (marking [0x5004] == 1), then release BUSY# (simulating IRQ13 handler).
        for (int c = 0; c < 2000 && r16(0x5004) == 0; ++c) tick();
        chk(mode == 0 ? "T6:WAIT_isr_ran" : "T6:ESC_isr_ran", r16(0x5004), 1);
        chk(mode == 0 ? "T6:WAIT_ret_ip" : "T6:ESC_ret_ip", r16(0x5000), 0);

        dut->busy_n = 1;   // Release BUSY#
        for (int c = 0; c < 5000 && !dut->halted_o; ++c) tick();
        chk(mode == 0 ? "T6:WAIT_completed" : "T6:ESC_completed", dut->halted_o, 1);
        chk(mode == 0 ? "T6:WAIT_after_ax" : "T6:ESC_after_ax", f(0) & 0xFFFFu, 0x7777u);
    }
    printf("T6 (WAIT/ESC interruptible on BUSY#): %d failures\n", total_fails - f0);
}

// T7 (P4, Finding 9): MOV to/from TR6 and TR7
static void test_tr6_tr7() {
    int f0 = total_fails;
    reset_dut();
    setup_real_mode(0x0100, 0x0000);
    // IVT[6] (#UD) -> 0000:0700 (MOV WORD [0x5000], 6; HLT)
    w16(6 * 4, 0x0700); w16(6 * 4 + 2, 0x0000);
    w8(0x0700, 0xC7); w8(0x0701, 0x06); w16(0x0702, 0x5000); w16(0x0704, 6); w8(0x0706, 0xF4);

    load(0, 0xA5A51234u);   // EAX
    load(3, 0x5A5A9876u);   // EBX
    // Code at 0x1000:
    //   MOV TR6, EAX (0F 26 F0)
    //   MOV TR7, EBX (0F 26 FB)
    //   MOV ECX, TR6 (0F 24 F1)
    //   MOV EDX, TR7 (0F 24 FA)
    //   MOV EAX, TR0 (0F 24 C0)  -> must raise #UD!
    uint32_t p = 0x1000;
    const uint8_t code[] = {
        0x0F, 0x26, 0xF0,
        0x0F, 0x26, 0xFB,
        0x0F, 0x24, 0xF1,
        0x0F, 0x24, 0xFA,
        0x0F, 0x24, 0xC0
    };
    for (uint8_t b : code) w8(p++, b);

    for (int c = 0; c < 20000 && !dut->halted_o; ++c) tick();
    chk("T7:TR_halted_at_UD", dut->halted_o, 1);
    chk("T7:TR6_readback", f(1), 0xA5A51234u);
    chk("T7:TR7_readback", f(2), 0x5A5A9876u);
    chk("T7:TR0_raised_UD", r16(0x5000), 6);
    printf("T7 (MOV TR6/TR7): %d failures\n", total_fails - f0);
}

// T8 (P6, Finding 10): CR0.ET at reset, TSS in LDT -> #GP, 286 TSS EFLAGS[31:16] = 0
static void test_pm_and_reset_items() {
    int f0 = total_fails;
    // 10c (P6): CR0.ET at reset
    reset_dut(1);
    run_boundaries(1);
    chk("T8:CR0_ET_cp1", f(34), 0x00000010u);
    reset_dut(0);
    run_boundaries(1);
    chk("T8:CR0_ET_cp0", f(34), 0x00000000u);

    // 10a: TSS in LDT (TI=1) must raise #GP(selector)
    reset_dut();
    const uint32_t GDT = 0x1000, IDT = 0x2000, TSS0 = 0x3000, TSS1 = 0x3100, LDT = 0x3200;
    const uint32_t CODE = 0x4000, GP_H = 0x4200;
    setup_pm32(GDT, IDT, 0xFF, TSS0, TSS1, CODE);
    wdesc(GDT + 0x30, LDT, 0x1F, 0x0082);         // 0x30: LDT descriptor
    wdesc(LDT + 0x08, TSS1, 0x67, 0x0089);        // LDT sel 0x000C (idx 1, TI=1): available 386 TSS
    load(41, 0x30); load(42, LDT); load(43, 0x1F);
    wgate(IDT + 13 * 8, 0x08, GP_H, 0x8E);        // #GP handler

    // Code at CODE: JMP FAR 0x000C:0 (EA 00 00 00 00 0C 00)
    w8(CODE + 0, 0xEA); w32(CODE + 1, 0); w16(CODE + 5, 0x000C);
    // #GP handler: POP EAX (error code); HLT
    w8(GP_H + 0, 0x58); w8(GP_H + 1, 0xF4);

    for (int c = 0; c < 20000 && !dut->halted_o; ++c) tick();
    chk("T8:TSS_in_LDT_GP", dut->halted_o, 1);
    chk("T8:TSS_in_LDT_err", f(0), 0x000Cu);

    // 10b: 286 TSS must zero-extend EFLAGS[31:16] (must not leak VM/RF)
    reset_dut();
    const uint32_t TSS286 = 0x3300;
    setup_pm32(GDT, IDT, 0x1FF, TSS0, TSS1, CODE);
    wdesc(GDT + 0x28, TSS286, 0x2B, 0x0081);      // 0x28: available 286 TSS (type 1)
    // Populate 286 TSS: IP=0x4300, FLAGS=0x0002, SP=0x9000, ES/CS/SS/DS
    w16(TSS286 + 0x0E, 0x4300);
    w16(TSS286 + 0x10, 0x0002);
    w16(TSS286 + 0x1A, 0x9000);
    w16(TSS286 + 0x22, 0x10); w16(TSS286 + 0x24, 0x08);
    w16(TSS286 + 0x26, 0x10); w16(TSS286 + 0x28, 0x10);
    // Set outgoing EFLAGS[31:16] nonzero (RF=1, bit 16 = 0x00010000; note S_BOUND clears RF
    // on instruction start, so use VM=1 via V86 task gate! Even simpler: put VM=1 in
    // outgoing EFLAGS via task gate on INT 0x30 from V86 mode!)
    wgate(IDT + 0x30 * 8, 0x28, 0, 0xE5);         // DPL=3 task gate to 286 TSS (0x28)
    // Outgoing task in V86 mode (VM=1, IOPL=3, CPL=3, CS=0x0400, IP=0 -> 0x4000)
    load(9, 0x00023002u);   // VM=1, IOPL=3
    load(11, 0x0400); load(17, 0x4000); load(23, 0xFFFF); load(29, 0x100F3);
    load(12, 0x0000); load(18, 0x0000); load(24, 0xFFFF); load(30, 0x100F3);
    load(8, 0); load(56, 3);
    // V86 code at 0x4000: INT 0x30 (CD 30)
    w8(0x4000, 0xCD); w8(0x4001, 0x30);
    // 286 TSS target at 0x4300: HLT (F4)
    w8(0x4300, 0xF4);

    for (int c = 0; c < 20000 && !dut->halted_o; ++c) tick();
    chk("T8:286TSS_halted", dut->halted_o, 1);
    chk("T8:286TSS_eflags_hi_zero", f(9) >> 16, 0);
    chk("T8:286TSS_tr", f(44), 0x28);
    printf("T8 (CR0.ET, TSS-in-LDT, 286 TSS EFLAGS): %d failures\n", total_fails - f0);
}
#endif

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    dut = new Dut;
#ifdef BUS_SX
    test_lock_and_hold();
    printf("REVIEW_SX: %d checks, %d failures\n", total_checks, total_fails);
#else
    test_task_iret_and_nmi();
    test_bs16_lanes();
    test_tf_rep_movsb();
    test_lock_and_hold();
    test_shutdown_and_nmi_wakeup();
    test_busy_wait_interruptible();
    test_tr6_tr7();
    test_pm_and_reset_items();
    printf("REVIEW_DX: %d checks, %d failures\n", total_checks, total_fails);
#endif
    delete dut;
    return total_fails ? 1 : 0;
}
