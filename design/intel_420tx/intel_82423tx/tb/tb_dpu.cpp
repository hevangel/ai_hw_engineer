// Random pin activity against a model of spec/spec.md written with queues.
// Every output is compared in every clock. Illegal activity (overflow, pops of
// empty buffers) is included; head values of empty buffers are not compared.
#include "Vintel_82423tx.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <deque>
#include <map>
#include <random>
#include <string>

struct Word { uint32_t d; uint8_t p; };
static uint8_t par(uint32_t d) {
    uint8_t p = 0;
    for (int b = 0; b < 4; b++) p |= __builtin_parity(d >> 8 * b & 0xFF) << b;
    return p;
}

static std::map<std::string, long> seen;
static long cycle;

static void expect(const char *what, uint64_t got, uint64_t want) {
    if (got == want) return;
    std::printf("cycle %ld: %s is %llx, expected %llx\n", cycle, what,
                (unsigned long long)got, (unsigned long long)want);
    std::exit(1);
}

struct Fifo {
    std::deque<Word> q;
    void step(bool clear, bool push, bool pop, Word w, const char *name) {
        if (clear) { q.clear(); return; }
        bool take = pop && !q.empty();
        if (take) { q.pop_front(); seen[std::string(name) + " pop"]++; }
        if (push && q.size() < 4) { q.push_back(w); seen[std::string(name) + " push"]++; }
        else if (push) seen[std::string(name) + " overflow"]++;
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    std::mt19937 rng(1);
    auto bit = [&](int percent) { return int(rng() % 100) < percent; };
    Vintel_82423tx d;
    Fifo hm, hp, pm, mp;
    Word mh{0, 0};
    uint32_t ph = 0;
    bool error = false;
    auto edge = [&] { d.clk = 1; d.eval(); d.clk = 0; d.eval(); };
    d.clk = 0; d.rst_n = 0;
    d.hstb_n = d.mstb_n = d.pstb_n = d.mr_w_n = 1;
    d.irdy_n = d.trdy_n = d.devsel_n = 1;
    d.eval();
    edge();
    d.rst_n = 1;
    // bus settings change now and then, so that buffers fill and drain
    int hm_p = 1, mh_p = 1, mr_w = 1, pm_h = 0, pw_r = 1, pmode = 0;
    for (cycle = 0; cycle < 2000000; cycle++) {
        if (bit(8)) hm_p = bit(50);
        if (bit(8)) mh_p = bit(50);
        if (bit(8)) mr_w = bit(50);
        if (bit(4)) pm_h = bit(50);
        if (bit(4)) pw_r = bit(50);
        if (bit(1)) pmode = bit(50);
        d.hstb_n = !bit(50); d.hm_p_n = hm_p; d.hw_r_n = bit(60);
        d.mstb_n = !bit(50); d.mh_p_n = mh_p; d.mr_w_n = mr_w;
        d.pstb_n = !bit(60); d.pm_h_n = pm_h; d.pw_r_n = pw_r;
        d.irdy_n = !bit(75); d.trdy_n = !bit(75); d.devsel_n = !bit(85);
        d.fpe = bit(5); d.pmode = pmode;
        d.hd_i = rng(); d.md_i = rng(); d.ad_i = rng();
        d.hdp_i = bit(90) ? par(d.hd_i) : rng() & 15;
        d.mdp_i = bit(90) ? par(d.md_i) : rng() & 15;
        d.eval();

        const bool on = !d.pstb_n, xfer = !d.irdy_n && !d.trdy_n && !d.devsel_n;
        const bool drive = on && d.pm_h_n != d.pw_r_n;
        const bool h_write = !d.hstb_n && d.hw_r_n, m_read = !d.mstb_n && d.mr_w_n,
                   m_write = !d.mstb_n && !d.mr_w_n;
        expect("hd_oe", d.hd_oe, !d.hstb_n && !d.hw_r_n);
        if (d.hd_oe) {
            expect("hd_o", d.hd_o, d.hm_p_n ? mh.d : ph);
            expect("hdp_o", d.hdp_o, d.hm_p_n ? mh.p : par(ph));
            seen[d.hm_p_n ? "host reads memory" : "host reads PCI"]++;
        }
        expect("md_oe", d.md_oe, !d.mr_w_n);
        Fifo &src = d.mh_p_n ? hm : pm;
        if (d.md_oe && !src.q.empty()) {
            expect("md_o", d.md_o, src.q.front().d);
            expect("mdp_o", d.mdp_o, src.q.front().p ^ (d.fpe ? 15 : 0));
        }
        expect("ad_oe", d.ad_oe, drive);
        Fifo &out = d.pm_h_n ? mp : hp;
        if (drive && !out.q.empty()) expect("ad_o", d.ad_o, out.q.front().d);
        if (!drive || !out.q.empty())
            expect("pcidp", d.pcidp, __builtin_parity(drive ? out.q.front().d : d.ad_i));
        expect("dpupe_n", d.dpupe_n, !error);

        // the edge
        error = (m_read && d.mdp_i != par(d.md_i))
                || (d.pmode && h_write && d.hdp_i != par(d.hd_i));
        if (error) seen["parity error"]++;
        const bool ph_write = on && !d.pm_h_n && d.pw_r_n;
        const bool pm_read = on && d.pm_h_n && !d.pw_r_n;
        if (ph_write && d.irdy_n && !hp.q.empty()) seen["PCI post dropped"]++;
        Word hw{d.hd_i, uint8_t(d.pmode ? d.hdp_i : par(d.hd_i))};
        hm.step(false, h_write && d.hm_p_n, m_write && d.mh_p_n, hw, "hm");
        hp.step(false, h_write && !d.hm_p_n, ph_write && (xfer || d.irdy_n), hw, "hp");
        pm.step(false, on && d.pm_h_n && d.pw_r_n && xfer, m_write && !d.mh_p_n,
                Word{d.ad_i, par(d.ad_i)}, "pm");
        mp.step(!d.pm_h_n, m_read && !d.mh_p_n, pm_read && xfer,
                Word{d.md_i, uint8_t(d.mdp_i)}, "mp");
        if (m_read && d.mh_p_n) mh = Word{d.md_i, uint8_t(d.mdp_i)};
        if (on && !d.pm_h_n && !d.pw_r_n && xfer) ph = d.ad_i;
        edge();
    }
    const char *need[] = {"hm push", "hm pop", "hm overflow", "hp push", "hp pop",
        "hp overflow", "pm push", "pm pop", "pm overflow", "mp push", "mp pop",
        "mp overflow", "host reads memory", "host reads PCI", "PCI post dropped",
        "parity error"};
    for (auto n : need) {
        std::printf("%-20s %ld\n", n, seen[n]);
        if (seen[n] < 1000) { std::printf("FAIL: %s barely exercised\n", n); return 1; }
    }
    std::printf("PASS: %ld clocks, every output as the model\n", cycle);
    return 0;
}
