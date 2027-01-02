// Runs a program image on the core and compares registers, flags and the
// next address after every instruction with the Unicorn emulator (QEMU's
// x86 translator); at HLT the memories. The second-level cache is a model
// with a fixed or random latency.
//
// lockstep [-l latency] [-r seed] [-n clocks] [-stall clocks] [-ferr|-ignne] [-v] [-tty] [-free] [-expect-hlt EIP] [-snoop-read PA|-snoop-write PA] [-peer-byte PA VALUE] [-snoop-nmi|-snoop-intr] [-prof] [-stages] image
// Invalidate after the first matching direct read or write. Optionally
// let a competing agent update a byte when it gains the line.
// Hold subsequent direct grants until the snoop has completed.
// -stages: clocks from a restart of fetching to each of the twelve stages
// An image with paging on has, behind start address and mode, CR3 at FFE8h and
// the controls at FFECh (bits of tb_core's `paging`). A page fault of the core
// must be one of the emulator, at the same instruction with the same CR2; the
// accessed bits that the core sets beyond the emulator's come from speculation.
// An image with CR0.PE (bit 5 of the controls) is one of gen_exc.py. It lists
// the exceptions it expects. The bench delivers each one itself to the
// reference, from the tables in memory, after the emulator has raised it too;
// IRET and the system instructions the emulator executes. With bit 6 of the
// controls the bench raises INTR (vectors 20h-27h, 10, 17) and NMI at random once the
// program has executed STI, and builds the frame where the core took them.
// -free: no comparison, only clocks. -prof: clocks before the retirement of each
// instruction, how often it retired and was mispredicted. The image layout is that of gen_int.py.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <random>
#include <set>
#include <string>
#include <vector>
#include <unicorn/unicorn.h>
#include "Vtb_core.h"
#include "verilated.h"
static const int R[8] = {UC_X86_REG_EAX, UC_X86_REG_ECX, UC_X86_REG_EDX, UC_X86_REG_EBX, UC_X86_REG_ESP, UC_X86_REG_EBP, UC_X86_REG_ESI, UC_X86_REG_EDI};
static const char *RN[8] = {"eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi"};
enum : uint32_t { CF = 1, PF = 4, AF = 16, ZF = 64, SF = 128, OF = 0x800, ARITH = 0x8d5 };

static bool prefix(uint8_t b) { return b == 0x66 || b == 0x67 || b == 0xf0 || b == 0xf2 || b == 0xf3 || b == 0x26 || b == 0x2e || b == 0x36 || b == 0x3e || b == 0x64 || b == 0x65; }
// Flags that Intel 242691 leaves undefined after an instruction
static uint32_t undefined_flags(const uint8_t *p, uint32_t ecx, bool a32) {
    int i = 0; bool a = a32;
    while (i < 14 && prefix(p[i])) { if (p[i] == 0x67) a = !a32; i++; }
    const uint8_t *o = p + i; uint8_t op = o[0], r = (o[1] >> 3) & 7;
    auto shift = [&](uint32_t n) -> uint32_t { n &= 31; if (n == 0) return 0; if (r >= 4) return AF | (n != 1 ? OF : 0) | (n >= 8 ? CF : 0); return n != 1 ? OF : 0; };
    if (op == 0x0f) {
        uint8_t q = o[1];
        if ((q & 0xf6) == 0xa4) return AF | OF | CF;
        if (q == 0xaf) return SF | ZF | AF | PF;
        if (q == 0xbc || q == 0xbd) return OF | SF | AF | PF | CF;
        if (q == 0xa3 || q == 0xab || q == 0xb3 || q == 0xbb || q == 0xba) return OF | SF | AF | PF;
        return 0;
    }
    if (op == 0x69 || op == 0x6b) return SF | ZF | AF | PF;
    if (op < 0x40 && (op & 7) < 6) { int k = op >> 3; if (k == 1 || k == 4 || k == 6) return AF; }
    if (op >= 0x80 && op <= 0x83 && (r == 1 || r == 4 || r == 6)) return AF;
    if (op == 0x84 || op == 0x85 || op == 0xa8 || op == 0xa9) return AF;
    if (op == 0xf6 || op == 0xf7) return r < 2 ? AF : r == 4 || r == 5 ? SF | ZF | AF | PF : r >= 6 ? ARITH : 0;
    if (op == 0xc0 || op == 0xc1) {
        int m = o[1] >> 6, rm = o[1] & 7, d = 0;
        if (m == 1) d = 1; else if (m == 2) d = a ? 4 : 2; else if (m == 0) d = a ? (rm == 5 ? 4 : 0) : (rm == 6 ? 2 : 0);
        if (a && m != 3 && rm == 4) d += 1 + (m == 0 && (o[2] & 7) == 5 ? 4 : 0);
        return shift(o[2 + d]);
    }
    if (op == 0xd2 || op == 0xd3) return shift(ecx);
    if (op == 0xd0 || op == 0xd1) return shift(1);
    if (op == 0x27 || op == 0x2f) return OF;
    if (op == 0x37 || op == 0x3f) return OF | SF | ZF | PF;
    if (op == 0xd4 || op == 0xd5) return OF | AF | CF;
    return 0;
}
// Physical address of a linear one, by the tables in memory
static uint64_t translate(const std::vector<uint8_t> &m, uint32_t cr3, uint32_t ctl, uint32_t la) {
    auto rd = [&](uint64_t a, int n) { uint64_t v = 0; memcpy(&v, &m[a & (m.size() - 1)], n); return v; };
    if (!(ctl & 1)) return la;
    if (ctl & 8) {
        uint64_t p = rd((cr3 & ~31u) + 8 * (la >> 30), 8), d = rd((p & 0xffffff000ull) + 8 * (la >> 21 & 511), 8);
        if (d & 128) return (d & 0xfffe00000ull) | (la & 0x1fffff);
        return (rd((d & 0xffffff000ull) + 8 * (la >> 12 & 511), 8) & 0xffffff000ull) | (la & 0xfff);
    }
    uint32_t d = rd((cr3 & ~0xfffu) + 4 * (la >> 22), 4);
    if ((ctl & 4) && (d & 128)) return (d & 0xffc00000u) | (la & 0x3fffff);
    return (rd((d & ~0xfffu) + 4 * (la >> 12 & 1023), 4) & ~0xfffull) | (la & 0xfff);
}
// The first exception of the emulator, with CR2 as it was then
struct Exc { int n = -1; uint32_t cr2 = 0, eip = 0; };
static void on_exception(uc_engine *uc, uint32_t n, void *p) {
    Exc *x = static_cast<Exc *>(p); if (x->n >= 0) { uc_emu_stop(uc); return; } x->n = n; uc_reg_read(uc, UC_X86_REG_CR2, &x->cr2); uc_reg_read(uc, UC_X86_REG_EIP, &x->eip); uc_emu_stop(uc);
}
static uint32_t unpack(uint32_t f) { return (f & 1) | (f & 2) << 1 | (f & 4) << 2 | (f & 8) << 3 | (f & 16) << 3 | (f & 32) << 6; }

