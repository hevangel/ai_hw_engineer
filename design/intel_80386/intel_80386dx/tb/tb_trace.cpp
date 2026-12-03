// Lockstep trace bench for intel_80386_core.
//
// Replays an instruction trace captured from Bochs (cpu-level 3, built with
// the rtltrace instrumentation in ../sw/bochs) while the RTL runs real
// software: the BIOS, DOS, memory managers and DOS extenders. The trace
// supplies, per instruction ("step"):
//   - the architectural state before the instruction (the expected state
//     after the previous step);
//   - memory bytes the CPU fetched or read whose values the bench does not
//     already hold (DMA, ROM shadowing, device memory), applied before the
//     step;
//   - every CPU memory write, I/O read and write, and external interrupt.
// The RTL executes from the bench's memory image. At each instruction
// boundary the bench compares the full state (including descriptor caches,
// GDTR/IDTR/LDTR/TR and control registers), the bytes the RTL wrote, and
// its I/O cycles. On a mismatch it reports and reloads the trace state, so
// one run collects every class of discrepancy.
//
// Usage: tb_trace <trace|-> [options]
//   --max-report N     detailed reports (default 40)
//   --max-steps N      stop after N steps
//   --quiet            summary only
//   --stop-on-fail     exit at the first mismatch
// A trace path ending in .zst is read through "zstd -dc".
// The DUT is tb/i386_sys.sv: the 386 model with an 80387 attached.
#include "Vi386_sys.h"
#include "Vi386_sys___024root.h"
#if VM_COVERAGE
#include "verilated_cov.h"
#endif
typedef Vi386_sys Dut;
#define CORE(x) rootp->i386_sys__DOT__u_top__DOT__##x
#if defined(BUS_SX)
// The 80387SX profile wraps the shared 387 interface (u_cpi).
#define FPUF(x) i386_sys__DOT__u_npx__DOT__u_cpi__DOT__u_fpu__DOT__##x
#else
#define FPUF(x) i386_sys__DOT__u_npx__DOT__u_fpu__DOT__##x
#endif
#define FPU(x) rootp->FPUF(x)
#if defined(BUS_DX) || defined(BUS_SX)
#define CPU(x) rootp->i386_sys__DOT__u_top__DOT__u_core__DOT__##x
#if defined(BUS_DX)
#define ADDR_PINS (uint32_t(dut.a_o) << 2)
#define BE_PINS ((~dut.be_n) & 0xF)
#define BS_PIN (!dut.bs16_n)
#else
#define ADDR_PINS (uint32_t(dut.a_o) << 1)
#define BE_PINS (((!dut.ble_n) ? 1 : 0) | ((!dut.bhe_n) ? 2 : 0))
#define BS_PIN 0
#endif
#else
#define CPU(x) rootp->i386_sys__DOT__u_top__DOT__##x
#endif
// Coprocessor I/O space (A31; A23 on the 386 SX pins).
static inline bool npx_port(uint32_t a) { return (a & 0x80000000u) != 0; }
#include "verilated.h"
#include <cinttypes>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <string>
#include <vector>

static const int NF = 56;
static const char *kField[64] = {
    "eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi", "eip", "eflags",
    "es", "cs", "ss", "ds", "fs", "gs",
    "es.base", "cs.base", "ss.base", "ds.base", "fs.base", "gs.base",
    "es.limit", "cs.limit", "ss.limit", "ds.limit", "fs.limit", "gs.limit",
    "es.attr", "cs.attr", "ss.attr", "ds.attr", "fs.attr", "gs.attr",
    "cr0", "cr2", "cr3", "gdtr.base", "gdtr.limit", "idtr.base", "idtr.limit",
    "ldtr", "ldtr.base", "ldtr.limit", "tr", "tr.base", "tr.limit", "tr.attr",
    "dr6", "dr7", "dr0", "dr1", "dr2", "dr3", "icount", "inhibit"};

static const uint32_t MEMSZ = 64u << 20;

struct MemRec { uint32_t addr; std::vector<uint8_t> d; };
struct IoRec { uint16_t port; uint8_t len; uint32_t val; };
struct Fpu {
    uint16_t cw = 0x37F, sw = 0, tw = 0xFFFF, fop = 0;
    uint32_t fip = 0, fdp = 0;
    uint16_t fcs = 0, fds = 0;
    uint64_t frac[8] = {0};
    uint16_t exp[8] = {0};
};
struct Step {
    std::vector<MemRec> sync, writes;
    std::vector<uint32_t> zero_pages;
    std::vector<IoRec> ins, outs;
    int hwint = -1;
    std::vector<int> exc;
    int a20 = -1;
    bool reset = false;
};

class Trace {
public:
    FILE *f = nullptr;
    bool piped = false;
    uint32_t state[64] = {0};
    Fpu fpu;
    bool fpu_seen = false;
    bool eof = false;
    explicit Trace(const char *path) {
        std::string p(path);
        if (p == "-") f = stdin;
        else if (p.size() > 4 && p.substr(p.size() - 4) == ".zst") {
            f = popen(("zstd -dc " + p).c_str(), "r"); piped = true;
        } else f = fopen(path, "rb");
        if (!f) { perror(path); exit(2); }
        setvbuf(f, nullptr, _IOFBF, 1 << 20);
        int c = getc(f);
        if (c == 'F') { read_fpu(); c = getc(f); }
        if (c != 'S') { fprintf(stderr, "trace does not start with a state record\n"); exit(2); }
        read_state();
    }
    ~Trace() { if (f && f != stdin) { if (piped) pclose(f); else fclose(f); } }
    // Reads the records of one step; stops after the next state record
    // (which then holds the state after the step). Returns false at end.
    bool next(Step &s) {
        s = Step();
        for (;;) {
            int c = getc(f);
            if (c == EOF || c == 'E') { eof = true; return false; }
            switch (c) {
            case 'S': read_state(); return true;
            case 'M': s.sync.push_back(mem()); break;
            case 'W': s.writes.push_back(mem()); break;
            case 'R': u32(); u8(); break;
            case 'P': s.zero_pages.push_back(u32()); break;
            case 'I': { IoRec r; r.port = u16(); r.len = u8(); r.val = u32(); s.ins.push_back(r); break; }
            case 'O': { IoRec r; r.port = u16(); r.len = u8(); r.val = u32(); s.outs.push_back(r); break; }
            case 'H': s.hwint = u8(); break;
            case 'X': s.exc.push_back(u8()); u16(); break;
            case 'N': u8(); break;
            case 'A': s.a20 = u8(); break;
            case 'F': read_fpu(); break;
            case 'Z': s.reset = true; break;
            default: fprintf(stderr, "bad trace record 0x%02x\n", c); exit(2);
            }
        }
    }
    // Initial records before the first instruction runs (memory image).
private:
    uint8_t u8() { int c = getc(f); if (c == EOF) { eof = true; return 0; } return uint8_t(c); }
    uint16_t u16() { uint16_t v; if (fread(&v, 2, 1, f) != 1) eof = true; return v; }
    uint32_t u32() { uint32_t v; if (fread(&v, 4, 1, f) != 1) eof = true; return v; }
    uint64_t u64() { uint64_t v; if (fread(&v, 8, 1, f) != 1) eof = true; return v; }
    MemRec mem() {
        MemRec m; m.addr = u32(); unsigned n = u8(); m.d.resize(n);
        if (n && fread(m.d.data(), 1, n, f) != n) eof = true;
        return m;
    }
    void read_fpu() {
        fpu.cw = u16(); fpu.sw = u16(); fpu.tw = u16(); fpu.fop = u16();
        fpu.fip = u32(); fpu.fdp = u32(); fpu.fcs = u16(); fpu.fds = u16();
        for (int r = 0; r < 8; ++r) { fpu.frac[r] = u64(); fpu.exp[r] = u16(); }
        fpu_seen = true;
    }
    void read_state() {
        uint64_t mask = u64();
        for (int i = 0; i < NF; ++i) if (mask & (uint64_t(1) << i)) state[i] = u32();
    }
};

