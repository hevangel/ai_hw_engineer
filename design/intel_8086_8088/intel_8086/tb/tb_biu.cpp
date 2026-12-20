// BIU-level randomized requester test with an independent pin-level scoreboard
// (issue 320). Shared by the 8086 and 8088 BIUs: build with -DCHIP8086 or -DCHIP8088.
//
// A controllable requester drives CODE pops, memory/IO reads and writes, INTA and
// whole-word requests with random gaps, READY waits, HOLD and redirects. The
// checker uses only pins: it never reads the BIU phase. It checks
//   * T1 start spacing >= 4 clocks and exact 4 for an uninterrupted pair,
//   * one bus cycle (two for an 8088 word) per accepted request, in order, with
//     matching kind, address, byte lanes and write data (no replay, no phantom),
//   * CODE fetch addresses follow cs:ip across redirects, popped bytes equal memory,
//   * read data returned to the EU, including side-effecting I/O reads,
//   * no bus cycle starts and no pin is driven while HOLD is granted,
//   * the EU lookahead handshake (issue 322): a distinct next request offered on
//     eu_next_* is accepted at most once, only with the completion of the current
//     one, and starts at T1 four clocks later with exactly the offered fields.
//     Pairs modelled: second half of an odd word (read/write, memory/I/O), INTA.
//     The EU model behaves like the real shared EU: an offer appears late
//     (--offer P per clock), may be withdrawn (--wd P) and, while withdrawn,
//     changed to a different request or dropped (--drop P), and an unaccepted
//     offer is re-presented later as an ordinary level request. The first INTA
//     is a whole-word request (BE=3), followed by the second INTA or, rarely,
//     by a non-INTA request. The 8086 must leave two idle clocks after the first
//     INTA (6 clocks between T1s, plus waits) and never accepts an INTA offer.
//   * lock_i, inhibit_i, suspend_i and halted_i vary at random (--ctl P).
//   * In maximum mode an external master issues RQ/GT0 request pulses (--rq P),
//     holds the bus for a few clocks and releases it; no bus cycle may start and
//     no pin may be driven between the CPU grant pulse and the release.
// Usage: tb_biu --seed N [--max] [--cycles N] [--gap P] [--wait P] [--hold P]
//        [--flush P] [--data P] [--ctl P] [--chain P] [--offer P] [--wd P] [--drop P] [--rq P] [--no-hold-check]   (probabilities in percent)
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <map>
#include <string>
#include <vector>
#ifdef CHIP8086
#include "Vintel_8086_biu.h"
typedef Vintel_8086_biu Dut;
static const bool WIDE = true;
#else
#include "Vintel_8088_biu.h"
typedef Vintel_8088_biu Dut;
static const bool WIDE = false;
#endif
#include "verilated.h"

static uint64_t rng_state = 1;
static uint32_t rnd() {
    rng_state ^= rng_state << 13; rng_state ^= rng_state >> 7; rng_state ^= rng_state << 17;
    return (uint32_t)(rng_state >> 11);
}
static bool chance(int percent) { return (int)(rnd() % 100) < percent; }
static uint8_t hashb(uint32_t a, uint32_t salt) {
    uint32_t x = a * 2654435761u + salt * 40503u + 0x9e3779b9u;
    x ^= x >> 15; x *= 2246822519u; x ^= x >> 13;
    return (uint8_t)x;
}
[[noreturn]] static void fail(uint64_t t, const std::string &m) {
    std::printf("FAIL @clock %llu: %s\n", (unsigned long long)t, m.c_str());
    std::exit(1);
}

enum Kind { K_CODE, K_MEMRD, K_MEMWR, K_IORD, K_IOWR, K_INTA };
static const char *kname[] = {"CODE", "MEMRD", "MEMWR", "IORD", "IOWR", "INTA"};
struct Event {
    Kind kind; uint32_t addr; bool bhe; uint16_t wdata; uint16_t rdata; uint64_t start;
    bool wdata_seen;
};
struct Request {
    Kind kind; uint32_t addr; int be; uint16_t wdata; bool fetch;
};

