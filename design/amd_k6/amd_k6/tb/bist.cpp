// The self-test of the K6 finds bits that stick. A bit of one array is forced to 0 or 1 after each clock,
// and EAX has to name that array, and no other. Without a fault it is 0.
//
// usage: Vtb_bist SEED COUNT        faults in each array
#include <cstdio>
#include <cstdlib>
#include <random>
#include "Vtb_bist.h"
#include "Vtb_bist___024root.h"
#include "verilated.h"

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    std::mt19937 rng(argc > 1 ? atoi(argv[1]) : 1);
    int count = argc > 2 ? atoi(argv[2]) : 20, wrong = 0, runs = 0;
    Vtb_bist t;
    auto* r = t.rootp;
    // The arrays in the order of the bits of EAX. A packed array is one long vector
    struct Array { const char* name; uint8_t* at; size_t element, elements; int bits; bool packed; };
#define UNPACKED(a, w) reinterpret_cast<uint8_t*>(&a), sizeof(a[0][0]), sizeof(a) / sizeof(a[0][0]), w, false
#define PACKED(a, w, n) reinterpret_cast<uint8_t*>(&a), 0, n, w, true
    const Array arrays[7] = {
        {"code data", UNPACKED(r->tb_bist__DOT__icache__DOT__data, 256)},
        {"code tags", UNPACKED(r->tb_bist__DOT__icache__DOT__tag, 18)},
        {"predecode", UNPACKED(r->tb_bist__DOT__icache__DOT__pre, 160)},
        {"data", UNPACKED(r->tb_bist__DOT__dcache__DOT__data, 256)},
        {"data tags", UNPACKED(r->tb_bist__DOT__dcache__DOT__tag, 18)},
        {"code TLB", PACKED(r->tb_bist__DOT__itlb__DOT__tag, 14, 64)},
        {"data TLB", PACKED(r->tb_bist__DOT__dtlb__DOT__tag, 14, 128)},
    };
    auto run = [&](const Array* a, size_t element, int bit, int value) {
        auto stick = [&] {
            if (!a) return;
            size_t b = a->packed ? element * a->bits + bit : element * a->element * 8 + bit;
            if (value) a->at[b / 8] |= 1 << b % 8; else a->at[b / 8] &= ~(1 << b % 8);
        };
        t.rst_n = 0; t.clk = 0; t.eval(); t.clk = 1; t.eval(); t.clk = 0; t.rst_n = 1; t.eval();
        int clocks = 0;
        while (!t.done && clocks < 200000) {
            stick(); t.eval();
            t.clk = 1; t.eval(); t.clk = 0; t.eval();
            clocks++;
        }
        runs++;
        if (clocks != 59999 && clocks != 60000) { printf("wrong: %d clocks\n", clocks); wrong++; }
        return (int)t.result;
    };
    int got = run(nullptr, 0, 0, 0);
    if (got) { printf("wrong: no fault, EAX %x\n", got); wrong++; }
    for (int k = 0; k < 7; k++)
        for (int i = 0; i < count; i++) {
            const Array& a = arrays[k];
            // The first and the last bit of the array, then any
            size_t element = i == 0 ? 0 : i == 1 ? a.elements - 1 : rng() % a.elements;
            int bit = i == 0 ? 0 : i == 1 ? a.bits - 1 : rng() % a.bits;
            int value = i < 2 ? i : rng() & 1;
            got = run(&a, element, bit, value);
            if (got != 1 << k) {
                printf("wrong: %s, element %zu, bit %d stuck at %d: EAX %x\n", a.name, element, bit, value, got);
                wrong++;
            }
        }
    printf("bist: %d runs, %d wrong\n%s\n", runs, wrong, wrong ? "FAIL" : "PASS");
    return wrong != 0;
}
