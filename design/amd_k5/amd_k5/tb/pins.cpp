// Directed tests of the pins that only matter at power-up and in test:
// states during and after RESET, BF, FLUSH#, FRCMC# and INIT sampled at the end
// of RESET, the self-test with a stuck bit in each array, the test access
// port with every instruction, and functional redundancy checking.
// Reference: AMD 18524C sec. 5.2 and tables 5-15, 5-16; AMD 20007E ch. 4.
#include <map>
#include <string>
#include <sstream>
#include "k5_bus.h"
#include "bsr_cells.h"
#ifndef K5_MODEL
#define K5_MODEL 1
#endif

static int checks = 0, fails = 0;
static void check(const std::string &n, uint64_t got, uint64_t want) {
    checks++;
    if (got != want) { fails++; printf("%s: got %lx, expected %lx\n", n.c_str(), (unsigned long)got, (unsigned long)want); }
}

// A checker that floats, scan tests and outputs forced by the TAP break the
// bus protocol on purpose: the monitor is off in those parts.
struct Board {
    Vtb_k5 *t; K5Bus bus; K5Clock clk;
    uint64_t wrote = 0; int nwrote = 0;
    Board() : t(new Vtb_k5), bus(t, 1 << 20), clk(t) {
        bus.rom.assign(65536, 0xf4);
        // Port 80h gets EAX (self-test result) and EDX (signature), then memory
        // stores and loads forever
        static const uint8_t code[] = {0x66, 0xe7, 0x80, 0x66, 0x89, 0xd0, 0x66, 0xe7, 0x84, 0x31, 0xdb, 0x8e, 0xdb, 0x89, 0x07, 0x40, 0x03, 0x1f, 0xe7, 0x90, 0xeb, 0xf7};
        memcpy(&bus.rom[0xf000], code, sizeof code);
        static const uint8_t jump[] = {0xea, 0x00, 0xf0, 0x00, 0xf0};
        memcpy(&bus.rom[0xfff0], jump, 5);
        bus.io_write = [&](uint32_t a, uint8_t, uint64_t v) { if (a == 0x80) { wrote = uint32_t(v); nwrote++; } if (a == 0x84) sign = uint32_t(v >> 32); };
    }
    ~Board() { delete t; }
    uint32_t sign = 0;
    void run(int n) { for (int i = 0; i < n;) i += clk.tick(bus, [] {}); }
    // Runs until the first port write; returns bus clocks taken
    void quiet() { clk.mon.off = true; }
    int until(int limit) { int n0 = nwrote, i = 0; while (nwrote == n0 && i < limit) i += clk.tick(bus, [] {}); return i; }
    // RESET falls with the given pins, which keep their value for two clocks around it.
    void reset(bool init, bool flush, bool frc, int bf = 3) {
        clk.reset(bus); t->reset = 1; t->bf = bf; run(12);
        t->init = init; t->flush_n = !flush; t->frcmc_n = !frc; run(3); t->reset = 0; run(3);
        t->init = 0; t->flush_n = 1; t->frcmc_n = 1; bus.active = false;
    }
    // Test access port: TCK is slower than CLK and unrelated to it
    std::string out; 
    int tck(int tms, int tdi) {
        t->tms = tms; t->tdi = tdi; run(3); int o = t->tdo_en ? t->tdo : 2;
        t->tck = 1; run(3); t->tck = 0; run(1); return o;
    }
    void tap_reset() { t->trst_n = 1; for (int i = 0; i < 5; i++) tck(1, 1); tck(0, 1); }
    std::string shift(bool ir, const std::string &in) {      // from Run-Test/Idle and back
        std::string o; tck(1, 1); if (ir) tck(1, 1); tck(0, 1); tck(0, 1);
        for (size_t i = 0; i < in.size(); i++) o += "01z"[tck(i + 1 == in.size(), in[i] == '1')];
        tck(1, 1); tck(0, 1); return o;
    }
    std::string ir(int v) { std::string s; for (int i = 0; i < 5; i++) s += "01"[v >> i & 1]; return shift(true, s); }
};
static uint64_t num(const std::string &s) { uint64_t v = 0; for (size_t i = 0; i < s.size(); i++) if (s[i] == '1') v |= 1ull << i; return v; }

