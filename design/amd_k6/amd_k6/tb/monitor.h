// Bus protocol monitor: chapters 5 and 6 of the AMD-K6 data sheet (DS), checked in
// every CLK of every simulation. It sees only pins and their output enables, and
// follows the bus with its own model. Adapted from the monitor of the K5.
// "Clock n" is the time between two rising edges of CLK; what is driven in clock n
// is sampled at its end.
#pragma once
#include <cstdint>
#include <cstdio>
#include <string>

template <class T> struct Monitor {
    struct Pins {
        bool ads, a_oe, be_oe, c_oe, d_oe, hlda, hit, hitm, lock, breq, pchk, apchk, cache, mio, dc, wr, scyc, pcd, pwt;
        bool ahold, boff, hold, eads, brdy, ken, na, reset;
        uint32_t a; uint8_t be; uint64_t d;
    } p[4] = {};                                 // p[0]: this clock
    struct Def { bool cache, mio, dc, wr, lock, scyc, pcd, pwt; uint8_t be; uint32_t a; bool a_ok; };
    long n = 0, errors = 0;
    int since_reset = 0;
    // The cycle whose data moves, and the one that started behind it
    bool act = false, two = false;
    Def cy = {}, nx = {};
    bool kv = false, kl = false, nkv = false, nkl = false;       // KEN# was sampled
    int beat = 0;
    long age = 0, turn = -9;                     // clocks since ADS#; the clock in which the data bus turns
    long nak = 0, nnak = 0, skip = -9;           // clock of NA#, also for the second cycle; clock in which it does not count
    long last_end = -100, freed = -100;          // last BRDY#; the same if NA# came before it
    bool was_busy = false;                       // a cycle was under way in the clock before
    bool count = false;                          // a locked sequence has as many writes as reads (the core)
    int owed = 0;
    bool inta = false, lockrd = false, inlock = false;
    // Inquiries
    bool hm = false, wbsn = false, wbsn_nx = false;
    uint32_t hma = 0;
    long hmstart = 0;
    bool eadsv[4] = {}, eadsp[4] = {}, rd[4] = {};
    uint32_t eadsa[4] = {};
    // How often
    long cycles = 0, snoops = 0, hits = 0, boffs = 0, holds = 0, overlap = 0, turns = 0, wb_twice = 0;

    void bad(const std::string &s) { if (errors++ < 10) { printf("error: bus clock %ld: %s\n", n, s.c_str()); fflush(stdout); } }

    void clock(T &t) {
        n++;
        for (int i = 3; i > 0; i--) { p[i] = p[i - 1]; eadsv[i] = eadsv[i - 1]; eadsa[i] = eadsa[i - 1]; eadsp[i] = eadsp[i - 1]; rd[i] = rd[i - 1]; }
        Pins &c = p[0];
        const Pins &q = p[1], &r = p[2];
        c = {!t.ads_n, bool(t.a_oe), bool(t.be_oe), bool(t.c_oe), bool(t.d_oe), bool(t.hlda), !t.hit_n, !t.hitm_n, !t.lock_n, bool(t.breq), !t.pchk_n, !t.apchk_n,
             !t.cache_n, bool(t.mio), bool(t.dc), bool(t.wr), bool(t.scyc), bool(t.pcd), bool(t.pwt),
             bool(t.ahold), !t.boff_n, bool(t.hold), !t.eads_n, !t.brdy_n || !t.brdyc_n, !t.ken_n, !t.na_n, bool(t.reset),
             uint32_t(t.a_o) << 3, uint8_t(~t.be_n), t.d_o};
        eadsv[0] = rd[0] = false;
        since_reset = c.reset ? 0 : since_reset + 1;
        if (since_reset < 4) {
            act = two = hm = inta = lockrd = inlock = was_busy = false; last_end = freed = n - 100;
            if (since_reset == 0 && q.reset && r.reset && p[3].reset) {   // DS table 25
                if (c.a_oe || c.be_oe || c.d_oe || !c.c_oe) bad("a bus is driven during RESET, or control floats");
                if (c.ads || c.hlda || c.apchk || c.breq || c.cache || c.dc || c.hit || c.hitm || c.lock || c.mio || c.pcd || c.pchk || c.pwt || c.scyc || c.wr) bad("level of an output during RESET");
            }
            return;
        }
        // ---- HOLD and floating (DS 5.25, tables 15 and 16) ----
        // HLDA is on one edge after HOLD was sampled, if nothing ran
        bool hlda = r.hold && !was_busy && !inlock;
        if (c.hlda != hlda) bad(c.hlda ? "HLDA too early or too long" : "HLDA missing");
        if (c.hlda && !q.hlda) holds++;
        if (q.boff && !r.boff) boffs++;
        bool on = !q.boff && !c.hlda;
        if (c.c_oe != on || c.be_oe != on) bad("cycle signals floated or driven at the wrong time");
        if (c.a_oe != (on && !q.ahold)) bad("address bus floated or driven at the wrong time");

        // ---- Address strobe ----
        if (q.boff) act = two = wbsn = wbsn_nx = false;
        bool ads = c.c_oe && c.ads, second = false;
        if (ads) {
            cycles++;
            Def d = {c.cache, c.mio, c.dc, c.wr, c.lock, c.scyc, c.pcd, c.pwt, c.be, c.a, c.a_oe};
            if (q.ads && q.c_oe) bad("ADS# longer than one clock");
            if (!c.breq) bad("BREQ not on with ADS#");
            if (q.hold && !inlock) bad("ADS# although HOLD is on");
            bool wbn = hm && c.cache && c.wr && c.mio;
            if (hm) {
                if (!wbn) bad("a cycle before the write-back of an inquiry");
                if (c.a_oe && (c.a & ~31u) != hma) bad("the wrong line is written back after an inquiry");
                if (n - hmstart < 2) bad("write-back earlier than two clocks after HITM#");
            } else if (q.ahold) bad("ADS# although AHOLD is on");
            second = act;
            if (act) {
                overlap++;
                if (two) bad("a third cycle");
                if (!nak || n - nak < 2) bad("ADS# inside a cycle without NA#");
                if (cy.lock || c.lock || !cy.mio || !c.mio || hm) bad("a cycle of this kind may not overlap another one");
            } else if (n - last_end < 2 && freed != last_end) bad("no idle clock between two cycles without NA#");
            if (c.cache && !c.mio) bad("CACHE# outside of memory");
            if (c.cache && c.wr && (c.be != 0xff || (c.a_oe && c.a & 31))) bad("write-back not from the start of a line");
            if (c.cache && !c.wr && c.lock) bad("a locked read with CACHE#");
            if (c.be == 0) bad("no byte enable");
            if (c.scyc && !c.lock) bad("SCYC without LOCK#");
            if (inlock && !c.lock) bad("LOCK# not on during a locked sequence");
            if (!c.mio && !c.dc) {
                uint8_t be = c.be;
                if (c.wr) {                      // DS table 24
                    if (c.a != 0 && !(c.a == 0x10 && be == 0x04)) bad("address of a special cycle");
                    if (be != 0x04 && be != 0x10 && be != 0x08 && be != 0x02 && be != 0x01) bad("unknown special cycle");
                } else if (c.a || be != (inta ? 0x01 : 0x10) || !c.lock) bad("interrupt acknowledge cycle");
            }
            if (inta && !hm && (c.mio || c.dc || c.wr)) bad("a cycle between the two interrupt acknowledge cycles");
            if (c.lock && !hm) {
                if (!inlock) owed = 0;
                inlock = true;
                lockrd = !c.wr;
            }
            if (second) { nx = d; wbsn_nx = false; two = true; nkv = false; nnak = 0; skip = n + 1; }
            else { cy = d; act = true; beat = 0; kv = false; nak = 0; age = 0; wbsn = wbn; }
        }
        if (act && !(ads && !second)) age++;
        // The definition stays until NA# or the last BRDY#
        if (act && !ads && !second) {
            const Def &d = two ? nx : cy;
            if (c.c_oe && (c.be != d.be || c.cache != d.cache || c.mio != d.mio || c.dc != d.dc || c.wr != d.wr || c.pcd != d.pcd || c.pwt != d.pwt)) bad("definition changed during a cycle");
            if (c.a_oe && d.a_ok && c.a != d.a) bad("address changed during a cycle");
        }
        if (c.a_oe && __builtin_parity(c.a >> 5) != t.ap_o) bad("AP");
        if (inlock && c.c_oe && !c.lock) bad("LOCK# went off during a locked sequence");
        if (!inlock && c.c_oe && c.lock) bad("LOCK# outside of a locked sequence");

        // ---- HITM# ----
        if (c.hitm && !q.hitm) {
            if (!eadsv[2]) bad("HITM# without an inquiry");
            if (!c.hit) bad("HITM# without HIT#");
            hm = true; hma = eadsa[2]; hmstart = n;
            // The line may be on the bus already, or just written; then it is not written again
            auto its = [&](const Def &d) { return d.cache && d.wr && (d.a & ~31u) == hma; };
            if (act && its(cy)) { wbsn = true; wb_twice++; }
            else if (act && two && its(nx)) { wbsn_nx = true; wb_twice++; }
            else if (wb_end == n - 1 && wb_end_a == hma) { hm = false; wb_twice++; }
        }

        // ---- Data (DS 5.17) ----
        bool want = act && cy.wr && age >= 1 && turn != n && !c.hlda && !q.boff;
        if (c.d_oe != want) bad(c.d_oe ? "data driven at the wrong time" : "write data missing");
        if (c.d_oe) {
            for (int i = 0; i < 8; i++) if (__builtin_parity(unsigned(c.d >> 8 * i) & 0xff) != (t.dp_o >> i & 1)) { bad("DP"); break; }
            if (q.d_oe && !q.brdy && c.d != q.d) bad("write data changed without BRDY#");
        }
        bool busy = act;
        if (act && age >= 1 && !c.boff) {
            bool sample = turn != n;
            // NA#
            if (c.na && n != skip) {
                if (!two) { if (!nak) nak = n; if (!kv) { kv = true; kl = c.ken; } }
                else { if (!nnak) nnak = n; if (!nkv) { nkv = true; nkl = c.ken; } }
            }
            if (c.brdy && sample) {
                if (!kv) { kv = true; kl = c.ken; }
                bool burst = cy.cache && (cy.wr || kl);
                if (!cy.wr && !(!cy.mio && !cy.dc && cy.be == 0x10))
                    for (int i = 0; i < 8; i++) if ((burst || cy.be >> i & 1) && __builtin_parity(unsigned(t.d_i >> 8 * i) & 0xff) != (t.dp_i >> i & 1)) rd[0] = true;
                if (++beat == (burst ? 4 : 1)) {
                    last_end = n;
                    freed = nak && nak < n && !cy.lock ? n : -100;
                    if (cy.cache && cy.wr) { wb_end = n; wb_end_a = cy.a_ok ? cy.a & ~31u : hma; }
                    if (cy.lock && !wbsn) {
                        owed += !cy.wr;
                        if (!cy.mio && !cy.dc) { inta = !inta; if (!inta) inlock = false; }
                        else if (cy.wr && !(count ? --owed > 0 : more)) inlock = false;
                    }
                    if (wbsn) { hm = false; wbsn = false; }
                    act = false;
                    if (two) {
                        if (cy.wr != nx.wr) { turn = n + 1; turns++; }
                        cy = nx; wbsn = wbsn_nx; wbsn_nx = false; kv = nkv; kl = nkl; nak = nnak; act = true; two = false; beat = 0; age = 1;
                    }
                }
            }
        }
        was_busy = busy;
        if (c.pchk != rd[2]) bad(c.pchk ? "PCHK# without a parity error" : "PCHK# missing one edge after a parity error");

        // ---- Inquiries (DS 5.19, 5.23, 5.24) ----
        bool ok = c.eads && !c.a_oe && !q.a_oe && !c.hitm && !eadsv[1];
        eadsv[0] = ok; eadsa[0] = uint32_t(t.a_i) << 5; eadsp[0] = __builtin_parity(t.a_i) != t.ap_i;
        if (ok) snoops++;
        if (c.apchk != (eadsv[2] && eadsp[2])) bad("APCHK#");
        if (!eadsv[2] && c.hit != q.hit) bad("HIT# changed without an inquiry");
        if (eadsv[2] && c.hit) hits++;
        if (!c.hitm && q.hitm && wb_end != n - 2) bad("HITM# not negated one edge after the last BRDY# of the write-back");
        if (c.hitm && q.hitm && !hm && wb_end < n - 1) bad("HITM# still on after the write-back");
    }
    bool more = false;                           // the bench knows that a locked sequence goes on after a write
    long wb_end = -100;                          // the last write-back that ended, and its line
    uint32_t wb_end_a = 1;
};
