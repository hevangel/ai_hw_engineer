#include "Vsst1_fbi.h"
#include <algorithm>
#include <array>
#include <cstdint>
#include <fstream>
#include <cstring>
#include <iostream>
#include <random>
#include <stdexcept>
#include <vector>

using namespace std;
struct Point { int x, y; };
struct Rect { int left, top, right, bottom; };
using Triangle = array<Point, 3>;

// Intersect each sample row with the two non-horizontal sides crossing it.
// Round each rational intersection to the first pixel center on or to its
// right. This produces [left,right) spans without incremental edge tests.
vector<Point> spans(Rect r, const Triangle *tri = nullptr) {
    vector<Point> result;
    for (int y = r.top; y < r.bottom; ++y) {
        int l = r.left, h = r.right;
        if (tri) {
            int ends[3], n = 0, sy = y * 16 + 8;
            for (int i = 0; i < 3; ++i) {
                Point a = (*tri)[i], b = (*tri)[(i + 1) % 3];
                if (a.y > b.y) swap(a,b);
                if (sy < a.y || sy >= b.y) continue;
                int64_t dy = b.y - a.y;
                int64_t num = (a.x - 8) * dy + int64_t(sy - a.y) * (b.x - a.x);
                int64_t den = dy * 16;
                ends[n++] = num / den + (num % den > 0);
            }
            if (n != 2) continue;
            l = max(l, min(ends[0], ends[1]));
            h = min(h, max(ends[0], ends[1]));
        }
        for (int x = l; x < h; ++x) result.push_back({x,y});
    }
    return result;
}

void check(bool ok, const char *msg) {
    if (!ok) throw runtime_error(msg);
}

struct Bench {
    Vsst1_fbi dut;
    mt19937 rng{0x3df1};
    unsigned draws = 0, pixels = 0, stalls = 0;

    void tick() {
        dut.clk = 1; dut.eval();
        dut.clk = 0; dut.eval();
    }
    void reset() {
        dut.wr_targets = 0;
        dut.wr_valid = 0;
        dut.rst_n = 0;
        tick();
        check(!dut.pixel_valid && !dut.busy && !dut.wr_ready, "reset");
        dut.rst_n = 1;
        dut.eval();
        check(dut.wr_ready && !dut.pixel_valid, "release reset");
    }
    void write(unsigned addr, uint32_t data, bool error = false) {
        dut.wr_valid = 1;
        dut.wr_addr = addr;
        dut.wr_data = data;
        dut.eval();
        check(dut.wr_ready && dut.wr_error == error, "register acceptance");
        tick();
        dut.wr_valid = 0; dut.eval();
        if (error) check(!dut.busy, "rejected command started");
    }
    void clip(Rect r) {
        write(0x118, (r.left << 16) | r.right);
        write(0x11c, (r.top << 16) | r.bottom);
    }
    void drain(const vector<Point> &want, unsigned rgb, bool stall = true) {
        size_t i = 0;
        ++draws;
        // Attempt to restore c1 immediately. Hold it until accepted.
        dut.wr_valid = 1; dut.wr_addr = 0x148; dut.wr_data = 0;
        bool held = false;
        for (int cycles = 0; ; ++cycles) {
            check(cycles < 2000000, "draw timeout");
            dut.pixel_ready = !stall || (rng() % 4 != 0);
            dut.eval();
            check(!dut.wr_error && dut.wr_ready == !dut.busy, "busy handshake");
            if (held) check(dut.pixel_valid, "dropped stalled pixel");
            if (!dut.busy) break;
            held = dut.pixel_valid && !dut.pixel_ready;
            if (dut.pixel_valid) {
                if (!dut.rgb_we || dut.aux_we || i == want.size() || dut.pixel_x != want[i].x ||
                    dut.pixel_y != want[i].y || dut.pixel_rgb565 != rgb) {
                    cerr << "draw " << draws << " pixel " << i << " got "
                         << dut.pixel_x << "," << dut.pixel_y << " rgb " << hex
                         << dut.pixel_rgb565 << dec << endl;
                    throw runtime_error("unexpected sample");
                }
                if (held) ++stalls;
                else { ++i; ++pixels; }
            }
            tick();
        }
        check(i == want.size() && !dut.pixel_valid, "short draw");
        tick();
        dut.wr_valid = 0; dut.eval();
        check(!dut.busy, "delayed c1 restore");
    }
    void triangle(Rect r, Triangle t) {
        clip(r);
        for (int i = 0; i < 3; ++i) {
            write(8 + 8*i, t[i].x);
            write(12 + 8*i, t[i].y);
        }
        write(0x148, 0xff369cda);
        write(0x080, rng());
        drain(spans(r, &t), 0x34fb);
    }
    uint32_t read(unsigned addr) {
        dut.wr_addr = addr; dut.eval();
        return dut.rd_data;
    }
    void put_float(unsigned addr, float v) {
        uint32_t bits;
        std::memcpy(&bits,&v,sizeof(bits));
        write(addr,bits);
    }
    void sample(unsigned cmd, unsigned mask, unsigned color, unsigned aux) {
        dut.pixel_ready = 0;
        write(cmd, 0);
        for (int t = 0; !dut.pixel_valid && t < 16; ++t) tick();
        for (int t = 0; t < 3; ++t) {
            check(dut.pixel_valid && dut.busy && !dut.wr_ready, "lost sample");
            check((dut.aux_we * 2u + dut.rgb_we) == mask, "plane write mask");
            if ((mask & 1) && dut.pixel_rgb565 != color) {
                cerr << "got " << hex << dut.pixel_rgb565 << " wanted " << color << dec << endl;
                throw runtime_error("color result");
            }
            if (mask & 2) check(dut.pixel_aux == aux, "auxiliary result");
            tick();
        }
        dut.pixel_ready = 1; tick();
        check(!dut.busy, "single sample retirement");
    }

