// A one-MiB ROM with a reset alias, delayed grants, reads and I/O.
// Observe the package ports only. No architectural state is injected.
#include "Vp6_chip.h"
#include <array>
#include <cstdio>
#include <cstring>
#include <deque>
#include <fstream>
int main(int argc, char **argv) {
    Verilated::commandArgs(argc, argv);
    static std::array<char, 1 << 20> rom;
    if (!std::ifstream("work/reset.bin", std::ios::binary).read(rom.data(), rom.size())) return 1;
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
    t.io_rdata = 0x89abcdef;
    for (unsigned c = 0; c < 30000; ++c) {
        t.clk = 0;
        t.lock_grant = 1;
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
            if (t.nc_write || t.nc_type != 0 || !t.nc_be) return 1;
            if (!direct && (t.nc_pa != (0xfffffff0u >> 5) || t.nc_be != 0xffff0000)) return 1;
            ++direct;
            std::memcpy(&t.nc_rdata, &rom[(t.nc_pa << 5) & (rom.size()-1)], 32);
            t.eval();
        }
        if (t.rst_n && t.req && t.grant) {
            if (!direct) {
                std::printf("FAIL: reset line %llx\n", (unsigned long long)t.pa << 3);
                return 1;
            }
            if (t.write_line) return 1;
            ++requests;
            reads.push_back({t.id, unsigned(t.pa << 3), c+6, 0});
        }
        if (t.io_v && t.io_ready) {
            bool ok = (step == 0 || step == 3)
                ? t.io_write && t.io_port == 0x80 && !t.io_size &&
                  (t.io_wdata & 255) == (step == 0 ? 0x51 : 0xa5)
                : t.io_port == 0x1234 && t.io_size == 2 &&
                  ((step == 1 && t.io_write && t.io_wdata == 0x12345678) || (step == 2 && !t.io_write));
            if (!ok) { std::printf("FAIL: I/O %u at port %x\n", step, t.io_port); return 1; }
            ++step;
        }
        if (t.halted) {
            bool ok = direct && requests && step == 4 && t.vector == 0x200;
            std::printf("%s: reset through protected mode, %u transfers, %u line reads, %u direct reads, vector %x EIP %x, %u clocks\n",
                        ok ? "PASS" : "FAIL", step, requests, direct, t.vector, t.vector_eip, c);
            return !ok;
        }
        t.clk = 1;
        t.eval();
    }
    std::printf("FAIL: timeout after %u transfers, %u reads\n", step, requests);
    return 1;
}
