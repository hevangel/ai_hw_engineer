// A board for the K6: memory, waits, NA#, and other bus masters that take the bus
// with HOLD, AHOLD or BOFF# and make inquiries. Everything is random unless `calm`.
// It also drives inputs in clocks in which the data sheet says that they are ignored.
#pragma once
#include <cstdint>
#include <cstdio>
#include <deque>
#include <functional>
#include <random>
#include "monitor.h"

template <class T> struct Board {
    T &t;
    Monitor<T> mon;
    std::mt19937 rng{1};
    explicit Board(T &top) : t(top) {}
    unsigned below(unsigned k) { return rng() % k; }

    // ---- What it does; to be set by the bench ----
    bool calm = true;                            // no waits, no other bus masters
    int slow = 1;                                // waits below this
    int na = 0, masters = 0, ewbe = 0, parity = 0;    // about one of so many clocks or chances; 0: never
    std::function<bool(uint32_t)> ken = [](uint32_t) { return true; }, wb = [](uint32_t) { return true; };
    std::function<uint32_t()> line = [] { return 0u; };                       // address for an inquiry

    // ---- Cycles ----
    struct Cycle {
        uint32_t a; uint8_t be; bool mio, dc, wr, cache, lock, scyc, pcd, pwt, inquiry;
        bool kv, burst; int beat, wait; uint64_t d[4];
        bool ken, wb;
        bool have;
    };
    std::deque<Cycle> run;
    std::function<uint64_t(uint32_t, const Cycle &)> read = [](uint32_t, const Cycle &) { return 0ull; };    // a quadword
    std::function<void(uint32_t, uint8_t, uint64_t)> write = [](uint32_t, uint8_t, uint64_t) {};
    std::function<void(Cycle &)> started = [](Cycle &) {};                    // at ADS#
    std::function<void(Cycle &)> ended = [](Cycle &) {};
    std::function<void(uint32_t, bool, bool, bool)> answered = [](uint32_t, bool, bool, bool) {};   // line, INV, HIT#, HITM#
    long clocks = 0, aborted = 0;
    bool turn = false, second_new = false;
    int latency = 0, phase = 0;                  // waits before the first transfer if calm
    // Whether the next processor clock ends with a rising edge of CLK; the ratio may be a half
    bool edge() {
        int ratio = t.ratio < 4 ? 4 : t.ratio;   // not known before the first RESET
        phase += 2;
        if (phase < ratio) return false;
        phase -= ratio;
        return true;
    }

    // ---- Inquiries that a test asks for: AHOLD, one after another ----
    struct Ask { uint32_t a; bool inv; };
    std::deque<Ask> asks;
    bool asking() const { return !asks.empty() || kind; }

    // ---- Another master ----
    int kind = 0, step = 0, left = 0, pause = 0;  // 1 AHOLD, 2 HOLD, 3 BOFF#
    bool told = false;
    struct Pending { uint32_t a; bool inv; int at; };
    std::deque<Pending> eads;
    int awake = 0;                                // clocks since RESET: no other master in the first ones
    int off = 0;                                  // clocks in which the address bus was not driven

    void reset() {
        run.clear(); asks.clear(); kind = step = left = 0; pause = 5; phase = 0; eads.clear(); off = 0; turn = second_new = false;
        t.brdy_n = t.brdyc_n = t.na_n = t.ken_n = t.boff_n = t.eads_n = 1;
        t.ahold = t.hold = t.inv = t.ewbe_n = 0; t.wbwt = 1; t.a_i = 0; t.ap_i = 0; t.d_i = 0; t.dp_i = 0;
    }

    // Before a rising edge of CLK: what is sampled there
    void sample() {
        mon.clock(t);
        clocks++;
        awake = t.reset ? 0 : awake + 1;
        if (t.reset) { run.clear(); return; }
        bool ads = !t.ads_n && t.c_oe;
        turn = false;
        if (!t.boff_n) {
            aborted += run.size() + ads;
            run.clear(); second_new = false;
        } else {
            if (!run.empty() && brdy_now) {
                Cycle &c = run.front();
                if (c.wr) c.d[c.beat] = t.d_o;
                if (++c.beat == (c.burst ? 4 : 1)) {
                    if (c.wr) for (int i = 0; i < c.beat; i++) if (c.mio) write(c.a + 8 * i, c.be, c.d[i]);
                    ended(c);
                    bool was = c.wr;
                    run.pop_front();
                    if (!run.empty() || ads) turn = was != (run.empty() ? bool(t.wr) : run.front().wr);
                } else c.wait = calm ? 0 : below(3) ? 0 : below(slow);
            }
            if (ads) {
                Cycle c = {};
                c.a = uint32_t(t.a_o) << 3; c.be = uint8_t(~t.be_n);
                c.mio = t.mio; c.dc = t.dc; c.wr = t.wr; c.cache = !t.cache_n; c.lock = !t.lock_n; c.scyc = t.scyc; c.pcd = t.pcd; c.pwt = t.pwt;
                c.inquiry = !t.hitm_n && c.wr && c.cache;
                if (c.inquiry) c.a = hit_line;    // from its own copy: AHOLD may be on
                c.ken = c.cache && !c.wr && ken(c.a);
                c.wb = wb(c.a);
                c.burst = c.cache && (c.wr || c.ken);
                c.wait = calm ? latency : below(slow);
                started(c);
                run.push_back(c);
            }
        }
        for (auto &e : eads) if (--e.at == 0) {
            if (!t.hitm_n) hit_line = e.a << 5;
            answered(e.a << 5, e.inv, !t.hit_n, !t.hitm_n);
        }
        if (!eads.empty() && !eads.front().at) eads.pop_front();
        off = t.a_oe ? 0 : off + 1;
    }
    bool brdy_now = false;
    uint32_t hit_line = 0;

    static uint8_t dp(uint64_t v) {
        uint8_t p = 0;
        for (int i = 0; i < 8; i++) p |= uint8_t(__builtin_parity(unsigned(v >> 8 * i) & 0xff) << i);
        return p;
    }

    // After the edge: the inputs of the next clock
    void drive() {
        // ---- Data ----
        t.d_i = calm ? 0 : uint64_t(rng()) << 32 | rng(); t.dp_i = calm ? 0 : rng();
        t.ken_n = calm ? 1 : below(2); t.wbwt = calm ? 1 : below(2);
        t.na_n = 1; t.brdy_n = t.brdyc_n = 1;
        brdy_now = false;
        bool ads = !t.ads_n && t.c_oe;
        if (!run.empty()) {
            Cycle &c = run.front(), &l = run.back();
            if (!turn && c.wait-- <= 0) {
                brdy_now = true;
                bool copy = !calm && below(4) == 0;
                t.brdy_n = copy; t.brdyc_n = !copy;
                if (!c.kv) { t.ken_n = !(c.cache ? c.ken : below(2)); t.wbwt = c.wb; }
                if (!c.wr) {
                    if (!c.have) for (int i = 0; i < 4; i++) {
                        c.d[i] = read(c.a ^ 8 * i, c);
                        if (!c.burst) for (int b = 0; b < 8; b++) if (!(c.be >> b & 1)) c.d[i] ^= uint64_t(rng() & 0xff) << 8 * b;     // not asked for
                    }
                    c.have = true;
                    t.d_i = c.d[c.beat]; t.dp_i = dp(t.d_i);
                    if (parity && below(parity) == 0) t.dp_i ^= 1 << below(8);
                }
            }
            // NA#: KEN# and WB/WT# of the cycle that started last. In the first clock after
            // the ADS# of a second cycle it is ignored
            bool ignored = second_new;
            if (na && !ads && below(na) == 0) {
                t.na_n = 0;
                if (!ignored) {
                    if (!l.kv) { t.ken_n = !(l.cache ? l.ken : below(2)); t.wbwt = l.wb; }
                    l.kv = true;
                }
            }
            if (brdy_now) c.kv = true;
            second_new = false;
        } else if (!calm && below(4) == 0) t.brdy_n = 0;          // nothing runs: ignored
        if (ads && run.size() == 1) second_new = true;
        // ---- EWBE# ----
        if (ewbe) t.ewbe_n = below(ewbe) == 0 ? 1 : t.ewbe_n && below(4);
        // ---- Other masters ----
        t.eads_n = 1; t.a_i = calm ? 0 : rng() >> 5; t.inv = calm ? 0 : below(2); t.ap_i = __builtin_parity(t.a_i);
        if (!kind) {
            if (!asks.empty()) { kind = 1; step = 0; left = 1; told = true; }
            else if (pause > 0 || awake < 6) pause -= pause > 0;
            else if (masters && below(masters) == 0) { kind = 1 + below(3); step = 0; left = 1 + below(3); told = false; }
        }
        if (kind) {
            t.ahold = kind == 1; t.hold = kind == 2; t.boff_n = kind != 3;
            step++;
            bool may = !t.a_oe && off >= 1 && t.hitm_n && (eads.empty() || eads.back().at == 1);
            if (left > 0 && may && (told || below(3) == 0)) {
                if (told) { eads.push_back({asks.front().a >> 5, asks.front().inv, 3}); asks.pop_front(); if (!asks.empty()) left++; }
                else eads.push_back({line() >> 5, bool(below(2)), 3});
                t.eads_n = 0; t.a_i = eads.back().a; t.inv = eads.back().inv; t.ap_i = __builtin_parity(eads.back().a);
                if (parity && below(parity) == 0) t.ap_i ^= 1;
                left--;
            } else if (left == 0 && (told ? eads.empty() : below(3) == 0)) {
                kind = 0; pause = told ? 0 : below(20);
                t.ahold = t.hold = 0; t.boff_n = 1;
            } else if (step > 40 && !told) left = 0;                       // it could not ask
        }
        // Inquiries that do not count: the processor drives the address or just did, or HITM# is on
        if (!calm && awake > 6 && t.eads_n && (t.a_oe || off < 1 || !t.hitm_n || (!eads.empty() && eads.back().at == 2)) && below(4) == 0) t.eads_n = 0;
    }
};
