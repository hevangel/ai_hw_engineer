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
#if defined(BUS_DX)
#include "Vintel_80386dx.h"
#include "Vintel_80386dx___024root.h"
typedef Vintel_80386dx Dut;
#define CORE(x) rootp->intel_80386dx__DOT__##x
#elif defined(BUS_SX)
#include "Vintel_80386sx.h"
#include "Vintel_80386sx___024root.h"
typedef Vintel_80386sx Dut;
#define CORE(x) rootp->intel_80386sx__DOT__##x
#else
#include "Vintel_80386_core.h"
typedef Vintel_80386_core Dut;
#endif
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
    uint64_t bus_cycles = 0, bs16_cycles = 0;
    unsigned rnd() { lfsr = (lfsr >> 1) ^ (-(lfsr & 1u) & 0xB400u); return lfsr; }
    void tick() {
        dut.clk = 0;
        dut.eval();
        // Core-level transaction bookkeeping (I/O values and OUT records).
        if (dut.CORE(req) && !txn_on) {
            txn_on = true;
            if (dut.CORE(inta)) inta_seen = true;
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
        // Pin responder.
        bool ready = false;
        uint32_t din = 0;
        if (!dut.ads_n) {
            cyc_on = true; cyc_t2 = false; ++bus_cycles;
#if defined(BUS_DX)
            cyc_addr = uint32_t(dut.a_o) << 2; cyc_be = (~dut.be_n) & 0xF;
#else
            cyc_addr = uint32_t(dut.a_o) << 1; cyc_be = ((!dut.ble_n) ? 1 : 0) | ((!dut.bhe_n) ? 2 : 0);
#endif
            cyc_io = !dut.mio_o; cyc_wr = dut.wr_o;
            cyc_inta = !dut.mio_o && !dut.dc_o && !dut.wr_o;
            cyc_special = dut.mio_o && !dut.dc_o && dut.wr_o;
            cyc_wait = rnd() % 3;
#if defined(BUS_DX)
            cyc_bs16 = cyc_io || (cyc_addr >= 0xA0000u && cyc_addr < 0x100000u);
            if (cyc_bs16) ++bs16_cycles;
#endif
        } else if (cyc_on) {
            if (!cyc_t2) cyc_t2 = true;
            if (cyc_wait == 0) ready = true; else --cyc_wait;
        }
#if defined(BUS_DX)
        const unsigned NL = 4;
#else
        const unsigned NL = 2;
#endif
        if (ready && !cyc_wr) {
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
        dut.na_n = 1;
        dut.hold = 0;
#if defined(BUS_DX)
        dut.bs16_n = !(ready && cyc_bs16);
#endif
        dut.eval();
        if (ready && cyc_wr && !cyc_io && !cyc_special) {
            unsigned lanes = cyc_be;
#if defined(BUS_DX)
            if (cyc_bs16 && (lanes & 3) && (lanes & 0xC)) lanes &= 3;
#endif
            for (unsigned k = 0; k < NL; ++k) {
                if (!(lanes >> k & 1)) continue;
                uint32_t a = phys(cyc_addr + k);
                if (a >= MEMSZ) continue;
                undo.emplace_back(a, mem[a]);
                mem[a] = uint8_t(dut.d_o >> (8 * k));
                rtl_writes[a] = mem[a];
            }
        }
        if (ready) cyc_on = false;
        if (dut.CORE(ack)) txn_on = false;
        dut.clk = 1;
        dut.eval();
        ++cycles;
    }
#else
    void tick() {
        dut.clk = 0;
        dut.eval();
        dut.ack_i = dut.req_o;
        uint32_t data = 0;
        if (dut.req_o && dut.inta_o) {
            data = inta_vector;
            inta_seen = true;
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
        if (dut.req_o && dut.we_o && !dut.special_o) {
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
    }

#endif
    uint32_t field(int i) const { return dut.dbg_state_o[i]; }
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
    bool quiet = false, stop_on_fail = false;
    for (int i = 2; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--max-report" && i + 1 < argc) max_report = atol(argv[++i]);
        else if (a == "--max-steps" && i + 1 < argc) max_steps = atol(argv[++i]);
        else if (a == "--quiet") quiet = true;
        else if (a == "--stop-on-fail") stop_on_fail = true;
    }
    Trace tr(argv[1]);
    Bench b;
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

    uint64_t ad_div = 0, carry_ad = 0;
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
        bool fpu = is_fpu(ib, 16);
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
            }
            if (stop_on_fail) break;
        }
        // Memory follows the trace: undo RTL writes, apply the trace's.
        for (auto it = b.undo.rbegin(); it != b.undo.rend(); ++it) b.mem[it->first] = it->second;
        for (auto &w : s.writes)
            for (size_t k = 0; k < w.d.size(); ++k) if (w.addr + k < MEMSZ) b.mem[w.addr + k] = w.d[k];
        if (!diffs.empty() || fpu || s.reset || b.field(9) != nxt[9] || hung) {
            if (hung || s.reset) {
                b.dut.rst_n = 0; b.tick(); b.tick(); b.dut.rst_n = 1;
                for (int i = 0; i < 20 && !b.dut.boundary_o; ++i) b.tick();
            }
            b.load_all(nxt);
        }
        memcpy(cur, nxt, sizeof(cur));
        ++steps;
        if (!quiet && steps % 1000000 == 0) {
            printf("... %" PRIu64 " steps, %" PRIu64 " mismatches, %" PRIu64 " cycles\n", steps, fails, b.cycles);
            fflush(stdout);
        }
    }
#if defined(BUS_DX) || defined(BUS_SX)
    printf("BUS cycles=%" PRIu64 " bs16-cycles=%" PRIu64 "\n", b.bus_cycles, b.bs16_cycles);
#endif
    printf("PAGING accessed/dirty-only write differences (TLB-dependent): %" PRIu64 " steps, %" PRIu64 " bytes\n", ad_div, carry_ad);
    printf("SUMMARY steps=%" PRIu64 " mismatches=%" PRIu64 " undefined-flag-resyncs=%" PRIu64
           " fpu-skipped=%" PRIu64 " hw-interrupts=%" PRIu64 " resets=%" PRIu64 " cycles=%" PRIu64 "\n",
           steps, fails, flag_resync, fpu_skips, hwints, resets, b.cycles);
    for (auto &kv : classes) printf("  class %-14s %" PRIu64 "\n", kv.first.c_str(), kv.second);
    return fails ? 1 : 0;
}
