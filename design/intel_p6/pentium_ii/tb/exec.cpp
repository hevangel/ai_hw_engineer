#include "Vp2_mmx_exec.h"
#include "native.h"
#include <cstdio>
#include <cstdlib>
#include <random>

static Vp2_mmx_exec dut;

static void require(bool ok, const char *what) {
    if (!ok) {
        std::fprintf(stderr,"FAIL %s, opcode=%02x modrm=%02x imm=%02x retire=%d fault=%d\n",
                     what, dut.opcode, dut.modrm, dut.imm, dut.retire, dut.fault);
        std::exit(1);
    }
}

static void unchanged() {
    require(!dut.fp_we && !dut.store_we && !dut.gpr_we &&
            dut.next_status == dut.status && dut.next_empty == dut.empty, "state changed");
}

static uint64_t data() {
    return dut.write_data[0] | (uint64_t(dut.write_data[1]) << 32);
}

// FXSAVE is a host observation tool. Its payload slots are logical ST(i),
// while the abridged tag bits use physical numbers.
struct alignas(16) Image {
    uint16_t control, status;
    uint8_t tags, reserved[27];
    uint32_t st[8][4];
    uint8_t rest[352];
};
static_assert(sizeof(Image) == 512);

static void context() {
    Image saved, before, moved, added, stored, cleared;
    uint64_t value;
    asm volatile(
        "fxsave %0\n\tfninit\n\tfldpi\n\tfldz\n\tfxsave %1\n\t"
        "movq %%mm7, %%mm3\n\tfxsave %2\n\t"
        "paddb %%mm7, %%mm3\n\tfxsave %3\n\t"
        "movq %%mm3, %6\n\tfxsave %4\n\temms\n\tfxsave %5\n\tfxrstor %0"
        : "=m"(saved), "=m"(before), "=m"(moved), "=m"(added),
          "=m"(stored), "=m"(cleared), "=m"(value) : : "memory");
    dut.em = dut.ts = dut.pending_mf = 0;
    dut.retire = 1;
    dut.status = before.status;
    dut.empty = uint8_t(~before.tags);
    unsigned top = before.status >> 11 & 7;
    require(top == 6 && before.tags == 0xc0, "native x87 setup");
    uint16_t high[8];
    for (unsigned i = 0; i < 8; ++i) {
        auto slot = before.st[(i+8-top)%8];
        dut.mm[2*i] = slot[0];
        dut.mm[2*i+1] = slot[1];
        high[i] = uint16_t(slot[2]);
    }
    auto step = [&](unsigned op, unsigned m, const Image &after) {
        dut.opcode = op;
        dut.modrm = m;
        dut.eval();
        require(!dut.fault && dut.next_status == after.status &&
                dut.next_empty == uint8_t(~after.tags), "native x87 environment");
        if (dut.fp_we) {
            dut.mm[2*dut.dst] = dut.write_data[0];
            dut.mm[2*dut.dst+1] = dut.write_data[1];
            high[dut.dst] = uint16_t(dut.write_data[2]);
        }
        dut.status = dut.next_status;
        dut.empty = dut.next_empty;
        for (unsigned i = 0; i < 8; ++i) {
            require(dut.mm[2*i] == after.st[i][0] && dut.mm[2*i+1] == after.st[i][1]
                    && high[i] == uint16_t(after.st[i][2]), "native x87 physical slot");
        }
    };
    step(0x6f, 0xdf, moved);
    step(0xfc, 0xdf, added);
    step(0x7f, 0x18, stored);
    require(value != 0 && dut.store_we && data() == value, "native store");
    step(0x77, 0, cleared);
    std::puts("PASS native x87 alias, MMX write, store and EMMS sequence");
}

