#include "Vsst1_tmu.h"
#include <algorithm>
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <vector>

using namespace std;
constexpr unsigned replace_mode = 0x08241000;
constexpr uint64_t one = 1ULL << 32;
void expect(bool condition, const char *message) {
    if (!condition) throw runtime_error(message);
}

struct Bench {
    Vsst1_tmu d;
    unsigned samples = 0;
    void tick() {
        d.clk = 1; d.eval();
        d.clk = 0; d.eval();
    }
    void wr(unsigned a, unsigned v) {
        d.reg_addr = a; d.data = v; d.reg_write = 1;
        tick();
        d.reg_write = 0;
    }
    void sample(vector<unsigned> addresses, vector<unsigned> words, unsigned expected) {
        ++samples;
        d.request = 1;
        d.mem_ready = 0;
        tick();
        unsigned n = 0;
        for (int cycles = 0; !d.result_valid; ++cycles) {
            expect(cycles < 80, "timeout");
            if (d.mem_valid) {
                expect(n < addresses.size() && !d.mem_write, "extra memory transaction");
                if (d.mem_addr != addresses[n]) {
                    cerr << "sample " << samples << " tap " << n << " address "
                         << hex << d.mem_addr << " expected " << addresses[n] << endl;
                    throw runtime_error("address mismatch");
                }
                d.mem_rdata = words.at(n);
                if (d.mem_ready) ++n;
                d.eval(); tick();
                d.mem_ready = !d.mem_ready;
            } else tick();
        }
        expect(n == addresses.size(), "missing tap");
        for (int i=0; i<2; ++i) {
            tick();
            expect(!d.mem_valid && d.result_valid, "result dropped");
            if (d.texel != expected) {
                cerr << "sample " << samples << " color " << hex << d.texel
                     << " expected " << expected << endl;
                throw runtime_error("texel mismatch");
            }
        }
        d.request = 0; d.consume = 1;
        tick();
        d.consume = 0;
    }
};

