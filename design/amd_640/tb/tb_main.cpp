// Directed checks, BIOS-style PCI enumeration and the oracle script mode.
// Expected values are transcribed from AMD data sheets 21090C (AMD-640) and
// 21095B (AMD-645) and the BIOS design note 21338A, not from the RTL.
#include "bench.h"
#include <cstring>
#include <functional>
#include <string>

static int checks = 0, failures = 0;
#define CHECK(c, ...) do { checks++; if (!(c)) { failures++; \
    std::printf("FAIL %s:%d: ", __FILE__, __LINE__); std::printf(__VA_ARGS__); \
    std::printf("\n"); } } while (0)

// ------------------------------------------------------------------ helpers
static void reset(Bench *&b) { delete b; b = new Bench; }

// ------------------------------------------------------------------ config
static void test_nb_defaults(Bench &b) {
    // Summary tables 7-2 to 7-5 of 21090C; A1-A3 where the bit diagrams differ.
    std::map<int, int> nz = {{0x00, 0x06}, {0x01, 0x11}, {0x02, 0x95}, {0x03, 0x15},
        {0x04, 0x17}, {0x06, 0xa0}, {0x07, 0x02}, {0x08, 0x04}, {0x0b, 0x06},
        {0x50, 0x20}, {0x52, 0x02}, {0x58, 0x40}, {0x59, 0x05}, {0x5a, 1}, {0x5b, 1},
        {0x5c, 1}, {0x5d, 1}, {0x5e, 1}, {0x5f, 1}, {0x64, 0xab}, {0x71, 0x20}};
    for (int o = 0; o < 256; o++) {
        const int want = nz.count(o) ? nz[o] : 0;
        const int got = b.pci_read(0, 0, o, 1);
        CHECK(got == want, "AMD-640 reg %02x reads %02x, want %02x", o, got, want);
    }
}

static void test_cfg_mechanism(Bench &b) {
    // CF8h is dword only; reserved bits of the address register read zero.
    b.outp(0xcf8, 0xffffffffu, 4);
    CHECK(b.inp(0xcf8, 4) == 0x80fffffcu, "CF8 readback %08x", b.inp(0xcf8, 4));
    // With bit 31 clear CFCh is an ordinary I/O cycle and goes to PCI.
    b.outp(0xcf8, 0, 4);
    const uint64_t before = b.pci_cycles_seen;
    CHECK(b.inp(0xcfc, 4) == 0xffffffffu, "disabled CFC read");
    CHECK(b.pci_cycles_seen == before + 1 && b.last_cmd == 2, "CFC not forwarded");
    // Byte access to CF8h passes to PCI too and leaves the register alone.
    b.outp(0xcf8, 0x80000000u, 4);
    b.outp(0xcfb, 0x55, 1);
    CHECK(b.inp(0xcf8, 4) == 0x80000000u, "byte write changed CF8");
    // 64-bit transfer: CF8h and CFCh in one access.
    b.cpu(true, true, 0xcf8, 0xff, (uint64_t(0x0000000000u) << 32) | 0x80000000u);
    const uint64_t v = b.cpu(true, false, 0xcf8, 0xff, 0);
    CHECK(v == 0x1595110680000000ull, "quadword config read %016llx", (unsigned long long)v);
    // Other buses get type 1 cycles.
    b.outp(0xcf8, Bench::cfg_address(3, 2, 1, 0x40), 4);
    b.inp(0xcfc, 4);
    CHECK(b.last_cmd == 0xa && b.last_addr == 0x00031141u, "type 1 address %08x", b.last_addr);
}

