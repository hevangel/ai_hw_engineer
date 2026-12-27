// Runs a self-checking program (tb/test_system.py) on the K5 and compares
// memory with the values the program's author derived from the manuals.
//
// The program controls the pins through I/O ports:
//   E0h INTR with the written vector until acknowledged; E2h the same after
//   40 clocks; E4h NMI, E6h SMI#, E8h INIT, EAh FLUSH#: a pulse after 16
//   times the written number of clocks; ECh A20M#, IGNNE#, PEN# (bits 0-2);
//   EEh the next data read of page A0000h ends with BUSCHK# (1) or wrong
//   parity (2); F4h INTR 41h at random intervals up to N clocks.
//   DAh STPCLK# and DCh R/S# low for 16 times the written number of clocks.
//   D9h the same for STPCLK#, starting 100 clocks later.
//   C0h is a device without power until C1h is written (with 2: it loses power after
//   one more access): an access asserts SMI# before it ends.
//   D4h: another master writes the dword at 60001h, after an inquire cycle
//   with INV, at a random time; D8h/14 reads the last value written so.
//   D5h (1): half of the inquire cycles go to 73000h, and the dword there may never
//   get ahead of the one at A0100h, which the program writes first.
//   D8h selects what F0h reads: 0 counts of flush acknowledge, shutdown and
//   branch trace cycles and SMIACT#, FERR#; 4 the byte enables of the last
//   four special cycles; 5 write-back bursts; 6 all bursts; 7 Stop Grant
//   cycles and PRDY clocks; 3 the address of the last special cycle; 8 the number of
//   branch trace cycles, 9 and 10 address and data of the oldest one (10 drops it);
//   13 the byte enables of the last data read; 11 burst reads of data; 12 the last write to C0h with power on, plus 100h for each.
// FERR# low raises INTR with vector 2Dh while IGNNE# is high. A shutdown is
// answered with INIT.
#include <fstream>
#include <string>
#include "k5_bus.h"

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    coverage_at_exit();
    std::string dir;
    uint64_t limit = 1500000;
    int waits = 1, num = 3, den = 2, snoop = 0, boff = 0, hold = 0, verbose = 0;
    Rng rng(1);
    bool rnd = false, wt = false, na = false, ewbe = false, nocode = false;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "-n") limit = strtoull(argv[++i], 0, 10);
        else if (a == "-w") waits = atoi(argv[++i]);
        else if (a == "-r") { rnd = true; rng = Rng(strtoull(argv[++i], 0, 10)); }
        else if (a == "-ratio") { num = atoi(argv[++i]); den = atoi(argv[++i]); }
        else if (a == "-snoop") snoop = 1;
        else if (a == "-nocode") nocode = true;        // no inquire cycles to recently fetched lines
        else if (a == "-boff") boff = 1;
        else if (a == "-hold") hold = 1;
        else if (a == "-na") na = true;
        else if (a == "-ewbe") ewbe = true;
        else if (a == "-wt") wt = true;
        else if (a == "-v") verbose = 1;
        else if (a[0] != '+') dir = a;
    }
    const size_t SIZE = 16 << 20;
    Vtb_k5 *t = new Vtb_k5;
    K5Bus bus(t, SIZE);
    { std::ifstream f(dir + "/rom.bin", std::ios::binary); bus.rom.assign((std::istreambuf_iterator<char>(f)), {}); }
    if (bus.rom.size() != 65536) { puts("no rom.bin"); return 2; }
    bus.waits = waits; bus.random_waits = rnd; bus.rng = rng; bus.trace = verbose; bus.na = na; bus.ewbe = ewbe; bus.writeback = !wt;

    int ev[6] = {}, delay = 0, pend = 0, vec = 0, sel = 0, arm = 0, storm = 0, gap = 0;
    int sn = 0, sngap = 50, snkind = 0;
    bool ordered = false; int ahead = 0;
    uint32_t dma = 0, dmadone = 0;
    uint32_t nflush = 0, nshut = 0, ntrace = 0, nstop = 0, nprdy = 0, specials = 0;
    std::vector<std::pair<uint32_t, uint32_t>> trace;
    uint32_t lastspecial = 0, devw = 0;
    int power = 0, later = 0, laterv = 0;
    bool sample_mc = false, fault_now = false, ferr_q = true, shut_init = false;
    bus.io_read = [&](uint32_t a, uint8_t) -> uint64_t {
        uint32_t v = ~0u;
        if (a == 0xc0) { uint8_t d = power ? 0x5a : 0xff; if (power == 2) power = 0; return ~0ull << 8 | d; }
        if ((a & ~7u) == 0xf0) switch (sel) {
            case 0: v = nflush | nshut << 8 | ntrace << 16 | t->smiact_n << 24 | t->ferr_n << 25; break;
            case 4: v = specials; break;
            case 3: v = lastspecial; break;
            case 5: v = uint32_t(bus.writebacks); break;
            case 8: v = ntrace; break;
            case 9: v = trace.empty() ? ~0u : trace[0].first; break;
            case 10: if (!trace.empty()) { v = trace[0].second; trace.erase(trace.begin()); } break;
            case 11: v = uint32_t(bus.bursts - bus.writebacks - bus.codefills); break;
            case 12: v = devw; break;
            case 14: v = dmadone; break;
            case 13: v = bus.readbe; break;
            case 7: v = nstop | nprdy << 8; break;
            default: v = uint32_t(bus.bursts);
        }
        return 0xffffffff00000000ull | v;
    };
    bus.io_write = [&](uint32_t a, uint8_t, uint64_t d) {
        uint8_t v = uint8_t(d >> (8 * (a & 7)));
        if (verbose) printf("%lu: port %02x = %02x\n", (unsigned long)bus.bus_clocks, a, v);
        switch (a) {
            case 0xe0: t->intr = 1; vec = v; break;
            case 0xe2: delay = 40; pend = v; break;
            case 0xe4: case 0xe6: case 0xe8: case 0xea: ev[(a - 0xe4) / 2] = 16 * v + 4; break;
            case 0xc0: if (power) devw = (devw & ~0xffu) + 0x100 + v; break;
            case 0xc1: power = v; break;
            case 0xd9: later = 100; laterv = v; break;
            case 0xda: t->stpclk_n = 0; ev[4] = 16 * v + 1; break;
            case 0xdc: t->rs_n = 0; ev[5] = 16 * v + 1; break;
            case 0xd4: dma = uint32_t(d >> 32); if (!sn) sngap = 1 + int(rng.below(500)); break;
            case 0xd5: ordered = v; break;
            case 0xec: t->a20m_n = v & 1; t->ignne_n = v >> 1 & 1; t->pen_n = v >> 2 & 1; break;
            case 0xee: arm = v & 3; break;
            case 0xf4: storm = v; gap = 1; break;
            case 0xd8: sel = v & 15; break;
        }
    };
    bus.special = [&](uint8_t be, uint32_t a, uint64_t d) {
        lastspecial = a;
        specials = specials << 8 | be;
        if (verbose) printf("%lu: special %02x addr %x\n", (unsigned long)bus.bus_clocks, be, a);
        if (be == 0x10) nflush++;
        if (be == 0x01) { nshut++; ev[2] = 20; }
        if (be == 0x20) { ntrace++; trace.push_back({a, uint32_t(d)}); }
        if (be == 0x04 && (a & 0x10)) nstop++;
    };
    bus.inta = [&] { t->intr = 0; return uint8_t(vec); };
    K5Clock clk(t); clk.num = num; clk.den = den;
    clk.reset(bus);
    int idle = 0;
    uint64_t snoops = 0, hits = 0, mods = 0;
    // Snooping master: AHOLD (or BOFF#, or HOLD), then EADS#

    bool done = false;
    uint32_t lasteip = 0;
    while (clk.core < limit && !done) {
        bool rise = clk.tick(bus, [] {});
        if (verbose && t->t_ev) printf("%lu: event vector %d eip %08x\n", (unsigned long)clk.core, t->vec, t->eip);
        if (t->t_n) lasteip = t->eip;
        (void)lasteip;
        if (!rise) continue;
        if (!t->ferr_n && ferr_q && t->ignne_n) { t->intr = 1; vec = 0x2d; }
        ferr_q = t->ferr_n;
        if (t->prdy) nprdy++;
        for (int i = 0; i < 6; i++) if (ev[i]) ev[i]--;
        t->nmi = ev[0] >= 1 && ev[0] <= 3; t->smi_n = !(ev[1] >= 1 && ev[1] <= 3); t->init = ev[2] >= 1 && ev[2] <= 3; t->flush_n = !(ev[3] >= 1 && ev[3] <= 3);
        if (!ev[4]) t->stpclk_n = 1;
        if (!ev[5]) t->rs_n = 1;
        if (later && !--later) { t->stpclk_n = 0; ev[4] = 16 * laterv + 1; }
        // The device without power: SMI# well before the end of the access
        static bool trapped = false;
        if (!bus.active) trapped = false;
        else if (!trapped && !bus.mio && bus.dc && bus.addr == 0xc0 && (bus.be & 1) && !power) { trapped = true; ev[1] = 4; bus.wait = 12; }
        if (delay && !--delay) { t->intr = 1; vec = pend; }
        if (storm && !t->intr && (t->efl & 0x200) && --gap <= 0) { t->intr = 1; vec = 0x41; gap = 1 + int(rng.below(storm)); }
        t->buschk_n = 1;
        if (snoop || boff || hold || dma || sn) {
            t->eads_n = 1;
            if (sn == 0) {
                if (--sngap <= 0 && !bus.ioxfer) {   // an I/O read is not repeated
                    sn = 1; snkind = boff && (!snoop || rng.below(2)) ? 1 : hold && (!snoop || rng.below(2)) ? 2 : 0;
                    if (snkind == 0) t->ahold = 1; else if (snkind == 1) t->boff_n = 0; else t->hold = 1; }
            } else if (snkind == 2 && sn == 1 && !t->hlda) {
            } else if (++sn == 4 && dma) {
                t->a_i = 0x60000; t->ap_i = __builtin_parity(t->a_i >> 5); t->inv = 1; t->eads_n = 0;
            } else if (sn == 5 && dma) {            // EADS# was sampled: the line is not modified
                memcpy(&bus.mem[0x60001], &dma, 4); dmadone = dma; dma = 0;
            } else if (sn == 4 && snoop) {
                static const uint32_t pages[] = {0x20000, 0x31000, 0x2f000, 0x2e000, 0x2c000, 0x1000, 0x32000, 0x3000, 0x40000, 0x41000};
                t->a_i = !nocode && rng.below(2) ? bus.code[rng.below(16)] & ~31u : pages[rng.below(10)] + 32 * rng.below(128);
                if (!nocode && bus.active && bus.mio && rng.below(3) == 0) t->a_i = bus.addr & ~31u;      // the line in transit
                if (ordered && rng.below(2)) t->a_i = 0x73000;
                t->ap_i = __builtin_parity(t->a_i >> 5) ^ (rng.below(4) == 0); t->inv = rng.below(2); t->eads_n = 0; snoops++;
                if (verbose) printf("%lu: snoop %x inv %d\n", (unsigned long)clk.core, t->a_i, t->inv);
            } else if (sn == 8 && snoop) { if (!t->hit_n) hits++; if (!t->hitm_n) mods++; }
            else if (sn > 8 && (t->hitm_n || snkind != 0)) { t->ahold = 0; t->boff_n = 1; t->hold = 0; sn = 0; sngap = 10 + int(rng.below(60)); }
        }
        if (ordered) {
            uint32_t first, second;
            memcpy(&first, &bus.mem[0xa0100], 4); memcpy(&second, &bus.mem[0x73000], 4);
            if (second > first && !ahead++) printf("%lu: memory holds the second write %u before the first %u\n", (unsigned long)bus.bus_clocks, second, first + 1);
        }
        // Not in a clock with BOFF#, which cancels the transfer and its error
        if (!t->brdy_n && t->boff_n && bus.dmio && !bus.done_write && bus.ddc && (bus.daddr >> 12) == 0xa0 && arm) {
            if (arm & 1) t->buschk_n = 0;
            if (arm & 2) t->dp_i = uint8_t(~t->dp_i);
            arm = 0;
        }
        bool quiet = t->halted && !(t->efl & 0x200) && !delay && !later;
        for (int e : ev) quiet &= !e;
        idle = quiet ? idle + 1 : 0;
        if (idle > 60) done = true;
    }
    if (!done) { printf("FAIL no HLT, eip %04x:%08x eflags %08x\n", t->sel[1], t->eip, t->efl); return 1; }
    // FLUSH# writes the modified lines back.
    t->ahold = 0; t->boff_n = 1; t->hold = 0; t->eads_n = 1;
    uint32_t f0 = nflush;
    for (int i = 0; i < 40; i++) clk.tick(bus, [] {});
    t->flush_n = 0; for (int i = 0; i < 6; i++) clk.tick(bus, [] {}); t->flush_n = 1;
    for (int i = 0; i < 60000 && nflush == f0; i++) clk.tick(bus, [] {});
    if (nflush == f0) { puts("FAIL no flush acknowledge"); return 1; }
    std::ifstream f(dir + "/expected.txt");
    std::string name; uint32_t a, v; int n = 0, bad = 0;
    f >> std::hex;
    while (f >> a >> v >> name) {
        uint32_t got; memcpy(&got, &bus.mem[a], 4);
        n++;
        if (got != v) { bad++; printf("%s: got %08x, expected %08x\n", name.c_str(), got, v); }
    }
    if (snoop) printf("%lu snoops, %lu hits, %lu modified; ", (unsigned long)snoops, (unsigned long)hits, (unsigned long)mods);
    if (const char *w = getenv("SHOW")) { uint32_t p = strtoul(w, 0, 16), g; memcpy(&g, &bus.mem[p], 4); printf("[%x] = %x\n", p, g); }
    if (na) {
        uint64_t all = 0;
        for (auto &x : clk.mon.pairs) for (uint64_t y : x) all += y;
        printf("%lu pipelined cycles; ", (unsigned long)all);
        if (getenv("PAIRS")) for (int a = 0; a < 5; a++) for (int b = 0; b < 5; b++) if (clk.mon.pairs[a][b]) printf("pair %d%d %lu\n", a, b, (unsigned long)clk.mon.pairs[a][b]);
    }
    if (clk.mon.errors) { printf("FAIL %lu protocol errors\n", (unsigned long)clk.mon.errors); return 1; }
    if (ahead) { printf("FAIL %d clocks with stores out of order\n", ahead); return 1; }
    if (bad || !n) { printf("FAIL %d of %d checks\n", bad, n); return 1; }
    printf("PASS %d checks, %lu clocks\n", n, (unsigned long)clk.core);
    return 0;
}