int main() {
    Bench b;
    auto &d = b.d;
    d.rst_n = 0; b.tick();
    d.rst_n = 1;
    d.w = one; d.dsdx = one; d.dtdy = one;
    b.wr(0x334, 0x81123456); // palette index 2
    b.wr(0x354, 0x40801020); // NCC1 Y3 = 64
    b.wr(0x364, (32<<18)|(0x1f0<<9)); // +32 red, -16 green
    b.wr(0x374, 12);
    struct Format { unsigned fmt, raw, color; };
    for (auto f : vector<Format>{
        {0,0xe0,0xffff0000}, {1,0x30,0xff60304c}, {2,0x33,0x33333333},
        {3,0x44,0xff444444}, {4,0xab,0xaabbbbbb}, {5,2,0xff123456},
        {6,2,0x108e4559}, {8,0x3c03,0x3c0000ff}, {9,0x8230,0x8260304c},
        {10,0x07e0,0xff00ff00}, {11,0xfc00,0xffff0000}, {12,0x1234,0x11223344},
        {13,0x7f55,0x7f555555}, {14,0xf002,0xf0123456}}) {
        b.wr(0x300, replace_mode | f.fmt << 8 | 32);
        b.sample({0}, {f.raw}, f.color);
    }

    // Sweep every pair of subtexel weights across a wrapping seam.
    b.wr(0x300, replace_mode | 0xa04);
    for (int y = 0; y < 16; ++y) for (int x = 0; x < 16; ++x) {
        d.s = 255*one + one/2 + x*one/16;
        d.t = one/2 + y*one/16;
        unsigned r = 255*(16-x)*(16-y)/256;
        unsigned g = 255*x*(16-y)/256, blue = 255*(16-x)*y/256;
        b.sample({510,0,1022,512}, {0xf800,0x07e0,31,0},
                 0xff000000 | r<<16 | g<<8 | blue);
    }
    b.wr(0x300, replace_mode | 0xac4);
    d.s = -one; d.t = -one;
    b.sample({0,0,0,0},{0xffff,0xffff,0xffff,0xffff},0xffffffff);
    d.s = one*3; d.t = one*5; d.w = one/2;
    b.wr(0x300, replace_mode | 0xa01);
    b.sample({(10*256+6)*2}, {0xf800}, 0xffff0000);
    d.w = -one/2;
    b.sample({(246*256+250)*2}, {31}, 0xff0000ff);
    b.wr(0x300, replace_mode | 0xa09);
    b.sample({0}, {0}, 0xff000000);
    d.w = one; d.s = d.t = 0;

    // Compare all normalized reciprocal intervals with a weighted
    // rational sum. W ranges from 1 to just under 2 in 16.32.
    b.wr(0x300,replace_mode | 0x301);
    d.s=238*one; d.t=199*one;
    for (unsigned i=0;i<512;++i) {
        unsigned f=(i*149+13)%256;
        d.w=one+(uint64_t(i)<<23)+(uint64_t(f)<<15);
        uint64_t low=(1ULL<<31)/(512+i), high=(1ULL<<31)/(513+i);
        uint64_t inv=(low*(256-f)+high*f)>>15;
        unsigned x=238*inv/32768, y=199*inv/32768;
        b.sample({y*256+x},{0xab},0xffababab);
    }
    // The reference reciprocal places this sample just above 237.75.
    b.wr(0x300,replace_mode | 0x307);
    d.s=0x26a145e2; d.t=0xcc236a2; d.w=0x29986a;
    constexpr unsigned a=78*256+237;
    b.sample({a,a+1,a+256,a+257},{0,255,0,255},0xff3f3f3f);
    d.s=d.t=0;
    // A 20-fraction-bit squared footprint rounds down to zero at 2^-22.
    // With W=2^-15, the next larger case reaches LOD 5 exactly.
    b.wr(0x300, replace_mode | 0x301);
    b.wr(0x304, 32<<6);
    d.w = one>>15;
    d.dsdx = d.dtdy = one>>11;
    b.sample({0},{42},0xff2a2a2a);
    d.dsdx = one>>10;
    b.sample({65536+16384+4096+1024+256},{123},0xff7b7b7b);
    // W just above 2^-14 puts a 2^-9 derivative just below LOD 5.
    d.dsdx = one>>9;
    d.w = (one>>14) + 1528;
    b.sample({65536+16384+4096+1024},{42},0xff2a2a2a);
    d.w = d.dsdx = d.dtdy = one;

    // Add each preceding rectangular mip area in texels, including padding.
    for (int wider=0; wider<2; ++wider) for (int aspect=0; aspect<4; ++aspect)
    for (int split=0; split<3; ++split) for (int size : {1,2}) {
        unsigned offset = 0x1ffff8;
        b.wr(0x300, replace_mode | (size == 1 ? 0x300 : 0xa00));
        b.wr(0x30c, offset/8);
        b.wr(0x304, (32 << 6) | (wider << 20) | (aspect << 21) |
                     (split ? (1<<19) | ((split-1)<<18) : 0));
        for (int level = 0; level < 9; ++level) {
            if (split && (level & 1) != split-1) continue;
            d.dsdx = one << level;
            b.sample({offset & 0x1fffff}, {0}, 0xff000000);
            int width = max(1, (256 >> (wider ? 0 : aspect)) >> level);
            int height = max(1, (256 >> (wider ? aspect : 0)) >> level);
            offset += max(4, width*height)*size;
        }
    }
    // Check byte and halfword permutations and a paused host write.
    b.wr(0x30c, 7);
    b.wr(0x304, (1<<25)|(1<<26));
    b.wr(0x300, replace_mode | 0xa00);
    d.upload_addr = (1<<17) | (2<<9) | 8;
    d.data = 0x11223344; d.upload = 1; d.mem_ready = 0;
    b.tick();
    expect(!d.upload_ready && d.mem_valid && d.mem_write &&
           d.mem_addr == 56 + 131072 + 2*(2*128 + 4) &&
           d.mem_wdata == 0x22114433, "texture upload");
    d.mem_ready = 1; d.eval(); expect(d.upload_ready, "upload handshake");
    b.tick();
    cout << "PASS " << b.samples << " texture samples and upload\n";
}