int main(int argc, char **argv) {
    uint64_t seed = 1, cycles = 200000;
    bool maxmode = false, hold_check = true, expect_full = false;
    int gap = 30, waitp = 25, holdp = 1, flushp = 2, datap = 35, ctlp = 2, chainp = 50;
    int offerp = 70, wdp = 8, dropp = 20, rqp = 0;
    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        auto next = [&]() { return std::strtoull(argv[++i], nullptr, 0); };
        if (a == "--seed") seed = next();
        else if (a == "--max") maxmode = true;
        else if (a == "--cycles") cycles = next();
        else if (a == "--gap") gap = (int)next();
        else if (a == "--wait") waitp = (int)next();
        else if (a == "--hold") holdp = (int)next();
        else if (a == "--flush") flushp = (int)next();
        else if (a == "--data") datap = (int)next();
        else if (a == "--ctl") ctlp = (int)next();
        else if (a == "--chain") chainp = (int)next();
        else if (a == "--offer") offerp = (int)next();
        else if (a == "--wd") wdp = (int)next();
        else if (a == "--drop") dropp = (int)next();
        else if (a == "--rq") rqp = (int)next();
        else if (a == "--no-hold-check") hold_check = false;
        else if (a == "--expect-full") expect_full = true;
    }
    rng_state = seed * 0x9e3779b97f4a7c15ull + 12345;
    for (int i = 0; i < 8; i++) rnd();
    if (maxmode) holdp = 0;

    Dut dut;
    std::map<uint32_t, uint8_t> mem_written, io_written;
    std::map<uint32_t, uint32_t> io_reads;
    std::deque<Event> events;  // non-CODE events not yet matched to an accepted request
    // Requester state.
    uint16_t cs = 0x2000, ip = 0, fetch_cs = 0x2000, fetch_ip = 0;  // consume and expected fetch pointers
    bool have_req = false;
    Request req{}, next_req{}, deferred{};
    bool have_next = false, have_deferred = false, next_vis = false;
    bool ctl[4] = {false, false, false, false};
    uint64_t chain_offers = 0, chain_accepts = 0, chain_deferred = 0, chain_withdrawn = 0, chain_changed = 0;
    uint64_t chain_dropped = 0, inta_pairs = 0, rq_grants = 0;
    bool chain_check = false; Request chain_expect{};
    int64_t inta_t4 = -1;  // clock of the T4 that completed a first INTA
    // External RQ/GT0 master (maximum mode).
    int rq_state = 0, rq_count = 0, rq_drive = 3;
    bool rq_granted = false;
    int gap_left = 0;
    bool hold_on = false;
    // Statistics.
    uint64_t t = 0, cycles_started = 0, code_bytes = 0, waits = 0, bubbles = 0, starvation = 0;
    uint64_t retired = 0, accepted_data = 0, spacing4 = 0, hold_cycles = 0, flushes = 0;
    uint64_t kinds[6] = {0};
    int prev_status = 7;
    int64_t last_start = -100;
    bool cycle_active = false;
    Event cur{};
    bool cur_wait_counted = false;
    int cur_waits = 0;
    int last_cycle_waits = 0;
    bool ready_now = true;
    bool in_cycle_clocks = false;
    uint64_t last_end_hint = 0;

    auto phys = [](uint16_t seg, uint16_t off) { return (uint32_t)(((uint32_t)seg << 4) + off) & 0xfffff; };
    auto code_byte = [&](uint32_t a) { return hashb(a, 1); };
    auto data_byte = [&](uint32_t a) {
        auto it = mem_written.find(a);
        return it != mem_written.end() ? it->second : hashb(a, 2);
    };
    auto io_byte = [&](uint32_t a, uint32_t n) { return hashb(a, 100 + n); };

    dut.clk = 0; dut.rst_n = 0; dut.min_mode_i = !maxmode; dut.ready_i = 1; dut.ad_i = 0;
    dut.hold_i = 0; dut.rqgt_n_i = 3; dut.eu_req_i = 0; dut.eu_write_i = 0; dut.eu_fetch_i = 0;
    dut.eu_first_i = 0; dut.eu_io_i = 0; dut.eu_intack_i = 0; dut.eu_addr_i = 0; dut.eu_be_i = 0;
    dut.eu_segment_i = 0; dut.eu_wdata_i = 0; dut.flush_i = 0; dut.suspend_i = 0; dut.inhibit_i = 0;
    dut.lock_i = 0; dut.halted_i = 0; dut.if_i = 0; dut.cs_i = 0; dut.ip_i = 0;
    dut.eval();
    for (int i = 0; i < 4; i++) { dut.clk = 1; dut.eval(); dut.clk = 0; dut.eval(); }
    // First fetch pointer after reset is cs=FFFF ip=0 until the first redirect.
    fetch_cs = 0xffff; fetch_ip = 0; cs = 0xffff; ip = 0;
    dut.rst_n = 1;
    uint16_t pending_cs = 0, pending_ip = 0;
    bool do_flush = false;

    for (t = 0; t < cycles; t++) {
        // 1. Requester decisions and input drive.
        do_flush = false;
        if (t > 2 && chance(flushp)) {
            do_flush = true;
            pending_cs = (uint16_t)(0x1000 + rnd() % 0x5000);
            uint32_t r = rnd() % 8;
            pending_ip = r == 0 ? 0xffff : r == 1 ? 0xfffe : r == 2 ? 0xfff0 : (uint16_t)rnd();
        }
        auto arm_follow = [&]() {
            // The second INTA may be followed by a further data request in the EU.
            if (req.kind == K_INTA && req.be == 1 && chance(40)) {
                next_req = req; next_req.kind = chance(50) ? K_MEMRD : K_MEMWR;
                next_req.addr = (0x80000 | (rnd() & 0x7fffe)) & 0xffffe;
                next_req.be = 1 + rnd() % 2; next_req.wdata = (uint16_t)rnd();
                have_next = true; next_vis = false;
            }
        };
        if (!have_req && !do_flush) {
            if (gap_left > 0) gap_left--;
            else if (have_deferred) {
                req = deferred; have_deferred = false; have_req = true; arm_follow();
            } else {
                have_req = true;
                if (chance(datap)) {
                    req.fetch = false;
                    uint32_t k = rnd() % 6;
                    int be;
                    if (WIDE) be = 1 + rnd() % 3; else be = 1 + rnd() % 3;
                    req.addr = (0x80000 | (rnd() & 0x7fffe)) & 0xffffe;
                    req.be = be;
                    req.wdata = (uint16_t)rnd();
                    // Repeated identical requests exercise the replay hazard.
                    static Request last_data{}; static bool have_last = false;
                    if (have_last && chance(30)) { req = last_data; }
                    if (k == 0 || k == 1) req.kind = K_MEMRD;
                    else if (k == 2 || k == 3) req.kind = K_MEMWR;
                    else if (k == 4) { req.kind = chance(50) ? K_IORD : K_IOWR; req.addr &= 0xffff; }
                    else { req.kind = K_INTA; req.be = 3; }
                    if (have_last && req.fetch == false && chance(0)) {}
                    last_data = req; have_last = true;
                    have_next = false; next_vis = false;
                    if (req.kind == K_INTA) {
                        // First INTA (whole word on the interface), then the second INTA.
                        have_next = true; inta_pairs++;
                        next_req = req; next_req.be = 1;
                        if (chance(10)) {
                            next_req.kind = chance(50) ? K_MEMRD : K_MEMWR;
                            next_req.addr = (0x80000 | (rnd() & 0x7fffe)) & 0xffffe;
                            next_req.be = 1 + rnd() % 2; next_req.wdata = (uint16_t)rnd();
                        }
                    } else if (chance(chainp) && req.be == 2) {
                        next_req = req; have_next = true;
                        next_req.be = 1;
                        next_req.addr = (req.addr + 2) & 0xffffe;
                        next_req.wdata = (uint16_t)rnd();
                    }
                } else {
                    req.fetch = true; req.kind = K_CODE;
                    req.addr = phys(cs, ip) & 0xffffe; req.be = (ip & 1) ? 2 : 1;
                }
            }
        }
        // READY and HOLD patterns.
        ready_now = !chance(waitp);
        if (holdp) {
            if (!hold_on && chance(holdp)) hold_on = true;
            else if (hold_on && chance(15)) hold_on = false;
        }
        dut.ready_i = ready_now;
        dut.hold_i = hold_on;
        dut.flush_i = do_flush;
        dut.cs_i = pending_cs; dut.ip_i = pending_ip;
        dut.eu_req_i = have_req;
        for (int i = 0; i < 4; i++) {
            if (!ctlp) ctl[i] = false;
            else if (!ctl[i] && chance(ctlp)) ctl[i] = true;
            else if (ctl[i] && chance(25)) ctl[i] = false;
        }
        dut.lock_i = ctl[0]; dut.inhibit_i = ctl[1]; dut.suspend_i = ctl[2]; dut.halted_i = ctl[3];
        // External RQ/GT0 master: request pulse, wait for the CPU grant pulse,
        // hold for 1-5 clocks, release pulse, one idle clock.
        rq_drive = 3;
        if (maxmode && rqp) {
            if (rq_state == 0) { if (chance(rqp)) { rq_drive = 2; rq_state = 1; } }
            else if (rq_state == 2) {
                if (rq_count > 0) rq_count--;
                else { rq_drive = 2; rq_state = 3; rq_count = 3; }
            } else if (rq_state == 3) {
                if (rq_count > 0) rq_count--;
                else { rq_state = 0; rq_granted = false; }
            }
        }
        dut.rqgt_n_i = rq_drive & (dut.rqgt_n_o | (~dut.rqgt_oe_o & 3));
        // Lookahead channel. The offer appears at a random clock while the
        // data request is on the interface, may be withdrawn, and may then
        // change content or disappear. It never changes while visible.
        if (have_req && !req.fetch && have_next) {
            if (!next_vis) {
                if (chance(offerp)) next_vis = true;
                else if (chance(15) && req.kind != K_INTA) {
                    // EU changes its mind while nothing is offered.
                    uint32_t k = rnd() % 4;
                    next_req.kind = k == 0 ? K_MEMRD : k == 1 ? K_MEMWR : k == 2 ? K_IORD : K_IOWR;
                    next_req.addr = (next_req.kind == K_IORD || next_req.kind == K_IOWR) ? (rnd() & 0xfffe) : ((0x80000 | (rnd() & 0x7fffe)) & 0xffffe);
                    next_req.be = 1 + rnd() % 2; next_req.wdata = (uint16_t)rnd();
                    chain_changed++;
                }
            } else if (chance(wdp)) {
                next_vis = false; chain_withdrawn++;
                if (req.kind != K_INTA && chance(dropp)) { have_next = false; chain_dropped++; }
            }
        } else next_vis = false;
#ifndef NO_NEXT_CHANNEL
        dut.eu_next_valid_i = have_req && !req.fetch && have_next && next_vis;
        dut.eu_next_write_i = next_req.kind == K_MEMWR || next_req.kind == K_IOWR;
        dut.eu_next_io_i = next_req.kind == K_IORD || next_req.kind == K_IOWR;
        dut.eu_next_intack_i = next_req.kind == K_INTA;
        dut.eu_next_addr_i = next_req.addr; dut.eu_next_be_i = next_req.be;
        dut.eu_next_wdata_i = next_req.wdata; dut.eu_next_segment_i = 2;
#endif
        if (have_req) {
            dut.eu_fetch_i = req.fetch;
            dut.eu_write_i = req.kind == K_MEMWR || req.kind == K_IOWR;
            dut.eu_io_i = req.kind == K_IORD || req.kind == K_IOWR;
            dut.eu_intack_i = req.kind == K_INTA;
            dut.eu_addr_i = req.addr; dut.eu_be_i = req.be; dut.eu_wdata_i = req.wdata;
            dut.eu_first_i = req.fetch && chance(10);
            dut.eu_segment_i = rnd() & 3;
        } else {
            dut.eu_fetch_i = 0; dut.eu_write_i = 0; dut.eu_io_i = 0; dut.eu_intack_i = 0;
        }
        // Memory model: data for the current bus cycle.
        uint16_t drive = (cycle_active && cur.kind != K_MEMWR && cur.kind != K_IOWR) ? cur.rdata : 0;
        dut.ad_i = drive;
        dut.eval();

        // 2. Sample current-clock combinational pins.
        bool ready_out = dut.eu_ready_o;
#ifndef NO_NEXT_CHANNEL
        bool chain_accept = dut.eu_next_accept_o;
#else
        bool chain_accept = false;  // BIU revisions before issue 322 have no lookahead port
#endif
        if (chain_accept && !(ready_out && have_req && !req.fetch && have_next && next_vis))
            fail(t, "lookahead accepted without completing a request or without an offer");
#ifdef CHIP8086
        if (chain_accept && next_req.kind == K_INTA) fail(t, "8086 accepted an INTA from the lookahead channel");
#endif
        int status = dut.status_o;
        if (maxmode && rqp && rq_state == 1 && !(dut.rqgt_n_o & 1) && (dut.rqgt_oe_o & 1)) {
            rq_state = 2; rq_count = 1 + rnd() % 5; rq_granted = true; rq_grants++;
        }
        if (rq_granted && rq_state == 2 && t > 0 && status != 7)
            fail(t, "bus cycle active between RQ/GT0 grant and release");
        if (rq_granted && rq_state == 2 && (dut.ad_oe_o || dut.control_oe_o || dut.address_status_oe_o))
            fail(t, "pins driven between RQ/GT0 grant and release");
        bool grant = dut.hlda_o || (!maxmode ? false : false);
        if (hold_check && !maxmode && dut.hlda_o) {
            hold_cycles++;
            if (dut.ad_oe_o || dut.control_oe_o || dut.address_status_oe_o) fail(t, "pins driven while HOLD granted");
            if (status != 7) fail(t, "active status while HOLD granted");
        }
        (void)grant;
        bool at_start = status != 7 && status != 3 && prev_status == 7;
        // An accepted lookahead request starts its T1 on the very next clock.
        if (chain_check && !at_start) fail(t, "accepted lookahead request did not start a bus cycle at the next clock");
        if (at_start) {
            Event e{};
            uint32_t addr_lo;
#ifdef CHIP8086
            addr_lo = dut.ad_o;
            e.bhe = !dut.bhe_status_n_o;
#else
            addr_lo = dut.ad_o | ((uint32_t)dut.high_address_o << 8);
            e.bhe = false;
#endif
            e.addr = (addr_lo | ((uint32_t)(dut.address_status_o & 0xf) << 16)) & 0xfffff;
            e.start = t;
            switch (status) {
                case 4: e.kind = K_CODE; break;
                case 5: e.kind = K_MEMRD; break;
                case 6: e.kind = K_MEMWR; break;
                case 1: e.kind = K_IORD; break;
                case 2: e.kind = K_IOWR; break;
                case 0: e.kind = K_INTA; break;
                default: fail(t, "illegal status at cycle start " + std::to_string(status));
            }
            // Edge-to-edge spacing.
            if (last_start >= 0) {
                int64_t sp = (int64_t)t - last_start;
                if (sp < 4) fail(t, "T1 spacing " + std::to_string(sp) + " < 4");
                int64_t extra = sp - 4 - last_cycle_waits;
                if (extra == 0) spacing4++;
                else if (extra < 0) fail(t, "spacing shorter than 4 + waits");
                else bubbles += extra;
            }
            last_start = (int64_t)t;
#ifdef CHIP8086
            // 1979 Family User's Manual: two idle clock states between the two
            // INTA cycles, so the next T1 is at least 3 clocks after the T4
            // that completed the first INTA (a direct start would be 1).
#ifndef NO_INTA_GAP_CHECK  // benchmark only: the pre-review BIU has no INTA gap
            if (inta_t4 >= 0 && (int64_t)t - inta_t4 < 3)
                fail(t, "8086 cycle starts " + std::to_string((int64_t)t - inta_t4) + " clocks after the first INTA T4, minimum 3");
#endif
            inta_t4 = -1;
#endif
            last_cycle_waits = 0;
            cycles_started++;
            kinds[e.kind]++;
            e.rdata = 0;
            e.wdata = 0; e.wdata_seen = false;
            {
                uint32_t n = 0;
                if (e.kind == K_IORD) n = io_reads[e.addr]++;
                auto fn = [&](uint32_t x) -> uint8_t {
                    switch (e.kind) {
                        case K_CODE: return code_byte(x);
                        case K_MEMRD: return data_byte(x);
                        case K_IORD: return io_byte(x, n);
                        default: return hashb(x, 7);
                    }
                };
#ifdef CHIP8086
                if (e.addr & 1) e.rdata = (uint16_t)(fn(e.addr) << 8);
                else e.rdata = (uint16_t)(fn(e.addr) | (e.bhe ? (uint16_t)(fn(e.addr | 1) << 8) : 0));
#else
                e.rdata = fn(e.addr);
#endif
            }
            if (e.kind == K_CODE) {
                uint32_t want = phys(fetch_cs, fetch_ip);
                if (e.addr != want) fail(t, "CODE address " + std::to_string(e.addr) + " expected " + std::to_string(want));
                int nbytes = 1;
#ifdef CHIP8086
                if (!(want & 1)) { nbytes = 2; if (!e.bhe) fail(t, "even CODE fetch without BHE"); }
                else if (!e.bhe) fail(t, "odd CODE fetch without BHE");
#endif
                fetch_ip = (uint16_t)(fetch_ip + nbytes);
                code_bytes += nbytes;
            }
            if (chain_check) {
                static const Kind want_kind[] = {K_CODE, K_MEMRD, K_MEMWR, K_IORD, K_IOWR, K_INTA};
                (void)want_kind;
                if (e.kind != chain_expect.kind) fail(t, std::string("lookahead cycle kind ") + kname[e.kind] + " expected " + kname[chain_expect.kind]);
                if (chain_expect.kind != K_INTA && e.addr != (chain_expect.addr | (chain_expect.be == 2 ? 1u : 0u)))
                    fail(t, "lookahead cycle address mismatch");
            }
            chain_check = false;
            cur = e; cycle_active = true; in_cycle_clocks = true;
            // Record non-CODE for request matching (reads and writes).
            if (e.kind != K_CODE) events.push_back(e);
            cur_waits = 0; cur_wait_counted = false;
        } else if (cycle_active && t > cur.start) {
            // Write data is on AD in the clock after T1 (T2) for all write cycles.
            if (t == cur.start + 1 && (cur.kind == K_MEMWR || cur.kind == K_IOWR) && dut.ad_oe_o) {
                uint16_t w = dut.ad_o;
                cur.wdata = w; cur.wdata_seen = true;
                for (auto &ev : events) if (ev.start == cur.start) { ev.wdata = w; ev.wdata_seen = true; }
                uint32_t base = cur.addr;
#ifdef CHIP8086
                if (!(base & 1)) { (cur.kind == K_MEMWR ? mem_written : io_written)[base] = w & 0xff;
                    if (cur.bhe) (cur.kind == K_MEMWR ? mem_written : io_written)[base | 1] = w >> 8; }
                else (cur.kind == K_MEMWR ? mem_written : io_written)[base] = w >> 8;
#else
                (cur.kind == K_MEMWR ? mem_written : io_written)[base] = w & 0xff;
#endif
            }
            // Count wait clocks: a stalled cycle still has an active status while READY is low.
            if (status != 7 && t > cur.start + 2 && !ready_now) { waits++; last_cycle_waits++; }
        }
        if (status == 7 && cycle_active && t > cur.start + 3) cycle_active = false;
        // The 8088 delays the HALT-entry ALE by one clock (data sheet p. B-32).
        if (maxmode == false && dut.ale_o && status != 3 && !at_start && !(!WIDE && prev_status == 3))
            fail(t, "ALE outside T1");
        if (dut.queue_count_o > (WIDE ? 6 : 4)) fail(t, "queue count overflow");

        // 3. Accepted EU request: compare with the bus events.
        bool accept_data = ready_out && have_req && !req.fetch;
        bool accept_fetch = ready_out && have_req && req.fetch;
        if (ready_out && !have_req) fail(t, "eu_ready_o without a request");
        if (accept_fetch) {
            uint32_t want = phys(cs, ip);
            uint8_t b = code_byte(want);
            uint16_t got = dut.eu_rdata_o;
            uint8_t gotb = (ip & 1) ? got >> 8 : got & 0xff;
            if (gotb != b) fail(t, "popped CODE byte mismatch at " + std::to_string(want));
            ip++; retired++;
            have_req = false; gap_left = chance(gap) ? 1 + rnd() % 4 : 0;
        } else if (accept_data) {
            auto need = [&](int idx) -> Event & {
                if ((int)events.size() <= idx) fail(t, std::string("request accepted with no bus cycle: ") + kname[req.kind]);
                return events[idx];
            };
            int ncyc = (!WIDE && req.be == 3 && req.kind != K_INTA) ? 2 : 1;
            for (int c = 0; c < ncyc; c++) {
                Event &ev = need(c);
                if (ev.kind != req.kind) fail(t, std::string("cycle kind ") + kname[ev.kind] + " expected " + kname[req.kind]);
                uint32_t want;
#ifdef CHIP8086
                want = req.addr | (req.be == 2 ? 1 : 0);
                if (req.kind != K_INTA) {
                    if (ev.addr != want) fail(t, "data address mismatch");
                    if (req.be == 3 && !ev.bhe) fail(t, "word without BHE");
                    if (req.be == 2 && !ev.bhe) fail(t, "high byte without BHE");
                    if (req.be == 1 && ev.bhe) fail(t, "low byte with BHE");
                    if (req.kind == K_MEMWR || req.kind == K_IOWR) {
                        uint16_t mask = req.be == 3 ? 0xffff : req.be == 2 ? 0xff00 : 0x00ff;
                        if ((ev.wdata & mask) != (req.wdata & mask)) fail(t, "write data mismatch");
                    }
                }
#else
                want = req.addr | ((req.be == 2 ? 1 : 0)) | (c ? 1 : 0);
                if (req.kind != K_INTA) {
                    if (ev.addr != want) fail(t, "data address mismatch (8088)");
                    if (req.kind == K_MEMWR || req.kind == K_IOWR) {
                        uint8_t exp = (req.be == 2 || c) ? req.wdata >> 8 : req.wdata & 0xff;
                        if ((ev.wdata & 0xff) != exp) fail(t, "write data byte mismatch (8088)");
                    }
                }
#endif
                if (req.kind == K_MEMRD || req.kind == K_IORD) {
                    uint16_t got = dut.eu_rdata_o;
#ifdef CHIP8086
                    if ((req.be & 1) && (got & 0xff) != (ev.rdata & 0xff)) fail(t, "read low lane mismatch");
                    if ((req.be & 2) && (got >> 8) != (ev.rdata >> 8)) fail(t, "read high lane mismatch");
#else
                    if (c == 0 && req.be == 2 && (got >> 8) != (ev.rdata & 0xff)) fail(t, "read high byte mismatch (8088)");
                    if (c == 0 && req.be != 2 && (got & 0xff) != (ev.rdata & 0xff)) fail(t, "read low byte mismatch (8088)");
                    if (c == 1 && (got >> 8) != (ev.rdata & 0xff)) fail(t, "read word high byte mismatch (8088)");
#endif
                }
            }
            for (int c = 0; c < ncyc; c++) events.pop_front();
            if (WIDE && req.kind == K_INTA && req.be == 3) inta_t4 = (int64_t)t;
            accepted_data++; retired++;
            if (have_next && next_vis) chain_offers++;
            if (chain_accept) {
                // The offered request becomes the current one at once and is
                // never presented again as a duplicate of the completed one.
                chain_accepts++;
                chain_check = true; chain_expect = next_req;
                req = next_req; have_next = false; next_vis = false; have_req = true;
                arm_follow();
            } else {
                have_req = false; gap_left = chance(gap) ? 1 + rnd() % 6 : 0;
                next_vis = false;
                if (have_next) {
                    // Not taken (arbitration, flush, CODE fill): the EU presents it later, after a gap.
                    deferred = next_req; have_deferred = true; have_next = false; chain_deferred++;
                    if (gap_left == 0) gap_left = 1;
                }
            }
        }
        if (events.size() > (WIDE ? 1u : 2u)) fail(t, "bus cycles without accepted requests (phantom or replayed cycle)");

        // 4. Clock edge; apply redirect to the model.
        dut.clk = 1; dut.eval(); dut.clk = 0; dut.eval();
        prev_status = status;
        if (do_flush) {
            cs = fetch_cs = pending_cs; ip = fetch_ip = pending_ip;
            flushes++;
            if (have_req && req.fetch) {
                req.addr = phys(cs, ip) & 0xffffe; req.be = (ip & 1) ? 2 : 1;
            }
        }
        if (have_req && req.fetch) {
            // Keep the presented fetch request current with the consume pointer.
            req.addr = phys(cs, ip) & 0xffffe; req.be = (ip & 1) ? 2 : 1;
            if (dut.queue_count_o == 0) starvation++;
        }
    }
    if (events.size() > (WIDE ? 1u : 2u)) fail(t, "unmatched bus cycles at end of test");
    if (expect_full && bubbles != 0) fail(t, "idle bubbles " + std::to_string(bubbles) + " in continuous eligible CODE fetch");
    std::printf("PASS: %s %s seed %llu: %llu clocks, %llu bus cycles (%llu back-to-back at 4, %llu bubble clocks), "
                "%llu CODE bytes, %llu data requests, %llu retired, %llu waits, %llu flushes, %llu hold clocks, "
                "%llu starvation, lookahead %llu offered %llu accepted %llu deferred %llu withdrawn %llu changed %llu dropped, "
                "%llu INTA pairs, %llu RQ/GT grants\n",
                WIDE ? "8086" : "8088", maxmode ? "max" : "min", (unsigned long long)seed,
                (unsigned long long)t, (unsigned long long)cycles_started, (unsigned long long)spacing4,
                (unsigned long long)bubbles, (unsigned long long)code_bytes, (unsigned long long)accepted_data,
                (unsigned long long)retired, (unsigned long long)waits, (unsigned long long)flushes,
                (unsigned long long)hold_cycles, (unsigned long long)starvation,
                (unsigned long long)chain_offers, (unsigned long long)chain_accepts,
                (unsigned long long)chain_deferred, (unsigned long long)chain_withdrawn,
                (unsigned long long)chain_changed, (unsigned long long)chain_dropped,
                (unsigned long long)inta_pairs, (unsigned long long)rq_grants);
    return 0;
}