// BIOS flow: probe every device and function on bus 0, then size and assign
// the integrated functions' I/O BARs and enable them.
static void test_enumeration(Bench &b) {
    std::map<int, uint32_t> found;
    for (int dev = 0; dev < 21; dev++)
        for (int fn = 0; fn < 8; fn++) {
            const uint32_t id = b.pci_read(dev, fn, 0);
            if (id != 0xffffffffu) found[dev * 8 + fn] = id;
            if (fn == 0 && (id == 0xffffffffu || !(b.pci_read(dev, 0, 0x0e, 1) & 0x80)))
                break;
        }
    const std::map<int, uint32_t> want = {{0, 0x15951106u}, {7 * 8 + 0, 0x05861106u},
        {7 * 8 + 1, 0x05711106u}, {7 * 8 + 2, 0x30381106u}, {7 * 8 + 3, 0x30401106u}};
    CHECK(found == want, "enumeration found %zu functions", found.size());
    for (auto &f : found)
        std::printf("  PCI 0:%02x.%d  %04x:%04x\n", f.first / 8, f.first % 8,
                    f.second & 0xffff, f.second >> 16);
    CHECK(b.pci_read(7, 0, 0x0a, 2) == 0x0601, "ISA bridge class");
    CHECK(b.pci_read(7, 1, 0x0a, 2) == 0x0101, "IDE class");
    CHECK(b.pci_read(7, 2, 0x0a, 2) == 0x0c03, "USB class");
    CHECK(b.pci_read(7, 3, 0x0a, 2) == 0x0000, "PM class");

    // BAR sizing: write all ones, read back the decoded bits.
    struct Bar { int fn, reg; uint32_t mask, fixed, assign; };
    const Bar bars[] = {
        {1, 0x10, 0x0000fff8u, 1, 0x1f0}, {1, 0x14, 0x0000fffcu, 1, 0x3f4},
        {1, 0x18, 0x0000fff8u, 1, 0x170}, {1, 0x1c, 0x0000fffcu, 1, 0x374},
        {1, 0x20, 0x0000fff0u, 1, 0xf000}, {2, 0x20, 0x0000ffe0u, 1, 0xf100},
        {3, 0x20, 0x0000ff00u, 1, 0x5000}};
    for (const Bar &x : bars) {
        b.pci_write(7, x.fn, x.reg, 0xffffffffu, 4);
        const uint32_t got = b.pci_read(7, x.fn, x.reg);
        CHECK(got == (x.mask | x.fixed), "BAR 7.%d %02x sizes as %08x", x.fn, x.reg, got);
        b.pci_write(7, x.fn, x.reg, x.assign, 4);
        CHECK(b.pci_read(7, x.fn, x.reg) == (x.assign | x.fixed), "BAR 7.%d %02x", x.fn, x.reg);
    }
    // I/O enable gates the decode.
    b.pci_write(7, 1, 0x04, 0x00);
    CHECK(b.inp(0xf002, 1) == 0xff, "bus master block decoded with I/O disabled");
    b.pci_write(7, 1, 0x04, 0x05);
    CHECK(b.inp(0xf002, 1) == 0x00, "bus master status after enable");
    b.pci_write(7, 2, 0x04, 0x05);
    CHECK(b.inp(0xf102, 1) == 0x20, "USB status (halted) %02x", b.inp(0xf102, 1));
    b.pci_write(7, 3, 0x04, 0x01);
    CHECK(b.inp(0x5004, 2) == 0x0000, "PM1 control");

    // The design note's recommended AMD-640 settings (21338A table 3 on).
    const int init[][2] = {{0x50, 0x83}, {0x51, 0x01}, {0x52, 0x96}, {0x53, 0x78},
        {0x58, 0x44}, {0x59, 0x03}, {0x5a, 0x10}, {0x5b, 0x20}, {0x5c, 0x30},
        {0x5d, 0x40}, {0x5e, 0x50}, {0x5f, 0x60}, {0x61, 0xca}, {0x63, 0x22},
        {0x64, 0x57}, {0x65, 0xa4}, {0x6a, 0x43}, {0x6b, 0x80}, {0x6d, 0x4f},
        {0x70, 0xe0}, {0x71, 0xde}, {0x73, 0x8d}, {0x74, 0xc0}, {0x76, 0x80}};
    // Read-back where the note sets bits the data sheet calls reserved.
    const std::map<int, int> reads = {{0x50, 0x83}, {0x59, 0x03}, {0x65, 0xa0}, {0x6b, 0x80},
        {0x70, 0xe0}, {0x71, 0xfe}, {0x73, 0x8d}};
    for (auto &r : init) {
        b.pci_write(0, 0, r[0], r[1]);
        const int got = b.pci_read(0, 0, r[0], 1);
        const int want = reads.count(r[0]) ? reads.at(r[0]) : r[1];
        CHECK(got == want, "BIOS init reg %02x = %02x reads %02x", r[0], r[1], got);
    }
}

