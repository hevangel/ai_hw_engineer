// Runs a program image on the core and compares registers, flags and the
// next address after every instruction with the Unicorn emulator (QEMU's
// x86 translator); at HLT the memories. The second-level cache is a model
// with a fixed or random latency.
//
// lockstep [-l latency] [-r seed] [-n clocks] [-v] [-free] [-prof] [-stages] image
// -stages: clocks from a restart of fetching to each of the twelve stages
// -free: no comparison, only clocks. -prof: clocks before the retirement of each
// instruction, how often it retired and was mispredicted. The image layout is that of gen_int.py.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <map>
#include <random>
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
static uint32_t unpack(uint32_t f) { return (f & 1) | (f & 2) << 1 | (f & 4) << 2 | (f & 8) << 3 | (f & 16) << 3 | (f & 32) << 6; }

int main(int argc, char **argv) {
    const char *image = nullptr; uint64_t limit = 20000000; int lat = 4, verbose = 0, rnd = 0, seed = 1; bool free_ = false, prof = false, stages = false;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-l") lat = atoi(argv[++i]); else if (a == "-r") { rnd = 1; seed = atoi(argv[++i]); } else if (a == "-n") limit = strtoull(argv[++i], 0, 10);
        else if (a == "-v") verbose = 1; else if (a == "-free") free_ = true; else if (a == "-prof") prof = true; else if (a == "-stages") stages = true; else image = argv[i];
    }
    std::mt19937 rng(seed);
    const size_t SIZE = 4 << 20; std::vector<uint8_t> mem(SIZE), um;
    std::ifstream f(image ? image : "", std::ios::binary);
    f.read((char *)mem.data(), SIZE); size_t got = f.gcount(); if (got < 65536) { puts("bad image"); return 2; }
    uint32_t start, mode; memcpy(&start, &mem[0xffe0], 4); memcpy(&mode, &mem[0xffe4], 4);
    um = mem;
    uint32_t base = mode == 32 ? 0 : 0x10000, upc = start - base;
    uc_engine *uc; if (uc_open(UC_ARCH_X86, mode == 32 ? UC_MODE_32 : UC_MODE_16, &uc) || uc_ctl_set_cpu_model(uc, UC_CPU_X86_PENTIUM3)) return 2;
    uc_mem_map_ptr(uc, 0, SIZE, UC_PROT_ALL, um.data());
    if (mode == 16) {
        const int seg[6] = {UC_X86_REG_CS, UC_X86_REG_DS, UC_X86_REG_ES, UC_X86_REG_SS, UC_X86_REG_FS, UC_X86_REG_GS}, off[6] = {0, 0, 0x10, 0x20, 0x30, 0x40};
        for (int j = 0; j < 6; j++) { uint32_t v = (base >> 4) + off[j]; uc_reg_write(uc, seg[j], &v); }
    }
    { uint32_t v = 2; uc_reg_write(uc, UC_X86_REG_EFLAGS, &v); v = 0; for (int r : R) uc_reg_write(uc, r, &v); }

    Vtb_core *t = new Vtb_core;
    struct Rq { int id; uint64_t pa; uint64_t due; }; std::deque<Rq> dq, iq; Rq dc{}, ic{}; int db = 0, ib = 0, ops = 0;
    uint64_t clk = 0, n = 0, uops = 0, last = 0, miss = 0, imiss = 0, bads = 0, brs = 0;
    struct Pr { uint64_t clk, n, bad; }; std::map<uint32_t, Pr> pr;
    uint32_t gpr[8] = {}, fl = 0; bool newins = true, bad = false; std::string hist[16];
    auto wait = [&] { return rnd ? rng() % 20 + 1 : (unsigned)lat; };
    auto tick = [&] {                             // memory side at the falling edge, then one clock
        t->clk = 0; t->rs_v = 0; t->irs_v = 0;
        if (!db && !dq.empty() && dq.front().due <= clk) { dc = dq.front(); dq.pop_front(); db = 4; }
        if (db) { t->rs_v = 1; t->rs_id = dc.id; t->rs_chunk = ((dc.pa >> 3) & 3) ^ (4 - db); memcpy(&t->rs_d, &mem[(dc.pa & (SIZE - 32)) + 8 * t->rs_chunk], 8); db--; }
        if (!ib && !iq.empty() && iq.front().due <= clk) { ic = iq.front(); iq.pop_front(); ib = 4; }
        if (ib) { t->irs_v = 1; t->irs_chunk = ((ic.pa >> 3) & 3) ^ (4 - ib); memcpy(&t->irs_d, &mem[(ic.pa & (SIZE - 32)) + 8 * t->irs_chunk], 8); ib--; }
        t->rq_ready = !rnd || rng() % 4; t->irq_ready = !rnd || rng() % 4; t->ev_ready = !rnd || rng() % 4;
        t->eval();
        if (t->rst_n) {
            if (t->rq_v && t->rq_ready) { dq.push_back({t->rq_id, t->rq_pa, clk + wait()}); miss++; }
            if (t->irq_v && t->irq_ready) { iq.push_back({0, t->irq_pa, clk + wait()}); imiss++; }
            if (t->ev_v && t->ev_ready) memcpy(&mem[t->ev_pa & (SIZE - 1)], &t->ev_d, 32);
        }
    };
    auto edge = [&] { t->clk = 1; t->eval(); clk++; };
    t->rst_n = 0; t->mode32 = mode == 32; t->base = base; t->rst_eip = upc; t->sn_v = 0;
    for (int i = 0; i < 3; i++) { tick(); edge(); }
    t->rst_n = 1; clk = 0;
    while (!t->halted && clk < limit && !bad) {
        tick();
        for (int k = 0; k < 3 && !bad; k++) if (t->t_v >> k & 1) {
            if (prof) { Pr &q = pr[t->t_eip[k]]; q.clk += clk - last; q.n += t->t_end >> k & 1; q.bad += t->t_bad >> k & 1; }
            last = clk; uops++; ops++;
            if (t->t_br >> k & 1) { brs++; bads += t->t_bad >> k & 1; }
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
            if (free_) { n++; continue; }
            const uint8_t *p = &um[(base + upc) & (SIZE - 1)];
            int i = 0; bool rep = false; while (i < 14 && prefix(p[i])) { rep |= p[i] == 0xf2 || p[i] == 0xf3; i++; }
            uint8_t o = p[i]; rep &= (o >= 0xa4 && o <= 0xa7) || (o >= 0xaa && o <= 0xaf);
            if (rep && !(t->t_bad >> k & 1)) { newins = false; continue; }      // one iteration
            uint32_t ecx, v, uf; uc_reg_read(uc, UC_X86_REG_ECX, &ecx);
            uint32_t un = undefined_flags(p, ecx, mode == 32), pc0 = upc;
            char s[100]; snprintf(s, sizeof s, "%08x: %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x", upc, p[0], p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9]);
            hist[n % 16] = s; if (verbose) printf("%7lu %2d %s\n", (unsigned long)clk, ops, s);
            ops = 0;
            // Unicorn 2.1.4 computes SF and PF of a locked NEG from the operand
            // instead of the result: let it run without the prefix
            int lk = -1; for (int j = 0; j < i; j++) if (p[j] == 0xf0) lk = j;
            if (!((o | 1) == 0xf7 && (p[i + 1] >> 3 & 7) == 3)) lk = -1;
            uint64_t la = base + pc0; auto put = [&](uint8_t b) { uc_mem_write(uc, la + lk, &b, 1); uc_ctl_remove_cache(uc, la, la + 16); };
            if (lk >= 0) put(0xf2);                 // no meaning for NEG, unlike a segment prefix
            do {
                uc_err e = uc_emu_start(uc, base + upc, 0xffffffff, 0, 1);
                if (e) { printf("unicorn: %s\n", uc_strerror(e)); bad = true; break; }
                uc_reg_read(uc, UC_X86_REG_EIP, &upc);
            } while (rep && upc == pc0);
            if (lk >= 0) put(0xf0);
            n++; newins = true; if (bad) break;
            uc_reg_read(uc, UC_X86_REG_EFLAGS, &uf);
            if ((uf ^ fl) & ARITH & ~un) { printf("flags: core %03x reference %03x undefined %03x\n", fl, uf & ARITH, un); bad = true; }
            if (un) { v = (uf & ~un) | (fl & un); uc_reg_write(uc, UC_X86_REG_EFLAGS, &v); }
            for (int j = 0; j < 8; j++) { uc_reg_read(uc, R[j], &v); if (v != gpr[j]) { printf("%s: core %08x reference %08x\n", RN[j], gpr[j], v); bad = true; } }
        }
        if (clk - last > 3000) { printf("nothing retired for 3000 clocks\n"); bad = true; }
        edge();
    }
    uint64_t c1 = clk;
    t->clk = 0; t->eval();
    if (!bad && !(t->halted && (t->vector & 0x200))) { printf("stopped: vector %x at %08x\n", t->vector, t->vector_eip); bad = true; }
    if (!bad && !free_ && t->vector_eip != upc) { printf("HLT at %08x, reference %08x\n", t->vector_eip, upc); bad = true; }
    if (bad) {
        printf("FAIL %s after %lu instructions, clock %lu\n", image, (unsigned long)n, (unsigned long)clk);
        for (uint64_t i = n < 10 ? 0 : n - 10; i < n; i++) puts(hist[i % 16].c_str());
        return 1;
    }
    for (int i = 0; i < 200 || !t->sb_empty || db || !dq.empty(); i++) { if (i > 100000) { puts("FAIL: the store buffer does not drain"); return 1; } tick(); edge(); }
    for (size_t a = 0; a < SIZE; a += 32) {       // read the modified lines out with snoops
        tick(); t->sn_v = 1; t->sn_inv = 1; t->sn_pa = a; t->eval();
        if (t->sn_hitm) memcpy(&mem[a], &t->sn_d, 32);
        edge(); t->sn_v = 0;
    }
    for (auto &q : pr) printf("%08x %8lu %8lu %8lu\n", q.first, (unsigned long)q.second.clk, (unsigned long)q.second.n, (unsigned long)q.second.bad);
    int diff = 0;
    if (!free_) for (size_t i = 0; i < SIZE; i++) if (mem[i] != um[i] && diff++ < 5) printf("memory %06zx: core %02x reference %02x\n", i, mem[i], um[i]);
    if (diff) { printf("FAIL %s: %d bytes of memory differ\n", image, diff); return 1; }
    if (stages) for (int k = 0; k < 2; k++) {
        printf(k ? "stages after an unknown branch:" : "stages after a misprediction:");
        for (int i = 0; i < 12; i++) printf(" %d", (int)(reinterpret_cast<uint8_t *>(&t->t_stage)[12 * k + i]));
        printf("\n");
    }
    printf("PASS %s: %lu instructions, %lu micro-ops, %lu clocks, %.2f per clock, %lu branches, %lu mispredicted, %lu+%lu misses\n", image, (unsigned long)n, (unsigned long)uops, (unsigned long)c1,
           double(n) / c1, (unsigned long)brs, (unsigned long)bads, (unsigned long)miss, (unsigned long)imiss);
    return 0;
}