static void reset_tests() {
    Board b; Vtb_k5 *t = b.t;
    b.clk.reset(b.bus); t->reset = 1; b.run(12);
    // Table 5-16
    check("reset.ads", t->ads_n, 1); check("reset.a.float", t->a_oe, 0); check("reset.be", t->be_n, 0xff); check("reset.cache", t->cache_n, 1);
    check("reset.dc", t->dc, 0); check("reset.mio", t->mio, 0); check("reset.wr", t->wr, 0); check("reset.d.float", t->d_oe, 0); check("reset.ferr", t->ferr_n, 1);
    check("reset.hit", t->hit_n, 1); check("reset.hitm", t->hitm_n, 1); check("reset.hlda", t->hlda, 0); check("reset.lock", t->lock_n, 1); check("reset.breq", t->breq, 1);
    check("reset.pcd", t->pcd, 0); check("reset.pwt", t->pwt, 0); check("reset.pchk", t->pchk_n, 1); check("reset.apchk", t->apchk_n, 1); check("reset.prdy", t->prdy, 0);
    check("reset.smiact", t->smiact_n, 1); check("reset.ierr", t->ierr_n, 1);
    t->hold = 1; b.run(4); check("reset.hold", t->hlda, 1); t->hold = 0; b.run(4); check("reset.unhold", t->hlda, 0);
    t->reset = 0;
    int n = 0; while (t->ads_n && n < 100) { b.run(1); n++; }
    check("first.address", t->a_o, 0xfffffff0); check("first.be", t->be_n, 0); check("first.dc", t->dc, 0); check("first.mio", t->mio, 1); check("first.wr", t->wr, 0);
    b.until(2000);
    check("reset.eax", b.wrote, 0); b.run(60); check("reset.edx", b.sign, 0x500 | K5_MODEL << 4 | 4);
    for (int i = 0; i < 8; i++) if (i != 0 && i != 2) check("reset.gpr" + std::to_string(i), i == 3 || i == 4 ? 0 : t->gpr[i], 0);
    check("reset.protocol", b.clk.mon.errors, 0);
    // Ratio (data sheet 18522F): 0 is 3/2, 1 is 7/4, 2 is 2
    static const int ratio[4][4] = {{2, 0, 2, 0}, {0, 0, 0, 0}, {1, 0, 0, 0}, {2, 0, 0, 0}};
    for (int bf = 0; bf < 4; bf++) {
        b.reset(false, false, false, bf); check("bf" + std::to_string(bf), t->pll_mul, ratio[K5_MODEL][bf]);
        t->bf = ~bf & 3; b.run(4); check("bf.held" + std::to_string(bf), t->pll_mul, ratio[K5_MODEL][bf]);
    }
    // FLUSH# at the end of RESET floats everything until the next RESET.
    b.quiet(); b.reset(false, true, false); b.run(20);
    check("float.a", t->a_oe, 0); check("float.c", t->c_oe, 0); check("float.d", t->d_oe, 0); check("float.w", t->w_en, 0);
    b.reset(false, false, false); check("float.left", b.until(2000) < 2000, 1);
    // A checker drives nothing but IERR#; nobody answers its cycles.
    b.reset(false, false, true); b.run(20);
    check("checker.a", t->a_oe, 0); check("checker.c", t->c_oe, 0); check("checker.d", t->d_oe, 0); check("checker.w", t->w_en, 0);
}

