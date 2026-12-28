// Runs programs on the execution engine. Input, one program after another:
//   P FLAGS SEED EIP COUNT   FLAGS: 1 D, 2 B, 4 DF, 8 single, 16 operations instead of x86 code,
//                            32 trace of the stages, 64 ideal memory and prediction, 128 `stop` is set
//   R r0..r23 flags          initial registers, flags as {OF SF ZF AF PF CF EZF ECF}
//   S b0..b15                segment bases
//   C HEX                    code at EIP                               (x86)
//   G EMC ALT op:val x4      one group; groups have the addresses 0, 1, ... (operations)
//   E                        run until COUNT instructions or groups have committed, or nothing is left
// Memory is the file argv[1], 16 MB; accesses beyond it fault. Output:
//   c N IPC FLAGS r0..r7     after each commit
//   w ADDRESS SIZE DATA      a committed store
//   s NUMBER DATA            write of a special register
//   t CLOCK IPC*4+SLOT ...   trace
//   x PC ADDRESS             a fault
//   v PC                     the decoder stopped at an instruction for the ROM
//   . CLOCKS IPC f r0..r23   end
#include "Vtb_exec.h"
#include <cstdio>
#include <cstring>
#include <deque>
#include <map>
#include <random>
#include <string>
#include <vector>

struct Store { unsigned a, n, d; bool committed; };
struct Group { int emc; unsigned alt; unsigned long long op[4]; unsigned val[4]; };
static const unsigned SPACE = 1 << 24;