// ------------------------------------------------------------------ decode
static bool to_dram(Bench &b, uint32_t a, bool we) {
    b.d.host_addr = a >> 3; b.d.host_we = we; b.d.host_io = 0; b.d.eval();
    return b.d.dec_dram;
}

static void test_decode(Bench &b) {
    for (int i = 0; i < 6; i++) b.pci_write(0, 0, 0x5a + i, 4 * (i + 1));  // 16 MB a bank
    CHECK(to_dram(b, 0x00000000, false) && to_dram(b, 0x0009fff8, true), "base memory");
    CHECK(to_dram(b, 0x00100000, false) && to_dram(b, 0x05fffff8, false), "top bank");
    CHECK(!to_dram(b, 0x06000000, false) && !to_dram(b, 0xfffffff0, false), "above DRAM");
    CHECK(!to_dram(b, 0x40000000, false), "above 1 GB");
    b.pci_write(0, 0, 0x59, 1);                          // banks 0-1 only
    CHECK(to_dram(b, 0x01fffff8, false) && !to_dram(b, 0x02000000, false), "last bank");
    b.pci_write(0, 0, 0x59, 5);

    // Shadow RAM: 00 off, 01 write, 10 read, 11 both, per segment.
    for (int seg = 0; seg < 10; seg++) {
        const uint32_t base = seg < 8 ? 0xc0000 + seg * 0x4000 : 0xe0000 + (seg - 8) * 0x10000;
        const uint32_t size = seg < 8 ? 0x4000 : 0x10000;
        const int reg = seg < 4 ? 0x61 : seg < 8 ? 0x62 : 0x63;
        const int sh = seg < 4 ? 2 * seg : seg < 8 ? 2 * (seg - 4) : (seg == 8 ? 6 : 4);
        for (int code = 0; code < 4; code++) {
            b.pci_write(0, 0, reg, code << sh);
            CHECK(to_dram(b, base, false) == !!(code & 2)
                  && to_dram(b, base + size - 8, true) == !!(code & 1),
                  "shadow %05x code %d", base, code);
            b.pci_write(0, 0, reg, 0);
        }
    }
    // VGA window and SMM redirection (63h bits 1-0, SMIACT#).
    CHECK(!to_dram(b, 0xa0000, false), "VGA goes to PCI");
    b.pci_write(0, 0, 0x63, 0x01);
    CHECK(to_dram(b, 0xa0000, false) && to_dram(b, 0xbfff8, true), "VGA DRAM enabled");
    b.pci_write(0, 0, 0x63, 0x02);
    CHECK(!to_dram(b, 0xa0000, false), "redirect leaves A0000h alone");
    b.d.smiact_n = 0;
    b.mem_write(0x30008, 0x1122334455667788ull);
    b.mem_write(0x40010, 0x99aabbccddeeff00ull);
    b.d.smiact_n = 1;
    b.pci_write(0, 0, 0x63, 0x01);
    CHECK(b.mem_read(0xb0008) == 0x1122334455667788ull, "SMM 3xxxxh -> Bxxxxh");
    CHECK(b.mem_read(0xa0010) == 0x99aabbccddeeff00ull, "SMM 4xxxxh -> Axxxxh");
    // 6Dh bit 4 forces SMM without SMIACT#.
    b.pci_write(0, 0, 0x63, 0x02);
    b.pci_write(0, 0, 0x6d, 0x10);
    CHECK(b.mem_read(0x30008) == 0x1122334455667788ull, "forced SMM");
    b.pci_write(0, 0, 0x6d, 0x00);
    b.pci_write(0, 0, 0x63, 0x00);

    // Memory holes.
    struct Hole { int code; uint32_t lo, hi; };
    for (const Hole &h : {Hole{1, 0x80000, 0xa0000}, Hole{2, 0xf00000, 0x1000000},
                          Hole{3, 0xe00000, 0x1000000}}) {
        b.pci_write(0, 0, 0x63, h.code << 2);
        CHECK(!to_dram(b, h.lo, false) && !to_dram(b, h.hi - 8, true), "hole %d", h.code);
        CHECK(to_dram(b, h.lo - 8, false), "below hole %d", h.code);
        if (h.hi > 0x100000) CHECK(to_dram(b, h.hi, false), "above hole %d", h.code);
    }
    b.pci_write(0, 0, 0x63, 0);

    // Non-cacheable region: 1 MB at 32 MB (55h-54h).
    const uint32_t nc = 0x02000000;
    b.pci_write(0, 0, 0x54, (nc >> 21) & 0xff);
    b.pci_write(0, 0, 0x55, ((nc >> 16 & 0x1f) << 3) | 5);
    to_dram(b, nc, false);            CHECK(!b.d.dec_cacheable, "NC start");
    to_dram(b, nc + 0xffff8, false);  CHECK(!b.d.dec_cacheable, "NC end");
    to_dram(b, nc + 0x100000, false); CHECK(b.d.dec_cacheable, "after NC");
    to_dram(b, nc - 8, false);        CHECK(b.d.dec_cacheable, "before NC");
    // BIOS shadow cacheability and write protection (52h bits 7-4).
    b.pci_write(0, 0, 0x63, 0x20);
    to_dram(b, 0xf0000, false); CHECK(!b.d.dec_cacheable && !b.d.dec_wp, "F-seg plain");
    b.pci_write(0, 0, 0x52, 0x12);
    to_dram(b, 0xf0000, false); CHECK(b.d.dec_cacheable && b.d.dec_wp, "F-seg cached, WP");
}

