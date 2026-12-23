// Runs a program image on the K5 and compares every retired instruction
// with the Unicorn emulator (QEMU's x86 translator), an implementation
// independent of this design. Comparison starts when the K5 reaches the
// start address and ends at HLT; then the memories are compared.
#include <fstream>
#include <unicorn/unicorn.h>
#include "k5_bus.h"

static const int R[8] = {UC_X86_REG_EAX, UC_X86_REG_ECX, UC_X86_REG_EDX, UC_X86_REG_EBX, UC_X86_REG_ESP, UC_X86_REG_EBP, UC_X86_REG_ESI, UC_X86_REG_EDI};
static const char *RN[8] = {"eax", "ecx", "edx", "ebx", "esp", "ebp", "esi", "edi"};
static const int SR[6] = {UC_X86_REG_ES, UC_X86_REG_CS, UC_X86_REG_SS, UC_X86_REG_DS, UC_X86_REG_FS, UC_X86_REG_GS};

enum : uint32_t { CF = 1, PF = 4, AF = 16, ZF = 64, SF = 128, OF = 0x800, ARITH = 0x8d5 };

// Flags the instruction leaves undefined
static uint32_t undefined_flags(const uint8_t *p, uint32_t ecx, bool a32) {
    int i = 0;
    while (i < 14 && (p[i] == 0x66 || p[i] == 0x67 || p[i] == 0xf0 || p[i] == 0xf2 || p[i] == 0xf3 || p[i] == 0x26 || p[i] == 0x2e || p[i] == 0x36 ||
                      p[i] == 0x3e || p[i] == 0x64 || p[i] == 0x65)) i++;
    const uint8_t *o = p + i;
    uint8_t op = o[0], r = (o[1] >> 3) & 7;
    auto shift = [&](uint32_t n) -> uint32_t {
        n &= 31;
        if (r >= 4) return AF | (n != 1 ? OF : 0) | (n > 8 ? CF : 0);
        return n != 1 ? OF : 0;
    };
    if (op == 0x0f) {
        uint8_t q = o[1];
        if (q == 0xa4 || q == 0xa5 || q == 0xac || q == 0xad) return AF | OF | CF;
        if (q == 0xaf) return SF | ZF | AF | PF;
        if (q == 0xbc || q == 0xbd) return OF | SF | AF | PF | CF;
        if (q == 0xa3 || q == 0xab || q == 0xb3 || q == 0xbb || q == 0xba) return OF | SF | AF | PF;
        return 0;
    }
    if (op == 0x69 || op == 0x6b) return SF | ZF | AF | PF;
    if (op < 0x40 && (op & 7) < 6) { int a = op >> 3; if (a == 1 || a == 4 || a == 6) return AF; }
    if (op >= 0x80 && op <= 0x83 && (r == 1 || r == 4 || r == 6)) return AF;
    if (op == 0x84 || op == 0x85 || op == 0xa8 || op == 0xa9) return AF;
    if (op == 0xf6 || op == 0xf7) { if (r < 2) return AF; if (r == 4 || r == 5) return SF | ZF | AF | PF; if (r >= 6) return ARITH; }
    if (op == 0xc0 || op == 0xc1) {
        int m = o[1] >> 6, rm = o[1] & 7, d = 0;
        for (int k = 0; k < i; k++) if (p[k] == 0x67) a32 = !a32;
        if (m == 1) d = 1;
        else if (m == 2) d = a32 ? 4 : 2;
        else if (m == 0) d = a32 ? (rm == 5 ? 4 : 0) : (rm == 6 ? 2 : 0);
        if (a32 && m != 3 && rm == 4) d += 1 + (m == 0 && (o[2] & 7) == 5 ? 4 : 0);
        return shift(o[2 + d]);
    }
    if (op == 0xd2 || op == 0xd3) return shift(ecx);
    if (op == 0xd0 || op == 0xd1) return shift(1);
    if (op == 0x27 || op == 0x2f) return OF;
    if (op == 0x37 || op == 0x3f) return OF | SF | ZF | PF;
    if (op == 0xd4 || op == 0xd5) return OF | AF | CF;
    return 0;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    coverage_at_exit();
    const char *image = nullptr, *dump = nullptr;     // -dump: no comparison, write the memory at HLT
    uint64_t limit = 3000000, seed = 1;
    int verbose = 0, wt = 0, waits = 0, rnd = 0, x87 = 0, num = 3, den = 2;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-n") limit = strtoull(argv[++i], 0, 10);
        else if (a == "-v") verbose = 1;
        else if (a == "-vv") verbose = 2;
        else if (a == "-wt") wt = 1;
        else if (a == "-w") waits = atoi(argv[++i]);
        else if (a == "-r") { rnd = 1; seed = strtoull(argv[++i], 0, 10); }
        else if (a == "-x87") x87 = 1;
        else if (a == "-dump") dump = argv[++i];
        else if (a == "-ratio") { num = atoi(argv[++i]); den = atoi(argv[++i]); }
        else if (a[0] != '+') image = argv[i];
    }
    if (!image) { puts("usage: lockstep [-r seed] [-w waits] [-wt] image"); return 2; }
    const size_t SIZE = 4 << 20;
    Vtb_k5 *t = new Vtb_k5;
    K5Bus bus(t, SIZE);
    std::ifstream f(image, std::ios::binary);
    std::vector<uint8_t> img((std::istreambuf_iterator<char>(f)), {});
    if (img.size() < 65536 || img.size() > SIZE) { puts("bad image"); return 2; }
    uint32_t start, mode;                // left in the ROM by the generator
    memcpy(&start, &img[0xffe0], 4); memcpy(&mode, &img[0xffe4], 4);
    // The first 64 Kbytes are the ROM with the reset vector, the rest loads at 64 Kbytes.
    bus.rom.assign(img.begin(), img.begin() + 65536);
    memcpy(&bus.mem[65536], &img[65536], img.size() - 65536);
    bus.waits = waits; bus.writeback = !wt; bus.random_waits = rnd; bus.rng = Rng(seed);
    bus.trace = verbose > 1;
    K5Clock clk(t); clk.num = num; clk.den = den;
    clk.reset(bus);

    uc_engine *uc;
    std::vector<uint8_t> umem(SIZE);
    if (uc_open(UC_ARCH_X86, mode == 32 ? UC_MODE_32 : UC_MODE_16, &uc)) return 2;
    bool cmp = false, bad = false;
    uint64_t n = 0, c0 = 0, c1 = 0, last = 0;
    int tn = 0;
    uint32_t tf[4] = {};
    uint32_t upc = 0;
    std::string hist[16];
    while (clk.core < limit && !bad) {
        clk.tick(bus, [&] { tn = t->t_n; for (int i = 0; i < 4; i++) tf[i] = t->t_fl[i]; });
        if (tn) last = clk.core;
        if (clk.core - last > 20000) { printf("no instruction for 20000 clocks, eip %08x\n", t->eip); bad = true; break; }
        if (dump) {
            if (!t->halted) continue;
            printf("%lu clocks\n", (unsigned long)clk.core);
            for (int i = 0; i < 2000; i++) clk.tick(bus, [] {});
            std::ofstream(dump, std::ios::binary).write((const char *)bus.mem.data(), bus.mem.size());
            return 0;
        }
        if (!cmp && t->base[1] + t->eip == start && tn) {
            cmp = true; c0 = clk.core;
            umem = bus.mem;
            uc_mem_map_ptr(uc, 0, SIZE, UC_PROT_ALL, umem.data());
            uint32_t v = t->cr0; uc_reg_write(uc, UC_X86_REG_CR0, &v);
            if (mode == 32) {
                uc_x86_mmr gd; memset(&gd, 0, sizeof gd); gd.base = 0x10000 - 0x400; gd.limit = 0x3ff;
                uc_reg_write(uc, UC_X86_REG_GDTR, &gd);
            }
            for (int i = 0; i < 6; i++) { uint32_t s = t->sel[i]; if (uc_reg_write(uc, SR[i], &s)) { printf("segment %d %04x eip %08x: %04x %04x %04x %04x %04x %04x\n", i, s, t->eip, t->sel[0], t->sel[1], t->sel[2], t->sel[3], t->sel[4], t->sel[5]); return 2; } }
            for (int i = 0; i < 8; i++) { uint32_t s = t->gpr[i]; uc_reg_write(uc, R[i], &s); }
            v = t->efl; uc_reg_write(uc, UC_X86_REG_EFLAGS, &v);
            uint16_t cw = t->fcw; uc_reg_write(uc, UC_X86_REG_FPCW, &cw);
            upc = t->eip;
            continue;
        }
        if (!cmp || (!tn && !t->halted)) continue;
        for (int k = 0; k < tn; k++) {
            uint32_t ecx; uc_reg_read(uc, UC_X86_REG_ECX, &ecx);
            uint32_t csb = mode == 16 ? t->sel[1] * 16 : 0;
            const uint8_t *p = &umem[(csb + upc) & (SIZE - 1)];
            if (p[0] == 0xf4) { c1 = clk.core; break; }
            uint32_t un = undefined_flags(p, ecx, mode == 32);
            char s[100]; snprintf(s, sizeof s, "%08x: %02x %02x %02x %02x %02x %02x %02x %02x %02x %02x", upc, p[0], p[1], p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9]);
            hist[n % 16] = s;
            if (verbose) printf("%8lu %s\n", (unsigned long)(clk.core - c0), s);
            uc_err e = uc_emu_start(uc, csb + upc, 0xffffffff, 0, 1);
            if (e) { printf("unicorn: %s at %s\n", uc_strerror(e), s); bad = true; break; }
            uc_reg_read(uc, UC_X86_REG_EIP, &upc);
            // REP: one count of the emulator is one iteration
            while ((p[0] == 0xf3 || p[0] == 0xf2 || ((p[0] == 0x66 || p[0] == 0x67) && (p[1] == 0xf3 || p[1] == 0xf2))) && upc == uint32_t(p - &umem[0] - csb)) {
                if (uc_emu_start(uc, csb + upc, 0xffffffff, 0, 1)) { bad = true; break; }
                uc_reg_read(uc, UC_X86_REG_EIP, &upc);
            }
            n++;
            if (bad) break;
            uint32_t v, fl;
            uc_reg_read(uc, UC_X86_REG_EFLAGS, &fl);
            if ((fl ^ tf[k]) & ARITH & ~un) { printf("flags: K5 %03x reference %03x undefined %03x\n", tf[k], fl & ARITH, un); bad = true; break; }
            if (un) { v = (fl & ~un) | (tf[k] & un); uc_reg_write(uc, UC_X86_REG_EFLAGS, &v); }
        }
        if (t->halted && umem[(uint32_t(mode == 16 ? t->sel[1] * 16 : 0) + upc) & (SIZE - 1)] == 0xf4) c1 = clk.core;
        if (c1) break;
        if (t->t_ucode) continue;            // part of the next instruction has retired
        uint32_t v, fl;
        for (int i = 0; i < 8 && !bad; i++) {
            uc_reg_read(uc, R[i], &v);
            if (v != t->gpr[i]) { printf("%s: K5 %08x reference %08x\n", RN[i], t->gpr[i], v); bad = true; }
        }
        uc_reg_read(uc, UC_X86_REG_EFLAGS, &fl);
        if (!bad && (fl ^ t->efl) & (ARITH | 0x400)) { printf("eflags: K5 %08x reference %08x \n", t->efl, fl); bad = true; }
        if (upc != t->eip && !bad) { printf("eip: K5 %08x reference %08x\n", t->eip, upc); bad = true; }
        if (x87) for (int i = 0; i < 8 && !bad; i++) {
            struct { uint64_t m; uint16_t e; } s = {0, 0};
            uc_reg_read(uc, UC_X86_REG_ST0 + i, &s);
            uint64_t m = t->fpm[i];
            if (m != s.m && !(t->ftw >> (2 * (((t->fsw >> 11) + i) & 7)) & 3) ) { printf("st%d: K5 %016lx reference %016lx\n", i, (long)m, (long)s.m); bad = true; }
        }
    }
    if (!cmp) { puts("start address not reached"); bad = true; }
    else if (!c1 && !bad) { puts("clock limit reached"); bad = true; }
    if (bad) {
        printf("FAIL after %lu instructions, clock %lu\n", (unsigned long)n, (unsigned long)clk.core);
        for (uint64_t i = n < 8 ? 0 : n - 8; i < n; i++) puts(hist[i % 16].c_str());
        return 1;
    }
    for (int i = 0; i < 2000; i++) clk.tick(bus, [] {});
    int diff = 0;
    for (size_t i = 65536 - 0x400; i < SIZE; i++) if (bus.mem[i] != umem[i] && diff++ < 5) printf("memory %06zx: K5 %02x reference %02x\n", i, bus.mem[i], umem[i]);
    if (clk.mon.errors) { printf("FAIL %lu protocol errors\n", (unsigned long)clk.mon.errors); return 1; }
    if (diff) { printf("FAIL %d bytes of memory differ\n", diff); return 1; }
    printf("PASS %lu instructions, %lu clocks, IPC %.2f, %lu bus cycles\n", (unsigned long)n, (unsigned long)(c1 - c0), double(n) / (c1 - c0), (unsigned long)bus.cycles);
    return 0;
}
