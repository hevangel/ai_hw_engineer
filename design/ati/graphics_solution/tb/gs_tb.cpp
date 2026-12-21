// Verilator bench for ati_graphics_solution: replays a bus trace and dumps
// whole frames dot by dot. Trace format (one command per line, '#' comments):
//   RESET <sw_mono_default> <sw_mono_monitor>
//   IOW <port> <value>          IOR <port>          (hex)
//   MW  <addr> <value>          MR  <addr>          (hex)
//   FILL <addr> <count> <value> (hex; byte memory writes)
//   FRAMES <n>                  run until n more vsync rising edges
//   DUMP <name>                 capture the next full frame (vsync rise to
//                               vsync rise) into <outdir>/<name>.frame
// Reads are logged to <outdir>/reads.log as "IOR port value" / "MR addr value".
// Frame file: text header "frame <field> <clk_sel> <dots>\n", then one byte per
// dot: bits 3:0 rgbi, 4 mono_video, 5 display_en, 6 hsync, 7 vsync.
#include "Vati_graphics_solution.h"
#include "verilated.h"
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

static std::unique_ptr<VerilatedContext> ctx;
static std::unique_ptr<Vati_graphics_solution> top;
static uint64_t fields = 0;      // vsync rising edges seen at the outputs
static int last_vsync = 0;
static uint64_t cycles = 0;

static void tick() {
    top->clk = 0; top->eval();
    top->clk = 1; top->eval();
    cycles++;
    if (top->vsync && !last_vsync) fields++;
    last_vsync = top->vsync;
}

static void idle_bus() {
    top->io_wr = 0; top->io_rd = 0; top->mem_wr = 0; top->mem_rd = 0; top->aen = 0;
}

static uint8_t bus_read() {
    tick();                       // strobe sampled; data registered at this edge
    idle_bus();
    top->eval();
    uint8_t v = top->bus_dout_en ? top->bus_dout : 0xFF;
    tick();
    return v;
}

static void run_fields(uint64_t n) {
    uint64_t target = fields + n;
    uint64_t guard = cycles + 4000000ULL * (n + 1);
    while (fields < target) {
        tick();
        if (cycles > guard) { fprintf(stderr, "FAIL: no vsync (timeout)\n"); exit(2); }
    }
}

static void dump_frame(const std::string& path) {
    run_fields(1);                // now at the first dot of a frame
    uint64_t field = fields;
    std::vector<uint8_t> dots;
    uint64_t guard = cycles + 4000000ULL;
    int clk_sel = top->clk_sel;
    while (true) {
        uint8_t d = (top->rgbi & 0xF) | (top->mono_video << 4) | (top->display_en << 5)
                  | (top->hsync << 6) | (top->vsync << 7);
        dots.push_back(d);
        uint64_t before = fields;
        tick();
        if (fields != before) break;
        if (cycles > guard) { fprintf(stderr, "FAIL: frame too long\n"); exit(2); }
    }
    FILE* f = fopen(path.c_str(), "wb");
    if (!f) { perror(path.c_str()); exit(2); }
    fprintf(f, "frame %llu %d %zu\n", (unsigned long long)field, clk_sel, dots.size());
    fwrite(dots.data(), 1, dots.size(), f);
    fclose(f);
}

int main(int argc, char** argv) {
    ctx = std::make_unique<VerilatedContext>();
    ctx->commandArgs(argc, argv);
    if (argc < 3) { fprintf(stderr, "usage: gs_tb TRACE OUTDIR\n"); return 2; }
    std::ifstream in(argv[1]);
    if (!in) { perror(argv[1]); return 2; }
    std::string outdir = argv[2];
    FILE* reads = fopen((outdir + "/reads.log").c_str(), "w");
    top = std::make_unique<Vati_graphics_solution>(ctx.get());
    idle_bus();
    top->sw_mono_default = 0; top->sw_mono_monitor = 0;

    std::string line;
    int lineno = 0;
    while (std::getline(in, line)) {
        lineno++;
        if (line.empty() || line[0] == '#') continue;
        std::istringstream ss(line);
        std::string op; ss >> op;
        if (op == "RESET") {
            int a = 0, b = 0; ss >> a >> b;
            top->sw_mono_default = a; top->sw_mono_monitor = b;
            top->rst_n = 0; tick(); tick(); top->rst_n = 1; tick();
            fields = 0; last_vsync = 0;
        } else if (op == "IOW" || op == "IOR" || op == "MW" || op == "MR" || op == "FILL") {
            unsigned a = 0, v = 0, n = 0;
            ss >> std::hex >> a;
            if (op == "FILL") ss >> std::hex >> n >> v;
            else if (op == "IOW" || op == "MW") ss >> std::hex >> v;
            if (op == "IOW") {
                top->io_addr = a; top->bus_din = v; top->io_wr = 1; tick(); idle_bus(); tick();
            } else if (op == "MW") {
                top->mem_addr = a; top->bus_din = v; top->mem_wr = 1; tick(); idle_bus();
            } else if (op == "FILL") {
                for (unsigned i = 0; i < n; i++) {
                    top->mem_addr = a + i; top->bus_din = v; top->mem_wr = 1; tick(); idle_bus();
                }
            } else if (op == "IOR") {
                top->io_addr = a; top->io_rd = 1;
                fprintf(reads, "IOR %03x %02x\n", a, bus_read());
            } else {
                top->mem_addr = a; top->mem_rd = 1;
                fprintf(reads, "MR %05x %02x\n", a, bus_read());
            }
        } else if (op == "FRAMES") {
            unsigned n = 0; ss >> n; run_fields(n);
        } else if (op == "DUMP") {
            std::string name; ss >> name;
            dump_frame(outdir + "/" + name + ".frame");
        } else {
            fprintf(stderr, "FAIL: %s:%d unknown command '%s'\n", argv[1], lineno, op.c_str());
            return 2;
        }
    }
    fclose(reads);
    top->final();
    return 0;
}