// ------------------------------------------------------------------ DRAM
// Write distinct values across a bank and read them back: a wrong row/column
// mapping aliases two addresses onto one cell.
static void walk_bank(Bench &b, uint32_t base, int top_bit, const char *what) {
    std::vector<uint32_t> at = {base};
    for (int bit = 3; bit <= top_bit; bit++) at.push_back(base | 1u << bit);
    for (size_t i = 0; i < at.size(); i++) b.mem_write(at[i], 0x0101010101010101ull * (i + 1));
    int bad = 0;
    for (size_t i = 0; i < at.size(); i++)
        bad += b.mem_read(at[i]) != 0x0101010101010101ull * (i + 1);
    CHECK(bad == 0, "%s: %d aliased addresses", what, bad);
}

static void test_dram(Bench *&bp) {
    const char *names[4] = {"FPM", "EDO", "", "SDRAM"};
    for (int type : {0, 1, 3}) {
        for (int map = 0; map < (type == 3 ? 2 : 5); map++) {
            reset(bp);
            Bench &b = *bp;
            const int field = type == 3 ? (map ? 4 : 0) : map;
            b.pci_write(0, 0, 0x58, field << 5);
            b.pci_write(0, 0, 0x60, type);
            b.pci_write(0, 0, 0x5a, 0xff);
            b.sdram_mode = type == 3;
            // FPM/EDO: 9-13 row bits plus 8-12 column bits of quadwords.
            const int top = type == 3 ? (map ? 25 : 23) : 23 + map;
            char what[64];
            std::snprintf(what, sizeof what, "%s map %d", names[type], field);
            walk_bank(b, 0, top > 29 ? 29 : top, what);
        }
    }
    // Byte enables, and timing: a slower 64h makes the access longer.
    reset(bp);
    Bench &b = *bp;
    b.mem_write(0x1000, 0x1111111111111111ull);
    b.mem_write(0x1000, 0xaaaaaaaaaaaaaaaaull, 0x24);
    CHECK(b.mem_read(0x1000) == 0x1111aa1111aa1111ull, "byte enables");
    auto cost = [&](int t) {
        b.pci_write(0, 0, 0x64, t);
        const uint64_t c = b.cycles; b.mem_read(0x1000); return b.cycles - c;
    };
    const uint64_t fast = cost(0x00), slow = cost(0xff);
    // RAS# precharge +4, CAS# width +3, column-to-CAS +1.
    CHECK(slow - fast == 8, "FPM timing difference %llu", (unsigned long long)(slow - fast));
}