    void fragments() {
        reset();
        clip({0,0,1,1});
        for (unsigned i = 0; i < 6; ++i)
            put_float(0x88 + 4*i, i == 2 || i == 5 ? 16.f : 0.f);
        write(0x104, 10); // color and alpha from c1
        write(0x148, 0x80ff0000);
        write(0x130, 0x5500aabb);
        write(0x110, 0x601);
        sample(0x124, 3, 0xf800, 0xaabb);
        write(0x110, 0x40401);
        sample(0x124, 2, 0, 0x55);
        put_float(0xac, 1024.f);
        for (int fn = 0; fn < 8; ++fn) {
            write(0x110, 0x611 | fn << 5);
            for (int delta = -1; delta <= 1; ++delta) {
                dut.dst_aux = 1024 + delta;
                bool pass = fn & (delta < 0 ? 4 : delta == 0 ? 2 : 1);
                sample(0x100, pass ? 3 : 0, 0xf800, 1024);
            }
        }
        check(read(0x154) == 12 && read(0x14c) == 24, "depth counters");
        write(0x110, 0x601);
        for (int fn = 0; fn < 8; ++fn) {
            for (int delta = -1; delta <= 1; ++delta) {
                write(0x10c, unsigned(128 + delta) << 24 | fn << 1 | 1);
                bool pass = fn & (delta < 0 ? 4 : delta == 0 ? 2 : 1);
                sample(0x80, pass ? 3 : 0, 0xf800, 1024);
            }
        }
        check(read(0x158) == 12, "alpha counters");
        write(0x10c, 0x5110);
        dut.dst_rgb = 0x001f;
        sample(0x80, 3, 0x800f, 1024);
        // Separate truncations discard (4*2)/256 and leave (8*255)/256 = 7.
        dut.dst_rgb = 1;
        write(0x148, 0x01000004);
        sample(0x80, 3, 0, 1024);
        write(0x148, 0x80ff0000);
        dut.dst_rgb = 0x001f;
        write(0x10c, 0);
        write(0x110, 0x603);
        write(0x134, 0xff0000);
        sample(0x80, 0, 0, 0);
        check(read(0x150) == 1, "chroma counter");
        write(0x120, 1);
        check(!read(0x14c) && !read(0x150) && !read(0x154) && !read(0x158)
              && !read(0x15c), "stats reset");

        write(0x110, 0x1605);
        write(0x140, 1);
        sample(0x80, 0, 0, 0);
        write(0x140, 128);
        sample(0x80, 3, 0xf800, 1024);
        write(0x110, 0x609);
        put_float(0xbc, .5f);
        sample(0x80, 3, 0xf800, 0x1000);
        write(0x110, 0x601);
        write(0x108, 1);
        write(0x168, 0xff00); // W = 0.5 gives fog table entry 4
        write(0x12c, 0x0000ff);
        sample(0x80, 3, 0x001f, 1024);
        write(0x108, 0);
        write(0x104, 0x08000005);
        dut.texel = 0xff00ff00;
        sample(0x80, 3, 0x07e0, 1024);

        // Test signed gradients, subpixel offset and clipping away from A.
        clip({3,2,4,3});
        write(0x104, 1u << 26);
        put_float(0xa0, 160.f);
        put_float(0xc0, -16.f);
        put_float(0xe4, 32.f);
        put_float(0xcc, 8.f);
        put_float(0xec, -4.f);
        sample(0x100, 3, (104 << 8) | (80 << 3), 1042);
        // Exact dither matrices across all phases, including near-white.
        int d4[] = {0,8,2,10,12,4,14,6,3,11,1,9,15,7,13,5};
        int d2[] = {8,10,11,9};
        for (int kind : {0,1}) {
            write(0x110, 0x301 | kind << 11);
            for (int i = 0; i < 16; ++i) {
                int x = i%4, y = i/4;
                clip({x,y,x+1,y+1});
                int d = kind ? d2[x%2 + 2*(y%2)] : d4[i];
                for (unsigned v = 0; v < 256; ++v) {
                    write(0x148, 0x10101*v);
                    unsigned rb = (2*v - v/16 + v/128 + d)/16;
                    unsigned g = (4*v - v/16 + v/64 + d)/16;
                    sample(0x124, 1, (rb<<11)|(g<<5)|rb, 0);
                }
            }
        }
        cout << "Fragment tests passed, including all 8192 dither cases\n";
    }
    void glide(const char *path) {
        ifstream trace(path);
        unsigned addr, word, count = 0;
        reset();
        write(0x110, 0x201);
        while (trace >> hex >> addr >> word) {
            write(addr, word);
            if (addr == 0x124) {
                // drain drives the next write while the clear is in flight.
                check((trace >> addr >> word) && addr == 0x148 && word == 0,
                      "expected Glide c1 restore");
                ++count;
                drain(spans({2,3,16,9}), 0xf800);
            }
            ++count;
        }
        check(trace.eof() && count == 6 && draws == 1, "incomplete Glide clear");
        cout << "Glide clear passed (" << pixels << " pixels)\n";
    }
};