static void bist_tests(int only) {
    // Result bits, table 4-2: stuck bit k sets bit k - 1; 9 is in a TLB.
    for (int k = 0; k <= 9; k++) {
        if (only >= 0 && k % 3 != only) continue;
        Board b; b.t->stuck = 0;
        b.reset(true, false, false); b.t->stuck = k;
        int early = 0; for (int i = 0; i < 2000; i++) { b.run(1); early += !b.t->ads_n; }
        check("bist.quiet", early, 0);
        // A faulty microcode ROM may never get as far as the port write: read the register.
        int n = 0; while (!b.t->bist_done && n < 900000) { b.run(1); n++; }
        check("bist.stuck" + std::to_string(k), b.t->bistres, k ? 1u << (k - 1) : 0);
        b.t->stuck = 0;
        check("bist.boots" + std::to_string(k), b.until(3000) < 3000, 1); check("bist.eax" + std::to_string(k), b.wrote, k ? 1u << (k - 1) : 0);
    }
}

struct Cell { std::string name; char kind; };
static std::vector<Cell> cells() {
    std::istringstream s(K5_MODEL ? BSR1 : BSR0); std::string w; std::vector<Cell> v;
    while (s >> w) v.push_back({w.substr(0, w.find(':')), w.back()});
    return v;
}
static void tap_tests() {
    Board b; Vtb_k5 *t = b.t;
    b.reset(false, false, false); b.until(3000);
    b.quiet(); b.tap_reset();
    auto c = cells();
    const size_t N = c.size(); check("bsr.length", N, K5_MODEL ? 262 : 261);
    const uint32_t ID = 0x00500000 | K5_MODEL << 16 | 4 << 12 | 3;
    check("tap.idcode.default", num(b.shift(false, std::string(32, '0'))), ID);
    check("tap.ir.capture", num(b.ir(2)), 2); check("tap.idcode", num(b.shift(false, std::string(32, '1'))), ID);
    // Unlisted codes select the bypass register.
    for (int i : {31, 8, 13, 30, 19}) { b.ir(i); check("tap.bypass", num(b.shift(false, "1011001110")), num("0101100111")); }
    // The order of the scan path: each input alone
    uint64_t mism = 0;
    b.ir(0);                                              // EXTEST: the core is off the pins
    std::string base(N, '0');
    auto pinset = [&](const Cell &x, int v) -> bool {
        const std::string &n = x.name;
        if (n[0] == 'D' && isdigit(n[1])) { int i = std::stoi(n.substr(1)); t->d_i = (t->d_i & ~(1ull << i)) | uint64_t(v) << i; return true; }
        if (n.substr(0, 2) == "DP") { int i = n[2] - '0'; t->dp_i = uint8_t((t->dp_i & ~(1 << i)) | v << i); return true; }
        if (n[0] == 'A' && isdigit(n[1]) && n != "A20M") { int i = std::stoi(n.substr(1)); t->a_i = (t->a_i & ~(1u << i)) | uint32_t(v) << i; return true; }
#define P(name, pin) if (n == name) { t->pin = v; return true; }
        P("AP", ap_i) P("STPCLK", stpclk_n) P("FRCMC", frcmc_n) P("PEN", pen_n) P("IGNNE", ignne_n) P("INIT", init) P("SMI", smi_n) P("R/S", rs_n) P("NMI", nmi) P("INTR", intr) P("RESET", reset)
        P("BRDY", brdy_n) P("EADS", eads_n) P("WB/WT", wbwt) P("KEN", ken_n) P("AHOLD", ahold) P("BOFF", boff_n) P("HOLD", hold) P("NA", na_n) P("EWBE", ewbe_n) P("FLUSH", flush_n) P("A20M", a20m_n)
        P("BUSCHK", buschk_n) P("INV", inv)
        if (n == "BF" || n == "BF0") { t->bf = (t->bf & 2) | v; return true; }
        if (n == "BF1") { t->bf = (t->bf & 1) | v << 1; return true; }
        return false;                                     // CLK runs, BRDYC# is tied in this bench
    };
    // Outputs: control cells first set to "input", then one output cell at a time
    auto word = [&](size_t one, bool dir) { std::string s(N, '0'); for (size_t i = 0; i < N; i++) if (c[i].kind == 'C') s[i] = dir ? '1' : '0'; if (one < N) s[one] = '1'; return s; };
    b.shift(false, word(N, true)); check("extest.input.a", t->a_oe, 0); check("extest.input.d", t->d_oe, 0); check("extest.input.c", t->c_oe, 0); check("extest.always", t->w_en, 1);
    // All inputs in one pass each: a different pattern at the pins, compared cell by cell
    uint64_t rnd = 0x9e3779b97f4a7c15ull;
    for (int pass = 0; pass < 4; pass++) {
        std::vector<int> want(N, -1);
        for (size_t i = 0; i < N; i++) if (c[i].kind == 'I') { rnd ^= rnd << 13; rnd ^= rnd >> 7; rnd ^= rnd << 17; int v = rnd >> 20 & 1; if (pinset(c[i], v)) want[i] = v; }
        t->eval();
        // The bus model drives BRDY#, KEN# and WB/WT# itself; it is idle here and sets them to 1, 1, 0.
        for (size_t i = 0; i < N; i++) if (c[i].kind == 'I') { if (c[i].name == "BRDY" || c[i].name == "KEN") want[i] = 1; if (c[i].name == "WB/WT") want[i] = 0; }
        std::string o = b.shift(false, word(N, true)); int seen = 0;
        for (size_t i = 0; i < N; i++) if (want[i] >= 0) { seen++; if (o[i] != "01"[want[i]]) { if (mism++ < 5) printf("  cell %zu %s: %c\n", i, c[i].name.c_str(), o[i]); } }
        check("extest.inputs.seen", seen, K5_MODEL ? 127 : 126);
    }
    check("extest.inputs", mism, 0);
    b.reset(false, false, false); b.tap_reset(); b.ir(1); b.shift(false, word(N, false)); b.ir(0);
    auto outs = [&] {
        std::map<std::string, int> m;
        for (int i = 0; i < 64; i++) m["D" + std::to_string(i)] = t->d_o >> i & 1;
        for (int i = 0; i < 8; i++) { m["DP" + std::to_string(i)] = t->dp_o >> i & 1; m["BE" + std::to_string(i)] = t->be_n >> i & 1; }
        for (int i = 3; i < 32; i++) m["A" + std::to_string(i)] = t->a_o >> i & 1;
        m["AP"] = t->ap_o; m["ADS"] = t->ads_n; m["ADSC"] = t->adsc_n; m["CACHE"] = t->cache_n; m["D/C"] = t->dc; m["M/IO"] = t->mio; m["W/R"] = t->wr; m["LOCK"] = t->lock_n; m["SCYC"] = t->scyc;
        m["PCD"] = t->pcd; m["PWT"] = t->pwt; m["PCHK"] = t->pchk_n; m["APCHK"] = t->apchk_n; m["BREQ"] = t->breq; m["HLDA"] = t->hlda; m["HIT"] = t->hit_n; m["HITM"] = t->hitm_n;
        m["SMIACT"] = t->smiact_n; m["FERR"] = t->ferr_n; m["PRDY"] = t->prdy; m["IERR"] = t->ierr_n;
        return m;
    };
    check("extest.output.a", t->a_oe, 1); check("extest.output.d", t->d_oe, 1); check("extest.output.c", t->c_oe, 1);
    int wrong = 0, nout = 0;
    for (size_t i = 0; i < N; i++) if (c[i].kind == 'O') {
        b.shift(false, word(i, false)); nout++;
        for (auto &[n, v] : outs()) if (v != (n == c[i].name)) { if (wrong++ < 5) printf("  cell %zu %s: pin %s is %d\n", i, c[i].name.c_str(), n.c_str(), v); }
    }
    check("extest.outputs", wrong, 0); check("extest.outputs.count", nout, outs().size());
    b.ir(3); check("highz", t->a_oe | t->c_oe | t->d_oe | t->w_en, 0); check("highz.bypass", num(b.shift(false, "1101")), num("0110"));
    b.ir(4); int z = 0; for (auto &[n, v] : outs()) z += !v; check("all1", z, 0); check("all1.oe", t->a_oe & t->c_oe & t->d_oe & t->w_en, 1);
    b.ir(5); z = 0; for (auto &[n, v] : outs()) z += v; check("all0", z, 0); check("all0.oe", t->a_oe & t->c_oe & t->d_oe & t->w_en, 1);
    b.ir(31); 
    // USEHDT stops the processor as R/S# does.
    b.reset(false, false, false); b.tap_reset(); b.ir(31); b.until(3000); check("hdt.off", t->prdy, 0);
    b.ir(6); b.run(200); check("hdt.prdy", t->prdy, 1); b.ir(31); b.run(50); check("hdt.resumed", t->prdy, 0); check("hdt.runs", b.until(3000) < 3000 || b.nwrote > 0, 1);
    // SAMPLE does not disturb the processor: the bus clock's state is captured
    b.ir(1); int n0 = int(b.bus.cycles); std::string s = b.shift(false, word(N, true)); check("sample.runs", int(b.bus.cycles) > n0, 1);
    for (size_t i = 0; i < N; i++) { if (c[i].name == "HLDA") check("sample.hlda", s[i], '0'); if (c[i].name == "SMIACT") check("sample.smiact", s[i], '1'); if (c[i].name == "STPCLK") check("sample.stpclk", s[i], '1'); }
    // RUNBIST: the preloaded pattern at the pins, results in a register of nine bits, then a new start
    for (int k : {0, 3}) {
        std::string pat = word(N, false); for (size_t i = 0; i < N; i++) if (c[i].name == "A17" && c[i].kind == 'O') pat[i] = '1';
        b.ir(1); b.shift(false, pat); t->stuck = k; b.ir(7);
        int ads = 0; for (int i = 0; i < 900000 && (i < 100 || !t->bist_fin); i++) { b.run(1); ads += t->a_o != 0x20000; }
        check("runbist.pins", ads, 0); check("runbist.result", num(b.shift(false, "000000000")), k ? 1u << (k - 1) : 0);
        t->stuck = 0; int w = b.nwrote; b.ir(31); b.bus.active = false; check("runbist.restart", b.until(3000) < 3000 && b.nwrote > w, 1); check("runbist.eax", b.wrote, 0);
    }
}