int main(int, char** av) {
    Vtb_exec t;
    std::vector<unsigned char> image(SPACE);
    FILE* f = fopen(av[1], "rb");
    if (!f || fread(image.data(), 1, SPACE, f) != SPACE) return 1;
    unsigned flags = 0, seed = 0, eip = 0, count = 0, regs[24], fl = 0, base[16];
    std::vector<Group> groups;
    std::map<unsigned, unsigned char> code;
    std::vector<unsigned char> bytes;
    static char line[4096];
    t.clk = 0; t.rst_n = 0; t.eval(); t.clk = 1; t.eval(); t.clk = 0; t.rst_n = 1;
    while (fgets(line, sizeof line, stdin)) {
        char* p = line + 1;
        auto num = [&] { return (unsigned)strtoul(p, &p, 16); };
        if (*line == 'P') { flags = num(); seed = num(); eip = num(); count = num(); groups.clear(); bytes.clear(); continue; }
        if (*line == 'R') { for (auto& r : regs) r = num(); fl = num(); continue; }
        if (*line == 'S') { for (auto& b : base) b = num(); continue; }
        if (*line == 'C') { for (unsigned v; sscanf(p, "%2x", &v) == 1; p += 2) bytes.push_back(v); continue; }
        if (*line == 'G') {
            Group g; g.emc = num(); g.alt = num();
            for (int i = 0; i < 4; i++) { g.op[i] = strtoull(p, &p, 16); p++; g.val[i] = num(); }
            groups.push_back(g); continue;
        }
        if (*line != 'E') return 1;
        // ---- run ----
        std::mt19937 rng(seed);
        bool raw = flags & 16, ideal = flags & 64, d = flags & 1;
        std::map<unsigned, unsigned char> mem;          // committed writes
        for (size_t i = 0; i < bytes.size(); i++) mem[base[1] + eip + i] = bytes[i];
        auto rd = [&](unsigned a) -> unsigned char { auto i = mem.find(a); return i != mem.end() ? i->second : a < SPACE ? image[a] : 0xCC; };
        std::deque<Store> q;
        bool parked = false;                            // a load that missed
        unsigned late = 0;
        t.rst_n = 0; t.eval(); t.clk = 1; t.eval(); t.clk = 0; t.rst_n = 1;
        for (int i = 0; i < 24; i++) t.set_regs[i] = regs[i];
        t.set_flags = fl; t.set = 1;
        t.x86 = !raw; t.cs_d = d; t.ss_b = flags >> 1 & 1; t.df = flags >> 2 & 1; t.single = flags >> 3 & 1;
        t.stop = flags >> 7 & 1; t.raw_v = 0; t.avail = 0;
        t.eval(); t.clk = 1; t.eval(); t.clk = 0; t.set = 0;
        unsigned pc = eip, ipc = 0, done = 0, cycles = 0;
        std::string win;
        unsigned winat = ~0u;
        int idle = 0;
        for (; done < count && idle < 40 && cycles < 200 * count + 1000; cycles++) {
            // Code
            if (raw) {
                t.raw_v = pc < groups.size() && (ideal || rng() % 8);
                if (t.raw_v) {
                    Group& g = groups[pc];
                    t.raw_emc = g.emc; t.raw_alt = g.alt; t.raw_ipc = pc;
                    memset(&t.raw_op, 0, sizeof t.raw_op);
                    for (int i = 0; i < 4; i++) {
                        for (int k = 0; k < 38; k++) t.raw_op[(i * 38 + k) / 32] |= (unsigned)(g.op[i] >> k & 1) << ((i * 38 + k) % 32);
                        t.raw_val[i] = g.val[i];
                    }
                }
            } else {
                unsigned a = base[1] + pc;
                if (winat != (a & ~63u)) {
                    winat = a & ~63u;
                    auto* m = reinterpret_cast<unsigned char*>(&t.mem);
                    for (int i = 0; i < 128; i++) m[i] = rd(winat + i);
                }
                t.at = a & 63; t.pc = pc;
                t.avail = ideal ? 16 : rng() % 4 ? 16 : rng() % 17;
                t.taken = ideal ? 0 : rng() & 1;
            }
            t.eval();
            // Data memory
            t.lu2_done = 0; t.lu2_fault = 0; t.su2_done = 0; t.su2_fault = 0; t.lu2_park = 0;
            t.lm_done = parked && t.lm_safe && rng() % 4 == 0;
            t.lm_data = t.lm_done ? late : rng();
            t.st_adv = ideal || rng() % 4;
            unsigned park = 0;
            t.sr_rdata = t.sr_num < 6 ? regs[8 + t.sr_num] : 0x5EED0000 + t.sr_num;
            auto field = [](unsigned long long op, int lo, int n) { return (unsigned)(op >> lo & ((1u << n) - 1)); };
            bool put = false;
            Store st{};
            if (t.lu2_v) {
                unsigned n = 1 << field(t.lu2_op, 22, 2), a = base[field(t.lu2_op, 26, 4)] + t.lu2_ea;
                bool wait = t.lu2_wait;
                // A store in stage 2 without its data, or being queued just now
                if (t.su2_v && t.su2_older && field(t.su2_op, 32, 4) != 15) {
                    unsigned sn = 1 << field(t.su2_op, 22, 2), sa = base[field(t.su2_op, 26, 4)] + t.su2_ea;
                    if (sa - a < n || a - sa < sn) wait = true;
                }
                if (a >= SPACE || a + n > SPACE) { t.lu2_fault = t.lu2_done = !wait; t.lu2_data = a; }
                else {
                    unsigned v = 0;
                    for (unsigned i = 0; i < n; i++) {
                        unsigned b = rd(a + i);
                        for (size_t k = 0; k + t.lu2_skip < q.size(); k++)
                            if (a + i - q[k].a < q[k].n) b = q[k].d >> (8 * (a + i - q[k].a)) & 0xff;
                        v |= b << (8 * i);
                    }
                    t.lu2_data = v;
                    t.lu2_done = !wait && (ideal || rng() % 4);
                    if (!t.lu2_done) {
                        // A miss: the load leaves stage 2, its data comes later
                        if (!wait && !parked && !ideal && rng() % 2) { t.lu2_park = 1; park = v; }
                        t.lu2_data = rng();
                    }
                }
            }
            if (t.su2_v) {
                unsigned n = 1 << field(t.su2_op, 22, 2), a = base[field(t.su2_op, 26, 4)] + t.su2_ea;
                if (field(t.su2_op, 32, 4) == 15) { t.su2_done = 0; t.su2_fault = rng() & 1; }   // must not matter
                else if (a >= SPACE || a + n > SPACE) { t.su2_done = t.su2_fault = 1; t.su2_info = a; }
                else { t.su2_done = q.size() < 7 && (ideal || rng() % 4); t.eval(); put = t.su2_done && t.su2_ready; st = {a, n, 0, false}; }
            }
            t.eval();
            if (put) st.d = t.su2_data;
            if (flags & 32) {
                printf("t %x", cycles);
                for (int i = 23; i >= 0; i--) if (t.t_v >> i & 1) printf(" %x:%x", t.t_ipc[i], ((unsigned char*)&t.t_stage)[i]);
                printf("\n");
            }
            bool commit = t.commit, exc = t.exc_v, kill = t.kill;
            unsigned cn = t.commit_n, cipc = t.commit_ipc, epc = t.exc_pc, einfo = t.exc_info;
            if (t.sr_we) printf("s %x %x\n", t.sr_num, t.sr_wdata);
            // A wrong branch takes the youngest stores, those that have not committed, with it
            if (t.sq_drop) for (unsigned k = 0; k < t.sq_n && !q.empty() && !q.back().committed; k++) q.pop_back();
            if (put && !t.ks2) q.push_back(st);
            std::string behind;
            for (unsigned i = 0, k = t.st_go && t.st_adv; i < q.size() && k; i++) if (!q[i].committed) {
                q[i].committed = true; k--;
                char text[40];
                snprintf(text, sizeof text, "w %x %x %x\n", q[i].a, q[i].n, q[i].d);
                // A store from row 4 belongs to the group behind the one that retires
                if (t.st_row4 && commit) behind = text; else fputs(text, stdout);
            }
            if (t.lu2_park && !t.kl2) { parked = true; late = park; }
            else if (t.lm_done) parked = false;
            if (t.klm) parked = false;
            if (kill) parked = false;
            if (kill) while (!q.empty() && !q.back().committed) q.pop_back();
            bool vec = !raw && t.vector && !t.restart;
            unsigned next = raw ? pc + (t.fetched ? 1 : 0) : vec ? pc : t.next_pc;
            if (!raw && !vec && t.used == 0) next = pc;
            if (t.restart) next = t.restart_pc;
            bool moved = next != pc || t.fetched || t.busy;
            // Registers written from row 4 belong to the next group
            bool ahead = t.from4;
            unsigned before[8];
            for (int i = 0; i < 8; i++) before[i] = t.regs[i];
            t.clk = 1; t.eval(); t.clk = 0; t.eval();
            // The oldest committed store reaches the cache
            if (!q.empty() && q.front().committed && (ideal || rng() % 3)) {
                Store s = q.front(); q.pop_front();
                for (unsigned i = 0; i < s.n; i++) mem[s.a + i] = s.d >> (8 * i);
                winat = ~0u;
            }
            pc = next;
            idle = moved ? 0 : idle + 1;
            if (commit) {
                done += cn; ipc = cipc;
                printf("c %x %x %x", cn, cipc, t.flags);
                for (int i = 0; i < 8; i++) printf(" %x", ahead ? before[i] : t.regs[i]);
                printf("\n");
            }
            fputs(behind.c_str(), stdout);
            if (exc) { printf("x %x %x\n", epc, einfo); break; }
            if (vec && !t.busy) { printf("v %x\n", pc); break; }
        }
        if (cycles >= 200 * count + 1000 || (t.busy && idle >= 40)) printf("hang\n");
        printf(". %x %x %x", cycles, pc, t.flags);
        for (int i = 0; i < 24; i++) printf(" %x", t.regs[i]);
        printf("\n");
    }
}
