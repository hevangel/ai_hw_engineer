// Directed bench for the 386 LOADALL (0F 07) of intel_80386_core.
//
// No trace oracle implements the 386 LOADALL, so this bench checks the RTL
// against the table layout of the ArduinoX86 firmware (Loadall386 in
// platformio/ArduinoX86/include/registers.h, revision e3eff752), which is
// how the SingleStepTests captures loaded state into a physical 386EX.
// Each case builds a table at ES:EDI, executes LOADALL, compares every
// loaded field through the state port, then executes instructions that
// depend on the loaded caches: a code fetch through the loaded CS base and a
// data read through the loaded DS base and limit.
#include "Vi386_sys.h"
#include "verilated.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <vector>

static std::vector<uint8_t> mem(1 << 24);
static Vi386_sys *d;
static int specials = 0, spec_addr = -1, txns_after = 0;
static void tick() {
    d->clk = 0; d->eval();
    if (d->req_o && !d->ack_i) {
        if (d->special_o) { ++specials; spec_addr = int(d->addr_o); }
        else if (d->shutdown_o) ++txns_after;
    }
    d->ack_i = d->req_o;
    uint32_t v = 0;
    if (d->req_o && !d->we_o && !d->io_o)
        for (unsigned k = 0; k < d->size_o; ++k) v |= uint32_t(mem[(d->addr_o + k) & 0xFFFFFF]) << (8 * k);
    d->rdata_i = v;
    d->eval();
    if (d->req_o && d->we_o && !d->io_o && !d->special_o)
        for (unsigned k = 0; k < d->size_o; ++k) mem[(d->addr_o + k) & 0xFFFFFF] = uint8_t(d->wdata_o >> (8 * k));
    d->clk = 1; d->eval();
}
static void load(int i, uint32_t v) {
    d->dbg_load_i = 1; d->dbg_idx_i = i; d->dbg_data_i = v; tick(); d->dbg_load_i = 0;
}
static uint32_t f(int i) { return d->dbg_state_o[i]; }
static void w32(uint32_t a, uint32_t v) { for (int k = 0; k < 4; ++k) mem[a + k] = uint8_t(v >> (8 * k)); }
static int run_boundary(int n) {
    for (int c = 0; c < 20000; ++c) { tick(); if (d->boundary_o && --n == 0) return 0; }
    return 1;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    d = new Vi386_sys;
    d->cp_present_i = 0;
    d->rst_n = 0; for (int i = 0; i < 4; ++i) tick(); d->rst_n = 1;
    run_boundary(1);
    int fails = 0, checks = 0;
    for (int tc = 0; tc < 2; ++tc) {
        std::fill(mem.begin(), mem.end(), 0);
        bool prot = tc == 1;
        // Start: real mode, CS:IP = 0100:0000 -> code at 1000h, ES = 0, EDI = 2000h.
        load(11, 0x100); load(17, 0x1000); load(23, 0xFFFF); load(29, 0x10093);
        load(10, 0); load(16, 0); load(22, 0xFFFF); load(28, 0x10093);
        load(8, 0); load(7, 0x2000); load(34, 0); load(56, 0);
        mem[0x1000] = 0x0F; mem[0x1001] = 0x07;
        // Table.
        uint32_t t = 0x2000;
        uint32_t cr0 = prot ? 0x7FFFFFF1u : 0x7FFFFFF0u;
        uint32_t regs[11] = {cr0, 0x00000202u, 0x00000010u, 0x11111111u, 0x22222222u, 0x33333333u,
                             0x00004000u, 0x55555555u, 0x66666666u, 0x77777777u, 0x88888888u};
        for (int i = 0; i < 11; ++i) w32(t + 4 * i, regs[i]);
        w32(t + 0x2C, 0xFFFF0FF1u); w32(t + 0x30, 0x00000405u);          // DR6, DR7
        uint16_t sels[8] = {0x0028, 0x0030, 0x0018, 0x0020, 0x0010, 0x0010, 0x0008, 0x0010}; // TR LDT GS FS DS SS CS ES
        for (int i = 0; i < 8; ++i) w32(t + 0x34 + 4 * i, sels[i]);
        struct C { uint32_t acc, base, lim; };
        // TSS IDT GDT LDT GS FS DS SS CS ES
        uint32_t dsb = 0x00300000u;
        C c[10] = {{0x00008B00, 0x5000, 0x67}, {0x00008000, 0x6000, 0x7FF}, {0x00008000, 0x7000, 0x3F},
                   {0x00008200, 0x8000, 0x1F}, {0x00009300, 0x9000, 0xFFFF}, {0x00009300, 0xA000, 0xFFFF},
                   {0x00C09300u, dsb, 0x000FFFFFu}, {0x00409300, 0x0, 0xFFFFF},
                   {prot ? 0x00409B00u : 0x00009B00u, 0x00200000u, 0xFFFF}, {0x00009300, 0xB000, 0xFFFF}};
        for (int i = 0; i < 10; ++i) { w32(t + 0x54 + 12 * i, c[i].acc); w32(t + 0x58 + 12 * i, c[i].base); w32(t + 0x5C + 12 * i, c[i].lim); }
        // Code at the loaded CS base + EIP: MOV EAX,[0x1234] (A1 imm32 in a
        // 32-bit segment, A1 imm16 otherwise), then NOP.
        uint32_t code = 0x00200000u + 0x10;
        mem[code] = 0xA1;
        if (prot) { w32(code + 1, 0x1234); mem[code + 5] = 0x90; }
        else { mem[code + 1] = 0x34; mem[code + 2] = 0x12; mem[code + 3] = 0x90; }
        w32(dsb + 0x1234, 0xCAFEF00Du);
        int bad = run_boundary(1);
        auto chk = [&](const char *n, uint32_t got, uint32_t exp) {
            ++checks;
            if (got != exp) { ++fails; printf("case %d %-10s got %08x expected %08x\n", tc, n, got, exp); }
        };
        if (bad) { printf("case %d: no boundary after LOADALL\n", tc); ++fails; continue; }
        chk("cr0", f(34), cr0); chk("eflags", f(9), 0x202); chk("eip", f(8), 0x10);
        chk("edi", f(7), 0x11111111); chk("esi", f(6), 0x22222222); chk("ebp", f(5), 0x33333333);
        chk("esp", f(4), 0x4000); chk("ebx", f(3), 0x55555555); chk("edx", f(2), 0x66666666);
        chk("ecx", f(1), 0x77777777); chk("eax", f(0), 0x88888888);
        chk("dr6", f(48), 0xFFFF0FF1); chk("dr7", f(49), 0x405);
        chk("tr", f(44), 0x28); chk("ldtr", f(41), 0x30);
        chk("gs", f(15), 0x18); chk("fs", f(14), 0x20); chk("ds", f(13), 0x10);
        chk("ss", f(12), 0x10); chk("cs", f(11), 0x08); chk("es", f(10), 0x10);
        chk("tr.base", f(45), 0x5000); chk("tr.limit", f(46), 0x67); chk("tr.attr", f(47), 0x1008B);
        chk("idt.base", f(39), 0x6000); chk("idt.limit", f(40), 0x7FF);
        chk("gdt.base", f(37), 0x7000); chk("gdt.limit", f(38), 0x3F);
        chk("ldt.base", f(42), 0x8000); chk("ldt.limit", f(43), 0x1F);
        int segidx[6] = {9, 8, 7, 6, 5, 4};   // cache index in c[] for ES CS SS DS FS GS
        for (int s = 0; s < 6; ++s) {
            const C &e = c[segidx[s]];
            uint32_t attr = 0x10000u | ((e.acc >> 8) & 0xFF) | (e.acc & 0x00C00000u ? ((e.acc >> 22) & 1) << 14 | ((e.acc >> 23) & 1) << 15 : 0);
            char n[16];
            snprintf(n, sizeof n, "seg%d.base", s); chk(n, f(16 + s), e.base);
            snprintf(n, sizeof n, "seg%d.limit", s); chk(n, f(22 + s), e.lim);
            snprintf(n, sizeof n, "seg%d.attr", s); chk(n, f(28 + s), attr);
        }
        // Execute MOV EAX,[1234h] through the loaded caches.
        if (run_boundary(1)) { printf("case %d: no boundary after MOV\n", tc); ++fails; continue; }
        chk("eax(mov)", f(0), prot ? 0xCAFEF00Du : 0x8888F00Du);   // 16-bit form loads AX only
        chk("eip(mov)", f(8), prot ? 0x15 : 0x13);
    }
    printf("LOADALL: %d checks, %d failures\n", checks, fails);
    // Shutdown: protected mode with an empty IDT (limit 0). #UD (0F 0B)
    // cannot be delivered (#GP, benign then contributory), the #GP cannot
    // be delivered (#DF), the #DF cannot be delivered: shutdown, after the
    // shutdown special cycle (byte address 0) and with no bus cycle after it.
    {
        int f0 = fails;
        std::fill(mem.begin(), mem.end(), 0);
        d->rst_n = 0; for (int i = 0; i < 4; ++i) tick(); d->rst_n = 1;
        run_boundary(1);
        load(34, 0x7FFFFFF1u); load(39, 0x6000); load(40, 0);
        load(11, 0x08); load(17, 0x1000); load(23, 0xFFFF); load(29, 0x1009B);
        load(12, 0x10); load(18, 0); load(24, 0xFFFF); load(30, 0x10093);
        load(8, 0); load(4, 0x4000); load(9, 0x2);
        mem[0x1000] = 0x0F; mem[0x1001] = 0x0B;
        specials = 0; spec_addr = -1; txns_after = 0;
        bool sd = false;
        for (int c = 0; c < 20000; ++c) { tick(); if (d->shutdown_o) { sd = true; break; } }
        for (int c = 0; c < 200; ++c) tick();
        ++checks; if (!sd || !d->shutdown_o) { ++fails; printf("shutdown: core not in shutdown\n"); }
        ++checks; if (specials != 1 || spec_addr != 0) { ++fails; printf("shutdown: %d special cycles, last at %d\n", specials, spec_addr); }
        ++checks; if (txns_after) { ++fails; printf("shutdown: %d bus cycles after shutdown\n", txns_after); }
        ++checks; if (f(8) != 0 || f(11) != 0x08) { ++fails; printf("shutdown: CS:EIP moved %04x:%08x\n", f(11), f(8)); }
        printf("SHUTDOWN: 4 checks, %d failures\n", fails - f0);
    }
    delete d;
    return fails ? 1 : 0;
}