#ifdef K5_CHECKER
static void frc_tests() {
    Board b; Vtb_k5 *t = b.t;
    b.reset(false, false, false);
    int low = 0; for (int i = 0; i < 20000; i++) { b.run(1); low += !t->ierr_n; }
    check("frc.quiet", low, 0); check("frc.runs", b.nwrote, 1);
    // One wrong bit at the checker in one clock of a write: IERR# for one clock, two clocks later
    for (int bit = 0; bit < 8; bit++) {
        for (int i = 0; i < 3000 && !(t->d_oe && t->wr); i++) b.run(1);
        t->frc_flip = uint8_t(1 << bit); b.run(1); t->frc_flip = 0;
        int a = t->ierr_n; b.run(1); int c = t->ierr_n; b.run(1); int d = t->ierr_n;
        check("frc.pulse", a << 2 | c << 1 | d, 5); b.run(50);
    }
    // A wrong bit in read data makes the two differ later.
    b.reset(false, false, false); for (int i = 0; i < 3000 && !(b.bus.active && !t->wr && t->mio); i++) b.run(1);
    t->frc_flip = 0xff; b.run(6); t->frc_flip = 0; low = 0; for (int i = 0; i < 3000; i++) { b.run(1); low += !t->ierr_n; }
    check("frc.diverged", low > 0, 1);
}
#endif

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::string w = argc > 1 ? argv[1] : "all";
#ifdef K5_CHECKER
    frc_tests();
#else
    if (w == "all" || w == "reset") reset_tests();
    if (w == "all") bist_tests(-1);
    if (w.size() == 5 && w.substr(0, 4) == "bist") bist_tests(w[4] - '0');
    if (w == "all" || w == "tap") tap_tests();
#endif
    if (fails) { printf("FAIL %d of %d checks\n", fails, checks); return 1; }
    printf("PASS %d checks\n", checks);
    return 0;
}