// Undefined EFLAGS bits of an instruction (Intel 230985-001, appendix C and
// the instruction pages). Returns the mask of flags whose value the
// architecture leaves undefined.
static uint32_t undefined_flags(const uint8_t *b, unsigned n) {
    const uint32_t CF = 1, PF = 4, AF = 0x10, ZF = 0x40, SF = 0x80, OF = 0x800;
    unsigned i = 0;
    while (i < n && (b[i] == 0x26 || b[i] == 0x2E || b[i] == 0x36 || b[i] == 0x3E || b[i] == 0x64 ||
                     b[i] == 0x65 || b[i] == 0x66 || b[i] == 0x67 || b[i] == 0xF0 || b[i] == 0xF2 ||
                     b[i] == 0xF3)) ++i;
    if (i >= n) return 0;
    uint8_t op = b[i];
    uint8_t reg = (i + 1 < n) ? (b[i + 1] >> 3) & 7 : 0;
    if (op == 0x0F) {
        uint8_t op2 = (i + 1 < n) ? b[i + 1] : 0;
        uint8_t r2 = (i + 2 < n) ? (b[i + 2] >> 3) & 7 : 0;
        (void)r2;
        if (op2 == 0xAF) return SF | ZF | AF | PF;
        if (op2 == 0xA3 || op2 == 0xAB || op2 == 0xB3 || op2 == 0xBB || op2 == 0xBA) return OF | SF | AF | PF;
        if (op2 == 0xBC || op2 == 0xBD) return CF | OF | SF | AF | PF;
        if (op2 == 0xA4 || op2 == 0xA5 || op2 == 0xAC || op2 == 0xAD) return OF | AF;
        return 0;
    }
    if ((op <= 0x3F && ((op >> 3) & 7) == 1 && (op & 7) <= 5) ||       // OR
        (op <= 0x3F && ((op >> 3) & 7) == 4 && (op & 7) <= 5) ||        // AND
        (op <= 0x3F && ((op >> 3) & 7) == 6 && (op & 7) <= 5) ||        // XOR
        op == 0x84 || op == 0x85 || op == 0xA8 || op == 0xA9) return AF;
    if (op >= 0x80 && op <= 0x83 && (reg == 1 || reg == 4 || reg == 6)) return AF;
    if ((op == 0xF6 || op == 0xF7) && reg <= 1) return AF;
    if ((op == 0xF6 || op == 0xF7) && (reg == 4 || reg == 5)) return SF | ZF | AF | PF;
    if ((op == 0xF6 || op == 0xF7) && reg >= 6) return CF | PF | AF | ZF | SF | OF;
    if (op == 0x69 || op == 0x6B) return SF | ZF | AF | PF;
    if (op == 0xC0 || op == 0xC1 || op == 0xD2 || op == 0xD3) return OF | AF;
    if (op == 0xD0 || op == 0xD1) return AF;
    if (op == 0x37 || op == 0x3F) return OF | SF | ZF | PF;
    if (op == 0x27 || op == 0x2F) return OF;
    if (op == 0xD4 || op == 0xD5) return OF | AF | CF;
    return 0;
}

// x87 transcendentals (D9 F0 F1 F2 F3 F9 FB FE FF): no bit-exact oracle.
static bool is_trans(const uint8_t *b, unsigned n) {
    unsigned i = 0;
    while (i < n && (b[i] == 0x26 || b[i] == 0x2E || b[i] == 0x36 || b[i] == 0x3E || b[i] == 0x64 ||
                     b[i] == 0x65 || b[i] == 0x66 || b[i] == 0x67 || b[i] == 0x9B)) ++i;
    if (i + 1 >= n || b[i] != 0xD9) return false;
    uint8_t m = b[i + 1];
    return m == 0xF0 || m == 0xF1 || m == 0xF2 || m == 0xF3 || m == 0xF9 || m == 0xFB || m == 0xFE || m == 0xFF;
}

static bool is_fpu(const uint8_t *b, unsigned n) {
    unsigned i = 0;
    while (i < n && (b[i] == 0x26 || b[i] == 0x2E || b[i] == 0x36 || b[i] == 0x3E || b[i] == 0x64 ||
                     b[i] == 0x65 || b[i] == 0x66 || b[i] == 0x67 || b[i] == 0xF0 || b[i] == 0xF2 ||
                     b[i] == 0xF3)) ++i;
    return i < n && ((b[i] >= 0xD8 && b[i] <= 0xDF) || b[i] == 0x9B);
}

class Bench {
public:
    Dut dut;
    std::vector<uint8_t> mem = std::vector<uint8_t>(MEMSZ, 0);
    bool a20 = true;
    uint64_t cycles = 0;
    // Per-step bus bookkeeping.
    std::map<uint32_t, uint8_t> rtl_writes;      // final value per byte
    std::vector<std::pair<uint32_t, uint8_t>> undo;
    std::vector<IoRec> rtl_outs;
    std::vector<IoRec> rtl_ins;
    const std::vector<IoRec> *exp_ins = nullptr;
    size_t in_pos = 0;
    bool in_mismatch = false;
    uint32_t inta_vector = 0;
    bool inta_seen = false;

    // Board address map: A20 gate, and the BIOS ROM aliased at the top of
    // the 4 GB space (the reset vector at FFFFFFF0h).
    uint32_t phys(uint32_t a) const {
#if defined(BUS_SX)
        // 24-bit address bus: the BIOS ROM is aliased at FF0000h-FFFFFFh.
        a &= 0xFFFFFFu;
        if (a >= 0xFF0000u) return a & 0xFFFFFu;
#endif
        if (a >= 0xFFF00000u) return a & 0xFFFFFu;
        return a20 ? a : (a & ~0x100000u);
    }
    uint8_t rd(uint32_t a) const { a = phys(a); return a < MEMSZ ? mem[a] : 0xFF; }

