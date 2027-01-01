// A one-MiB ROM with a reset alias, delayed grants, reads and I/O.
// Observe the package ports only. No architectural state is injected.
#include "Vp6_chip.h"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
#include <memory>
#include <string>
#include <string_view>

// A competitor takes one or both dirty WB lines before grant.
// The next request waits for the first clock after release.
struct WbPeer {
    enum Phase { Idle, Probe, Reply, Data, Owned, Done } phase = Idle;
    bool split = false, mixed = false, pressure = false;
    unsigned victim = 0, wb_start = 0, wb_beats = 0, probe_wait = 0, overlap = 0;
    unsigned kind = 0, direct_slot = 0, direct_count = 0, delays = 0;
    unsigned fills[2] = {};
    unsigned part = 0;
    bool injected = false;
    unsigned injected_at = 0, refill_at = 0, fill_id = 0;
    uint64_t fill_pa = 0;
    bool fill_own = false, retry_waiting = false;
    unsigned retry_stalls = 0;
    unsigned requested = 0, granted = 0, released = 0, beat = 0;
    bool stalled = false;
    uint64_t held = 0;
    std::array<uint32_t, 16> line{};

    unsigned base() const { return mixed ? 0x9fe0 : 0x6000; }
    unsigned response_slot() const { return mixed ? 1 - direct_slot : unsigned(split); }
    unsigned response_line() const { return (base() >> 5) + response_slot(); }
    unsigned direct_line() const { return (base() >> 5) + direct_slot; }
    // Probe the high half first after release to catch premature unlock.
    unsigned slot() const {
        if (mixed) return response_slot();
        return split && released ? 1 - part : part;
    }
    unsigned offset() const { return split ? 30 : 20; }
    uint32_t operand() const {
        uint32_t value;
        std::memcpy(&value, reinterpret_cast<const char *>(line.data()) + offset(), 4);
        return value;
    }

    bool direct_transfer(Vp6_chip &t, char *mem) {
        bool write = direct_count == 1;
        bool locked = direct_count < 2;
        unsigned mask = !write && kind >= 4 ? 0xffffffffu : direct_slot ? 3u : 0xc0000000u;
        if (direct_count >= 3 || t.nc_type != kind || t.nc_write != write || t.nc_be != mask ||
            t.lock_grant != locked || phase != (locked ? Owned : Done)) return false;
        if (write) {
            if (delays != 16) return false;
            unsigned off = direct_slot ? 0 : 30;
            std::memcpy(mem + (direct_line() << 5) + off,
                        reinterpret_cast<const char*>(&t.nc_wdata) + off, 2);
        }
        ++direct_count;
        return true;
    }

    void drive(Vp6_chip &t, unsigned c, bool contend) {
        if (phase == Idle && t.lock_req) {
            requested = c;
            phase = contend ? Probe : Owned;
        }
        if (phase == Owned && !granted) granted = c;
        if (phase == Owned && !t.lock_req) {
            released = c;
            phase = Probe;
        }
        t.lock_grant = phase == Owned;
        t.snoop = phase == Probe;
        t.invalidate = 1;
        t.snoop_pa = (base() >> 5) + slot();
        if (mixed && phase == Owned && direct_count == 1 && delays < 16) t.nc_grant = 0;
        t.data_ready = c % 3 != 0 && (!wb_start || c > wb_start + 64);
    }

