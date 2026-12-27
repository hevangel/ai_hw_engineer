// Persistent SG-1000 RTL simulator speaking the system/HOST.md line protocol.
// It only clocks the RTL, loads the cartridge through the board's write port
// and samples the video and audio outputs.
#include <cstdio>
#include <cstdlib>
#include <cstdint>
#include <iostream>
#include <memory>
#include <sstream>
#include <string>
#include <vector>

#include "verilated.h"
#include "verilated_fst_c.h"
#include "Vsega_sg_1000.h"
#include "Vsega_sg_1000_sega_sg_1000.h"
#include "Vsega_sg_1000_sg_memory.h"

namespace {

constexpr int W = 256, H = 192;
constexpr int AUDIO_DIV = 240;        // master clocks per sample: 44744 Hz

std::unique_ptr<VerilatedContext> ctx;
std::unique_ptr<Vsega_sg_1000> top;
VerilatedFstC* trace = nullptr;
uint64_t master = 0, frames = 0;
uint8_t screen[W * H], last_frame[W * H];
std::vector<uint8_t> audio;
uint32_t audio_acc = 0;
int audio_n = 0;
uint64_t capture_version = 0;

void tick() {
  top->clk = 0;
  top->eval();
  if (trace) trace->dump(master * 2);
  if (top->pix_valid_o && top->active_o)
    screen[top->vpos_o * W + top->hpos_o] = top->color_o;
  if (top->frame_o) {
    std::copy(screen, screen + W * H, last_frame);
    frames++;
  }
  top->clk = 1;
  top->eval();
  if (trace) trace->dump(master * 2 + 1);
  master++;
  audio_acc += top->audio_o;
  if (++audio_n == AUDIO_DIV) {
    // 8-bit samples; four channels at full volume are 4*8191.
    if (audio.size() < 90000) audio.push_back((audio_acc / AUDIO_DIV) >> 7);
    audio_acc = 0;
    audio_n = 0;
  }
}

void run_frames(long n) {
  const uint64_t target = frames + n;
  while (frames < target) tick();
}

void reset() {
  top->rst_n = 0;
  top->cart_we_i = 0;
  for (int i = 0; i < 8; i++) tick();
  auto* r = top->sega_sg_1000->u_mem;
  for (int i = 0; i < 1024; i++) r->ram[i] = 0;
  for (int i = 0; i < 16384; i++) r->vram[i] = 0;
  top->rst_n = 1;
  frames = 0;
  master = 0;
}

bool load_cart(const std::string& path) {
  FILE* f = std::fopen(path.c_str(), "rb");
  if (!f) return false;
  std::vector<uint8_t> data(49153, 0xFF);
  const size_t n = std::fread(data.data(), 1, data.size(), f);
  std::fclose(f);
  if (n == 0 || n > 49152) return false;
  for (size_t i = n; i < 49152; i++) data[i] = 0xFF;
  top->rst_n = 0;
  for (int i = 0; i < 49152; i++) {
    top->cart_we_i = 1;
    top->cart_waddr_i = i;
    top->cart_wdata_i = data[i];
    tick();
  }
  reset();
  return true;
}

std::string hex(const uint8_t* p, size_t n) {
  static const char* d = "0123456789abcdef";
  std::string s;
  s.reserve(n * 2);
  for (size_t i = 0; i < n; i++) {
    s += d[p[i] >> 4];
    s += d[p[i] & 15];
  }
  return s;
}

void reply_state(const std::string& extra = "") {
  std::printf("{\"frames\":%llu,\"clocks\":%llu,\"fault\":%d,\"captureVersion\":%llu%s}\n",
              (unsigned long long)frames, (unsigned long long)master,
              (int)top->cpu_fault_o, (unsigned long long)capture_version,
              extra.c_str());
  std::fflush(stdout);
}

}  // namespace

int main(int argc, char** argv) {
  ctx.reset(new VerilatedContext);
  ctx->commandArgs(argc, argv);
  ctx->traceEverOn(true);
  top.reset(new Vsega_sg_1000(ctx.get()));
  {   // an empty slot reads 0xFF
    auto* r = top->sega_sg_1000->u_mem;
    for (int i = 0; i < 49152; i++) r->cart[i] = 0xFF;
  }
  reset();

  std::string line;
  while (std::getline(std::cin, line)) {
    std::istringstream in(line);
    std::string cmd;
    in >> cmd;
    long a = 0, b = 0;
    if (cmd == "QUIT") break;
    if (cmd == "STATE") {
      reply_state();
    } else if (cmd == "FRAMES" && in >> a && a > 0 && a <= 100000) {
      run_frames(a);
      reply_state();
    } else if (cmd == "PAD" && in >> a >> b) {
      top->pad1_i = a & 63;
      top->pad2_i = b & 63;
      reply_state();
    } else if (cmd == "PAUSE" && in >> a) {
      top->pause_i = a != 0;
      reply_state();
    } else if (cmd == "RESET") {
      reset();
      reply_state();
    } else if (cmd == "CART") {
      std::string path;
      std::getline(in >> std::ws, path);
      if (load_cart(path)) {
        reply_state();
      } else {
        std::printf("{\"error\":\"cannot load cartridge (1..49152 bytes)\"}\n");
        std::fflush(stdout);
      }
    } else if (cmd == "SCREEN") {
      reply_state(",\"screen\":\"" + hex(last_frame, W * H) + "\"");
    } else if (cmd == "AUDIO") {
      reply_state(",\"audio\":\"" + hex(audio.data(), audio.size()) + "\"");
      audio.clear();
    } else if (cmd == "MEM") {
      auto* r = top->sega_sg_1000->u_mem;
      std::vector<uint8_t> ram(1024), vram(16384);
      for (int i = 0; i < 1024; i++) ram[i] = r->ram[i];
      for (int i = 0; i < 16384; i++) vram[i] = r->vram[i];
      reply_state(",\"ram\":\"" + hex(ram.data(), ram.size()) + "\",\"vram\":\"" +
                  hex(vram.data(), vram.size()) + "\"");
    } else if (cmd == "CAPTURE" && in >> a && a > 0 && a <= 200000) {
      const char* env = std::getenv("FST_PATH");
      const std::string path = env ? env : "waveform.fst";
      const std::string tmp = path + ".tmp";
      trace = new VerilatedFstC;
      top->trace(trace, 2);
      trace->open(tmp.c_str());
      for (long i = 0; i < a; i++) tick();
      trace->close();
      delete trace;
      trace = nullptr;
      if (std::rename(tmp.c_str(), path.c_str()) == 0) capture_version++;
      reply_state();
    } else {
      std::printf("{\"error\":\"bad command\"}\n");
      std::fflush(stdout);
    }
  }
  top->final();
  return 0;
}