static void test_refresh(Bench *&bp) {
    reset(bp);
    Bench &b = *bp;
    for (int i = 0; i < 2000; i++) b.tick();
    CHECK(b.refreshes == 0, "refresh runs while 6Ah is 0");
    b.pci_write(0, 0, 0x6a, 0x41);           // 65 x 16 HCLK
    b.pci_write(0, 0, 0x6b, 0x80);
    const uint64_t r0 = b.refreshes;
    for (int i = 0; i < 1040 * 20; i++) b.tick();
    CHECK(b.refreshes - r0 >= 19 && b.refreshes - r0 <= 20, "CBR count %llu",
          (unsigned long long)(b.refreshes - r0));
    b.pci_write(0, 0, 0x6b, 0xc0);           // burst of four
    const uint64_t r1 = b.refreshes;
    for (int i = 0; i < 1040 * 20; i++) b.tick();
    CHECK(b.refreshes - r1 >= 16 && b.refreshes - r1 <= 24, "burst count %llu",
          (unsigned long long)(b.refreshes - r1));
    // Memory stays usable with refresh running.
    for (uint32_t i = 0; i < 200; i++) b.mem_write(i * 8, i * 0x9e3779b97f4a7c15ull);
    int bad = 0;
    for (uint32_t i = 0; i < 200; i++) bad += b.mem_read(i * 8) != i * 0x9e3779b97f4a7c15ull;
    CHECK(bad == 0, "%d words lost across refresh", bad);
}

static void test_ecc(Bench *&bp) {
    reset(bp);
    Bench &b = *bp;
    b.pci_write(0, 0, 0x6e, 0xb1);           // ECC, SERR# on both, banks 0/1
    const uint64_t v = 0x0123456789abcdefull;
    b.mem_write(0x2000, v);
    CHECK(b.mem_read(0x2000) == v && b.pci_read(0, 0, 0x6f, 1) == 0, "clean ECC read");
    auto &cell = *b.cells.begin();
    for (int bit = 0; bit < 72; bit++) {
        const auto keep = cell.second;
        if (bit < 64) cell.second.first ^= 1ull << bit; else cell.second.second ^= 1 << (bit - 64);
        CHECK(b.mem_read(0x2000) == v, "single bit %d not corrected", bit);
        CHECK(b.pci_read(0, 0, 0x6f, 1) == 0x08, "single bit %d status", bit);
        b.pci_write(0, 0, 0x6f, 0x0f);
        cell.second = keep;
    }
    cell.second.first ^= 0x8000000000000001ull;
    b.mem_read(0x2000);
    CHECK(b.pci_read(0, 0, 0x6f, 1) == 0x80, "double error status %02x", b.pci_read(0, 0, 0x6f, 1));
    b.pci_write(0, 0, 0x6f, 0xf0);
    CHECK(b.pci_read(0, 0, 0x6f, 1) == 0, "status cleared");
    cell.second.first ^= 0x8000000000000001ull;
    // A partial write re-encodes the whole quadword.
    b.mem_write(0x2000, 0xff, 0x01);
    CHECK(b.mem_read(0x2000) == ((v & ~0xffull) | 0xff) && b.pci_read(0, 0, 0x6f, 1) == 0,
          "read-modify-write");
}