    bool sample(Vp6_chip &t, char *mem, bool contend, unsigned c) {
        if (pressure && t.req && t.grant && t.write_line) {
            if (victim || phase != Owned) return false;
            victim = unsigned(t.pa << 3);
            unsigned delta = victim - (base() + slot() * 32);
            if (delta < 0x20000 || delta > 0x80000 || (delta & 0x1ffff)) return false;
            wb_start = c;
        }
        if (pressure && t.snoop && victim && wb_beats < 4) {
            if (t.snoop_ready) return false;
            ++probe_wait;
        }
        if (requested && !released && !t.lock_req) return false;
        if (mixed && phase == Owned && direct_count == 1) {
            // The peer's FFFFh low word forces a carry into the high word.
            // Check enabled bytes on every stalled clock and on acceptance.
            if (t.nc_v && t.nc_write && t.nc_pa == direct_line()) {
                uint16_t word;
                std::memcpy(&word, reinterpret_cast<const char*>(&t.nc_wdata) + (direct_slot ? 0 : 30), 2);
                if (t.nc_type != kind || t.nc_be != (direct_slot ? 3u : 0xc0000000u) ||
                    word != (direct_slot ? 0x9877 : 0)) return false;
                if (delays < 16) {
                    if (t.data_v && !t.data_ready && !t.intervention) ++overlap;
                    ++delays;
                }
            } else if (delays) return false;
        }
        if (mixed && released && direct_count < 2) return false;
        auto index = (t.pa >> 2) - (base() >> 5);
        if (retry_waiting && (!t.req || t.id != fill_id || t.pa != fill_pa ||
                              t.own != fill_own || t.write_line)) return false;
        if (requested && !released && t.req && index <= unsigned(split)) {
            if (phase != Owned || !t.lock_grant || t.write_line) return false;
            if (index == response_slot()) {
                if (!fills[index] && t.grant) {
                    fill_id = t.id;
                    fill_pa = t.pa;
                    fill_own = t.own;
                } else if (fills[index]) {
                    if (!injected || t.id != fill_id || t.pa != fill_pa || t.own != fill_own) return false;
                    retry_waiting = !t.grant;
                    if (retry_waiting) ++retry_stalls;
                }
            }
            if (t.grant) ++fills[index];
        }
        if (t.snoop && t.snoop_ready) phase = Reply;
        if (t.snoop_done) {
            if (phase != Reply || !t.hit || !t.hitm) return false;
            phase = Data;
            beat = 0;
        }
        if (stalled && (!t.data_v || held != t.data_out)) return false;
        stalled = t.data_v && !t.data_ready;
        if (stalled) held = t.data_out;
        if (pressure && victim && wb_beats < 4) {
            if (c == wb_start) return true;
            if (!t.data_v || t.intervention || t.beat != wb_beats ||
                t.data_out != (wb_beats == 0 ? victim : 0u)) return false;
            if (t.data_ready) {
                std::memcpy(mem + victim + 8 * wb_beats, &t.data_out, 8);
                ++wb_beats;
            }
            return true;
        }
        if (t.data_v) {
            if (phase != Data || !t.intervention || t.beat != beat) return false;
            if (t.data_ready) {
                std::memcpy(&line[8 * slot() + 2 * beat], &t.data_out, 8);
                if (++beat == 4) {
                    if (mixed) {
                        // The bypassed half is visible in memory. The other
                        // half must come from the modified intervention.
                        std::memcpy(&line[8 * direct_slot], mem + (direct_line() << 5), 32);
                    } else if (split && part == 0) {
                        part = 1;
                        phase = Probe;
                        return true;
                    }
                    part = 0;
                    uint32_t expected = !released ? 0x01234567u :
                                        (mixed || contend) ? 0x98770000u : 0x01234568u;
                    if (operand() != expected || line[0] != 0x12345678u ||
                        (split && line[15] != 0x76543210u)) return false;
                    uint32_t update = released ? 0x89abcdefu : 0x9876ffffu;
                    std::memcpy(mem + base(), line.data(), split ? 64 : 32);
                    std::memcpy(mem + base() + offset(), &update, 4);
                    phase = released ? Done : Owned;
                }
            }
        }
        return true;
    }
};

