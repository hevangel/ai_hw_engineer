// Bus protocol monitor: the timing rules of AMD 18524C table 5-1 and
// section 5.2, checked in every CLK of every simulation. It sees only pins
// and their output enables. "Clock n" is the time between two rising edges;
// an input driven in clock n is sampled at its end.
#pragma once
#include <cstdint>
#include <cstdio>
#include <string>
#include "Vtb_k5.h"

struct K5Monitor {
    struct Pins {
        bool ads, aoe, coe, doe, hlda, hit, hitm, lock, breq, pchk, apchk, cache, mio, dc, wr, scyc;
        bool ahold, boff, hold, eads, inv, brdy, ken, na, rst;
        uint32_t a; uint8_t be; uint64_t d; bool perr, aperr, smiact, ewbe;
    } p[4] = {};                         // p[0]: this clock
    uint64_t n = 0, errors = 0, cycles = 0, snoops = 0, boffs = 0, holds = 0;
    int since_reset = 0;
    // Cycle in progress
    bool act = false, kval = false, kenl = false, wbsnoop = false;
    int beat = 0, last_end = -100, age = 0;
    uint32_t a0 = 0;
    // Pipelining (data sheet 18522F p. 47 to 50): the cycle in its data phase and the one behind it
    enum Kind { CODE, CODEFILL, DATA, IOREAD, WRITE, OTHER };
    struct Def { Kind kind; bool cache, mio, dc, wr, lock; uint8_t be; } cy = {}, nx = {};
    bool two = false, ewhold = false;
    int nak = 0, turn = 0;                // clock of NA#
    uint64_t pairs[6][6] = {};
    static Kind kind(const Pins &c) {
        if (c.lock || (c.cache && c.wr) || (!c.mio && !c.dc)) return OTHER;
        return c.wr ? WRITE : !c.mio ? IOREAD : c.dc ? DATA : c.cache ? CODEFILL : CODE;
    }
    static bool pair(Kind a, Kind b) {
        if (b == OTHER || a == OTHER || a == IOREAD) return false;
        if (a == WRITE) return true;
        if (a == DATA) return b == CODE || b == CODEFILL;
        return b != WRITE && !(a == CODE && (b == CODE || b == CODEFILL));
    }
    bool inta = false;                   // between the two interrupt acknowledge cycles
    // Inquire cycle that hit a modified line
    bool hm = false;
    uint32_t hma = 0;
    int hmstart = 0;
    bool eadsv[4] = {}; uint32_t eadsa[4] = {}; bool eadsp[4] = {};
    int lastlockend = -100;
    bool lockrd = false;                  // the last cycle was a locked read
    void bad(const std::string &s) { if (errors++ < 10) printf("PROTOCOL clock %lu: %s\n", (unsigned long)n, s.c_str()); }
    bool off = false;
    void clock(Vtb_k5 *t) {
        if (off) return;
        n++;
        for (int i = 3; i > 0; i--) { p[i] = p[i - 1]; eadsv[i] = eadsv[i - 1]; eadsa[i] = eadsa[i - 1]; eadsp[i] = eadsp[i - 1]; }
        Pins &c = p[0];
        const Pins &q = p[1], &r = p[2];
        c = {!t->ads_n, bool(t->a_oe), bool(t->c_oe), bool(t->d_oe), bool(t->hlda), !t->hit_n, !t->hitm_n, !t->lock_n, bool(t->breq), !t->pchk_n, !t->apchk_n, !t->cache_n, bool(t->mio), bool(t->dc), bool(t->wr), bool(t->scyc),
             bool(t->ahold), !t->boff_n, bool(t->hold), !t->eads_n, bool(t->inv), !t->brdy_n, !t->ken_n, !t->na_n, bool(t->reset),
             t->a_o, uint8_t(~t->be_n), t->d_o, false, false, !t->smiact_n, !t->ewbe_n};
        eadsv[0] = false;
        if (c.rst) since_reset = 0; else since_reset++;
        if (since_reset < 6) { act = false; hm = false; inta = false; last_end = int(n) - 100; return; }
        int now = int(n);
        // Hold requests and floating
        if (c.hlda != q.hlda) {
            if (c.hlda != r.hold) bad("HLDA changed without HOLD two clocks before");
            if (c.hlda && act) bad("HLDA inside a bus cycle");
            if (c.hlda && now - last_end < 2) bad("HLDA earlier than two clocks after the last BRDY#");
            if (c.hlda) holds++;
        }
        if (!c.hlda && q.hlda && r.hold) bad("HLDA negated while HOLD was on");
        if (c.hlda && !r.hold && !p[3].hold) bad("HLDA later than two clocks after HOLD ended");
        if (q.boff && !r.boff) boffs++;
        bool coe = !q.boff && !c.hlda;
        if (c.coe != coe) bad("cycle signals floated or driven at the wrong time");
        if (c.aoe != (coe && !q.ahold)) bad("address bus floated or driven at the wrong time");
        // Address strobe
        if (q.boff) { act = false; two = false; nak = 0; }        // the cycles were aborted
        bool second = false;
        if (c.coe && c.ads) {
            cycles++;
            if (q.ads && q.coe) bad("ADS# longer than one clock");
            second = act;
            bool early = act || now - last_end < 2;
            if (early) {
                Def d = {kind(c)};
                if (!nak || now - nak < 3) bad("ADS# inside a bus cycle or without a dead clock, and not two clocks after NA#");
                else if (two) bad("a third cycle");
                else if (!pair(cy.kind == CODEFILL && !kenl ? CODE : cy.kind, d.kind)) bad("pipelined cycles that AMD does not list: " + std::to_string(cy.kind) + " and " + std::to_string(d.kind));
                pairs[cy.kind][d.kind]++;
            }
            if (ewhold && c.wr && !hm && (c.mio || c.dc)) bad("write while EWBE# is high");
            if (q.boff || q.hlda || (q.hold && !c.lock)) bad("ADS# too early after BOFF#, HLDA or HOLD");
            wbsnoop = hm;
            if (q.ahold && !wbsnoop) bad("ADS# while AHOLD");
            if (hm) {
                if (now - hmstart < 2) bad("writeback earlier than two clocks after HITM#");
                if (!(c.cache && c.wr && c.mio)) bad("a cycle ran before the writeback of an inquire hit");
                if (c.aoe && (c.a & ~31u) != hma) bad("writeback of a different line than the inquired one");
            }
            if (c.cache && c.wr && (c.be != 0xff || (c.a & 31 && c.aoe))) bad("writeback not at the start of a line or with byte enables");
            if (c.cache && !c.mio) bad("CACHE# outside memory cycles");
            if (c.be == 0) bad("no byte enable");
            if (c.scyc && !c.lock) bad("SCYC without LOCK#");
            if (lockrd && !hm && !c.lock) bad("unlocked cycle between a locked read and its write");
            if (!hm) lockrd = c.lock && !c.wr && (c.mio || c.dc);
            if (!c.mio && !c.dc && c.wr && c.be != 0x01 && c.be != 0x02 && c.be != 0x04 && c.be != 0x08 && c.be != 0x10 && c.be != 0x20) bad("unknown special cycle");
            if (!c.mio && !c.dc && !c.wr) {
                if (c.a || c.be != (inta ? 0x01 : 0x10) || !c.lock) bad("interrupt acknowledge cycle with a wrong address, BE# or LOCK#");
            } else if (inta && !hm) bad("a cycle between the two interrupt acknowledge cycles");
            if (!c.breq) bad("BREQ not on with ADS#");
            Def d = {kind(c), c.cache, c.mio, c.dc, c.wr, c.lock, c.be};
            if (second) { nx = d; two = true; } else { cy = d; act = true; beat = 0; kval = false; age = 0; nak = 0; }
            a0 = c.a;
        }
        if (act && !(c.ads && !second)) {
            age++;
            if (age >= 1) {
                const Pins &s = q;
                if (c.coe && !c.ads && (c.be != s.be || c.cache != s.cache || c.mio != s.mio || c.dc != s.dc || c.wr != s.wr || c.lock != s.lock || c.scyc != s.scyc)) bad("cycle definition changed inside a cycle");
                if (c.aoe && s.aoe && !c.ads && c.a != s.a) bad("address changed inside a cycle");
            }
            if (c.coe && turn != now && c.doe != cy.wr) bad("data bus not driven as the cycle asks");
            if (turn == now && (c.doe || c.brdy)) bad("data bus used while it turns around");
            if (cy.wr && !q.ads && !q.brdy && age >= 2 && c.doe && c.d != q.d) bad("write data changed without BRDY#");
        }
        if (!act && c.doe) bad("data bus driven outside a write");
        // Data transfers; BOFF# overrides BRDY#
        bool brdy_read = false;
        if (c.ewbe) ewhold = false;
        if (act && age >= 1 && !c.boff && c.coe) {
            if (c.na && !kval && !two) nak = now;
            if (!kval && ((c.na && !two) || c.brdy)) { kval = true; kenl = c.ken; }
            if (c.brdy) {
                brdy_read = !cy.wr;
                for (int i = 0; i < 8; i++) if (cy.be >> i & 1) c.perr |= __builtin_parity(unsigned(t->d_i >> (8 * i)) & 0xff) != (t->dp_i >> i & 1);
                beat++;
                bool burst = cy.cache && (cy.wr || kenl);
                if (beat == (burst ? 4 : 1)) {
                    act = false; last_end = now;
                    if (!cy.mio && !cy.dc && !cy.wr) inta = !inta;
                    if (cy.wr && !c.ewbe && (cy.mio || cy.dc)) ewhold = true;
                    if (two) {
                        if (cy.wr && !nx.wr) turn = now + 1;
                        cy = nx; two = false; act = true; beat = 0; kval = false; age = 1; nak = 0;
                    }
                    if (wbsnoop) { hm = false; wbsnoop = false; }
                }
            }
        }
        rd[2] = rd[1]; rd[1] = rd[0]; rd[0] = brdy_read && c.perr;
        if (c.pchk != rd[2]) bad(c.pchk ? "PCHK# without a parity error" : "PCHK# missing two clocks after a parity error");
        // Inquire cycles
        bool ok = c.eads && !c.hitm && !eadsv[1] && ((c.ahold && q.ahold && r.ahold) || (!c.aoe && q.boff && r.boff) || (c.hlda && q.hold));
        eadsv[0] = ok; eadsa[0] = t->a_i & ~31u; eadsp[0] = __builtin_parity(t->a_i >> 5) != t->ap_i;
        if (ok) snoops++;
        if (c.apchk != (eadsv[2] && eadsp[2])) bad("APCHK# wrong two clocks after EADS#");
        if (!eadsv[2] && c.hit != q.hit) bad("HIT# changed without EADS# two clocks before");
        if (c.hitm && !q.hitm) {
            if (!eadsv[2]) bad("HITM# without EADS# two clocks before");
            if (!c.hit) bad("HITM# without HIT#");
            hm = true; hma = eadsa[2]; hmstart = now;
        }
        if (!c.hitm && q.hitm && last_end != now - 1) bad("HITM# not negated one clock after the last BRDY# of the writeback");
        if (c.hitm && !hm && last_end != now) bad("HITM# still on after the writeback");
    }
    bool rd[3] = {};
};
