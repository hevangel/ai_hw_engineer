// SN76489AN checks: tone periods and attenuation levels against the vendored
// emu76489, the noise sequence against the documented TI shift register.
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <random>

#include "Vti_sn76489an.h"
extern "C" {
#include "emu76489.h"
}

namespace {
Vti_sn76489an d;
int failures = 0;

void clock(bool ce, bool we = false, uint8_t data = 0) {
  d.ce_i = ce; d.we_i = we; d.d_i = data;
  d.clk = 0; d.eval(); d.clk = 1; d.eval();
  d.we_i = 0;
}
void reset() {
  d.rst_n = 0;
  for (int i = 0; i < 3; i++) clock(false);
  d.rst_n = 1;
}
void write(uint8_t v) { clock(false, true, v); }
void tick() { for (int i = 0; i < 16; i++) clock(true); }
void check(bool ok, const char* what, long a, long b) {
  if (!ok) {
    if (failures < 20) std::printf("FAIL %s: rtl %ld, expected %ld\n", what, a, b);
    failures++;
  }
}

// Ticks between two output changes of channel ch, after settling.
long half_period(int ch) {
  int last = (d.chan_o >> ch) & 1, edges = 0;
  long t = 0, start = 0;
  while (t < 8000) {
    tick(); t++;
    const int now = (d.chan_o >> ch) & 1;
    if (now != last) {
      last = now;
      if (++edges == 2) start = t;
      if (edges == 3) return t - start;
    }
  }
  return -1;
}
long ref_half_period(SNG* s, int ch) {
  int last = s->edge[ch], edges = 0;
  long t = 0, start = 0;
  while (t < 8000) {
    SNG_calc(s); t++;
    if ((int)s->edge[ch] != last) {
      last = s->edge[ch];
      if (++edges == 2) start = t;
      if (edges == 3) return t - start;
    }
  }
  return -1;
}
}  // namespace

int main() {
  std::mt19937 rng(0x76489);
  SNG* ref = SNG_new(3579545, 3579545 / 16);
  int tones = 0;

  for (int trial = 0; trial < 300; trial++) {
    const int ch = trial % 3;
    const int n = trial < 6 ? 2 + trial : 2 + (int)(rng() % 1022);
    reset();
    SNG_reset(ref);
    const uint8_t b0 = 0x80 | (ch << 5) | (n & 15), b1 = (n >> 4) & 63;
    write(b0); write(b1);
    SNG_writeIO(ref, b0); SNG_writeIO(ref, b1);
    const long got = half_period(ch), want = ref_half_period(ref, ch);
    check(got == want, "tone half-period", got, want);
    check(want == n, "oracle half-period equals N", want, n);
    tones++;
  }

  // Period 0 counts as 0x400 on the TI part; period 1 toggles every tick.
  for (int n : {0, 1}) {
    reset(); write(0x80 | n); write(0);
    const long got = half_period(0), want = n ? 1 : 1024;
    check(got == want, "period 0/1", got, want);
  }

  // Attenuation: force channel 0 high and compare each level with the oracle's
  // table (0..255 full scale).
  static const int voltbl[16] = {0xff, 0xcb, 0xa1, 0x80, 0x65, 0x50, 0x40, 0x33,
                                 0x28, 0x20, 0x19, 0x14, 0x10, 0x0c, 0x0a, 0x00};
  for (int a = 0; a < 16; a++) {
    reset(); write(0x81); write(0x00); write(0x90 | a);
    while (!(d.chan_o & 1)) tick();
    const long got = std::lround(d.audio_o * 255.0 / 8191.0);
    check(std::labs(got - voltbl[a]) <= 1, "attenuation", got, voltbl[a]);
  }

  // Noise: every rate, white and periodic, 2000 shifts each.
  for (int ctl = 0; ctl < 8; ctl++) {
    reset();
    write(0xC0 | 5); write(0);       // tone 2 period 5 for the linked rate
    write(0xE0 | ctl);
    uint16_t lfsr = 0x4000;
    int shifts = 0, out = lfsr & 1;
    long t = 0, last = -1;
    const long want_gap = (ctl & 3) == 3 ? 10 : 32 << (ctl & 3);
    // Compare the output bit after each shift interval.
    while (shifts < 2000 && t < 1000000) {
      tick(); t++;
      const int now = (d.chan_o >> 3) & 1;
      if (now != out) {
        // Advance the model to the next output change.
        int moved = 0;
        while ((lfsr & 1) == out && moved < 40000) {
          const int fb = (ctl & 4) ? ((lfsr ^ (lfsr >> 1)) & 1) : (lfsr & 1);
          lfsr = (uint16_t)((lfsr >> 1) | (fb << 14));
          moved++; shifts++;
        }
        if (last >= 0) check(t - last == moved * want_gap, "noise interval", t - last, moved * want_gap);
        last = t;
        out = now;
      }
    }
    check(shifts >= 100, "noise ran", shifts, 100);
  }

  // A data byte after the noise latch rewrites the noise control, and every
  // noise write restarts the register. READY is low for 32 chip clocks.
  reset();
  write(0xE4);
  check(!d.ready_o, "ready low after write", d.ready_o, 0);
  int busy = 0;
  while (!d.ready_o) { clock(true); busy++; }
  check(busy == 32, "ready time", busy, 32);

  SNG_delete(ref);
  std::printf("SN76489AN: %d tone periods, 16 levels, 8 noise modes: %d failures\n",
              tones, failures);
  return failures ? 1 : 0;
}
