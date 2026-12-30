// A one-MiB ROM with a reset alias, delayed grants, reads and I/O.
// Observe the package ports only. No architectural state is injected.
#include "Vp6_chip.h"
#include <array>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <fstream>
int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    static std::array<char, 1 << 20> rom;
    bool atomic = argc > 1 && !std::strcmp(argv[1], "+atomic");
    bool dos = argc == 3 && !std::strcmp(argv[1], "+freedos");
    const char *file = dos ? "work/dos_reset.bin" : atomic ? "work/reset_atomic.bin" : "work/reset.bin";
    if (!std::ifstream(file, std::ios::binary).read(rom.data(), rom.size())) return 1;
    const auto success = dos ? std::strtoul(argv[2], nullptr, 16) : 0;
    unsigned write_addr = 0, write_beat = 4, writes = 0;
    // The other agent can update the UC operand until ownership passes
    // to the processor. Check the entire dword at each release.
    unsigned age = 0, releases = 0, transfers = 0;
    Vp6_chip t;
    struct Read { unsigned id, addr, due, beat; };
    std::deque<Read> reads;
    unsigned step = 0, requests = 0, direct = 0;
    t.intr = t.nmi = t.intr_vec = t.snoop = t.invalidate = t.snoop_pa = 0;
    t.apic_id = t.tx_status = t.rr_valid = t.rr_data = t.rx_valid = t.rx_msg = 0;
    t.tx_ready = 1;
    t.mc_valid = t.mc_bank = t.mc_uc = t.mc_pcc = t.mc_addr = t.mc_code = 0;
    t.shared_line = t.response = 0;
    t.data_ready = 1;
    t.io_rdata = dos ? 0xffffffff : 0x89abcdef;
    for (unsigned c = 0; c < (dos ? 16000000u : 30000u); ++c) {
        t.clk = 0;
        if (c >= 4 && t.lock_req) {
            if (!dos && (!atomic || releases == 2)) return 1;
            if (++age == 9 && !dos) {
                uint32_t value = releases ? 0x9876ffff : 0x01234567;
                std::memcpy(&rom[0x601e], &value, 4);
            }
        } else if (age) {
            uint32_t value;
            std::memcpy(&value, &rom[0x601e], 4);
            if (!dos && (transfers != 4 || value != (releases ? 0x98770000u : 0xcafef00du))) {
                std::printf("FAIL: lock %u released after %u transfers, value %08x\n", releases, transfers, value);
                return 1;
            }
            ++releases;
            transfers = age = 0;
        }
        t.lock_grant = age >= 9;
        t.ignne_n = 1;
        t.rst_n = c >= 4;
        t.io_ready = c % 3 == 0;
        t.grant = c % 5 != 0;
        t.rsp = !reads.empty() && c >= reads.front().due;
        if (t.rsp) {
            auto &r = reads.front();
            t.rid = r.id;
            std::memcpy(&t.data_in, &rom[(r.addr ^ (8 * r.beat)) & (rom.size()-1)], 8);
            if (++r.beat == 4) reads.pop_front();
        }
        t.nc_grant = c % 3 != 0;
        t.eval();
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
            } else if (t.nc_write) return 1;
            if (!direct && (t.nc_pa != (0xfffffff0u >> 5) || t.nc_be != 0xffff0000)) return 1;
            if (!t.nc_write) ++direct;
            std::memcpy(&t.nc_rdata, &rom[(t.nc_pa << 5) & (rom.size()-1)], 32);
            t.eval();
        }
        if (t.rst_n && t.req && t.grant) {
            if (!direct) {
                std::printf("FAIL: reset line %llx\n", (unsigned long long)t.pa << 3);
                return 1;
            }
            if (t.write_line) {
                if (!dos || write_beat != 4 || t.pa >= (rom.size() >> 3)) return 1;
                write_addr = unsigned(t.pa << 3);
                write_beat = 0;
            } else {
                ++requests;
                reads.push_back({t.id, unsigned(t.pa << 3), c+6, 0});
            }
        }
        if (t.data_v && t.data_ready) {
            if (t.intervention || write_beat != t.beat) return 1;
            std::memcpy(&rom[write_addr + 8 * write_beat], &t.data_out, 8);
            if (++write_beat == 4) ++writes;
        }
        if (dos && t.io_v && t.io_ready) {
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
        }
        if (t.halted && dos) {
            bool ok = direct && requests && writes && t.vector == 0x200 && t.vector_eip == success;
            std::printf("\n%s: FreeDOS from reset, %u line reads, %u writebacks, vector %x EIP %x, %u clocks\n",
                        ok ? "PASS" : "FAIL", requests, writes, t.vector, t.vector_eip, c);
            return !ok;
        }
        if (t.halted) {
            bool ok = releases == (atomic ? 2u : 0u) && !age && direct && requests && step == 4 && t.vector == 0x200;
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