// ------------------------------------------------------------------ PCI
static void test_pci(Bench *&bp) {
    reset(bp);
    Bench &b = *bp;
    b.mem_write(Bench::MEM_LO + 0x40, 0xcafef00ddeadbeefull);
    CHECK(b.mem_read(Bench::MEM_LO + 0x40) == 0xcafef00ddeadbeefull, "64-bit via two dwords");
    CHECK(b.last_cmd == 6 && b.last_addr == Bench::MEM_LO + 0x44, "memory read command");
    CHECK(b.mem_read(0xd0000000u) == ~0ull, "master abort data");
    CHECK(b.pci_read(0, 0, 0x06, 2) & 0x2000, "master abort status");
    b.pci_write(0, 0, 0x07, 0x20);
    CHECK(!(b.pci_read(0, 0, 0x06, 2) & 0x2000), "status clear");
    b.target_abort_next = true;
    CHECK(uint32_t(b.mem_read(Bench::MEM_LO + 0x40)) == 0xffffffffu, "target abort data");
    CHECK(b.pci_read(0, 0, 0x06, 2) & 0x1000, "target abort status");
    // 72h bits 5-4 = 00: two tries, then back the processor off.
    b.retries_left = 2;
    b.mem_read(Bench::MEM_LO + 0x40);
    CHECK(b.boff, "backoff after two retries");
    b.retries_left = 1;
    CHECK(uint32_t(b.mem_read(Bench::MEM_LO + 0x40)) == 0xdeadbeefu && !b.boff, "one retry");
    // 16 tries, flag, give up with all ones (72h = 50h).
    b.pci_write(0, 0, 0x72, 0x50);
    b.retries_left = 16;
    b.cpu(false, false, Bench::MEM_LO + 0x40, 0x0f, 0);
    CHECK(b.pci_read(0, 0, 0x72, 1) == 0xd0, "retry status %02x", b.pci_read(0, 0, 0x72, 1));
    b.pci_write(0, 0, 0x72, 0x80);
    CHECK(b.pci_read(0, 0, 0x72, 1) == 0x00, "retry status cleared");
}

static void test_arbiter(Bench *&bp) {
    reset(bp);
    Bench &b = *bp;
    // Return the index of the granted requester after it has settled.
    auto grant = [&]() {
        for (int i = 0; i < 6; i++) b.tick();
        for (int i = 0; i < 5; i++) if (!(b.d.pci_gnt_n >> i & 1)) return i;
        return 5;
    };
    CHECK(grant() == 5, "parked on the processor");
    b.d.pci_req_n = 0x1f & ~0x14;                  // REQ3# and PREQ#
    CHECK(grant() == 2, "fixed priority");
    b.d.pci_req_n = 0x1f & ~0x15;
    CHECK(grant() == 2, "no preemption while the owner requests");
    b.d.pci_req_n = 0x1f & ~0x11;                  // REQ3# drops
    CHECK(grant() == 0, "REQ1# next");
    b.d.pci_req_n = 0x1f;
    b.pci_write(0, 0, 0x75, 0x80);                 // rotating
    b.d.pci_req_n = 0x1f & ~0x03;
    const int first = grant();
    b.d.pci_req_n |= 1 << first;
    const int second = grant();
    CHECK(first != second && first < 2 && second < 2, "rotation %d %d", first, second);
    b.d.pci_req_n = 0x1f;
    b.pci_write(0, 0, 0x75, 0x01);                 // 32-clock bus timeout
    b.d.pci_req_n = 0x1f & ~0x03;
    CHECK(grant() == 0, "grant before timeout");
    int moved = -1;
    for (int i = 0; i < 40 && moved < 0; i++) {
        b.tick();
        if (b.d.pci_gnt_n & 1) moved = i;
    }
    CHECK(moved >= 20 && moved <= 34, "idle owner dropped after %d clocks", moved);
}