int main(int argc, char **argv) {
    Bench b;
    if (argc == 2) { b.glide(argv[1]); return 0; }
    b.fragments();
    b.reset();
    b.write(0x149, 0, true);
    b.write(0x110, 0x8201);
    b.write(0x124, 1, true); // reserved destination
    b.write(0x110, 0x201);
    b.write(0x104, 3); b.write(0x080, 0, true); // reserved source
    b.write(0x104, 2);
    b.write(0x110, 0x40210);
    b.write(0x080, 0, true); // incompatible alpha and depth
    b.clip({1,1,3,4});
    b.write(0x110, 1);
    b.write(0x124, 1);
    b.drain({}, 0);
    b.write(0x110, 0x201);
    for (Rect r : {Rect{0,0,640,480}, {5,6,5,8}, {2,9,7,1}, {1022,1022,1023,1023}}) {
        b.clip(r);
        b.write(0x148, 0xff00ff00);
        b.write(0x124, 1);
        b.drain(spans(r), 0x07e0, r.right != 640);
    }
    Rect r{0,0,16,12};
    // The two halves must own the 8 diagonal samples exactly once.
    auto before = b.pixels;
    b.triangle(r, {{{0,0},{128,0},{128,128}}});
    b.triangle(r, {{{0,0},{0,128},{128,128}}});
    check(b.pixels - before == 64, "shared diagonal");
    b.triangle(r, {{{8,8},{136,8},{8,136}}});
    b.triangle(r, {{{0,0},{24,24},{48,48}}});
    b.triangle(r, {{{8,8},{8,8},{8,8}}});
    b.triangle(r, {{{-32768,-32768},{32767,-32768},{32767,32767}}});
    b.triangle({1017,1017,1023,1023}, {{{32767,32767},{-32768,32767},{32767,-32768}}});
    b.triangle({0,0,1023,3}, {{{-32768,-32768},{32767,-32768},{32767,32767}}});
    b.triangle({0,0,3,1023}, {{{-32768,-32768},{32767,32767},{-32768,32767}}});
    for (int i = 0; i < 500; ++i) {
        Triangle t;
        for (auto &p : t) {
            auto coord = [&]() { return i % 5 ? int(b.rng() % 400) - 80 : int(b.rng() % 65536) - 32768; };
            p = {coord(),coord()};
        }
        Rect clip{int(b.rng()%5),int(b.rng()%5),16,12};
        b.triangle(clip,t);
        swap(t[0], t[2]);
        b.triangle(clip,t);
    }
    b.write(0x080, 0);
    check(b.dut.busy && !b.dut.pixel_valid, "missing triangle setup");
    b.reset();
    b.write(0x110, 0x201);
    b.clip(r);
    b.dut.pixel_ready = 0;
    b.write(0x124, 1);
    check(b.dut.pixel_valid, "missing stalled fill");
    b.reset();
    b.write(0x124, 1);
    check(!b.dut.busy && b.stalls > 0, "reset state or no stalls");
    cout << "PASS " << b.draws << " draws, " << b.pixels << " pixels, "
         << b.stalls << " stalled cycles\n";
}