int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    static std::array<char, 1 << 20> rom;
    bool deferred = argc > 1 && !std::strcmp(argv[1], "+deferred-hard");
    bool hard = deferred || (argc > 1 && !std::strcmp(argv[1], "+hard"));
    unsigned error_reads = 0;
    bool error_sent = false;
    bool extint = argc > 1 && !std::strcmp(argv[1], "+extint");
    bool irq = extint || (argc > 1 && !std::strcmp(argv[1], "+inta"));
    unsigned irq_at = 0, ack_at = 0, acks = 0;
    bool init_io = argc > 1 && !std::strcmp(argv[1], "+init-io");
    bool init_lock = argc > 1 && !std::strcmp(argv[1], "+init-lock");
    bool init_fault = argc > 1 && !std::strcmp(argv[1], "+init-fault");
    bool pin = init_fault || init_io || init_lock || (argc > 1 && !std::strcmp(argv[1], "+init-pin"));
    bool warm = pin || (argc > 1 && !std::strcmp(argv[1], "+init-ipi"));
    unsigned init_at = 0;
    bool restarted = false;
    bool elect = argc > 1 && !std::strcmp(argv[1], "+elect");
    bool pair = elect || (argc > 1 && !std::strcmp(argv[1], "+pair"));
    bool early = argc > 1 && !std::strcmp(argv[1], "+ap-early");
    bool reinit = argc > 1 && !std::strcmp(argv[1], "+ap-reinit");
    bool ap = reinit || early || (argc > 1 && !std::strcmp(argv[1], "+ap"));
    unsigned start = early ? 24 : 2200;
    std::string_view mode = argc > 1 ? argv[1] : "";
    WbPeer wb_peer;
    wb_peer.pressure = mode == "+wb-pressure" || mode == "+mixed-pressure";
    std::string_view fault = argc == 5 && mode == "+mixed-pressure" ? argv[4] : "";
    bool late = fault == "late";
    std::string mixed_rom;
    if (mode == "+mixed" || mode == "+mixed-pressure") {
        if (argc != 4 && fault != "retry" && fault != "defer" && !late) return 2;
        if (std::strlen(argv[2]) != 1 || !std::strchr("0145", argv[2][0]) ||
            std::strlen(argv[3]) != 1 || !std::strchr("01", argv[3][0])) return 2;
        wb_peer.mixed = true;
        wb_peer.kind = argv[2][0] - '0';
        wb_peer.direct_slot = argv[3][0] - '0';
        mixed_rom = std::string(wb_peer.pressure ? "work/reset_pressure_" : "work/reset_mixed_") +
                    argv[2] + "_" + argv[3] + ".bin";
    }
    bool wb_retry = fault == "retry" || mode == "+wb-retry" || mode == "+wb-split-retry";
    bool wb_defer = late || fault == "defer" || mode == "+wb-defer" || mode == "+wb-split-defer";
    bool contend = wb_peer.mixed ? !wb_peer.pressure :
                   wb_retry || wb_defer || mode == "+wb-contend" || mode == "+wb-split-contend";
    bool wb_lock = wb_peer.pressure || contend || mode == "+wb-lock" || mode == "+wb-split-lock";
    wb_peer.split = wb_peer.mixed || mode.starts_with("+wb-split-");
    bool atomic = argc > 1 && !std::strcmp(argv[1], "+atomic");
    bool dos = argc == 3 && !std::strcmp(argv[1], "+freedos");
    const char *file = mode == "+cpuid" ? "work/reset_cpuid.bin" :
                       wb_peer.mixed ? mixed_rom.c_str() : wb_peer.pressure ? "work/reset_pressure.bin" :
                       wb_peer.split ? "work/reset_split.bin" : wb_lock ? "work/reset_wb.bin" :
                       hard ? "work/reset_hard.bin" : extint ? "work/reset_extint.bin" : irq ? "work/reset_inta.bin" :
                       init_fault ? "work/reset_init_fault.bin" :
                       init_lock ? "work/reset_init_lock.bin" : warm ? "work/reset_init.bin" : pair ? "work/reset_pair.bin" : dos ? "work/dos_reset.bin" : atomic ? "work/reset_atomic.bin" : "work/reset.bin";
    if (!std::ifstream(file, std::ios::binary).read(rom.data(), rom.size())) return 1;
    const auto success = dos ? std::strtoul(argv[2], nullptr, 16) : 0;
    unsigned write_addr = 0, write_beat = 4, writes = 0;
    // The other agent can update the UC operand until ownership passes
    // to the processor. Check the entire dword at each release.
    unsigned age = 0, releases = 0, transfers = 0, blocked = 0;
    const unsigned expected_locks = atomic ? 2 : (init_lock || wb_lock) ? 1 : 0;
#ifdef PENTIUM_II
    const bool timing = mode == "+cpuid" && argc == 3 && !std::strcmp(argv[2], "+timing");
    unsigned retried = 0, retry_id = 0, probe_wait = 0, stalled_reads = 0;
    bool reissued = false, deferred_line = false, probing = false, answered = false;
    unsigned beats[2] = {};
    unsigned write_stalls = 0;
    bool holding_word = false;
    uint64_t held_word = 0;