// ------------------------------------------------------------------ L2
static void test_l2(Bench &b) {
    std::map<int, uint16_t> tags;
    std::map<int, uint64_t> data;
    std::map<uint32_t, uint64_t> mem, shadow;
    int mem_reads = 0, mem_writes = 0, delay = 0;
    auto clock = [&]() {
        b.d.tag_rdata = tags[b.d.tag_index]; b.d.data_rdata = data[b.d.data_index];
        b.d.eval();
        b.d.mem_rdata = mem[b.d.mem_addr & ~7u];
        b.d.mem_ack = b.d.mem_req && ++delay >= 2;
        b.d.clk = 0; b.d.eval();
        const bool tw = b.d.tag_we;  const int ti = b.d.tag_index; const uint16_t tv = b.d.tag_wdata;
        const int dw = b.d.data_we;  const int di = b.d.data_index; const uint64_t dv = b.d.data_wdata;
        if (b.d.mem_ack) {
            delay = 0;
            uint64_t &m = mem[b.d.mem_addr & ~7u];
            if (b.d.mem_we) {
                mem_writes++;
                for (int i = 0; i < 8; i++)
                    if (b.d.mem_be >> i & 1)
                        m = (m & ~(0xffULL << 8 * i)) | (b.d.mem_wdata & (0xffULL << 8 * i));
            } else mem_reads++;
        }
        b.d.clk = 1; b.d.eval();
        if (tw) tags[ti] = tv;
        for (int i = 0; i < 8; i++)
            if (dw >> i & 1)
                data[di] = (data[di] & ~(0xffULL << 8 * i)) | (dv & (0xffULL << 8 * i));
    };
    auto access = [&](uint32_t a, bool we, uint64_t v, bool cacheable = true) {
        b.d.l2_addr = a; b.d.l2_we = we; b.d.l2_wdata = v; b.d.l2_be = 0xff;
        b.d.l2_cacheable = cacheable; b.d.l2_wprot = 0; b.d.l2_req = 1;
        for (int i = 0; i < 100; i++) {
            clock();
            if (b.d.l2_ack) break;
        }
        const uint64_t r = b.d.l2_rdata;
        b.d.l2_req = 0;
        clock();
        return r;
    };
    auto set = [&](int reg, uint32_t v) {
        b.d.l2_cfg[reg / 4] &= ~(0xffu << 8 * (reg % 4));
        b.d.l2_cfg[reg / 4] |= v << 8 * (reg % 4);
    };
    for (int size = 0; size < 4; size++) {
        for (int wt = 0; wt < 2; wt++) {
            tags.clear(); data.clear(); mem.clear(); shadow.clear();
            set(0x50, 0x80); set(0x51, size); set(0x52, wt);
            const uint32_t stride = 0x40000u << size;          // one cache size apart
            uint32_t rnd = 12345;
            int bad = 0;
            for (int n = 0; n < 4000; n++) {
                rnd = rnd * 1103515245u + 12345u;
                const uint32_t a = (rnd >> 8 & 3) * stride + (rnd >> 16 & 0x1f8);
                if (rnd >> 28 & 1) {
                    const uint64_t v = uint64_t(rnd) * 0x100000001ull + n;
                    access(a, true, v);
                    shadow[a] = v;
                } else
                    bad += access(a, false, 0) != shadow[a];
            }
            CHECK(bad == 0, "L2 size %d wt %d: %d wrong reads", size, wt, bad);
            if (wt) {
                int stale = 0;
                for (auto &s : shadow) stale += mem[s.first] != s.second;
                CHECK(stale == 0, "write-through left %d stale words", stale);
            }
            // A second read of a line costs no memory traffic.
            access(0x80, false, 0);
            const int r0 = mem_reads;
            access(0x88, false, 0);
            CHECK(mem_reads == r0, "miss after fill");
        }
    }
    // Disabled: every access reaches memory.
    set(0x50, 0x00);
    const int r0 = mem_reads;
    access(0x80, false, 0); access(0x80, false, 0);
    CHECK(mem_reads == r0 + 2, "disabled cache hit");
    // Initialisation mode invalidates the addressed line.
    set(0x50, 0x80); access(0x80, false, 0);
    set(0x50, 0x40); access(0x80, false, 0);
    set(0x50, 0x80);
    const int r1 = mem_reads;
    access(0x80, false, 0);
    CHECK(mem_reads == r1 + 4, "line still valid after init");
}

#include "tb_sb.h"