int main(int argc, char **argv) {
    bool tty = false;
    bool legacy_service = false, ignore_errors = false;
    unsigned ferr_clocks = 0;
    uint64_t snoop_line = UINT64_MAX;
    bool snoop_write = false;
    int snoop_vector = 0, delivered = 0;
    bool injected = false;
    uint64_t peer_byte = UINT64_MAX, peer_value = 0;
    enum { Waiting, Request, Accepted, Answered } snoop = Waiting;
    uint64_t expected_hlt = UINT64_MAX;
    const char *image = nullptr; uint64_t limit = 20000000, stall_limit = 3000; int lat = 4, verbose = 0, rnd = 0, seed = 1; bool free_ = false, prof = false, stages = false;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-l") lat = atoi(argv[++i]); else if (a == "-r") { rnd = 1; seed = atoi(argv[++i]); } else if (a == "-n") limit = strtoull(argv[++i], 0, 10);
        else if (a == "-peer-byte" && i+2 < argc) {
            char *end;
            peer_byte = strtoull(argv[++i], &end, 0);
            if (end == argv[i] || *end || peer_byte >> 36) return 2;
            peer_value = strtoull(argv[++i], &end, 0);
            if (end == argv[i] || *end || peer_value > 255) return 2;
        }
        else if (a == "-snoop-nmi" || a == "-snoop-intr") {
            if (snoop_vector) return 2;
            snoop_vector = a == "-snoop-nmi" ? 2 : 0x30;
        }
        else if ((a == "-snoop-read" || a == "-snoop-write") && i+1 < argc) {
            snoop_write = a == "-snoop-write";
            char *end;
            snoop_line = strtoull(argv[++i], &end, 0);
            if (end == argv[i] || *end || snoop_line >> 36 || (snoop_line & 31)) return 2;
        }
        else if (a == "-expect-hlt" && i+1 < argc) {
            char *end;
            expected_hlt = strtoull(argv[++i], &end, 0);
            if (end == argv[i] || *end || expected_hlt > UINT32_MAX) return 2;
        }
        else if (a == "-tty") tty = true;
        else if (a == "-ferr") legacy_service = true;
        else if (a == "-ignne") ignore_errors = true;
        else if (a == "-stall") stall_limit = strtoull(argv[++i], 0, 10);
        else if (a == "-v") verbose = 1; else if (a == "-free") free_ = true; else if (a == "-prof") prof = true; else if (a == "-stages") stages = true; else image = argv[i];
    }
    if (snoop_vector && (!free_ || snoop_line == UINT64_MAX)) return 2;
    if (peer_byte != UINT64_MAX && (!free_ || (peer_byte & ~31ULL) != snoop_line)) return 2;
    std::mt19937 rng(seed);
    const size_t SIZE = 8 << 20; std::vector<uint8_t> mem(SIZE), um;
    std::ifstream f(image ? image : "", std::ios::binary);
    f.read((char *)mem.data(), SIZE); size_t got = f.gcount(); if (got < 65536) { puts("bad image"); return 2; }
    uint32_t start, mode; memcpy(&start, &mem[0xffe0], 4); memcpy(&mode, &mem[0xffe4], 4);
    um = mem;
    uint32_t cr3, ctl; memcpy(&cr3, &mem[0xffe8], 4); memcpy(&ctl, &mem[0xffec], 4);
    bool faulted = false;
    // A page table entry that the stepping emulator sees as present (gen_page.py)
    uint32_t hidden, entry = 0; memcpy(&hidden, &mem[0xfff8], 4); if (!(ctl & 1)) hidden = 0;
    if (hidden) { memcpy(&entry, &um[hidden], 4); um[hidden] |= 1; }
    uint32_t base = mode == 32 ? 0 : 0x10000, upc = start - base;
    auto open_emulator = [&]() -> uc_engine * {
        uc_engine *uc = nullptr; if (uc_open(UC_ARCH_X86, mode == 32 ? UC_MODE_32 : UC_MODE_16, &uc) || uc_ctl_set_cpu_model(uc, UC_CPU_X86_PENTIUM3)) exit(2);
        uc_mem_map_ptr(uc, 0, SIZE, UC_PROT_ALL, um.data());
        if (mode == 16) {
            const int seg[6] = {UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS, UC_X86_REG_FS, UC_X86_REG_GS}, off[6] = {0, 0, 0x10, 0x20, 0x30, 0x40};
            for (int j = 0; j < 6; j++) { uint32_t v = (base >> 4) + off[j]; uc_reg_write(uc, seg[j], &v); }
        }
        if (ctl & 1) {
            uint32_t cr4 = (ctl & 4 ? 0x10 : 0) | (ctl & 8 ? 0x20 : 0) | (ctl & 16 ? 0x80 : 0), cr0 = 0x80000011u | (ctl & 2 ? 0x10000 : 0);
            if (uc_reg_write(uc, UC_X86_REG_CR4, &cr4) || uc_reg_write(uc, UC_X86_REG_CR3, &cr3) || uc_reg_write(uc, UC_X86_REG_CR0, &cr0)) exit(2);
        }
        return uc;
    };
    const bool exc_image = ctl & 32;
    // Where the emulator is told to stop. Unicorn touches that address, and with
    // paging an unmapped one leaves a page fault behind, which turns the next
    // exception into a double fault
    const uint64_t until = exc_image ? 0x1ff180 : 0xffffffff;
    auto setup_segments = [&](uc_engine *u) {
        uc_x86_mmr g{0, 0x1000, 0x9f, 0}, i{0, 0x1800, 0x1ff, 0};
        uint32_t cr0 = 0x11 | (ctl & 1 ? 0x80000000u : 0) | (ctl & 2 ? 0x10000 : 0), v;
        if (uc_reg_write(u, UC_X86_REG_CR0, &cr0) || uc_reg_write(u, UC_X86_REG_GDTR, &g) || uc_reg_write(u, UC_X86_REG_IDTR, &i)) exit(2);
        const int seg[4] = {UC_X86_REG_CS, UC_X86_REG_SS, UC_X86_REG_DS, UC_X86_REG_ES}; const uint32_t sel[4] = {0x08, 0x10, 0x23, 0x23};
        for (int k = 0; k < 4; k++) { v = sel[k]; if (uc_reg_write(u, seg[k], &v)) { puts("cannot load the segments"); exit(2); } }
    };
    uc_engine *uc = open_emulator();
    if (exc_image) setup_segments(uc);
    const bool fp_image = ctl & 128;
    if (fp_image) { uint32_t v = 0x37f; uc_reg_write(uc, UC_X86_REG_FPCW, &v); v = 0; uc_reg_write(uc, UC_X86_REG_FPSW, &v); v = 0xffff; uc_reg_write(uc, UC_X86_REG_FPTAG, &v); }
    const int SR[4] = {UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_FS, UC_X86_REG_GS};
    auto copy_data_segments = [&](uc_engine *from, uc_engine *to) {
        for (int r : SR) { uint32_t v = 0; uc_reg_read(from, r, &v); if (uc_reg_write(to, r, &v)) { printf("cannot copy a segment register %x\n", v); exit(2); } }
    };
    // A second emulator with the state of the first, on the same memory
    auto clone = [&](uc_engine *from) -> uc_engine * {
        uc_engine *u = open_emulator(); setup_segments(u);
        uc_x86_mmr m;
        for (int r : {UC_X86_REG_GDTR, UC_X86_REG_IDTR, UC_X86_REG_TR}) { uc_reg_read(from, r, &m); if (r != UC_X86_REG_TR || m.selector) uc_reg_write(u, r, &m); }
        uint32_t v = 0, cs = 0, eip = 0, esp = 0, ss = 0, efl = 0;
        for (int r : {UC_X86_REG_CR4, UC_X86_REG_CR3, UC_X86_REG_CR0, UC_X86_REG_CR2}) { uc_reg_read(from, r, &v); uc_reg_write(u, r, &v); }
        for (int r : R) { uc_reg_read(from, r, &v); uc_reg_write(u, r, &v); }
        uc_reg_read(from, UC_X86_REG_EFLAGS, &efl); uc_reg_read(from, UC_X86_REG_CS, &cs);
        if ((cs & 3) == 0) {
            uc_reg_write(u, UC_X86_REG_EFLAGS, &efl);
            uint32_t s2 = 0; uc_reg_read(from, UC_X86_REG_SS, &s2);
            if (uc_reg_write(u, UC_X86_REG_CS, &cs) || uc_reg_write(u, UC_X86_REG_SS, &s2)) { puts("cannot copy CS or SS"); exit(2); }
        }
        else {                                   // down with an IRET from a place of the bench
            const uint32_t at = 0x1ff000; std::vector<uint8_t> keep(um.begin() + at, um.begin() + at + 0x200);
            uc_reg_read(from, UC_X86_REG_EIP, &eip); uc_reg_read(from, UC_X86_REG_ESP, &esp); uc_reg_read(from, UC_X86_REG_SS, &ss);
            uint32_t frame[5] = {eip, cs, efl, esp, ss}; memcpy(&um[at], frame, 20); um[at + 0x100] = 0xcf;
            uint32_t sp = at; uc_reg_write(u, UC_X86_REG_ESP, &sp);
            uc_emu_start(u, at + 0x100, until, 0, 1);    // may report that the target page is missing
            uint32_t now = 0; uc_reg_read(u, UC_X86_REG_CS, &now); if ((now & 3) != 3) { puts("cannot go to level 3"); exit(2); }
            std::copy(keep.begin(), keep.end(), um.begin() + at);
        }
        copy_data_segments(from, u);
        return u;
    };
    // Unicorn 2.1.4 overwrites CR2 when it starts with paging on: the bench holds it
    uint32_t ref_cr2 = 0;
    struct Ev { uint32_t raised, delivered, err, addr; }; std::vector<Ev> expected; size_t events = 0;
    const bool irq_image = ctl & 64, real_image = mode == 16;
    if (real_image) { uint32_t cnt = 0; memcpy(&cnt, &mem[0x300000], 4); if (cnt < 100000) { expected.resize(cnt); memcpy(expected.data(), &mem[0x300004], 16 * cnt); } }
    uint32_t resume_flag = 0;
    unsigned ack_delay = 0;
    bool irq_on = false, intr = false, nmi = false, in_nmi = false, sti_shadow = false; int vec = 0, acked = -1, waited = 0, waited_nmi = 0; size_t ints = 0, nmis = 0;
    std::mt19937 irng(seed + 7);
    auto if_set = [&] { uint32_t f = 0; uc_reg_read(uc, UC_X86_REG_EFLAGS, &f); return (f & 0x200) != 0; };
    if (exc_image) { uint32_t cnt; memcpy(&cnt, &mem[0x300000], 4); expected.resize(cnt); memcpy(expected.data(), &mem[0x300004], 16 * cnt); }
    { uint32_t v = 2; uc_reg_write(uc, UC_X86_REG_EFLAGS, &v); v = 0; for (int r : R) uc_reg_write(uc, r, &v); }

    // Instruction bytes at a linear address
    auto code = [&](uint32_t la, uint8_t *o) { for (int j = 0; j < 16; j++) o[j] = um[translate(um, cr3, ctl, la + j) & (SIZE - 1)]; };
    Vtb_core *t = new Vtb_core;
    t->ignne_n = !ignore_errors;
    unsigned lock_age = 0;
    bool lock_owned = false;
    // The x87 registers, when nothing is between the core's retirement and its register file
    auto check_fp = [&]() {
        uint32_t sw = 0, tag = 0; uc_reg_read(uc, UC_X86_REG_FPSW, &sw); uc_reg_read(uc, UC_X86_REG_FPTAG, &tag);
        if ((sw >> 11 & 7) != t->t_top) { printf("x87 TOP: core %d reference %d\n", t->t_top, sw >> 11 & 7); return false; }
        for (int i = 0; i < 8; i++) {
            bool empty = (tag >> 2 * i & 3) == 3;
            if (empty != (bool)(t->t_empty >> i & 1)) { printf("x87 register %d: core empty %d reference %d\n", i, t->t_empty >> i & 1, empty); return false; }
            if (empty) continue;
            uint8_t r[10] = {}; uc_reg_read(uc, UC_X86_REG_FP0 + i, r);
            const uint32_t *w = &t->t_st[(80 * i) / 32];
            uint8_t c[10]; for (int b = 0; b < 10; b++) { int bit = 80 * i + 8 * b; c[b] = t->t_st[bit / 32] >> (bit % 32); }
            (void)w;
            if (memcmp(r, c, 10)) {
                printf("x87 register %d: core ", i); for (int b = 9; b >= 0; b--) printf("%02x", c[b]); printf(" reference "); for (int b = 9; b >= 0; b--) printf("%02x", r[b]); printf("\n"); return false;
            }
        }
        return true;
    };
    struct Rq { int id; uint64_t pa; uint64_t due; }; std::deque<Rq> dq, iq; Rq dc{}, ic{}; int db = 0, ib = 0, ops = 0;
    uint64_t clk = 0, n = 0, uops = 0, last = 0, miss = 0, imiss = 0, bads = 0, brs = 0;
    struct Pr { uint64_t clk, n, bad; }; std::map<uint32_t, Pr> pr;
    uint32_t retired_ip[16] = {};
    uint32_t gpr[8] = {}, fl = 0; bool newins = true, bad = false; std::string hist[16];
    auto wait = [&] { return rnd ? rng() % 20 + 1 : (unsigned)lat; };
    std::set<uint64_t> touched;                  // lines that the caches have asked for
    auto tick = [&] {                             // memory side at the falling edge, then one clock
        t->clk = 0; t->rs_v = 0; t->irs_v = 0;
        if (!db && !dq.empty() && dq.front().due <= clk) { dc = dq.front(); dq.pop_front(); db = 4; }
        if (db) { t->rs_v = 1; t->rs_id = dc.id; t->rs_chunk = ((dc.pa >> 3) & 3) ^ (4 - db); memcpy(&t->rs_d, &mem[(dc.pa & (SIZE - 32)) + 8 * t->rs_chunk], 8); db--; }
        if (!ib && !iq.empty() && iq.front().due <= clk) { ic = iq.front(); iq.pop_front(); ib = 4; }
        if (ib) { t->irs_v = 1; t->irs_chunk = ((ic.pa >> 3) & 3) ^ (4 - ib); memcpy(&t->irs_d, &mem[(ic.pa & (SIZE - 32)) + 8 * t->irs_chunk], 8); ib--; }
        t->rq_ready = !rnd || rng() % 4; t->irq_ready = !rnd || rng() % 4; t->ev_ready = !rnd || rng() % 4;
        // Delay each grant and hold it until the core drops its request.
        // The package agent must exclude competing memory/snoop traffic.
        if (!t->rst_n || !t->lock_req) {
            if (lock_owned && verbose) puts("lock released");
            lock_age = 0;
            lock_owned = false;
        } else if (++lock_age == 7) {
            lock_owned = true;
            if (verbose) puts("lock granted");
        }
        t->lock_grant = lock_owned;
        t->sn_v = snoop == Request;
        if (t->sn_v) {
            t->sn_inv = 1;
            t->sn_pa = snoop_line;
        }
        t->nc_grant = snoop != Request && snoop != Accepted && (!rnd || rng() % 4);
        t->eval();
        if (t->sn_v && t->sn_ready) snoop = Accepted;
        if (snoop == Accepted && t->sn_done) {
            if (t->sn_hitm) memcpy(&mem[snoop_line & (SIZE - 1)], &t->sn_d, 32);
            if (peer_byte != UINT64_MAX) mem[peer_byte & (SIZE - 1)] = uint8_t(peer_value);
            snoop = Answered;
            if (verbose) printf("invalidated %llx\n", (unsigned long long)snoop_line);
        }
        if (t->rst_n && t->nc_v && t->nc_grant) {
            if (t->nc_write == snoop_write && snoop == Waiting && (uint64_t(t->nc_pa) << 5) == snoop_line) {
                if (lock_owned) { puts("FAIL: snoop during bus lock"); bad = true; }
                snoop = Request;
            }
            auto *line = &mem[(t->nc_pa << 5) & (SIZE - 1)];
            memcpy(&t->nc_rdata, line, 32);
            t->eval();
            if (t->nc_write) for (unsigned j = 0; j < 32; ++j)
                if ((t->nc_be >> j) & 1) line[j] = ((const unsigned char *)&t->nc_wdata)[j];
            if (verbose) printf("direct %u %c %llx %08x\n", t->nc_type, t->nc_write ? 'W' : 'R',
                                (unsigned long long)t->nc_pa << 5, t->nc_be);
        }
        if (t->rst_n) {
            if (t->rq_v && t->rq_ready) { dq.push_back({t->rq_id, t->rq_pa, clk + wait()}); miss++; touched.insert(t->rq_pa >> 5); }
            if (t->irq_v && t->irq_ready) { iq.push_back({0, t->irq_pa, clk + wait()}); imiss++; }
            if (t->ev_v && t->ev_ready) memcpy(&mem[t->ev_pa & (SIZE - 1)], &t->ev_d, 32);
        }
    };
    unsigned dual_mmx = 0;
    auto edge = [&] { if (t->rst_n && t->dual_mmx) ++dual_mmx; t->clk = 1; t->eval(); clk++; };
    t->rst_n = 0; t->mode32 = mode == 32; t->base = base; t->rst_eip = upc; t->sn_v = 0; t->cr3 = cr3; t->paging = ctl & 63; t->intr = 0; t->nmi = 0; t->inta_ready = 1;
    for (int i = 0; i < 3; i++) { tick(); edge(); }
    t->rst_n = 1; t->eval();
    while (!t->l2_ready) { tick(); edge(); }     // the second-level cache clears its tags first
    clk = 0;
    while (!t->halted && clk < limit && !bad) {
        if (irq_on) {
            if (!intr && irng() % 300 == 0) { intr = true; vec = irng() % 6 == 0 ? (irng() % 2 ? 10 : 17) : 0x20 + irng() % 8; waited = 0; ack_delay = rnd ? (ints * 7 + seed) % 17 : 0; }
            // ... but none at the end, where it would wake the final HLT and go on behind it
            if (!nmi && !t->nmi && events + 1 < expected.size() && irng() % (in_nmi ? 60 : 2000) == 0) { nmi = true; waited_nmi = 0; }      // also a second one inside the handler
            // A request that may be taken is taken before long
            if (intr && !sti_shadow && if_set()) { if (++waited > 3000) { printf("interrupt not taken\n"); bad = true; } }
            if (nmi && !in_nmi && !sti_shadow) { if (++waited_nmi > 3000) { printf("NMI not taken\n"); bad = true; } }
        }
        if (legacy_service) t->ignne_n = ferr_clocks < 64;
        // Vary the response delay without perturbing the RNG used for
        // memory. Supply an invalid vector until the transfer completes.
        // Pulse NMI or hold INTR from the cycle after the first matching
        // grant. The snoop blocks a second direct transfer on this edge.
        if (snoop_vector) {
            bool fire = !injected && snoop == Request;
            nmi = fire && snoop_vector == 2;
            if (fire && !nmi) { intr = true; vec = snoop_vector; ack_delay = 5; }
            injected |= fire;
        }
        t->intr = intr; t->nmi = nmi;
        t->inta_ready = ack_delay == 0;
        t->intr_vec = t->inta_ready ? vec : 0xff;
        tick();
        if (legacy_service && !t->ferr_n) {
            // Give the waiting instruction time to reach retirement.
            // Assert the pin on the next falling edge.
            ++ferr_clocks;
        }
        if (t->rst_n && t->inta && !intr) { puts("FAIL: unsolicited INTA"); bad = true; }
        const bool ack = t->rst_n && t->inta && t->inta_ready;
        if (t->inta && ack_delay) --ack_delay;
        if (ack) acked = t->intr_vec;
        if (snoop_vector && t->s_ev == 3) {
            if (!injected || t->s_vec != snoop_vector ||
                (snoop_vector != 2 && acked != snoop_vector)) bad = true;
            ++delivered;
        }
        // Writes of the system unit
        if (t->rst_n && t->s_we && t->s_r < 8) gpr[t->s_r] = t->s_w16 ? (gpr[t->s_r] & ~0xffffu) | (t->s_d & 0xffff) : t->s_d;
        if (t->rst_n && t->s_fwe) fl = unpack(t->s_f);
        if (t->rst_n && t->s_ev) last = clk;
        // Mirror real-mode BIOS teletype calls without intercepting them.
        // Guest code still handles the interrupt. Avoid terminal controls.
        if (tty && real_image && t->rst_n && t->s_ev == 2 && t->s_vec == 0x10 &&
            (gpr[0] & 0xff00) == 0x0e00) {
            unsigned ch = gpr[0] & 255;
            if (ch == '\n' || (ch >= 32 && ch < 127)) { putchar(ch); fflush(stdout); }
        }
        if (t->rst_n && t->s_ev && !free_) {
            uint32_t v, uf;
            if (t->s_ev == 1) {                  // a system instruction has ended
                if (t->s_eip != upc) { printf("system instruction at %08x, reference %08x\n", t->s_eip, upc); bad = true; }
                else {
                    uint8_t at[16]; code(base + upc, at);
                    sti_shadow = false;
                    if (real_image && irq_image) irq_on = true;
                    if (at[0] == 0xfb && !if_set()) { sti_shadow = true; irq_on = irq_image; }
                    if ((at[0] == 0x8e && (at[1] >> 3 & 7) == 2) || at[0] == 0x17 || (at[0] == 0x0f && at[1] == 0xb2)) sti_shadow = true;
                    if (at[0] == 0xcf || (at[0] == 0x66 && at[1] == 0xcf)) in_nmi = false;
                    uint32_t cpl_before = 0; uc_reg_read(uc, UC_X86_REG_CS, &cpl_before); cpl_before &= 3;
                    uc_err e = UC_ERR_OK;
                    if (at[0] == 0x0f && at[1] == 0x20 && (at[2] >> 3 & 7) == 2) {          // MOV r, CR2
                        uc_reg_write(uc, R[at[2] & 7], &ref_cr2); uint32_t nx = upc + 3; uc_reg_write(uc, UC_X86_REG_EIP, &nx);
                    } else {
                        if (at[0] == 0x0f && at[1] == 0x22 && (at[2] >> 3 & 7) == 2) uc_reg_read(uc, R[at[2] & 7], &ref_cr2);
                        e = uc_emu_start(uc, base + upc, until, 0, 1);
                        // FNSTSW AX: Unicorn keeps neither the exception flags nor C1
                        if (at[0] == 0xdf && at[1] == 0xe0) { uint32_t a = 0; uc_reg_read(uc, UC_X86_REG_EAX, &a); a = (a & ~0xffffu) | (a & 0x7d00) | (gpr[0] & 0x82ff); uc_reg_write(uc, UC_X86_REG_EAX, &a); }
                    }
                    // IRET sets the accessed bits of the descriptors (V3 3.4.3.1); Unicorn does not
                    if (exc_image) if (at[0] == 0xcf || at[0] == 0xea || at[0] == 0x9a || at[0] == 0xca || at[0] == 0xcb || (at[0] == 0xff && ((at[1] >> 3 & 7) == 3 || (at[1] >> 3 & 7) == 5)))
                        for (int r : {UC_X86_REG_CS, UC_X86_REG_SS}) { uint32_t sel = 0; uc_reg_read(uc, r, &sel); um[translate(um, cr3, ctl, 0x1000 + (sel & ~7) + 5) & (SIZE - 1)] |= 1; }
                    uint32_t now = 0; uc_reg_read(uc, UC_X86_REG_EIP, &now);
                    // as for a jump below: done, though an error is reported
                    if (e && now == upc) { printf("unicorn at %08x: %s\n", upc, uc_strerror(e)); bad = true; }
                    upc = now;
                    // V2: an outward return gives a null FS or GS the selector 0; QEMU keeps its RPL bits
                    if (exc_image && (at[0] == 0xcf || at[0] == 0xca || at[0] == 0xcb)) {
                        uint32_t cs = 0; uc_reg_read(uc, UC_X86_REG_CS, &cs);
                        if ((cs & 3) > cpl_before) for (int r : {UC_X86_REG_FS, UC_X86_REG_GS}) { uint32_t s = 0; uc_reg_read(uc, r, &s); if ((s & 0xfffc) == 0) { s = 0; uc_reg_write(uc, r, &s); } }
                    }
                    // A far transfer moves the code segment
                    if (mode == 16) { uint32_t cs = 0; uc_reg_read(uc, UC_X86_REG_CS, &cs); base = cs << 4; }
                    // V3 5.5.3: IRET restores RF until the next instruction
                    // completes. An immediate event saves it in the frame.
                    // Keep it separately because Unicorn exposes RF in PUSHFD.
                    uc_reg_read(uc, UC_X86_REG_EFLAGS, &uf);
                    resume_flag = at[0] == 0xcf ? uf & 0x10000u : 0;
                    uf &= ~0x10000u;
                    uc_reg_write(uc, UC_X86_REG_EFLAGS, &uf);
                }
            } else if (t->s_ev == 2 && events >= expected.size()) { printf("unexpected exception %d at %08x\n", t->s_vec, t->s_eip); bad = true; }
            else {
                const bool hard = t->s_ev == 3; Ev x{};
                // Unicorn checks no segment limit and no access right: such a fault (100h)
                // is taken from the list alone
                const bool unchecked = !hard && events < expected.size() && expected[events].raised == 0x100;
                if (hard || unchecked) {
                    uint8_t at[16]; code(base + upc, at);
                    int i = 0; bool rep = false; while (i < 14 && prefix(at[i])) { rep |= at[i] == 0xf2 || at[i] == 0xf3; i++; }
                    if (rep && ((at[i] >= 0xa4 && at[i] <= 0xa7) || (at[i] >= 0xaa && at[i] <= 0xaf))) {
                        // as many iterations as the core has done
                        uint32_t ecx = 0; uc_reg_read(uc, UC_X86_REG_ECX, &ecx);
                        for (int k = 0; k < 100000 && ecx != gpr[1] && !bad; k++) { if (uc_emu_start(uc, base + upc, until, 0, 1)) { puts("unicorn: fault in a string instruction"); bad = true; } uc_reg_read(uc, UC_X86_REG_ECX, &ecx); }
                    }
                    if (hard) {
                    const bool halted = at[0] == 0xf4 && t->s_eip == upc + 1;
                    x = {t->s_vec, t->s_vec, 0, halted ? upc + 1 : upc};
                    if (t->s_vec == 2) { if (!nmi || in_nmi) { puts("NMI that was not asked for, or inside one"); bad = true; } nmi = false; in_nmi = true; nmis++; }
                    else { if ((int)t->s_vec != acked || !if_set()) { printf("interrupt %d: acknowledged %d, IF %d\n", t->s_vec, acked, if_set()); bad = true; } acked = -1; ints++; }
                    if (sti_shadow && at[0] != 0xf4) { puts("interrupt in the shadow of STI"); bad = true; }
                    }
                }
                if (!hard) x = expected[events++];
                if (real_image) {
                    if (t->s_vec != x.delivered || t->s_eip != x.addr) { printf("event %zu: core delivers %d at %08x, expected %d at %08x\n", events, t->s_vec, t->s_eip, x.delivered, x.addr); bad = true; }
                    uint32_t ss = 0, sp = 0, cs = 0, f = 0; uc_reg_read(uc, UC_X86_REG_SS, &ss); uc_reg_read(uc, UC_X86_REG_ESP, &sp); uc_reg_read(uc, UC_X86_REG_CS, &cs); uc_reg_read(uc, UC_X86_REG_EFLAGS, &f);
                    for (uint32_t d : {f, cs, x.addr}) { sp = (sp & 0xffff0000) | ((sp - 2) & 0xffff); um[((ss << 4) + (sp & 0xffff)) & (SIZE - 1)] = d; um[((ss << 4) + ((sp + 1) & 0xffff)) & (SIZE - 1)] = d >> 8; }
                    uint32_t ip = um[4 * x.delivered] | um[4 * x.delivered + 1] << 8, sel = um[4 * x.delivered + 2] | um[4 * x.delivered + 3] << 8;
                    f &= ~(0x200u | 0x100 | 0x40000);
                    uc_reg_write(uc, UC_X86_REG_CS, &sel); uc_reg_write(uc, UC_X86_REG_ESP, &sp); uc_reg_write(uc, UC_X86_REG_EFLAGS, &f);
                    base = sel << 4; upc = ip; sti_shadow = false;
                } else {
                sti_shadow = false;
                auto has_err = [&](uint32_t n) { return t->s_ev != 3 && (n == 8 || (n >= 10 && n <= 14)); };
                if (t->s_vec != x.delivered || t->s_eip != x.addr || (has_err(x.delivered) && t->s_err != x.err)) {
                    printf("event %zu: core delivers %d error %x address %08x, expected %d error %x address %08x\n", events - 1,
                           t->s_vec, t->s_err, t->s_eip, x.delivered, x.err, x.addr); bad = true;
                } else {
                    uc_engine *w = clone(uc); Exc exc; uc_hook hook;
                    uc_hook_add(w, &hook, UC_HOOK_INTR, (void *)on_exception, &exc, 1, 0);
                    uint8_t at[16]; code(base + upc, at);
                    bool intn = at[0] == 0xcc || at[0] == 0xcd;
                    // An invalid opcode comes back as an error and not through the hook
                    // A fetch from a page that is not there is checked in the table
                    // itself: Unicorn turns it into a double fault
                    if (hard || unchecked) { exc.n = x.raised; exc.eip = x.addr; uc_reg_read(uc, UC_X86_REG_CR2, &exc.cr2); }
                    else {
                    uint32_t pte = 0; if (ctl & 1) memcpy(&pte, &um[0x201000 + 4 * (upc >> 12 & 1023)], 4);
                    if ((ctl & 1) && !(pte & 1)) { exc.n = 14; exc.eip = exc.cr2 = upc; }
                    else if (uc_emu_start(w, base + upc, until, 0, 0) == UC_ERR_INSN_INVALID && exc.n < 0) { exc.n = 6; uc_reg_read(w, UC_X86_REG_EIP, &exc.eip); }
                    }
                    if (exc.n != (int)x.raised || (exc.eip != x.addr && !(at[0] == 0xcd && exc.eip == x.addr + 2))) {
                        printf("event %zu: reference raises %d at %08x, expected %d at %08x\n", events - 1, exc.n, exc.eip, x.raised, x.addr); bad = true;
                    } else {                     // deliver it
                        uint32_t cs = 0, ss = 0, esp = 0, cr2 = exc.cr2; uc_x86_mmr idtr, gdtr, tr;
                        uc_reg_read(w, UC_X86_REG_CS, &cs); uc_reg_read(w, UC_X86_REG_SS, &ss); uc_reg_read(w, UC_X86_REG_ESP, &esp);
                        uc_reg_read(w, UC_X86_REG_EFLAGS, &uf); uc_reg_read(w, UC_X86_REG_IDTR, &idtr); uc_reg_read(w, UC_X86_REG_GDTR, &gdtr); uc_reg_read(w, UC_X86_REG_TR, &tr);
                        auto pa = [&](uint32_t la) { return translate(um, cr3, ctl, la) & (SIZE - 1); };
                        auto rd = [&](uint32_t la) { uint32_t r = 0; for (int j = 0; j < 4; j++) r |= um[pa(la + j)] << 8 * j; return r; };
                        uint32_t lo = rd(idtr.base + 8 * x.delivered), hi = rd(idtr.base + 8 * x.delivered + 4), target = (hi & 0xffff0000) | (lo & 0xffff);
                        auto accessed = [&](uint32_t sel) { um[pa(gdtr.base + (sel & ~7) + 5)] |= 1; };
                        uint32_t nsp = esp;
                        auto push = [&](uint32_t d) { nsp -= 4; for (int j = 0; j < 4; j++) um[pa(nsp + j)] = d >> 8 * j; };
                        accessed(lo >> 16);
                        if (cs & 3) { uint32_t ss0 = rd(tr.base + 8) & 0xffff; nsp = rd(tr.base + 4); accessed(ss0); push(ss); push(esp); }
                        bool software = hard || (intn && x.delivered == x.raised);   // neither sets RF
                        push(uf | resume_flag | (!software && x.delivered != 8 ? 0x10000 : 0)); push(cs); push(x.addr); if (has_err(x.delivered)) push(x.err);
                        resume_flag = 0;
                        uc_close(uc); uc = open_emulator(); setup_segments(uc);
                        uc_x86_mmr mm;
                        for (int r : {UC_X86_REG_GDTR, UC_X86_REG_IDTR, UC_X86_REG_TR}) { uc_reg_read(w, r, &mm); uc_reg_write(uc, r, &mm); }
                        for (int r : {UC_X86_REG_CR4, UC_X86_REG_CR3, UC_X86_REG_CR0}) { uc_reg_read(w, r, &v); uc_reg_write(uc, r, &v); }
                        if (!hard && (x.delivered == 14 || x.raised == 14)) ref_cr2 = cr2;
                        for (int r : R) { uc_reg_read(w, r, &v); uc_reg_write(uc, r, &v); }
                        uc_reg_write(uc, UC_X86_REG_ESP, &nsp);
                        {   // the stack of the handler, and the data segments as they were
                            uint32_t nss = cs & 3 ? rd(tr.base + 8) & 0xffff : ss, ncs = lo >> 16;
                            if (uc_reg_write(uc, UC_X86_REG_CS, &ncs) || uc_reg_write(uc, UC_X86_REG_SS, &nss)) { puts("cannot load CS or SS"); exit(2); }
                            copy_data_segments(w, uc);
                        }
                        uf &= ~(0x100u | 0x4000 | 0x10000 | 0x20000); if (!(hi & 0x100)) uf &= ~0x200u;
                        uc_reg_write(uc, UC_X86_REG_EFLAGS, &uf);
                        upc = target;
                    }
                    uc_close(w);
                }
                }
            }
            if (!bad && fp_image && !check_fp()) bad = true;
            if (!bad) {
                newins = true; n++;
                if (verbose) printf("%7lu system work, on at %08x\n", (unsigned long)clk, upc);
                uc_reg_read(uc, UC_X86_REG_EFLAGS, &uf);
                if ((uf ^ fl) & ARITH) { printf("flags after system work: core %03x reference %03x\n", fl, uf & ARITH); bad = true; }
                for (int j = 0; j < 8; j++) { uc_reg_read(uc, R[j], &v); if (v != gpr[j]) { printf("%s after system work, on at %08x: core %08x reference %08x\n", RN[j], upc, gpr[j], v); bad = true; } }
            }
        }
        for (int k = 0; k < 3 && !bad; k++) if (t->t_v >> k & 1) {
            if (prof) { Pr &q = pr[t->t_eip[k]]; q.clk += clk - last; q.n += t->t_end >> k & 1; q.bad += t->t_bad >> k & 1; }
            last = clk; uops++; ops++;
            if (t->t_br >> k & 1) { brs++; bads += t->t_bad >> k & 1; }
            if (newins && hidden) {
                uint32_t page = (hidden & 0xfff) / (ctl & 8 ? 8 : 4);
                if ((base + t->t_eip[k]) >> 12 == page) { printf("eip: core retires %08x in a missing page\n", t->t_eip[k]); bad = true; break; }
            }
            if (newins && !free_) {
                if (t->t_eip[k] != upc) { printf("eip: core %08x reference %08x\n", t->t_eip[k], upc); bad = true; break; }
                newins = false;
            }
            uint32_t d = t->t_d[k]; int r = t->t_r >> 5 * k & 31, sz = t->t_sz >> 2 * k & 3, f6 = t->t_f >> 6 * k & 63, fw = t->t_fw >> 2 * k & 3;
            if (t->t_dv >> k & 1) {
                if (t->t_hi >> k & 1) gpr[r] = (gpr[r] & ~0xff00) | (d & 0xff) << 8;
                else { uint32_t m = sz == 0 ? 0xff : sz == 1 ? 0xffff : ~0u; gpr[r] = (gpr[r] & ~m) | (d & m); }
            }
            if (fw & 1) fl = (fl & ~CF) | (unpack(f6) & CF);
            if (fw & 2) fl = (fl & CF) | (unpack(f6) & ~CF);
            if (!(t->t_end >> k & 1)) continue;
            if (free_) {
                retired_ip[n % 16] = t->t_eip[k];
                if (verbose && !(n % 100000))
                    fprintf(stderr, "clock %lu instruction %lu EIP %08x\n", (unsigned long)clk,
                            (unsigned long)n, t->t_eip[k]);
                n++;
                continue;
            }
            uint8_t p[16]; code(base + upc, p);
            int i = 0; bool rep = false; while (i < 14 && prefix(p[i])) { rep |= p[i] == 0xf2 || p[i] == 0xf3; i++; }
            uint8_t o = p[i]; rep &= (o >= 0xa4 && o <= 0xa7) || (o >= 0xaa && o <= 0xaf);
            if (rep && !(t->t_bad >> k & 1)) { resume_flag = 0x10000u; newins = false; continue; }      // one iteration
            resume_flag = 0;
            uint32_t ecx, v, uf; uc_reg_read(uc, UC_X86_REG_ECX, &ecx);
            uint32_t un = undefined_flags(p, ecx, mode == 32), pc0 = upc;
            char s[100]; snprintf(s, sizeof s, "%08x: %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x", upc, p[0], p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9]);
            hist[n % 16] = s; if (verbose) printf("%7lu %2d %s\n", (unsigned long)clk, ops, s);
            ops = 0;
            // Unicorn 2.1.4 computes SF and PF of a locked NEG from the operand
            // instead of the result: let it run without the prefix
            int lk = -1; for (int j = 0; j < i; j++) if (p[j] == 0xf0) lk = j;
            if (!((o | 1) == 0xf7 && (p[i + 1] >> 3 & 7) == 3)) lk = -1;
            uint64_t la = base + pc0; auto put = [&](uint8_t b) { uc_mem_write(uc, translate(um, cr3, ctl, la + lk), &b, 1); uc_ctl_remove_cache(uc, la, la + 16); };
            if (lk >= 0) put(0xf2);                 // no meaning for NEG, unlike a segment prefix
            // C0, C2 and C3 are undefined after FSQRT, FINCSTP and FDECSTP (V2);
            // Unicorn changes them
            const bool fsqrt = fp_image && o == 0xd9 && (p[i + 1] == 0xfa || p[i + 1] == 0xf6 || p[i + 1] == 0xf7); uint32_t sw0 = 0;
            if (fsqrt) uc_reg_read(uc, UC_X86_REG_FPSW, &sw0);
            do {
                uc_err e = uc_emu_start(uc, base + upc, until, 0, 1);
                // A jump into a missing page has been done when Unicorn reports the
                // fault of that page. The second emulator checks the fault later
                if (e) { uint32_t x = 0; uc_reg_read(uc, UC_X86_REG_EIP, &x); if (!(exc_image && x != upc)) { printf("unicorn: %s\n", uc_strerror(e)); bad = true; break; } }
                uc_reg_read(uc, UC_X86_REG_EIP, &upc);
            } while (rep && upc == pc0);
            if (lk >= 0) put(0xf0);
            // FCOMI clears OF, SF and AF on an Intel processor; Unicorn keeps them
            if (fp_image && (o == 0xdb || o == 0xdf) && p[i + 1] >= 0xe8 && p[i + 1] <= 0xf7) {
                uint32_t f = 0; uc_reg_read(uc, UC_X86_REG_EFLAGS, &f); f &= ~(OF | SF | AF); uc_reg_write(uc, UC_X86_REG_EFLAGS, &f);
            }
            if (fsqrt) { uint32_t sw = 0; uc_reg_read(uc, UC_X86_REG_FPSW, &sw); sw = (sw & ~0x4500u) | (sw0 & 0x4500); uc_reg_write(uc, UC_X86_REG_FPSW, &sw); }
            n++; newins = true; sti_shadow = false; if (bad) break;
            uc_reg_read(uc, UC_X86_REG_EFLAGS, &uf);
            if ((uf ^ fl) & ARITH & ~un) { printf("flags: core %03x reference %03x undefined %03x\n", fl, uf & ARITH, un); bad = true; }
            if (un) { v = (uf & ~un) | (fl & un); uc_reg_write(uc, UC_X86_REG_EFLAGS, &v); }
            for (int j = 0; j < 8; j++) { uc_reg_read(uc, R[j], &v); if (v != gpr[j]) { printf("%s: core %08x reference %08x\n", RN[j], gpr[j], v); bad = true; } }
        }
        if (clk - last > stall_limit && !(irq_on && if_set())) { printf("nothing retired for %llu clocks\n", (unsigned long long)stall_limit); bad = true; }
        edge();
        if (ack) intr = false;
    }
    if (tty) putchar('\n');
    if (!free_ && events != expected.size()) { printf("%zu of %zu expected exceptions; halted %d vector %x at %08x\n", events, expected.size(), t->halted, t->vector, t->vector_eip); bad = true; }
    if (!bad && !free_ && fp_image) { tick(); edge(); if (!check_fp()) bad = true; }      // a tick without an edge would lose a chunk
    uint64_t c1 = clk;
    t->clk = 0; t->eval();
    if (!bad && !free_ && (ctl & 1) && t->halted && t->vector == 14) {
        // The same instruction has to fault in the emulator
        if (hidden) memcpy(&um[hidden], &entry, 4);
        if (t->vector_eip != upc) { printf("page fault at %08x, reference %08x\n", t->vector_eip, upc); bad = true; }
        else {
            // Unicorn 2.1.4 returns from a single step into a fault without a
            // word, and keeps doing so. A second emulator with the same memory
            // and registers runs without a count, up to its first exception
            uc_engine *u2 = open_emulator(); Exc exc; uc_hook hook;
            uint32_t v;
            for (int r : R) { uc_reg_read(uc, r, &v); uc_reg_write(u2, r, &v); }
            uc_reg_read(uc, UC_X86_REG_EFLAGS, &v); uc_reg_write(u2, UC_X86_REG_EFLAGS, &v);
            uc_hook_add(u2, &hook, UC_HOOK_INTR, (void *)on_exception, &exc, 1, 0);
            uc_emu_start(u2, base + upc, until, 0, 0);
            if (exc.n != 14 || exc.eip != upc) { printf("page fault at %08x (cr2 %08x error %x), reference: exception %d at %08x\n", upc, t->cr2, t->pf_err, exc.n, exc.eip); bad = true; }
            else if (exc.cr2 != t->cr2) { printf("cr2: core %08x reference %08x at %08x\n", t->cr2, exc.cr2, upc); bad = true; }
            else faulted = true;
        }
    }
    if (legacy_service && (ferr_clocks < 64 || !t->ferr_n)) {
        printf("legacy x87 service: FERR# low for %u clocks, final pin %u\n", ferr_clocks, t->ferr_n);
        bad = true;
    }
    if (!bad && !faulted && !(t->halted && (t->vector & 0x200))) { printf("stopped: vector %x at %08x\n", t->vector, t->vector_eip); bad = true; }
    if (snoop_vector && delivered != 1) {
        printf("FAIL: expected one interrupt, got %d\n", delivered);
        bad = true;
    }
    if (snoop_line != UINT64_MAX && snoop != Answered) {
        puts("FAIL: requested snoop did not complete");
        bad = true;
    }
    if (!bad && expected_hlt != UINT64_MAX &&
        (faulted || t->vector != 0x200 || t->vector_eip != expected_hlt)) {
        printf("expected HLT at %08x, got vector %x at %08x\n", unsigned(expected_hlt), t->vector, t->vector_eip);
        bad = true;
    }
    if (!bad && !faulted && !free_ && t->vector_eip != upc) { printf("HLT at %08x, reference %08x\n", t->vector_eip, upc); bad = true; }
    if (bad) {
        printf("FAIL %s after %lu instructions, clock %lu\n", image, (unsigned long)n, (unsigned long)clk);
        for (uint64_t i = n < 10 ? 0 : n - 10; i < n; i++) {
            if (free_) printf("retired EIP %08x\n", retired_ip[i % 16]);
            else puts(hist[i % 16].c_str());
        }
        return 1;
    }
    for (int i = 0; i < 200 || !t->sb_empty || db || !dq.empty(); i++) { if (i > 100000) { puts("FAIL: the store buffer does not drain"); return 1; } tick(); edge(); }
    // Read the modified lines out with snoops. Only a line that has been asked for can be in a cache
    for (uint64_t line : touched) {
        bool taken = false;
        for (int k = 0; ; k++) {
            if (k > 1000) { puts("FAIL: a snoop is not answered"); return 1; }
            tick(); t->sn_v = !taken; t->sn_inv = 1; t->sn_pa = line << 5; t->eval();
            if (t->sn_ready) taken = true;
            const bool done = t->sn_done;
            if (done && t->sn_hitm) memcpy(&mem[(line << 5) & (SIZE - 1)], &t->sn_d, 32);
            edge();
            if (done) break;
        }
        t->sn_v = 0;
    }
    for (auto &q : pr) printf("%08x %8lu %8lu %8lu\n", q.first, (unsigned long)q.second.clk, (unsigned long)q.second.n, (unsigned long)q.second.bad);
    int diff = 0;
    if (hidden) memcpy(&um[hidden], &entry, 4);
    // Accessed bits (bit 5 of an entry) in the table pages: the core's include the emulator's
    uint32_t lo = 0, hi = 0; memcpy(&lo, &mem[0xfff0], 4); memcpy(&hi, &mem[0xfff4], 4);
    if (!free_) for (size_t i = lo; i < hi; i += (ctl & 8 ? 8 : 4)) if ((mem[i] | um[i]) & 0x20) {
        if (um[i] & ~mem[i] & 0x20) { printf("accessed bit at %06zx only in the reference\n", i); diff++; }
        um[i] = (um[i] & ~0x20) | (mem[i] & 0x20);
    }
    if (!free_) for (size_t i = 0; i < SIZE; i++) if (mem[i] != um[i] && diff++ < 5) printf("memory %06zx: core %02x reference %02x\n", i, mem[i], um[i]);
    if (diff) { printf("FAIL %s: %d bytes of memory differ\n", image, diff); return 1; }
    if (stages) for (int k = 0; k < 2; k++) {
        printf(k ? "stages after an unknown branch:" : "stages after a misprediction:");
        for (int i = 0; i < 12; i++) printf(" %d", (int)(reinterpret_cast<uint8_t *>(&t->t_stage)[12 * k + i]));
        printf("\n");
    }
    if (irq_image) printf("interrupts: %zu taken, %zu NMI\n", ints, nmis);
    if (faulted) printf("page fault: cr2 %08x error %x at %08x\n", t->cr2, t->pf_err, t->vector_eip);
    if (dual_mmx) printf("Dual MMX issue clocks: %u\n", dual_mmx);
    printf("PASS %s: %lu instructions, %lu micro-ops, %lu clocks, %.2f per clock, %lu branches, %lu mispredicted, %lu+%lu misses\n", image, (unsigned long)n, (unsigned long)uops, (unsigned long)c1,
           double(n) / c1, (unsigned long)brs, (unsigned long)bads, (unsigned long)miss, (unsigned long)imiss);
    return 0;
}