    bool pend_flush = false;   // external memory update: flush the prefetch queue
    // 80387 port strobes (applied in the next clock).
    bool npx_wr = false, npx_rd = false, npx_cmd = false;
    uint32_t npx_wd = 0;
    void npx_apply() {
        dut.npx_wr_i = npx_wr; dut.npx_rd_i = npx_rd; dut.npx_cmd_i = npx_cmd; dut.npx_wdata_i = npx_wd;
        npx_wr = npx_rd = false;
    }
    // The 80387 runs concurrently: its state is compared once BUSY# is
    // inactive (fpu_pend), with the expected state of the latest boundary.
    bool fpu_pend = false, fpu_pend_trans = false, fpu_pend_load = false, fpu_pend_real = false;
    Fpu fpu_exp;
    std::vector<std::string> fpu_late;
    uint64_t fpu_late_u = 0;
    void fpu_check_late() {
        if (fpu_pend && !dut.fpu_busy_o) {
            fpu_pend = false;
            size_t n0 = fpu_late.size();
            uint64_t u0 = fpu_late_u;
            fpu_diff(fpu_exp, fpu_late, fpu_pend_trans, &fpu_late_u);
            // Resynchronise now, while the 80387 is idle.
            if (fpu_late.size() > n0 || fpu_late_u != u0 || fpu_pend_load) load_fpu(fpu_exp, fpu_pend_real);
            fpu_pend_load = false;
            if (getenv("NPXDBG")) printf("DBG late check cyc %llu sw %04x exp %04x\n", (unsigned long long)cycles, dut.fpu_sw_o, fpu_exp.sw);
        }
    }
    bool npx_txn = false, npx_we = false;
    uint32_t t_addr = 0, t_size = 0; bool t_rd = false;
    uint64_t read_errors = 0;
    uint64_t pin_dbg = getenv("PINDBG") ? strtoull(getenv("PINDBG"), 0, 0) : 0;
    uint32_t pin_mem = getenv("PINMEM") ? strtoul(getenv("PINMEM"), 0, 0) : 0;
    uint32_t npx_wbuf = 0, npx_wbase = 0;
#if defined(BUS_DX) || defined(BUS_SX)
    // ---- pin-level bench (386 DX / 386 SX bus unit in the loop) ----
    // Memory and I/O respond at the pins with 0-2 wait states from an LFSR;
    // on the DX, BS16# is asserted for I/O and for the A0000h-FFFFFh ISA
    // window, and a BS16 write commits only the low half (a 16-bit device).
    // I/O data and the INTA vector come from the trace per core transaction.
    uint32_t lfsr = 0xACE1u;
    bool cyc_on = false, cyc_t2 = false, cyc_bs16 = false;
    uint32_t cyc_addr = 0, cyc_be = 0, cyc_wait = 0;
    bool cyc_io = false, cyc_wr = false, cyc_inta = false, cyc_special = false;
    bool txn_on = false;
    uint32_t io_img = 0, io_base = 0;
    uint64_t bus_cycles = 0, bs16_cycles = 0, piped_cycles = 0, xpiped_cycles = 0, dup_writes = 0, dup_errors = 0;
    struct PinCyc { uint32_t addr = 0, be = 0, wait = 0; bool io = false, wr = false, inta = false, special = false, bs16 = false, npx = false; };
    uint64_t npx_cycles = 0;
    PinCyc cur, nxt;
    bool nxt_on = false;
    unsigned rnd() { lfsr = (lfsr >> 1) ^ (-(lfsr & 1u) & 0xB400u); return lfsr; }
    void tick() {
        dut.pf_flush_i = pend_flush; pend_flush = false;
        npx_apply();
        dut.clk = 0;
        dut.eval();
        // Core-level transaction bookkeeping (I/O values and OUT records).
        if (dut.CORE(req) && !txn_on) {
            txn_on = true;
            t_addr = dut.CORE(addr); t_size = dut.CORE(size);
            t_rd = !dut.CORE(we) && !dut.CORE(io) && !dut.CORE(inta) && !dut.CORE(special);
            if (dut.CORE(io) && npx_port(dut.CORE(addr))) {
                // Coprocessor cycle: the 80387 answers it, not the trace.
#if defined(BUS_SX)
                // The 80387SX decodes it on the bus and drives READYO#.
#elif defined(BUS_DX)
                uint32_t pa = dut.CORE(addr) & ~3u;
#else
                uint32_t pa = dut.CORE(addr) & 0xFFFFFCu;
#endif
#if !defined(BUS_SX)
                npx_txn = true; npx_we = dut.CORE(we); npx_cmd = !(dut.CORE(addr) & 4);
                npx_wbuf = 0; npx_wbase = pa;
                io_img = npx_cmd ? dut.npx_stat_o : dut.npx_rdata_o; io_base = pa;
#endif
            } else if (dut.CORE(inta)) inta_seen = true;
            else if (dut.CORE(io) && !dut.CORE(we)) {
                IoRec r{uint16_t(dut.CORE(addr)), uint8_t(dut.CORE(size)), 0xFFFFFFFFu};
                if (exp_ins && in_pos < exp_ins->size()) {
                    const IoRec &e = (*exp_ins)[in_pos];
                    if (e.port == r.port && e.len == r.len) r.val = e.val; else in_mismatch = true;
                } else in_mismatch = true;
                ++in_pos;
                io_img = r.val; io_base = r.port;
            } else if (dut.CORE(io) && dut.CORE(we) && !dut.CORE(special)) {
                uint32_t sz = dut.CORE(size);
                rtl_outs.push_back(IoRec{uint16_t(dut.CORE(addr)), uint8_t(sz),
                                         dut.CORE(wdata) & (sz == 4 ? 0xFFFFFFFFu : ((1u << (8 * sz)) - 1))});
            }
        }
        // Pin responder. ADS# while a cycle is still active is a pipelined
        // address (NA#): the cycle is queued and starts its T2 as soon as
        // the current one ends.
        bool ready = false;
        uint32_t din = 0;
        if (!dut.ads_n) {
            PinCyc c;
#if defined(BUS_DX)
            c.addr = uint32_t(dut.a_o) << 2; c.be = (~dut.be_n) & 0xF;
#else
            c.addr = uint32_t(dut.a_o) << 1; c.be = ((!dut.ble_n) ? 1 : 0) | ((!dut.bhe_n) ? 2 : 0);
#endif
            c.io = !dut.mio_o; c.wr = dut.wr_o;
            c.inta = !dut.mio_o && !dut.dc_o && !dut.wr_o;
            c.special = dut.mio_o && !dut.dc_o && dut.wr_o;
#if defined(BUS_SX)
            c.npx = c.io && (c.addr & 0x800000u);
            if (c.npx) {
                ++npx_cycles;
                static long dbgn = getenv("NPXSXDBG") ? atol(getenv("NPXSXDBG")) : 0;
                if (dbgn > 0) {
                    --dbgn;
                    auto *r = dut.rootp;
                    printf("NPXSX cyc %llu a%06x be%x wr%d piped%d dev on%d sel%d hi%d nxt%d rdyo%d\n", (unsigned long long)cycles,
                           c.addr, c.be, c.wr, cyc_on, r->i386_sys__DOT__u_npx__DOT__cur_on,
                           r->i386_sys__DOT__u_npx__DOT__cur_sel, r->i386_sys__DOT__u_npx__DOT__hi, r->i386_sys__DOT__u_npx__DOT__nxt_on,
                           dut.npx_readyo_n);
                }
            }
#endif
            c.wait = rnd() % 3;
#if defined(BUS_DX)
            c.bs16 = c.io || (c.addr >= 0xA0000u && c.addr < 0x100000u);
            if (c.bs16) ++bs16_cycles;
#endif
            ++bus_cycles;
            if (dut.rootp->i386_sys__DOT__u_top__DOT__nx_take) ++xpiped_cycles;
            if (cyc_on) { nxt = c; nxt_on = true; ++piped_cycles; }
            else { cur = c; cyc_on = true; cyc_t2 = false; }
        } else if (cyc_on && !cyc_t2) cyc_t2 = true;
        if (cyc_on && cyc_t2) {
#if defined(BUS_SX)
            if (cur.npx) ready = !dut.npx_readyo_n;   // 80387SX READYO#
            else
#endif
            if (cur.wait == 0) ready = true; else --cur.wait;
        }
        cyc_addr = cur.addr; cyc_be = cur.be; cyc_io = cur.io; cyc_wr = cur.wr;
        cyc_inta = cur.inta; cyc_special = cur.special; cyc_bs16 = cur.bs16;
#if defined(BUS_DX)
        const unsigned NL = 4;
#else
        const unsigned NL = 2;
#endif
        if (ready && !cyc_wr) {
#if defined(BUS_DX)
            if (cyc_bs16) {
                // 16-bit device (HRM 3.1.9): drives D15-D0 only; upper-half
                // cycles place D23-D16 on D7-D0 and D31-D24 on D15-D8. Drive
                // D31-D16 high so any upper-lane read bug is noticed.
                unsigned hi_only = !(cyc_be & 3);
                din = 0xFFFF0000u;
                for (unsigned k = 0; k < 4; ++k) {
                    if (!(cyc_be >> k & 1)) continue;
                    if (!hi_only && k >= 2) continue;
                    uint8_t v;
                    if (cyc_inta) v = k == 0 ? uint8_t(inta_vector) : 0;
                    else if (cyc_io) { int off = int(cyc_addr + k) - int(io_base); v = (off >= 0 && off < 4) ? uint8_t(io_img >> (8 * off)) : 0xFF; }
                    else v = rd(cyc_addr + k);
                    unsigned lane = hi_only ? (k - 2) : k;
                    din |= uint32_t(v) << (8 * lane);
                }
            } else
#endif
            for (unsigned k = 0; k < NL; ++k) {
                if (!(cyc_be >> k & 1)) continue;
                uint8_t v;
                if (cyc_inta) v = k == 0 ? uint8_t(inta_vector) : 0;
                else if (cyc_io) { int off = int(cyc_addr + k) - int(io_base); v = (off >= 0 && off < 4) ? uint8_t(io_img >> (8 * off)) : 0xFF; }
                else v = rd(cyc_addr + k);
                din |= uint32_t(v) << (8 * k);
            }
        }
        dut.ready_n = !ready;
        dut.d_i = din;
        // NA# at random while a cycle is in T2.
        dut.na_n = !(cyc_on && cyc_t2 && !ready && (rnd() & 1));
        dut.hold = 0;
#if defined(BUS_DX)
        dut.bs16_n = !(ready && cyc_bs16);
#endif
        dut.eval();
        if (ready && cyc_wr && !cyc_io && !cyc_special) {
            unsigned lanes = cyc_be;
            uint32_t wd = dut.d_o;
#if defined(BUS_DX)
            if (cyc_bs16 && (lanes & 3) && (lanes & 0xC)) lanes &= 3;
            // Write data duplication (datasheet 5.4): a write with only
            // BE2#/BE3# active also drives D31-D16 on D15-D0. A 16-bit
            // device (BS16#) takes the upper half from D15-D0.
            if (!(lanes & 3)) {
                ++dup_writes;
                if ((wd & 0xFFFF) != (wd >> 16)) {
                    if (++dup_errors <= 10) printf("BUS write duplication missing: addr=%08x be=%x d=%08x\n", (unsigned)cyc_addr, lanes, (unsigned)wd);
                }
                if (cyc_bs16) wd = (wd & 0xFFFF) * 0x10001u;
            }
#endif
            for (unsigned k = 0; k < NL; ++k) {
                if (!(lanes >> k & 1)) continue;
                uint32_t a = phys(cyc_addr + k);
                if (a >= MEMSZ) continue;
                undo.emplace_back(a, mem[a]);
                mem[a] = uint8_t(wd >> (8 * k));
                rtl_writes[a] = mem[a];
            }
        }
        if (ready) {
            cyc_on = false;
            // A pipelined successor starts its T2 in the next state.
            if (nxt_on) { cur = nxt; nxt_on = false; cyc_on = true; cyc_t2 = true; }
        }
        if (ready && cyc_wr && cyc_io && npx_txn) {
            unsigned lanes = cyc_be;
#if defined(BUS_DX)
            if (cyc_bs16 && (lanes & 3) && (lanes & 0xC)) lanes &= 3;
#endif
            for (unsigned k = 0; k < NL; ++k) {
                if (!(lanes >> k & 1)) continue;
                int off = int(cyc_addr + k) - int(npx_wbase);
                if (off >= 0 && off < 4) npx_wbuf |= uint32_t(uint8_t(dut.d_o >> (8 * k))) << (8 * off);
            }
        }
        if (dut.CORE(ack)) {
            txn_on = false;
            // Read integrity: the data the core receives is what memory
            // holds (catches bus-unit and prefetch-queue errors directly).
            if (t_rd) {
                uint32_t e = 0;
                for (unsigned k = 0; k < t_size; ++k) e |= uint32_t(rd(t_addr + k)) << (8 * k);
                uint32_t m = t_size >= 4 ? 0xFFFFFFFFu : ((1u << (8 * t_size)) - 1);
                if ((dut.CORE(rdata) & m) != e) {
                    ++read_errors;
                    if (read_errors <= 5)
                        printf("READ-ERROR cycle %llu addr %08x size %u fetch %d rtl %08x mem %08x\n",
                               (unsigned long long)cycles, t_addr, t_size, dut.CORE(fetch), dut.CORE(rdata) & m, e);
                }
            }
            if (npx_txn) {
                npx_txn = false;
                if (npx_we) { npx_wr = true; npx_wd = npx_wbuf; } else npx_rd = true;
            }
        }
        if (pin_dbg && cycles >= pin_dbg && cycles < pin_dbg + 60)
            printf("PIN %llu ads%d a%08x be%x wr%d io%d rdy%d na%d bs%d din%08x dout%08x | creq%d cack%d c%08x/%u breq%d back%d b%08x/%u take%d m%08x | cur %08x/%x on%d t2%d nxt%d %08x/%x\n",
                   (unsigned long long)cycles, !dut.ads_n, ADDR_PINS, BE_PINS, dut.wr_o, !dut.mio_o, !dut.ready_n, !dut.na_n,
                   BS_PIN, (unsigned)dut.d_i, (unsigned)dut.d_o, dut.CORE(req), dut.CORE(ack), dut.CORE(addr), dut.CORE(size),
                   dut.CORE(b_req), dut.CORE(b_ack), dut.CORE(b_addr), dut.CORE(b_size), dut.CORE(nx_take), uint32_t(rd(pin_mem + 2)) | uint32_t(rd(pin_mem + 3)) << 8 | uint32_t(rd(pin_mem + 4)) << 16 | uint32_t(rd(pin_mem + 5)) << 24, cyc_addr, cyc_be, cyc_on, cyc_t2, nxt_on, nxt.addr, nxt.be);
        dut.clk = 1;
        dut.eval();
        ++cycles;
        fpu_check_late();
    }
#else
    void tick() {
        dut.pf_flush_i = 0;
        npx_apply();
        dut.clk = 0;
        dut.eval();
        dut.ack_i = dut.req_o;
        uint32_t data = 0;
        if (dut.req_o && dut.inta_o) {
            data = inta_vector;
            inta_seen = true;
        } else if (dut.req_o && !dut.we_o && dut.io_o && npx_port(dut.addr_o)) {
            npx_cmd = !(dut.addr_o & 4);
            data = npx_cmd ? dut.npx_stat_o : dut.npx_rdata_o;
            npx_rd = true;
        } else if (dut.req_o && !dut.we_o) {
            if (dut.io_o) {
                IoRec r{uint16_t(dut.addr_o), uint8_t(dut.size_o), 0xFFFFFFFFu};
                if (exp_ins && in_pos < exp_ins->size()) {
                    const IoRec &e = (*exp_ins)[in_pos];
                    if (e.port == r.port && e.len == r.len) r.val = e.val;
                    else in_mismatch = true;
                } else in_mismatch = true;
                ++in_pos;
                rtl_ins.push_back(r);
                data = r.val;
            } else {
                for (unsigned k = 0; k < dut.size_o; ++k) data |= uint32_t(rd(dut.addr_o + k)) << (8 * k);
            }
        }
        dut.rdata_i = data;
        dut.eval();
        if (dut.req_o && dut.we_o && dut.io_o && npx_port(dut.addr_o)) {
            npx_wr = true; npx_cmd = !(dut.addr_o & 4); npx_wd = dut.wdata_o;
        } else if (dut.req_o && dut.we_o && !dut.special_o) {
            if (dut.io_o) {
                rtl_outs.push_back(IoRec{uint16_t(dut.addr_o), uint8_t(dut.size_o),
                                         dut.wdata_o & (dut.size_o == 4 ? 0xFFFFFFFFu : ((1u << (8 * dut.size_o)) - 1))});
            } else {
                for (unsigned k = 0; k < dut.size_o; ++k) {
                    uint32_t a = phys(dut.addr_o + k);
                    if (a >= MEMSZ) continue;
                    undo.emplace_back(a, mem[a]);
                    mem[a] = uint8_t(dut.wdata_o >> (8 * k));
                    rtl_writes[a] = mem[a];
                }
            }
        }
        dut.clk = 1;
        dut.eval();
        ++cycles;
        fpu_check_late();
    }

#endif
    uint32_t field(int i) const { return dut.dbg_state_o[i]; }
    // 80387 state: physical registers R0-R7, 80 bits each.
    void fpu_reg(int r, uint64_t &frac, uint16_t &exp) const {
        unsigned bit = 80 * r;
        uint8_t by[10];
        for (int k = 0; k < 10; ++k) {
            unsigned b0 = bit + 8 * k;
            by[k] = uint8_t(dut.fpu_regs_o[b0 / 32] >> (b0 % 32));
            if (b0 % 32 > 24) by[k] |= uint8_t(dut.fpu_regs_o[b0 / 32 + 1] << (32 - b0 % 32));
        }
        frac = 0; for (int k = 7; k >= 0; --k) frac = (frac << 8) | by[k];
        exp = uint16_t(by[8] | (by[9] << 8));
    }
    // Loads the 80387 from a trace FPU record. The trace's tag word holds
    // only empty/non-empty; full tags are recomputed from the registers.
    // Bochs keeps FIP/FDP as offsets with FCS/FDS selectors, while the
    // 80387 model holds real-mode pointers as linear addresses (real).
    void load_fpu(const Fpu &f0, bool real = false) {
        Fpu f = f0;
        for (int r = 0; r < 8; ++r) {
            if (((f.tw >> (2 * r)) & 3) == 3) continue;
            uint16_t e = f.exp[r] & 0x7FFF;
            bool j = (f.frac[r] >> 63) & 1;
            unsigned tag;
            if (e == 0 && f.frac[r] == 0) tag = 1;
            else if (e == 0x7FFF || e == 0 || !j) tag = 2;
            else tag = 0;
            f.tw = uint16_t((f.tw & ~(3u << (2 * r))) | (tag << (2 * r)));
        }
        if (real) { f.fip += uint32_t(f.fcs) << 4; f.fdp += uint32_t(f.fds) << 4; }
        auto *rp = dut.rootp;
        rp->FPUF(cw_q) = f.cw;
        rp->FPUF(sw_q) = f.sw & ~0x3800;
        rp->FPUF(top_q) = (f.sw >> 11) & 7;
        rp->FPUF(tags_q) = f.tw;
        // The 386 holds the pointers (spec A19).
        dut.CPU(fp_ip) = f.fip;
        dut.CPU(fp_dp) = f.fdp;
        dut.CPU(fp_op) = f.fop & 0x7FF;
        dut.CPU(fp_cs) = f.fcs;
        dut.CPU(fp_ds) = f.fds;
        auto &st = rp->FPUF(stack_q);
        for (int w = 0; w < 20; ++w) st[w] = 0;
        for (int r = 0; r < 8; ++r) {
            uint8_t by[10];
            for (int k = 0; k < 8; ++k) by[k] = uint8_t(f.frac[r] >> (8 * k));
            by[8] = uint8_t(f.exp[r]); by[9] = uint8_t(f.exp[r] >> 8);
            for (int k = 0; k < 10; ++k) {
                unsigned b0 = 80 * r + 8 * k;
                st[b0 / 32] |= uint32_t(by[k]) << (b0 % 32);
                if (b0 % 32 > 24) st[b0 / 32 + 1] |= uint32_t(by[k]) >> (32 - b0 % 32);
            }
        }
        dut.eval();
    }
    // Returns differences between the 80387 and the trace's FPU state.
    // trans: the step executed a transcendental; register differences up
    // to tol ULP and a C1 (round-up) difference are then reported in *ulp
    // instead of as mismatches.
    void fpu_diff(const Fpu &f, std::vector<std::string> &d, bool trans = false,
                  uint64_t *ulp = nullptr) const {
        char t[160];
        if (dut.fpu_cw_o != f.cw) { snprintf(t, sizeof t, "fpu.cw rtl %04x trace %04x", dut.fpu_cw_o, f.cw); d.push_back(t); }
        uint16_t swm = trans ? 0xFDFF : 0xFFFF;
        if ((dut.fpu_sw_o & swm) != (f.sw & swm)) { snprintf(t, sizeof t, "fpu.sw rtl %04x trace %04x", dut.fpu_sw_o, f.sw); d.push_back(t); }
        // Tag word: only empty (11) versus non-empty is compared. The trace
        // oracle's internal tag word does not hold the zero/special
        // classes; FSTENV/FSAVE images, which carry the full tags, are
        // compared through the memory writes.
        auto empt = [](uint16_t tw) { uint16_t m = 0; for (int r = 0; r < 8; ++r) if (((tw >> (2 * r)) & 3) == 3) m |= 1 << r; return m; };
        if (empt(dut.fpu_tw_o) != empt(f.tw)) { snprintf(t, sizeof t, "fpu.tw rtl %04x trace %04x", dut.fpu_tw_o, f.tw); d.push_back(t); }
        for (int r = 0; r < 8; ++r) {
            if (((f.tw >> (2 * r)) & 3) == 3 && ((dut.fpu_tw_o >> (2 * r)) & 3) == 3) continue;  // empty
            uint64_t fr; uint16_t ex; fpu_reg(r, fr, ex);
            if (trans && ex == f.exp[r] && fr != f.frac[r]) {
                uint64_t u = fr > f.frac[r] ? fr - f.frac[r] : f.frac[r] - fr;
                if (u <= (uint64_t(1) << 16)) { if (ulp && u > *ulp) *ulp = u; continue; }
            }
            if (fr != f.frac[r] || ex != f.exp[r]) {
                snprintf(t, sizeof t, "fpu.r%d rtl %04x:%016llx trace %04x:%016llx", r, ex,
                         (unsigned long long)fr, f.exp[r], (unsigned long long)f.frac[r]);
                d.push_back(t);
            }
        }
    }
    void load(int idx, uint32_t v) {
        dut.dbg_load_i = 1; dut.dbg_idx_i = idx; dut.dbg_data_i = v;
        dut.clk = 0; dut.eval(); dut.clk = 1; dut.eval();
        dut.dbg_load_i = 0;
    }
    void load_all(const uint32_t *st) {
        for (int i = 0; i < 54; ++i) load(i, st[i]);
        bool pe = st[34] & 1, vm = (st[9] >> 17) & 1;
        load(56, pe ? (vm ? 3 : (st[11] & 3)) : 0);
        load(55, 0);
        dut.clk = 0; dut.eval();
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    if (argc < 2) { fprintf(stderr, "usage: tb_trace <trace|-> [--max-report N] [--max-steps N] [--quiet]\n"); return 2; }
    long max_report = 40, max_steps = -1;
    bool with_fpu = true;
    long trace_from = -1;
    bool quiet = false, stop_on_fail = false, error_pin = false;
    uint32_t ignore_mask[64] = {0};
    for (int i = 2; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--max-report" && i + 1 < argc) max_report = atol(argv[++i]);
        else if (a == "--max-steps" && i + 1 < argc) max_steps = atol(argv[++i]);
        else if (a == "--quiet") quiet = true;
        else if (a == "--stop-on-fail") stop_on_fail = true;
        else if (a == "--no-fpu") with_fpu = false;
        else if (a == "--error-pin") error_pin = true;
        else if (a == "--ignore" && i + 1 < argc) {
            // --ignore FIELD:MASK (hex): bits of a state field not compared,
            // e.g. 34:60000020 for the 486-only CR0 bits of a level-4 oracle.
            unsigned fi = 0, m = 0;
            if (sscanf(argv[++i], "%u:%x", &fi, &m) == 2 && fi < 64) ignore_mask[fi] |= m;
        }
        else if (a == "--trace-from" && i + 1 < argc) trace_from = atol(argv[++i]);
    }
    Trace tr(argv[1]);
    Bench b;
    b.dut.cp_present_i = with_fpu;
    b.dut.cp_errpin_i = error_pin;
    b.dut.rst_n = 0;
    for (int i = 0; i < 4; ++i) b.tick();
    b.dut.rst_n = 1;
    // Reset state: the RTL comes out of reset at an instruction boundary.
    for (int i = 0; i < 20 && !b.dut.boundary_o; ++i) b.tick();
    uint32_t cur[64];
    memcpy(cur, tr.state, sizeof(cur));
    {
        int diffs = 0;
        for (int i = 0; i < 54; ++i)
            if (b.field(i) != cur[i]) {
                if (!quiet) printf("reset: %-10s rtl %08x trace %08x\n", kField[i], b.field(i), cur[i]);
                ++diffs;
            }
        printf("reset-state fields differing from the trace start: %d\n", diffs);
    }
    b.load_all(cur);
    if (with_fpu && tr.fpu_seen) b.load_fpu(tr.fpu, !(cur[34] & 1) || ((cur[9] >> 17) & 1));

    uint64_t ad_div = 0, carry_ad = 0, trans_approx = 0, trans_max_ulp = 0;
    Fpu fpu_prev, fpu_before, fpu_cur = tr.fpu;
    bool last_trans = false;
    uint64_t exc_count[32] = {0}, esc_steps = 0;
    uint64_t steps = 0, fails = 0, flag_resync = 0, fpu_skips = 0, hwints = 0, resets = 0;
    std::map<std::string, uint64_t> classes;
    Step s;
    while (tr.next(s)) {
        if (max_steps >= 0 && long(steps) >= max_steps) break;
        uint32_t nxt[64];
        memcpy(nxt, tr.state, sizeof(nxt));
        // Memory the step needs.
        for (uint32_t pg : s.zero_pages) if (pg < MEMSZ) memset(&b.mem[pg], 0, 4096);
        for (auto &m : s.sync)
            for (size_t k = 0; k < m.d.size(); ++k) if (m.addr + k < MEMSZ) b.mem[m.addr + k] = m.d[k];
        if (s.a20 >= 0) b.a20 = s.a20;
        if (!s.sync.empty() || !s.zero_pages.empty() || s.a20 >= 0) b.pend_flush = true;
        // Instruction bytes for decode-dependent checks.
        uint8_t ib[16];
        uint32_t lin = cur[17] + cur[8];
        for (int k = 0; k < 16; ++k) ib[k] = 0;
        bool paged = (cur[34] >> 31) & 1;
        if (!paged) for (int k = 0; k < 16; ++k) ib[k] = b.rd(lin + k);
        else {
            // Through the trace's page tables.
            for (int k = 0; k < 16; ++k) {
                uint32_t la = lin + k;
                uint32_t pde = 0, pte = 0;
                uint32_t pa = (cur[36] & 0xFFFFF000u) + ((la >> 22) << 2);
                for (int q = 0; q < 4; ++q) pde |= uint32_t(b.rd(pa + q)) << (8 * q);
                if (!(pde & 1)) break;
                pa = (pde & 0xFFFFF000u) + (((la >> 12) & 0x3FF) << 2);
                for (int q = 0; q < 4; ++q) pte |= uint32_t(b.rd(pa + q)) << (8 * q);
                if (!(pte & 1)) break;
                ib[k] = b.rd((pte & 0xFFFFF000u) | (la & 0xFFF));
            }
        }
        bool fpu = is_fpu(ib, 16) && !with_fpu;
        if (trace_from >= 0 && long(steps) >= trace_from) {
            printf("T %" PRIu64 " %04x:%08x pe=%u vm=%u efl=%08x", steps, cur[11], cur[8], cur[34] & 1, cur[9], cur[9]);
            for (int q = 0; q < 6; ++q) printf(" %02x", ib[q]);
            if (s.hwint >= 0) printf(" hwint=%02x", s.hwint);
            for (int e : s.exc) printf(" exc=%d", e);
            printf("\n");
        }
        if (is_fpu(ib, 16)) ++esc_steps;
        for (int e : s.exc) if (e < 32) ++exc_count[e];
        uint32_t umask = undefined_flags(ib, 16);
        bool is_rep = false;
        {
            unsigned i = 0; bool repp = false;
            while (i < 15 && (ib[i] == 0xF2 || ib[i] == 0xF3 || ib[i] == 0x26 || ib[i] == 0x2E || ib[i] == 0x36 ||
                              ib[i] == 0x3E || ib[i] == 0x64 || ib[i] == 0x65 || ib[i] == 0x66 || ib[i] == 0x67 ||
                              ib[i] == 0xF0)) { if (ib[i] == 0xF2 || ib[i] == 0xF3) repp = true; ++i; }
            uint8_t op = ib[i];
            is_rep = repp && ((op >= 0xA4 && op <= 0xA7) || (op >= 0xAA && op <= 0xAF) || (op >= 0x6C && op <= 0x6F));
        }
        bool rep_break = is_rep && nxt[8] == cur[8] && nxt[11] == cur[11] && s.hwint < 0;
        // Run the RTL to the next instruction boundary.
        b.rtl_writes.clear(); b.undo.clear(); b.rtl_outs.clear(); b.rtl_ins.clear();
        b.exp_ins = &s.ins; b.in_pos = 0; b.in_mismatch = false;
        bool int_pending = s.hwint >= 0;
        bool acked = false, hung = false, halted_end = false;
        bool intr_armed = false;
        bool fpu_bad = false;
        fpu_prev = fpu_cur;
        if (s.hwint >= 0) ++hwints;
        uint64_t c0 = b.cycles;
        for (;;) {
            // The core samples INTR and rep_stop_i between iterations before
            // ECX is decremented, so it stops when ECX - 1 reaches the
            // trace's count.
            if (!is_rep || b.field(1) - 1 == nxt[1]) intr_armed = true;
            b.dut.intr_i = int_pending && !acked && intr_armed;
            b.inta_vector = s.hwint >= 0 ? s.hwint : 0xFF;
            b.dut.rep_stop_i = rep_break && b.field(1) - 1 == nxt[1];
            b.tick();
            if (b.inta_seen) { acked = true; b.inta_seen = false; }
            if (b.dut.boundary_o) break;
            if (b.dut.halted_o && !int_pending) { halted_end = true; break; }
            if (b.dut.shutdown_o) { hung = true; break; }
            if (b.cycles - c0 > 20000000) { hung = true; break; }
        }
        b.dut.intr_i = 0; b.dut.rep_stop_i = 0;
        // Compare.
        std::vector<std::string> diffs;
        if (!fpu) {
            for (int i = 0; i < 54; ++i) {
                uint32_t r = b.field(i), e = nxt[i];
                if (i == 9) { r &= ~umask; e &= ~umask; }
                r &= ~ignore_mask[i]; e &= ~ignore_mask[i];
                if (r != e) {
                    char t[128];
                    snprintf(t, sizeof t, "%s rtl %08x trace %08x", kField[i], b.field(i), nxt[i]);
                    diffs.push_back(t);
                }
            }
            if (diffs.empty() && b.field(9) != nxt[9]) ++flag_resync;
            // Memory writes, compared by effect: the final value of every
            // byte either side wrote, against its value before the step.
            // Rewriting a byte with its old value is not a difference.
            std::map<uint32_t, uint8_t> tw, pre;
            for (auto &w : s.writes)
                for (size_t k = 0; k < w.d.size(); ++k) tw[w.addr + uint32_t(k)] = w.d[k];
            for (auto &u : b.undo) if (!pre.count(u.first)) pre[u.first] = u.second;
            auto before = [&](uint32_t a) -> uint8_t {
                auto it = pre.find(a); return it != pre.end() ? it->second : (a < MEMSZ ? b.mem[a] : 0xFF); };
            std::map<uint32_t, std::pair<uint8_t, uint8_t>> bad;   // addr -> (rtl, trace)
            for (auto &kv : tw) {
                auto it = b.rtl_writes.find(kv.first);
                uint8_t r = it != b.rtl_writes.end() ? it->second : before(kv.first);
                if (r != kv.second) bad[kv.first] = {r, kv.second};
            }
            for (auto &kv : b.rtl_writes)
                if (!tw.count(kv.first) && kv.second != before(kv.first)) bad[kv.first] = {kv.second, before(kv.first)};
            // Differences only in bits 5-6 (accessed, dirty) of doublewords
            // the step touched in page tables: TLB-dependent A/D updates.
            bool ad_only = !bad.empty() && (paged || ((nxt[34] >> 31) & 1));
            for (auto &kv : bad) {
                uint8_t x = kv.second.first ^ kv.second.second;
                if ((kv.first & 3) != 0 || (x & ~0x60) != 0) { ad_only = false; break; }
            }
            if (ad_only) { ++ad_div; carry_ad += bad.size(); }
            else if (!bad.empty()) {
                int shown = 0;
                std::string t = "writes:";
                for (auto &kv : bad) {
                    if (shown++ >= 8) { t += " ..."; break; }
                    char q[64];
                    snprintf(q, sizeof q, " [%x] rtl %02x trace %02x", kv.first, kv.second.first, kv.second.second);
                    t += q;
                }
                diffs.push_back(t);
            }
            bool out_ok = b.rtl_outs.size() == s.outs.size();
            for (size_t k = 0; out_ok && k < s.outs.size(); ++k)
                out_ok = b.rtl_outs[k].port == s.outs[k].port && b.rtl_outs[k].len == s.outs[k].len &&
                         b.rtl_outs[k].val == s.outs[k].val;
            if (!out_ok) {
                char t[160];
                snprintf(t, sizeof t, "out: rtl %zu cycles%s, trace %zu%s", b.rtl_outs.size(),
                         b.rtl_outs.empty() ? "" : "", s.outs.size(), "");
                std::string q = t;
                for (auto &o : b.rtl_outs) { char z[48]; snprintf(z, sizeof z, " r%04x/%u=%x", o.port, o.len, o.val); q += z; }
                for (auto &o : s.outs) { char z[48]; snprintf(z, sizeof z, " t%04x/%u=%x", o.port, o.len, o.val); q += z; }
                diffs.push_back(q);
            }
            if (b.in_mismatch || b.in_pos != s.ins.size()) {
                char t[96]; snprintf(t, sizeof t, "in: rtl %zu cycles, trace %zu", b.in_pos, s.ins.size());
                diffs.push_back(t);
            }
            if (int_pending && !acked) diffs.push_back("interrupt not taken");
            if (with_fpu && tr.fpu_seen) {
                size_t n0 = diffs.size();
                fpu_before = fpu_prev;
                uint64_t u = b.fpu_late_u;
                for (auto &d : b.fpu_late) diffs.push_back("(at BUSY# end) " + d);
                b.fpu_late.clear(); b.fpu_late_u = 0;
                if (is_fpu(ib, 16)) last_trans = is_trans(ib, 16);
                if (getenv("NPXDBG") && steps >= strtoull(getenv("NPXDBG"), 0, 0) && steps < strtoull(getenv("NPXDBG"), 0, 0) + 12)
                    printf("DBG step %llu eip %08x %02x %02x busy %d sw %04x tw %04x top-trace sw %04x late %zu cyc %llu\n", (unsigned long long)steps, cur[8], ib[0], ib[1],
                           b.dut.fpu_busy_o, b.dut.fpu_sw_o, b.dut.fpu_tw_o, tr.fpu.sw, b.fpu_late.size(), (unsigned long long)b.cycles);
                if (b.dut.fpu_busy_o) {
                    b.fpu_pend = true; b.fpu_exp = tr.fpu; b.fpu_pend_trans = last_trans;
                    b.fpu_pend_real = !(nxt[34] & 1) || ((nxt[9] >> 17) & 1);
                }
                else { b.fpu_pend = false; b.fpu_diff(tr.fpu, diffs, last_trans, &u); }
                if (u) { ++trans_approx; if (u > trans_max_ulp) trans_max_ulp = u; fpu_bad = true; }
                if (diffs.size() > n0) fpu_bad = true;
            }
            if (hung) diffs.push_back(b.dut.shutdown_o ? "rtl shutdown" : "rtl did not reach the next boundary");
            if (s.reset) diffs.clear();
        } else ++fpu_skips;
        (void)halted_end;
        if (s.reset) ++resets;
        if (!diffs.empty()) {
            ++fails;
            char key[32];
            unsigned i = 0;
            while (i < 15 && (ib[i] == 0x26 || ib[i] == 0x2E || ib[i] == 0x36 || ib[i] == 0x3E || ib[i] == 0x64 ||
                              ib[i] == 0x65 || ib[i] == 0x66 || ib[i] == 0x67 || ib[i] == 0xF0 || ib[i] == 0xF2 ||
                              ib[i] == 0xF3)) ++i;
            if (ib[i] == 0x0F) snprintf(key, sizeof key, "0F %02X", ib[i + 1]);
            else snprintf(key, sizeof key, "%02X", ib[i]);
            std::string k = std::string(key) + (s.hwint >= 0 ? " +int" : "") + (s.exc.empty() ? "" : " +exc");
            classes[k]++;
            if (!quiet && long(fails) <= max_report) {
                printf("MISMATCH step %" PRIu64 " %s %04x:%08x pe=%u vm=%u bytes", steps, k.c_str(),
                       cur[11], cur[8], cur[34] & 1, (cur[9] >> 17) & 1);
                for (int q = 0; q < 8; ++q) printf(" %02x", ib[q]);
                if (s.hwint >= 0) printf(" hwint=%02x", s.hwint);
                for (int e : s.exc) printf(" exc=%d", e);
                printf("\n");
                for (auto &d : diffs) printf("    %s\n", d.c_str());
                if (with_fpu && is_fpu(ib, 16)) {
                    const Fpu &p = fpu_prev;
                    printf("    fpu before: cw %04x sw %04x tw %04x", p.cw, p.sw, p.tw);
                    for (int r = 0; r < 8; ++r) printf(" r%d=%04x:%016llx", r, p.exp[r], (unsigned long long)p.frac[r]);
                    printf("\n");
                }
            }
            if (stop_on_fail) break;
        }
        // Memory follows the trace: undo RTL writes, apply the trace's.
        for (auto it = b.undo.rbegin(); it != b.undo.rend(); ++it) b.mem[it->first] = it->second;
        for (auto &w : s.writes)
            for (size_t k = 0; k < w.d.size(); ++k) if (w.addr + k < MEMSZ) b.mem[w.addr + k] = w.d[k];
        if (fpu_bad || fpu) {
            bool real = !(nxt[34] & 1) || ((nxt[9] >> 17) & 1);
            if (b.dut.fpu_busy_o) { b.fpu_pend = true; b.fpu_exp = tr.fpu; b.fpu_pend_load = true; b.fpu_pend_real = real; }
            else b.load_fpu(tr.fpu, real);
        }
        if (!diffs.empty() || fpu || s.reset || b.field(9) != nxt[9] || hung) {
            if (hung || s.reset) {
                b.dut.rst_n = 0; b.tick(); b.tick(); b.dut.rst_n = 1;
                for (int i = 0; i < 20 && !b.dut.boundary_o; ++i) b.tick();
            }
            b.load_all(nxt);
        }
        memcpy(cur, nxt, sizeof(cur));
        fpu_cur = tr.fpu;
        ++steps;
        if (!quiet && steps % 1000000 == 0) {
            printf("... %" PRIu64 " steps, %" PRIu64 " mismatches, %" PRIu64 " cycles\n", steps, fails, b.cycles);
            fflush(stdout);
        }
    }
#if defined(BUS_DX) || defined(BUS_SX)
    printf("READS integrity errors=%" PRIu64 "\n", b.read_errors);
#if defined(BUS_SX)
    printf("NPX 80387SX bus cycles=%" PRIu64 "\n", b.npx_cycles);
#endif
    printf("BUS cycles=%" PRIu64 " bs16-cycles=%" PRIu64 " pipelined-cycles=%" PRIu64 " (across transactions %" PRIu64 ")\n", b.bus_cycles, b.bs16_cycles, b.piped_cycles, b.xpiped_cycles);
#if defined(BUS_DX)
    printf("BUS upper-half writes=%" PRIu64 " duplication-errors=%" PRIu64 "\n", b.dup_writes, b.dup_errors);
    if (b.dup_errors) fails += b.dup_errors;
#endif
#endif
    printf("FPU transcendental results within tolerance but not bit-exact: %" PRIu64 " steps, max %" PRIu64 " ULP\n", trans_approx, trans_max_ulp);
    printf("EVENTS esc/wait-steps=%" PRIu64, esc_steps);
    for (int e = 0; e < 32; ++e) if (exc_count[e]) printf(" exc%d=%" PRIu64, e, exc_count[e]);
    printf("\n");
    printf("PAGING accessed/dirty-only write differences (TLB-dependent): %" PRIu64 " steps, %" PRIu64 " bytes\n", ad_div, carry_ad);
    printf("SUMMARY steps=%" PRIu64 " mismatches=%" PRIu64 " undefined-flag-resyncs=%" PRIu64
           " fpu-skipped=%" PRIu64 " hw-interrupts=%" PRIu64 " resets=%" PRIu64 " cycles=%" PRIu64 "\n",
           steps, fails, flag_resync, fpu_skips, hwints, resets, b.cycles);
    for (auto &kv : classes) printf("  class %-14s %" PRIu64 "\n", kv.first.c_str(), kv.second);
#if VM_COVERAGE
    { const char *cf = getenv("COV_FILE"); Verilated::threadContextp()->coveragep()->write(cf && *cf ? cf : "coverage.dat"); }
#endif
    return fails ? 1 : 0;
}