#endif
    Vp6_chip t;
    std::unique_ptr<Vp6_chip> peer;
    unsigned messages = 0;
    bool signalled = false;
    if (pair) {
        peer = std::make_unique<Vp6_chip>("secondary");
        peer->init_pin = 0;
        peer->elect = elect;
        peer->mp_error = 0;
        peer->tx_status = 0;
        peer->application_processor = !elect;
        peer->apic_id = 3;
        peer->intr = peer->nmi = peer->snoop = peer->mc_valid = peer->rr_valid = 0;
        peer->rsp = peer->grant = peer->lock_grant = 0;
        peer->inta_ready = peer->tx_ready = peer->nc_grant = peer->io_ready = peer->ignne_n = 1;
    }
    struct Read { unsigned id, addr, due, beat; };
    std::deque<Read> reads;
    unsigned step = 0, requests = 0, direct = 0;
    t.intr = t.nmi = t.intr_vec = t.snoop = t.invalidate = t.snoop_pa = 0;
    t.apic_id = t.tx_status = t.rr_valid = t.rr_data = t.rx_valid = t.rx_msg = 0;
    t.init_pin = 0;
    t.elect = elect;
    t.mp_error = 0;
    t.application_processor = ap || elect;
    if (elect) t.apic_id = 8;
    if (ap) t.apic_id = 3;
    t.inta_ready = t.tx_ready = 1;
    t.mc_valid = t.mc_bank = t.mc_uc = t.mc_pcc = t.mc_addr = t.mc_code = 0;
    t.shared_line = t.response = 0;
    t.data_ready = 1;
    t.io_rdata = dos ? 0xffffffff : 0x89abcdef;
    for (unsigned c = 0; c < (dos ? 16000000u : 30000u); ++c) {
        t.clk = 0;
        const bool bus_edge =
#ifdef PENTIUM_II
            c >= 4 && ((c-4)%7 == 0 || (c-4)%7 == 3);
#else
            true;
#endif
        if (c >= 4 && t.lock_req) {
            if (!dos && releases == expected_locks) return 1;
            if (++age == 9 && !dos && !wb_lock) {
                uint32_t value = releases ? 0x9876ffff : 0x01234567;
                std::memcpy(&rom[0x601e], &value, 4);
            }
        } else if (age) {
            uint32_t value;
            std::memcpy(&value, &rom[0x601e], 4);
            if (!dos && !wb_lock && (transfers != 4 || value != (releases ? 0x98770000u : 0xcafef00du))) {
                std::printf("FAIL: lock %u released after %u transfers, value %08x\n", releases, transfers, value);
                return 1;
            }
            ++releases;
            transfers = age = 0;
        }
        t.lock_grant = age >= 9;
        t.ignne_n = 1;
        t.rst_n = c >= 4;
        // INIT, wrong destination, level-triggered message, then a
        // valid edge SIPI. Duplicate vectors must never change the PC.
        if (warm && init_at) {
            t.init_pin = pin && c >= init_at && c < init_at + 12;
            t.rx_valid = !pin && c == init_at;
            t.rx_msg = (5u << 18) | (1u << 16);
        }
        if (reinit && init_at) {
            t.rx_valid = c == init_at || c == init_at + 64;
            t.rx_msg = ((c == init_at ? 5u : 6u) << 18) | (1u << 16) | (3u << 8) | 0x82;
            if (c > init_at + 8 && c < init_at + 64 && (t.halted || t.req || t.nc_v || t.io_v))
                return 1;
        } else if (ap) {
            t.rx_valid = c == 10 || c == 14 || c == 18 || c == start ||
                         c == start + 1 || c == start + 16;
            t.rx_msg = ((c == 10 ? 5u : 6u) << 18) | ((c == 18 ? 3u : 1u) << 16) |
                       ((c == 14 ? 2u : 3u) << 8) | (c == start ? 0x81 : 0x80);
        }
        // Assert INIT and pulse NMI with the device still busy. Keep
        // the request outstanding past the end of the INIT pulse.
        if (init_io && !init_at && step == 1 && t.io_v) init_at = c + 1;
        bool stall = init_at && c < init_at + 64 && (init_io || init_lock);
        if (stall && c >= init_at) {
            t.nmi = c == init_at + 2;
            ++blocked;
        }
        t.io_ready = !(init_io && step == 1 && (!init_at || stall)) && c % 3 == 0 && (!pair || step != 2 || signalled);
        // Withhold all boot grants until after both L2 sweeps. ID 8
        // wins first, ID 3 goes second, then ID 8 completes its FIPI.
        bool voting = elect && c <= 2126;
        if (pair) t.tx_ready = voting ? c == 2120 || c == 2126 : c % 5 == 0;
        if (elect) {
            t.rx_valid = c == 2123;
            t.rx_msg = peer->tx_msg;
        }
        // Delay re-arbitration after a mixed retry. A deferred response
        // instead returns on the original tag without a new request.
        t.grant = c % 5 != 0 && !(fault == "retry" && wb_peer.injected && c < wb_peer.injected_at + 11);
        t.response = 0;
        t.rsp = bus_edge && !reads.empty() && c >= reads.front().due;
        if (t.rsp) {
            auto &r = reads.front();
            t.rid = r.id;
#ifdef PENTIUM_II
            // Retry the first fetch, then defer its reissue. A probe
            // of the outstanding line must wait for all four words.
            if (timing && !retried) {
                retried = r.addr;
                retry_id = r.id;
                t.response = 1;
                reads.pop_front();
            } else if (timing && r.addr == retried && !deferred_line) {
                if (!reissued || r.id != retry_id || r.beat) return 1;
                deferred_line = true;
                t.response = 2;
                r.due = c + 21;
                t.snoop_pa = retried >> 5;
            } else
#endif
            if ((wb_retry || wb_defer) && !wb_peer.injected && wb_peer.phase == WbPeer::Owned &&
                (r.addr >> 5) == wb_peer.response_line()) {
                // Retry requires a new address. Deferral retains the ID
                // and returns the first word before or after victim drain.
                if (r.id != wb_peer.fill_id || r.beat) return 1;
                wb_peer.injected_at = c;
                wb_peer.injected = true;
                t.response = wb_retry ? 1 : 2;
                if (wb_retry) reads.pop_front();
                else r.due = c + (late ? 96 : 12);
            } else if (hard && r.addr == 0x9018 && !error_sent) {
                // Fail the address phase once. No data belongs to this
                // response. A reissued read receives the real line.
                if (deferred && !r.beat) {
                    t.response = 2;
                    r.beat = 1;
                    r.due = c + 12;
                } else {
                    t.response = 3;
                    error_sent = true;
                    reads.pop_front();
                }
            } else {
                if (wb_peer.injected && !wb_peer.refill_at && (r.addr >> 5) == wb_peer.response_line()) {
                    if (wb_peer.phase != WbPeer::Owned || r.id != wb_peer.fill_id || r.beat ||
                        (late && wb_peer.wb_beats != 4)) return 1;
                    wb_peer.refill_at = c;
                }
                std::memcpy(&t.data_in, &rom[(r.addr ^ (8 * r.beat)) & (rom.size()-1)], 8);
                if (++r.beat == 4) reads.pop_front();
            }
        }
        // Drop the request after acceptance and poison the vector
        // until the response. Queue a second event halfway through.
        if (irq) {
            t.intr = irq_at && c >= irq_at && !ack_at;
            t.inta_ready = ack_at && c == ack_at + 32;
            t.intr_vec = t.inta_ready ? 0x20 : 0xff;
            t.rx_valid = extint && ack_at && c == ack_at + 16;
            t.rx_msg = (1u << 16) | 0x40;
            t.nmi = !extint && ack_at && c == ack_at + 16;
        }
        t.nc_grant = !(stall && init_lock) && c % 3 != 0;
        if (wb_lock && t.rst_n) {
            wb_peer.drive(t, c, contend);
            if (step == 2 && wb_peer.phase != WbPeer::Done) t.io_ready = 0;
        }
#ifdef PENTIUM_II
        if (!wb_lock) t.data_ready = c % 5 != 0;
        if (timing) {
            t.snoop = deferred_line && !probing;
            if (retried && !reissued && stalled_reads < 2) t.grant = 0;
            if (t.rsp && !t.response) ++beats[c%2];
        }
#endif
        t.eval();
#ifdef PENTIUM_II
        if (timing) {
            if (bus_edge && t.req && retried && !reissued && (t.pa << 3) == retried) {
                if (t.id != retry_id) return 1;
                if (t.grant) reissued = true;
                else ++stalled_reads;
            }
            if (bus_edge && t.snoop) {
                if (t.snoop_ready) probing = true;
                else ++probe_wait;
            }
            if (t.snoop_done) {
                if (!bus_edge || !probing || answered || !t.hit || t.hitm) return 1;
                answered = true;
            }
        }
        if (dos) {
            if (holding_word && (!t.data_v || t.data_out != held_word || t.beat != write_beat)) return 1;
            holding_word = t.data_v && !(bus_edge && t.data_ready);
            held_word = t.data_out;
            if (bus_edge && t.data_v && !t.data_ready) ++write_stalls;
        }
        if (t.bus_tick != bus_edge || t.l2_tick != (c >= 4 && c%2 == 0)) return 1;
#endif
        if (bus_edge && wb_lock && t.rst_n && !wb_peer.sample(t, rom.data(), contend, c)) {
            std::printf("FAIL: WB peer clock %u phase %u beat %u words %08x %08x\n",
                        c, unsigned(wb_peer.phase), wb_peer.beat, wb_peer.line[0], wb_peer.operand());
            return 1;
        }
        if (t.rst_n && (t.binit || t.berr != (t.rsp && t.response == 3))) {
            std::printf("FAIL: BINIT=%u BERR=%u at clock %u\n", t.binit, t.berr, c);
            return 1;
        }
        if (t.rst_n && irq) {
            if (t.rx_valid && (!t.rx_hit || t.rx_retry)) return 1;
            if (t.inta && !ack_at) ack_at = c;
            if (t.inta != (ack_at && !acks) || (t.inta && c < irq_at)) {
                std::printf("FAIL: INTA at %u, started at %u, completed %u\n", c, ack_at, acks);
                return 1;
            }
            if (t.inta && t.inta_ready) ++acks;
        }
        if (stall && c >= init_at) {
            if (init_io && (!t.io_v || !t.io_write || t.io_port != 0x1234 || t.io_wdata != 0x12345678)) {
                std::printf("FAIL: INIT dropped pending OUT at %u\n", c);
                return 1;
            }
            if (init_lock && !t.lock_req) return 1;
        }
        if (pair) {
            auto &p = *peer;
            p.clk = 0;
            p.rst_n = t.rst_n;
            p.tx_ready = voting ? c == 2123 : 1;
            p.rx_valid = t.tx_valid && t.tx_ready;
            p.rx_msg = t.tx_msg;
            p.eval();
            if (p.rst_n && (p.mp_shutdown || t.mp_shutdown)) return 1;
            if (voting && p.rst_n) {
                if (t.req || t.nc_v || p.req || p.nc_v || !t.tx_valid ||
                    t.tx_msg != (c <= 2120 ? 0xf48 : 0xf18) ||
                    p.tx_valid != (c <= 2123) || (p.tx_valid && p.tx_msg != 0xf43) ||
                    (t.rx_valid && !t.rx_hit) || (p.rx_valid && !p.rx_hit)) {
                    std::printf("FAIL: boot election at %u, messages %x and %x\n", c, t.tx_msg, p.tx_msg);
                    return 1;
                }
            } else if (p.rst_n && p.rx_valid) {
                unsigned expected = ((messages ? 6u : 5u) << 18) | (1u << 16) |
                                    (3u << 8) | (messages ? 0x81 : 0);
                if (messages >= 2 || p.rx_msg != expected || !p.rx_hit || p.rx_retry) {
                    std::printf("FAIL: APIC message %u payload %x\n", messages, p.rx_msg);
                    return 1;
                }
                ++messages;
            }
            if (p.rst_n && p.nc_v) {
                if (messages != 2 || p.nc_write || p.nc_pa >> 7 != 0x81) return 1;
                std::memcpy(&p.nc_rdata, &rom[p.nc_pa << 5], 32);
                p.eval();
            }
            if (p.rst_n && p.io_v) {
                if (!p.io_write || p.io_port != 0x80 || p.io_size || (p.io_wdata & 255) != 0xac || signalled)
                    return 1;
                signalled = true;
            }
            p.clk = 1;
            p.eval();
        }
        if (ap && t.rst_n) {
            if (t.rx_valid && (t.rx_hit != (c != 14) || t.rx_retry)) return 1;
            if (t.apic_init != (c == 11 || (reinit && init_at && c == init_at + 1))) return 1;
            if (c <= start && (t.nc_v || t.req || t.io_v)) return 1;
        }
        if (t.rst_n && bus_edge && t.nc_v && t.nc_grant) {
            if (wb_peer.mixed && t.nc_pa == wb_peer.direct_line()) {
                if (!wb_peer.direct_transfer(t, rom.data())) {
                    std::printf("FAIL: mixed transfer %u, type %u write %u mask %08x phase %u\n",
                                wb_peer.direct_count, t.nc_type, t.nc_write, t.nc_be, unsigned(wb_peer.phase));
                    return 1;
                }
            } else if (t.nc_type != 0 || !t.nc_be) return 1;
            else if (t.nc_pa == (0x6000 >> 5) || t.nc_pa == (0x6020 >> 5)) {
                bool high = transfers & 1;
                if (!t.lock_grant || transfers >= 4 || t.nc_write != (transfers >= 2) ||
                    t.nc_pa != ((0x6000 >> 5) + high) || t.nc_be != (high ? 3u : 0xc0000000u)) {
                    std::printf("FAIL: unexpected locked transfer %u at clock %u\n", transfers, c);
                    return 1;
                }
                if (t.nc_write) {
                    unsigned off = high ? 0 : 30;
                    std::memcpy(&rom[(t.nc_pa << 5) + off],
                                reinterpret_cast<const char*>(&t.nc_wdata) + off, 2);
                }
                ++transfers;
                if (init_lock && transfers == 3) init_at = c + 1;
            } else if (t.nc_write) return 1;
            if (!direct && (t.nc_pa != ((ap ? 0x81000u : 0xfffffff0u) >> 5) ||
                            t.nc_be != (ap ? 0xffffu : 0xffff0000u))) {
                std::printf("FAIL: first fetch %llx mask %08x\n", (unsigned long long)t.nc_pa << 5, t.nc_be);
                return 1;
            }
            if (!t.nc_write) ++direct;
            std::memcpy(&t.nc_rdata, &rom[(t.nc_pa << 5) & (rom.size()-1)], 32);
            t.eval();
        }
        if (t.rst_n && bus_edge && t.req && t.grant) {
            if (!direct) {
                std::printf("FAIL: reset line %llx\n", (unsigned long long)t.pa << 3);
                return 1;
            }
            if (warm && init_at && (t.pa >> 2) == (0xfffffff0u >> 5)) {
                if (t.init_pin || c <= init_at || age || step != 2 || releases != expected_locks) return 1;
                restarted = true;
            }
            if (t.write_line) {
                // WbPeer handles its own dirty victim above.
                if (!wb_peer.pressure) {
                    if (!dos || write_beat != 4 || t.pa >= (rom.size() >> 3)) return 1;
                    write_addr = unsigned(t.pa << 3);
                    write_beat = 0;
                }
            } else {
                if (hard && t.pa == (0x9018 >> 3)) ++error_reads;
                ++requests;
                // Hold the #UD descriptor until the INIT pulse has ended.
                bool gate = init_fault && (t.pa >> 2) == (0x1030 >> 5);
                if (gate) {
                    if (init_at || step != 2) return 1;
                    init_at = c + 1;
                }
                reads.push_back({t.id, unsigned(t.pa << 3), c + (gate ? 64 : 6), 0});
            }
        }
        if (bus_edge && !wb_lock && t.data_v && t.data_ready) {
            if (t.intervention || write_beat != t.beat) return 1;
            std::memcpy(&rom[write_addr + 8 * write_beat], &t.data_out, 8);
            if (++write_beat == 4) ++writes;
        }
        if (ap && bus_edge && t.io_v && t.io_ready) {
            if (step > (reinit ? 1u : 0u) || !t.io_write || t.io_port != 0x80 || t.io_size ||
                (t.io_wdata & 255) != 0xac + step) return 1;
            ++step;
        } else if (dos && bus_edge && t.io_v && t.io_ready) {
            if (t.io_write && t.io_port == 0xe9) {
                unsigned ch = t.io_wdata & 255;
                if (ch == 10 || (ch >= 32 && ch < 127)) { putchar(ch); fflush(stdout); }
            }
        } else if (bus_edge && t.io_v && t.io_ready) {
            bool ok = (step == 0 || step == 3)
                ? t.io_write && t.io_port == 0x80 && !t.io_size &&
                  (t.io_wdata & 255) == (step == 0 ? 0x51 : 0xa5)
                : t.io_port == 0x1234 && t.io_size == 2 &&
                  ((step == 1 && t.io_write && t.io_wdata == 0x12345678) || (step == 2 && !t.io_write));
            if (!ok) { std::printf("FAIL: I/O %u at port %x\n", step, t.io_port); return 1; }
            ++step;
            if (irq && step == 2) irq_at = c + 96;
            if (warm && !init_fault && !init_io && !init_lock && step == 2) init_at = c + 40;
        }
        if (reinit && t.halted && !init_at && step == 1) init_at = c + 2;
        if (t.halted && ap && !(reinit && init_at && c <= init_at + 8)) {
            bool ok = direct && step == (reinit ? 2u : 1u) && t.vector == 0x200;
            if (reinit) std::printf("%s: halted AP restarted on vector 82h after INIT, %u clocks\n", ok ? "PASS" : "FAIL", c);
            else std::printf("%s: AP startup vector 81h at clock %u, EIP %x, %u clocks\n",
                        ok ? "PASS" : "FAIL", start, t.vector_eip, c);
            return !ok;
        }
        if (t.halted && dos) {
#ifdef PENTIUM_II
            std::printf("\nSL264 writeback stalls %u\n", write_stalls);
            if (!write_stalls || write_beat != 4 || holding_word || !reads.empty()) return 1;
#endif
            bool ok = direct && requests && writes && t.vector == 0x200 && t.vector_eip == success;
            std::printf("\n%s: FreeDOS from reset, %u line reads, %u writebacks, vector %x EIP %x, %u clocks\n",
                        ok ? "PASS" : "FAIL", requests, writes, t.vector, t.vector_eip, c);
            return !ok;
        }
        if (t.halted && !ap) {
            if (wb_lock) {
                if (wb_peer.phase != WbPeer::Done || wb_peer.released <= wb_peer.granted) return 1;
                std::printf("WB lock: %u clocks waiting, %u clocks exclusive, %u fill requests\n",
                            wb_peer.granted - wb_peer.requested, wb_peer.released - wb_peer.granted,
                            wb_peer.fills[0] + wb_peer.fills[1]);
                if (wb_peer.pressure) {
                    std::printf("WB victim %x, %u beats, %u clocks of snoop backpressure\n",
                                wb_peer.victim, wb_peer.wb_beats, wb_peer.probe_wait);
                    if (wb_peer.wb_beats != 4) return 1;
#ifdef PENTIUM_II
                    // A late return must let the dirty victim drain.
                    // Other mixed cases must stall both paths together.
                    if (wb_peer.mixed && bool(wb_peer.overlap) == late) return 1;
                    if (!wb_peer.mixed && !wb_peer.probe_wait) return 1;
#endif
                    if (fault == "retry" && !wb_peer.retry_stalls) return 1;
                    if (!fault.empty()) {
                        std::printf("Mixed %s: %u clocks to first data, %u concurrent stalls\n",
                                    argv[4], wb_peer.refill_at - wb_peer.injected_at, wb_peer.overlap);
                    } else if (wb_peer.mixed)
                        std::printf("Concurrent direct and writeback stalls: %u clocks\n", wb_peer.overlap);
                }
                if (wb_peer.mixed) {
                    std::printf("Mixed type %u on %s half, %u direct transfers\n", wb_peer.kind,
                                wb_peer.direct_slot ? "high" : "low", wb_peer.direct_count);
                    if (wb_peer.direct_count != 3) return 1;
                }
                if (wb_peer.injected != (wb_retry || wb_defer)) return 1;
                if (wb_peer.injected && (!wb_peer.refill_at || wb_peer.refill_at + 3 >= wb_peer.released)) return 1;
                for (unsigned i = 0; i <= unsigned(wb_peer.split); ++i) {
                    bool retry_line = wb_retry && i == wb_peer.response_slot();
                    bool cached = !wb_peer.mixed || i != wb_peer.direct_slot;
                    if (wb_peer.fills[i] != unsigned(cached && (contend || wb_peer.pressure)) + unsigned(retry_line)) return 1;
                }
            }
#ifdef PENTIUM_II
            if (timing) {
                std::printf("Retry stalls %u, probe wait %u, snoop hit %u, even/odd beats %u/%u\n",
                            stalled_reads, probe_wait, answered, beats[0], beats[1]);
                if (!answered || !probe_wait || stalled_reads < 2 || !beats[0] || !beats[1] ||
                    beats[0] + beats[1] != 4*(requests-1)) return 1;
            }
#endif
            if (hard) {
                std::printf("%s hard response, %u requests for 9018h\n",
                            deferred ? "Deferred" : "Immediate", error_reads);
                if (!error_sent || error_reads != 2) return 1;
            }
            if (warm) {
                std::printf("INIT via %s at %u, reset fetch %u\n", pin ? "pin" : "IPI", init_at, restarted);
            }
            if (pair) {
                if (!signalled || messages != 2 || !peer->halted || peer->vector != 0x200) return 1;
                if (elect) std::puts("PASS: boot election chose APIC ID 8 before APIC ID 3");
                std::puts("PASS: BSP sent INIT and SIPI, AP 3 signalled and halted");
            }
            if (irq) {
                std::printf("%s acknowledge at %u, response count %u\n", extint ? "ExtINT" : "INTR", ack_at, acks);
                if (acks != 1) return 1;
            }
            bool ok = (!warm || restarted) && releases == expected_locks && blocked == (init_io || init_lock ? 64u : 0u) && !age && direct && requests && step == 4 && t.vector == 0x200;
            std::printf("%s: reset through protected mode, %u locks, %u transfers, %u line reads, %u direct reads, vector %x EIP %x, %u clocks\n",
                        ok ? "PASS" : "FAIL", releases, step, requests, direct, t.vector, t.vector_eip, c);
            return !ok;
        }
        t.clk = 1;
        t.eval();
    }
    std::printf("FAIL: timeout after %u transfers, %u reads\n", step, requests);
    return 1;
}
