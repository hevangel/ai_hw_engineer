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
#include <string_view>

// A competitor takes one or both dirty WB lines before grant.
// The next request waits for the first clock after release.
struct WbPeer {
    enum Phase { Idle, Probe, Reply, Data, Owned, Done } phase = Idle;
    bool split = false;
    unsigned fills[2] = {};
    unsigned part = 0;
    bool injected = false;
    unsigned requested = 0, granted = 0, released = 0, beat = 0;
    bool stalled = false;
    uint64_t held = 0;
    std::array<uint32_t, 16> line{};

    // Probe the high half first after release to catch premature unlock.
    unsigned slot() const { return split && released ? 1 - part : part; }
    unsigned offset() const { return split ? 30 : 20; }
    uint32_t operand() const {
        uint32_t value;
        std::memcpy(&value, reinterpret_cast<const char *>(line.data()) + offset(), 4);
        return value;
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
        t.snoop_pa = (0x6000 >> 5) + slot();
        t.data_ready = c % 3 != 0;
    }

    bool sample(Vp6_chip &t, char *mem, bool contend) {
        if (requested && !released && !t.lock_req) return false;
        auto index = (t.pa >> 2) - (0x6000 >> 5);
        if (requested && !released && t.req && t.grant && index <= unsigned(split)) {
            if (phase != Owned || !t.lock_grant || t.write_line) return false;
            ++fills[index];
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
        if (t.data_v) {
            if (phase != Data || !t.intervention || t.beat != beat) return false;
            if (t.data_ready) {
                std::memcpy(&line[8 * slot() + 2 * beat], &t.data_out, 8);
                if (++beat == 4) {
                    if (split && part == 0) {
                        part = 1;
                        phase = Probe;
                        return true;
                    }
                    part = 0;
                    uint32_t expected = !released ? 0x01234567u :
                                        contend ? 0x98770000u : 0x01234568u;
                    if (operand() != expected || line[0] != 0x12345678u ||
                        (split && line[15] != 0x76543210u)) return false;
                    uint32_t update = released ? 0x89abcdefu : 0x9876ffffu;
                    std::memcpy(mem + 0x6000, line.data(), split ? 64 : 32);
                    std::memcpy(mem + 0x6000 + offset(), &update, 4);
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
    bool wb_retry = mode == "+wb-retry" || mode == "+wb-split-retry";
    bool wb_defer = mode == "+wb-defer" || mode == "+wb-split-defer";
    bool contend = wb_retry || wb_defer || mode == "+wb-contend" || mode == "+wb-split-contend";
    bool wb_lock = contend || mode == "+wb-lock" || mode == "+wb-split-lock";
    wb_peer.split = wb_lock && mode.starts_with("+wb-split-");
    bool atomic = argc > 1 && !std::strcmp(argv[1], "+atomic");
    bool dos = argc == 3 && !std::strcmp(argv[1], "+freedos");
    const char *file = wb_peer.split ? "work/reset_split.bin" : wb_lock ? "work/reset_wb.bin" :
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
        t.grant = c % 5 != 0;
        t.response = 0;
        t.rsp = !reads.empty() && c >= reads.front().due;
        if (t.rsp) {
            auto &r = reads.front();
            t.rid = r.id;
            if ((wb_retry || wb_defer) && !wb_peer.injected && wb_peer.phase == WbPeer::Owned &&
                (r.addr >> 5) == (0x6000 >> 5) + unsigned(wb_peer.split)) {
                // Retry requires a new address. Deferral retains the ID
                // and returns the first word twelve clocks later.
                wb_peer.injected = true;
                t.response = wb_retry ? 1 : 2;
                if (wb_retry) reads.pop_front();
                else r.due = c + 12;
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
        t.eval();
        if (wb_lock && t.rst_n && !wb_peer.sample(t, rom.data(), contend)) {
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
        if (t.rst_n && t.nc_v && t.nc_grant) {
            if (t.nc_type != 0 || !t.nc_be) return 1;
            if (t.nc_pa == (0x6000 >> 5) || t.nc_pa == (0x6020 >> 5)) {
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
        if (t.rst_n && t.req && t.grant) {
            if (!direct) {
                std::printf("FAIL: reset line %llx\n", (unsigned long long)t.pa << 3);
                return 1;
            }
            if (warm && init_at && (t.pa >> 2) == (0xfffffff0u >> 5)) {
                if (t.init_pin || c <= init_at || age || step != 2 || releases != expected_locks) return 1;
                restarted = true;
            }
            if (t.write_line) {
                if (!dos || write_beat != 4 || t.pa >= (rom.size() >> 3)) return 1;
                write_addr = unsigned(t.pa << 3);
                write_beat = 0;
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
        if (!wb_lock && t.data_v && t.data_ready) {
            if (t.intervention || write_beat != t.beat) return 1;
            std::memcpy(&rom[write_addr + 8 * write_beat], &t.data_out, 8);
            if (++write_beat == 4) ++writes;
        }
        if (ap && t.io_v && t.io_ready) {
            if (step > (reinit ? 1u : 0u) || !t.io_write || t.io_port != 0x80 || t.io_size ||
                (t.io_wdata & 255) != 0xac + step) return 1;
            ++step;
        } else if (dos && t.io_v && t.io_ready) {
            if (t.io_write && t.io_port == 0xe9) {
                unsigned ch = t.io_wdata & 255;
                if (ch == 10 || (ch >= 32 && ch < 127)) { putchar(ch); fflush(stdout); }
            }
        } else if (t.io_v && t.io_ready) {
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
                if (wb_peer.injected != (wb_retry || wb_defer)) return 1;
                for (unsigned i = 0; i <= unsigned(wb_peer.split); ++i) {
                    // Only the last line receives a retry.
                    bool retry_line = wb_retry && i == unsigned(wb_peer.split);
                    if (wb_peer.fills[i] != unsigned(contend) + unsigned(retry_line)) return 1;
                }
            }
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