// ------------------------------------------------------------------ script
// Same command language as oracle/oracle.c.
static int script(Bench &b) {
    char line[128], who, op;
    unsigned a, c, v;
    int route[4] = {0, 0, 0, 0};
    while (std::fgets(line, sizeof line, stdin)) {
        if (line[0] == 'm') {
            for (int i = 0; i < 16; i++) {
                const uint32_t at = 0xc0000 + i * 0x4000;
                const int r = to_dram(b, at, false), w = to_dram(b, at, true);
                std::printf("%d", r * 2 + w);
            }
            std::printf("\n");
        } else if (line[0] == 'p') {
            for (int i = 0; i < 4; i++)
                route[i] = b.sb_cfg(0, 0x54 + 4 * (i / 4), false, 0xf, 0);
            const uint32_t r54 = b.sb_cfg(0, 0x54, false, 0xf, 0);
            const uint32_t r58 = b.sb_cfg(0, 0x58, false, 0xf, 0);
            b.d.t_r55 = r54 >> 8; b.d.t_r56 = r54 >> 16; b.d.t_r57 = r54 >> 24; b.d.t_r58 = r58;
            for (int s = 0; s < 7; s++) {
                b.d.t_pirq_n = s < 4 ? 0xf & ~(1 << s) : 0xf;
                b.d.t_mirq = s >= 4 ? 1 << (s - 4) : 0;
                b.d.eval();
                int irq = 0;
                for (int k = 0; k < 16; k++) if (b.d.t_irq >> k & 1) irq = k;
                std::printf("%x%s", irq, s == 6 ? "\n" : " ");
            }
        } else if (std::sscanf(line, "%c %c %x %x %x", &who, &op, &a, &c, &v) >= 3) {
            if (who == 'n' && op == 'w') b.pci_write(0, 0, a, c);
            else if (who == 'n' && op == 'r') std::printf("%02x\n", b.pci_read(0, 0, a, 1));
            else if (who == 's' && op == 'w')
                b.sb_cfg(a, c & 0xfc, true, 1 << (c & 3), v << 8 * (c & 3));
            else if (who == 's' && op == 'r')
                std::printf("%02x\n", b.sb_cfg(a, c & 0xfc, false, 0xf, 0) >> 8 * (c & 3) & 0xff);
        }
    }
    return 0;
}

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    Bench *b = new Bench;
    if (argc > 1 && !std::strcmp(argv[1], "script")) return script(*b);

    struct T { const char *name; std::function<void()> run; };
    const T tests[] = {
        {"nb_defaults", [&] { reset(b); test_nb_defaults(*b); }},
        {"cfg_mechanism", [&] { reset(b); test_cfg_mechanism(*b); }},
        {"enumeration", [&] { reset(b); test_enumeration(*b); }},
        {"decode", [&] { reset(b); test_decode(*b); }},
        {"dram", [&] { test_dram(b); }},
        {"refresh", [&] { test_refresh(b); }},
        {"ecc", [&] { test_ecc(b); }},
        {"pci", [&] { test_pci(b); }},
        {"arbiter", [&] { test_arbiter(b); }},
        {"l2", [&] { reset(b); test_l2(*b); }},
        {"sb_config", [&] { reset(b); test_sb_config(*b); }},
        {"sb_legacy", [&] { reset(b); test_sb_legacy(*b); }},
        {"sb_irq", [&] { reset(b); test_sb_irq(*b); }},
        {"sb_dma", [&] { reset(b); test_sb_dma(*b); }},
        {"sb_ide", [&] { reset(b); test_sb_ide(*b); }},
        {"sb_usb_pm", [&] { reset(b); test_sb_usb_pm(*b); }},
    };
    for (const T &t : tests) {
        const int c0 = checks, f0 = failures;
        t.run();
        std::printf("%-14s %4d checks, %d failed\n", t.name, checks - c0, failures - f0);
    }
    std::printf("%s: %d checks, %d failures\n", failures ? "FAIL" : "PASS", checks, failures);
    return failures != 0;
}