int main() {
    context();
    std::mt19937_64 rng(423);
    uint64_t regs[8];
    unsigned accepted = 0, shifts = 0, loads = 0, stores = 0;
    for (unsigned op = 0; op < 256; ++op) for (unsigned m = 0; m < 256; ++m) {
        dut.opcode = op;
        dut.modrm = m;
        dut.status = rng();
        dut.empty = rng();
        dut.gpr = rng();
        dut.load_data = rng();
        for (unsigned i = 0; i < 8; ++i) {
            regs[i] = rng();
            dut.mm[2*i] = uint32_t(regs[i]);
            dut.mm[2*i+1] = regs[i] >> 32;
        }
        unsigned r = m/8 % 8, rm = m%8;
        bool mem = m < 192;
        uint64_t src = mem ? dut.load_data : regs[rm], expected = 0;
        bool legal = native(op, regs[r], src, expected);
        bool out = op == 0x7e || op == 0x7f;
        bool to_gpr = op == 0x7e && !mem;
        unsigned dst = out ? rm : r;
        unsigned shift = 0;
        switch (op) {
            case 0x6e: legal = true; expected = mem ? uint32_t(src) : dut.gpr; break;
            case 0x6f: legal = true; expected = src; break;
            case 0x7e: legal = true; expected = uint32_t(regs[r]); break;
            case 0x7f: legal = true; expected = regs[r]; break;
            case 0x77: legal = true; break;
            case 0x71: case 0x72: case 0x73: {
                // Intel chapter 5 immediate forms, checked using native
                // variable shifts with the same zero-extended count.
                static const unsigned map[3][8] = {
                    {0,0,0xd1,0,0xe1,0,0xf1,0},
                    {0,0,0xd2,0,0xe2,0,0xf2,0},
                    {0,0,0xd3,0,0,0,0xf3,0}
                };
                shift = mem ? 0 : map[op-0x71][r];
                legal = shift != 0;
                dst = rm;
                break;
            }
        }
        dut.em = dut.ts = dut.pending_mf = dut.retire = 0;
        dut.eval();
        require(dut.recognized == legal && dut.fault == (legal ? 0 : 6), "recognition");
        unchanged();
        dut.retire = 1;
        if (!legal) {
            dut.eval();
            unchanged();
            require(!dut.mem_store && !dut.mem_bytes, "invalid access");
            continue;
        }
        ++accepted;
        bool access = mem && op != 0x77;
        bool small = op == 0x6e || op == 0x7e || op == 0x60 || op == 0x61 || op == 0x62;
        loads += access && !out;
        stores += access && out;
        for (unsigned i = 0; i < (shift ? 256u : 1u); ++i) {
            dut.imm = i;
            if (shift) {
                require(native(shift, regs[rm], i, expected), "reference shift");
                ++shifts;
            }
            dut.eval();
            require(!dut.fault && dut.next_status == (dut.status & 0xc7ff) &&
                    dut.next_empty == (op == 0x77 ? 255 : 0), "environment");
            require(dut.mem_bytes == (access ? (small ? 4 : 8) : 0) &&
                    dut.mem_store == (access && out), "memory descriptor");
            require(dut.store_we == (access && out) && dut.gpr_we == to_gpr &&
                    dut.fp_we == (op != 0x77 && !to_gpr && !(access && out)), "write enables");
            if (op != 0x77) require(data() == expected, "result");
            if (dut.fp_we || to_gpr) require(dut.dst == dst, "destination");
            if (dut.fp_we) require(dut.write_data[2] == 0xffff, "exponent");
        }
        for (unsigned flags = 1; flags < 8; ++flags) {
            dut.em = flags & 1;
            dut.ts = (flags >> 1) & 1;
            dut.pending_mf = flags >> 2;
            dut.eval();
            require(dut.fault == (dut.em ? 6 : dut.ts ? 7 : 16) &&
                    !dut.mem_bytes && !dut.mem_store, "fault priority");
            unchanged();
        }
    }
    require(accepted == 49*256+64 && shifts == 16384 && loads == 46*192 &&
            stores == 384, "coverage");
    std::printf("PASS 65536 opcode/ModRM pairs, %u accepted, %u shifts, %u loads, %u stores\n",
                accepted, shifts, loads, stores);
}
