// Verilator replay testbench for the Motorola MC68000 SingleStepTests 680x0 suite.
//
// Reads the precompiled flat binaries produced by scripts/make_68000_vectors.py:
//   work/sim/m68k_tests.bin
//   work/sim/m68k_index.bin
//   work/sim/m68k_final.bin
//   work/sim/m68k_prefetch.bin
//   work/sim/m68k_names.json
//
// Usage:
//   ./Vmotorola_68000 [sim_dir] [--filter substr] [--max-per-file N] [--show-fails N]
//
// Bus contract (functional transaction bus, big-endian byte-addressed 24-bit space):
//   Read  (!bus_we && !bus_bwe): bus_data_i = {mem[bus_addr], mem[(bus_addr+1)&0xFFFFFF]}
//   WordW (bus_we):              mem[bus_addr] = bus_data_o[15:8];
//                                mem[(bus_addr+1)&0xFFFFFF] = bus_data_o[7:0];
//   ByteW (bus_bwe):             mem[bus_addr] = bus_data_o[7:0];

#include "Vmotorola_68000.h"
#include "Vmotorola_68000___024root.h"
#include "verilated.h"

#include <algorithm>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <string>
#include <unordered_map>
#include <vector>

struct MemPatch {
    uint32_t addr;
    uint8_t  val;
};

struct FileRange {
    std::string name;
    uint32_t    start;
    uint32_t    end;
};

static std::vector<uint8_t> read_file(const std::string& path) {
    std::ifstream f(path, std::ios::binary | std::ios::ate);
    if (!f) {
        std::fprintf(stderr, "ERROR: cannot open %s\n", path.c_str());
        std::exit(2);
    }
    std::streamsize sz = f.tellg();
    f.seekg(0, std::ios::beg);
    std::vector<uint8_t> buf(static_cast<size_t>(sz));
    if (sz > 0 && !f.read(reinterpret_cast<char*>(buf.data()), sz)) {
        std::fprintf(stderr, "ERROR: cannot read %s\n", path.c_str());
        std::exit(2);
    }
    return buf;
}

static std::vector<FileRange> parse_names_json(const std::string& path) {
    auto raw = read_file(path);
    std::string s(raw.begin(), raw.end());
    std::vector<FileRange> out;
    size_t pos = s.find("\"ranges\"");
    if (pos == std::string::npos) return out;
    pos = s.find('{', pos);
    if (pos == std::string::npos) return out;
    size_t end_obj = s.find('}', pos);
    while (pos < end_obj) {
        size_t q1 = s.find('"', pos + 1);
        if (q1 == std::string::npos || q1 >= end_obj) break;
        size_t q2 = s.find('"', q1 + 1);
        if (q2 == std::string::npos || q2 >= end_obj) break;
        std::string key = s.substr(q1 + 1, q2 - q1 - 1);
        size_t sp = key.find(' ');
        std::string short_name = (sp == std::string::npos) ? key : key.substr(0, sp);
        size_t b1 = s.find('[', q2);
        size_t cm = s.find(',', b1);
        size_t b2 = s.find(']', cm);
        if (b1 == std::string::npos || cm == std::string::npos || b2 == std::string::npos) break;
        uint32_t st = static_cast<uint32_t>(std::strtoul(s.substr(b1 + 1, cm - b1 - 1).c_str(), nullptr, 10));
        uint32_t en = static_cast<uint32_t>(std::strtoul(s.substr(cm + 1, b2 - cm - 1).c_str(), nullptr, 10));
        out.push_back({short_name, st, en});
        pos = b2;
    }
    return out;
}

