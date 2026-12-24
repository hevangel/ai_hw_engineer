// Runs one protection case of design/i486_reference/tb/privilege on the K5.
// Same arguments and output as probe_priv.sv, so run_cases.py drives it:
//   +img=FILE    bytes in hexadecimal, loaded at 0; the program starts at 8000h
//   +wN=ADDRESS  print this dword as well
// K5_RANDOM=SEED in the environment: random wait states and NA#.
// Data is cached write-through, so memory holds the results after HLT.
#include <fstream>
#include <string>
#include "k5_bus.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::string img;
    std::vector<uint32_t> extra;
    const char *env = getenv("K5_RANDOM");
    uint64_t seed = env ? strtoull(env, 0, 10) : 0;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a.rfind("+img=", 0) == 0) img = a.substr(5);
        else if (a.rfind("+w", 0) == 0) extra.push_back(uint32_t(strtoul(a.c_str() + a.find('=') + 1, 0, 16)));
    }
    Vtb_k5 *t = new Vtb_k5;
    K5Bus bus(t, 1 << 20);
    std::ifstream f(img);
    unsigned v;
    size_t n = 0;
    f >> std::hex;
    while (f >> v && n < bus.mem.size()) bus.mem[n++] = uint8_t(v);
    if (!n) { puts("no image"); return 2; }
    bus.rom.assign(65536, 0);
    const uint8_t jump[] = {0xea, 0x00, 0x80, 0x00, 0x00};       // JMP 0000:8000
    memcpy(&bus.rom[0xfff0], jump, sizeof jump);
    bus.writeback = false;
    if (seed) { bus.random_waits = bus.na = true; bus.rng = Rng(seed); }
    int ios = 0;
    bool stopped = false;
    bus.io_read = [&](uint32_t, uint8_t) { ios++; return 0x5a5a5a5a5a5a5a5aull; };
    bus.io_write = [&](uint32_t, uint8_t, uint64_t) { ios++; };
    bus.special = [&](uint8_t be, uint32_t, uint64_t) { if (be == 0x01) stopped = true; };
    K5Clock clk(t);
    clk.reset(bus);
    while (clk.core < 300000 && !stopped && !t->halted) clk.tick(bus, [] {});
    for (int i = 0; i < 1000; i++) clk.tick(bus, [] {});
    printf("END %s ios=%d\n", clk.mon.errors ? "PROTOCOL" : stopped ? "STOP" : t->halted ? "HALT" : "TIMEOUT", ios);
    auto show = [&](uint32_t a) { uint32_t d; memcpy(&d, &bus.mem[a & 0xffffc], 4); if (a & 3) memcpy(&d, &bus.mem[a & 0xfffff], 4); printf("%03x %08x\n", a, d); };
    for (uint32_t a = 0x500; a < 0x560; a += 4) show(a);
    for (uint32_t a : extra) show(a);
}