static inline uint16_t rd_u16(const uint8_t* p) {
    return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

static inline uint32_t rd_u32(const uint8_t* p) {
    return static_cast<uint32_t>(p[0]) |
           (static_cast<uint32_t>(p[1]) << 8) |
           (static_cast<uint32_t>(p[2]) << 16) |
           (static_cast<uint32_t>(p[3]) << 24);
}

static const char* reg_name(int i) {
    static const char* names[17] = {
        "d0","d1","d2","d3","d4","d5","d6","d7",
        "a0","a1","a2","a3","a4","a5","a6","usp","ssp"
    };
    return names[i];
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);

    std::string sim_dir = "work/sim";
    std::string filter;
    uint32_t max_per_file = 0; // 0 = all
    uint32_t show_fails = 3;

    for (int i = 1; i < argc; i++) {
        std::string a = argv[i];
        if (a == "--filter" && i + 1 < argc) {
            filter = argv[++i];
        } else if (a == "--max-per-file" && i + 1 < argc) {
            max_per_file = static_cast<uint32_t>(std::strtoul(argv[++i], nullptr, 10));
        } else if (a == "--show-fails" && i + 1 < argc) {
            show_fails = static_cast<uint32_t>(std::strtoul(argv[++i], nullptr, 10));
        } else if (a[0] != '-') {
            sim_dir = a;
        }
    }

    auto tests    = read_file(sim_dir + "/m68k_tests.bin");
    auto index    = read_file(sim_dir + "/m68k_index.bin");
    auto finals   = read_file(sim_dir + "/m68k_final.bin");
    auto prefetch = read_file(sim_dir + "/m68k_prefetch.bin");
    auto ranges   = parse_names_json(sim_dir + "/m68k_names.json");

    const uint32_t n_tests = static_cast<uint32_t>(index.size() / 4) - 1;
    std::printf("Loaded %u vectors across %zu opcode files from %s\n",
                n_tests, ranges.size(), sim_dir.c_str());

    Vmotorola_68000 dut;
    auto* core = dut.rootp;

    // One-time reset
    dut.clk = 0;
    dut.rst_n = 0;
    dut.ipl_n = 7;
    dut.bus_data_i = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
    dut.clk = 0;
    dut.rst_n = 1;
    dut.eval();

    std::unordered_map<uint32_t, uint8_t> mem;
    mem.reserve(256);
    std::vector<uint32_t> touched;
    touched.reserve(64);
    std::vector<MemPatch> fin_ram;
    fin_ram.reserve(64);

    auto mem_rd = [&](uint32_t addr) -> uint8_t {
        auto it = mem.find(addr & 0xFFFFFFu);
        return (it == mem.end()) ? 0 : it->second;
    };

    auto mem_wr = [&](uint32_t addr, uint8_t val) {
        addr &= 0xFFFFFFu;
        mem[addr] = val;
        touched.push_back(addr);
    };

    uint64_t total_pass = 0;
    uint64_t total_fail = 0;
    uint32_t files_pass = 0;
    uint32_t files_fail = 0;

    const size_t FIN_REC_SZ = 17 * 4 + 4 + 2; // 74 bytes

    for (const auto& fr : ranges) {
        if (!filter.empty() && fr.name.find(filter) == std::string::npos) {
            continue;
        }
        uint32_t f_pass = 0;
        uint32_t f_fail = 0;
        uint32_t shown  = 0;

        uint32_t end = fr.end;
        if (max_per_file > 0 && end - fr.start > max_per_file) {
            end = fr.start + max_per_file;
        }

        for (uint32_t tid = fr.start; tid < end; tid++) {
            uint32_t off = rd_u32(&index[tid * 4]);
            const uint8_t* p = &tests[off];
            const uint8_t* fp = &finals[static_cast<size_t>(tid) * FIN_REC_SZ];

            uint32_t init_regs[17];
            for (int i = 0; i < 17; i++) { init_regs[i] = rd_u32(p); p += 4; }
            uint32_t init_pc = rd_u32(p); p += 4;
            uint16_t init_sr = rd_u16(p); p += 2;
            uint8_t n_init = *p++;
            uint8_t n_fin  = *p++;

            mem.clear();
            touched.clear();
            for (uint8_t i = 0; i < n_init; i++) {
                uint32_t a = rd_u32(p) & 0xFFFFFFu; p += 4;
                uint8_t  v = *p++;
                mem[a] = v;
            }
            fin_ram.clear();
            for (uint8_t i = 0; i < n_fin; i++) {
                uint32_t a = rd_u32(p) & 0xFFFFFFu; p += 4;
                uint8_t  v = *p++;
                fin_ram.push_back({a, v});
            }
            uint16_t opcode = rd_u16(p); p += 2;
            /* uint16_t file_idx = rd_u16(p); */ p += 2;
            uint16_t pref1 = rd_u16(&prefetch[static_cast<size_t>(tid) * 2]);

            // Inject opcode at PC and prefetch word at PC+2 (unless RAM already populated)
            mem[init_pc & 0xFFFFFFu]       = static_cast<uint8_t>(opcode >> 8);
            mem[(init_pc + 1) & 0xFFFFFFu] = static_cast<uint8_t>(opcode & 0xFF);
            uint32_t pc2 = (init_pc + 2) & 0xFFFFFFu;
            uint32_t pc3 = (init_pc + 3) & 0xFFFFFFu;
            if (mem.find(pc2) == mem.end() && mem.find(pc3) == mem.end()) {
                mem[pc2] = static_cast<uint8_t>(pref1 >> 8);
                mem[pc3] = static_cast<uint8_t>(pref1 & 0xFF);
            }

            // Load architectural state into DUT via public_flat_rw
            dut.rst_n = 0;
            dut.clk = 0;
            dut.eval();
            dut.clk = 1;
            dut.eval();
            dut.clk = 0;
            dut.rst_n = 1;

            for (int i = 0; i < 8; i++) core->motorola_68000__DOT__d_reg[i] = init_regs[i];
            for (int i = 0; i < 7; i++) core->motorola_68000__DOT__a_reg[i] = init_regs[8 + i];
            core->motorola_68000__DOT__usp = init_regs[15];
            core->motorola_68000__DOT__ssp = init_regs[16];
            core->motorola_68000__DOT__pc  = init_pc;
            core->motorola_68000__DOT__sr  = init_sr;
            dut.eval();

            // Run one instruction until done_o pulses (or timeout)
            const int MAX_CYCLES = 400;
            bool retired = false;
            for (int cyc = 0; cyc < MAX_CYCLES; cyc++) {
                // Present read data combinationally for current bus_addr
                uint32_t ba = dut.bus_addr & 0xFFFFFFu;
                dut.bus_data_i = (static_cast<uint16_t>(mem_rd(ba)) << 8) |
                                 static_cast<uint16_t>(mem_rd(ba + 1));
                dut.eval();

                // Rising edge
                dut.clk = 1;
                dut.eval();

                // Sample write strobes driven after posedge clk
                if (dut.bus_we) {
                    uint32_t wa = dut.bus_addr & 0xFFFFFFu;
                    mem_wr(wa, static_cast<uint8_t>(dut.bus_data_o >> 8));
                    mem_wr(wa + 1, static_cast<uint8_t>(dut.bus_data_o & 0xFF));
                } else if (dut.bus_bwe) {
                    uint32_t wa = dut.bus_addr & 0xFFFFFFu;
                    mem_wr(wa, static_cast<uint8_t>(dut.bus_data_o & 0xFF));
                }

                bool done = dut.done_o != 0;
                dut.clk = 0;
                dut.eval();
                if (done) {
                    retired = true;
                    break;
                }
            }

            // Compare final state
            uint32_t exp_regs[17];
            for (int i = 0; i < 17; i++) { exp_regs[i] = rd_u32(fp); fp += 4; }
            uint32_t exp_pc = rd_u32(fp); fp += 4;
            uint16_t exp_sr = rd_u16(fp); fp += 2;

            uint32_t got_regs[17];
            for (int i = 0; i < 8; i++) got_regs[i] = core->motorola_68000__DOT__d_reg[i];
            for (int i = 0; i < 7; i++) got_regs[8 + i] = core->motorola_68000__DOT__a_reg[i];
            got_regs[15] = core->motorola_68000__DOT__usp;
            got_regs[16] = core->motorola_68000__DOT__ssp;
            uint32_t got_pc = core->motorola_68000__DOT__pc;
            uint16_t got_sr = core->motorola_68000__DOT__sr;

            bool ok = retired;
            std::string reason;
            if (!retired) {
                reason = "timeout";
            } else {
                for (int i = 0; i < 17; i++) {
                    if (got_regs[i] != exp_regs[i]) {
                        ok = false;
                        char buf[128];
                        std::snprintf(buf, sizeof(buf), "%s got=%08x exp=%08x",
                                      reg_name(i), got_regs[i], exp_regs[i]);
                        reason = buf;
                        break;
                    }
                }
                if (ok && got_pc != exp_pc) {
                    ok = false;
                    char buf[128];
                    std::snprintf(buf, sizeof(buf), "pc got=%08x exp=%08x", got_pc, exp_pc);
                    reason = buf;
                }
                if (ok && got_sr != exp_sr) {
                    ok = false;
                    char buf[128];
                    std::snprintf(buf, sizeof(buf), "sr got=%04x exp=%04x", got_sr, exp_sr);
                    reason = buf;
                }
                if (ok) {
                    for (const auto& mp : fin_ram) {
                        uint8_t gv = mem_rd(mp.addr);
                        if (gv != mp.val) {
                            ok = false;
                            char buf[128];
                            std::snprintf(buf, sizeof(buf), "mem[%06x] got=%02x exp=%02x",
                                          mp.addr, gv, mp.val);
                            reason = buf;
                            break;
                        }
                    }
                }
                if (ok) {
                    for (uint32_t wa : touched) {
                        uint8_t gv = mem_rd(wa);
                        if (gv == 0) continue;
                        bool listed = false;
                        for (const auto& mp : fin_ram) {
                            if (mp.addr == wa) { listed = true; break; }
                        }
                        if (!listed) {
                            ok = false;
                            char buf[128];
                            std::snprintf(buf, sizeof(buf), "extra_wr[%06x]=%02x", wa, gv);
                            reason = buf;
                            break;
                        }
                    }
                }
            }

            if (ok) {
                f_pass++;
            } else {
                f_fail++;
                if (shown < show_fails) {
                    std::printf("  FAIL %s #%u op=%04x pc=%06x sr=%04x: %s\n",
                                fr.name.c_str(), tid - fr.start, opcode,
                                init_pc, init_sr, reason.c_str());
                    shown++;
                }
            }
        }

        total_pass += f_pass;
        total_fail += f_fail;
        if (f_fail == 0) files_pass++;
        else files_fail++;
        std::printf("%-22s %6u / %6u %s\n",
                    fr.name.c_str(), f_pass, f_pass + f_fail,
                    f_fail == 0 ? "PASS" : "FAIL");
    }

    std::printf("\nTOTAL: %llu / %llu passed (%u files PASS, %u files FAIL)\n",
                static_cast<unsigned long long>(total_pass),
                static_cast<unsigned long long>(total_pass + total_fail),
                files_pass, files_fail);
    return total_fail == 0 ? 0 : 1;
}
