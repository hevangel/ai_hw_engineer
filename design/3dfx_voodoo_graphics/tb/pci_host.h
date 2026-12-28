#pragma once
// PCI initiator and two independent 2 MiB byte arrays with wait states.
#include "Vsst1_pci.h"
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <vector>
using namespace std;

static void check(bool ok, const char *message) {
    if (!ok) throw runtime_error(message);
}
static constexpr uint32_t bar = 0xe0000000, lfb = 0x400000;
static constexpr int mask = (2<<20)-1;
static unsigned get16(const vector<uint8_t> &ram, unsigned a) {
    return ram[a & mask] | unsigned(ram[(a+1) & mask])<<8;
}
static void put(vector<uint8_t> &ram, unsigned a, uint32_t data, int enable) {
    for (int i=0; i<4; ++i)
        if (enable & (1<<i)) ram[(a+i) & mask] = data >> (8*i);
}

struct Board {
    Vsst1_pci d;
    vector<uint8_t> fb = vector<uint8_t>(mask+1, 0);
    vector<uint8_t> tex = vector<uint8_t>(mask+1, 0);
    unsigned cycles = 0, retries = 0, fb_writes = 0, uploads = 0, fetches = 0;
    bool blocked = false, stalled_fb = false, stalled_tex = false;
    uint32_t fb_address = 0, tex_address = 0, fb_data = 0, tex_data = 0;
    unsigned fb_mask = 0, tex_mask = 0;
    void settle() {
        d.fb_ready = !blocked && (cycles % 5 != 2);
        d.tex_ready = !blocked && (cycles % 3 != 0);
        d.eval();
        unsigned a = d.fb_addr*4;
        d.fb_rdata = get16(fb,a) | (uint32_t(get16(fb,a+2)) << 16);
        d.tex_rdata = get16(tex,d.tex_addr);
        d.scan_pixel = get16(fb,2*d.scan_word);
        d.eval();
    }
    void tick() {
        settle();
        if (d.rst_n && stalled_fb)
            check(d.fb_valid && d.fb_addr == fb_address && d.fb_we == fb_mask &&
                  (!fb_mask || d.fb_wdata == fb_data), "frame request changed while stalled");
        if (d.rst_n && stalled_tex)
            check(d.tex_valid && d.tex_addr == tex_address && d.tex_write == tex_mask &&
                  (!tex_mask || d.tex_wdata == tex_data), "texture request changed while stalled");
        stalled_fb = d.fb_valid && !d.fb_ready;
        stalled_tex = d.tex_valid && !d.tex_ready;
        fb_mask = d.fb_we; fb_address = d.fb_addr; fb_data = d.fb_wdata;
        tex_mask = d.tex_write; tex_address = d.tex_addr; tex_data = d.tex_wdata;
        if (d.fb_valid && d.fb_ready && d.fb_we) {
            ++fb_writes; put(fb,d.fb_addr*4,d.fb_wdata,d.fb_we);
        }
        if (d.tex_valid && d.tex_ready) {
            if (d.tex_write) {
                ++uploads; put(tex,d.tex_addr,d.tex_wdata,15);
            } else ++fetches;
        }
        unsigned par = __builtin_parity(d.ad_in ^ d.cbe_n);
        d.clk = 1; d.eval();
        d.parity_in = par;
        d.clk = 0; d.eval();
        ++cycles;
    }
    void reset() {
        d.rst_n = 0; d.frame_n = d.irdy_n = 1; d.idsel = 0;
        d.pixel_ce = 0;
        tick(); tick();
        check(!d.busy && !d.fb_valid && !d.tex_valid && d.vga_passthrough, "reset state");
        d.rst_n = 1; tick();
    }
    uint32_t transact(unsigned cmd, uint32_t addr, uint32_t data=0, unsigned be=15,
                      bool burst=false) {
        for (unsigned tries=0; tries<500000; ++tries) {
            d.frame_n = 0; d.irdy_n = 1;
            d.ad_in = addr; d.cbe_n = cmd; d.idsel = cmd == 10 || cmd == 11;
            tick();
            d.frame_n = !burst; d.irdy_n = 0; d.idsel = 0;
            d.ad_in = data; d.cbe_n = 15 ^ be;
            bool retry = false;
            for (int delay=0; delay<64; ++delay) {
                settle();
                check(!d.devsel_n && d.target_oe, "missing DEVSEL");
                if (!d.trdy_n) {
                    check(d.ad_oe == !(cmd & 1), "wrong AD drive");
                    check(d.stop_n == !burst, "wrong disconnect");
                    uint32_t result = d.ad_out;
                    tick();
                    if (!(cmd & 1)) {
                        check(d.parity_oe && d.parity_out == __builtin_parity(result ^ (be^15)),
                              "read parity");
                    }
                    d.frame_n = d.irdy_n = 1; tick();
                    return result;
                }
                if (!d.stop_n) {
                    ++retries; retry = true;
                    d.frame_n = 1; tick(); d.irdy_n = 1; tick();
                    break;
                }
                tick();
            }
            check(retry, "PCI timeout");
        }
        throw runtime_error("retry limit");
    }
    void ignore(uint32_t addr) {
        d.frame_n = 0; d.cbe_n = 6; d.ad_in = addr; tick();
        d.frame_n = 1; d.irdy_n = 0; tick();
        check(!d.target_oe && !d.ad_oe, "claimed unmapped address");
        d.irdy_n = 1; tick();
    }
    void wr(unsigned reg, uint32_t v, unsigned be=15) { transact(7,bar+reg,v,be); }
    unsigned rd(unsigned reg) { return transact(6,bar+reg); }
    void cfg(unsigned reg, uint32_t v) { transact(11,reg,v); }
    void fp(unsigned reg, float v) {
        uint32_t bits; memcpy(&bits,&v,4); wr(reg,bits);
    }
    void fence() {
        for (int i=0; i<5000000 && d.busy; ++i) tick();
        check(!d.busy && !d.fault, "busy timeout or invalid write");
    }
    void clip(int w, int h) { wr(0x118,w); wr(0x11c,h); }
    void boot() {
        reset();
        check(transact(10,0) == 0x0001121a && transact(10,8) == 2, "PCI identity");
        cfg(16,~0u); check(transact(10,16) == 0xff000008, "BAR size");
        cfg(16,bar); ignore(bar); cfg(4,2); ignore(bar+0x1000000);
        check((rd(0) & 0x3f) == 63, "initial FIFO");
        wr(0x210,1); check(rd(0x210) == 0x410, "init protection");
        cfg(0x40,7); cfg(0xc0,0);
        wr(0x210,1); wr(0x22c,0x701); wr(0x22c,0xd00);
        check(rd(0x218) == 0x55 && !d.vga_passthrough, "DAC identification");
        cfg(0x40,3);
        wr(0x214,0xa8); wr(0x218,150<<11); wr(0x21c,479u<<22);
        check(rd(0x218) == (150<<11), "page stride");
        transact(7,bar+0x110,0x201,15,true);
    }
    void errors() {
        boot();
        check(transact(10,4)==2,"spurious parity status");
        auto inject = [&](bool address, bool enabled) {
            d.irdy_n=1; d.frame_n=0; d.cbe_n=7; d.ad_in=bar+0x148;
            tick();
            if (address) d.parity_in^=1;
            d.irdy_n=0; d.frame_n=1; d.cbe_n=0; d.ad_in=0x89abcdef;
            settle();
            check(!d.trdy_n,"parity test transaction stalled");
            tick();
            check(!d.serr_n==(enabled && address) && !d.perr_oe,"address parity");
            if (!address) d.parity_in^=1;
            d.irdy_n=1; tick();
            bool report=enabled && !address;
            check(d.serr_n && !d.perr_n==report && d.perr_oe==report,"data parity");
            tick();
            check(d.perr_n && d.perr_oe==report,"PERR release");
            tick();
            check(!d.perr_oe,"PERR tri-state");
        };
        inject(false,false);
        check(transact(10,4)==0x80000002,"disabled parity detection");
        cfg(4,0x80000142);
        inject(false,true);
        check(transact(10,4)==0x80000142,"data parity status");
        inject(true,true);
        transact(11,4,0xc0000000,4);
        check(transact(10,4)==0xc0000142,"masked status clear");
        transact(11,4,0xc0000000,8);
        check(transact(10,4)==0x142,"write-one status clear");
        blocked=true;
        wr(lfb,0x11223344);
        for (int i=0;i<9;++i) wr(0x128,0);
        check((rd(0)>>28)==7,"saturated swap count");
        blocked=false;
        fence();
        check((rd(0)&0x70000c00)==0x400,"pending swaps did not retire");
        cout<<"PCI parity and posted swap count passed\n";
    }
    void stress() {
        boot();
        // Leave no idle clock between the data and next address phases.
        for (unsigned n=0;n<2;++n) {
            d.irdy_n=1; d.frame_n=0; d.cbe_n=7; d.ad_in=bar+lfb+4*n; tick();
            d.irdy_n=0; d.frame_n=1; d.cbe_n=0; d.ad_in=0x12345678+n;
            settle();
            check(!d.trdy_n && !d.devsel_n,"back-to-back writes");
            tick();
        }
        d.irdy_n=1; tick();
        check(rd(lfb)==0x12345678 && rd(lfb+4)==0x12345679,"back-to-back order");
        wr(0x114,0x100); clip(2,1); wr(lfb,0xdeadbeef,3);
        check(rd(lfb)==0x1234beef && rd(0x14c)==1,"masked pipeline lane");
        // Glide's 800x600 probe uses 13 tiles and 247 pages per buffer.
        wr(0x214,0xd8); wr(0x218,247<<11); wr(0x114,0x8f);
        unsigned probe=lfb+100*2048+128*2;
        unsigned before=fb_writes;
        wr(probe,0xdead,3);
        check(rd(probe)==~0u && fb_writes==before,"unpopulated EDO");
        wr(0x214,0xa8); wr(0x218,150<<11); wr(0x114,0);
        fence();
        blocked=true;
        for (unsigned i=0;i<64;++i) wr(lfb+4*i,0x11110000+i);
        check((rd(0)&0x23f)==0x200,"full FIFO status");
        // A 65th write is retried without corrupting the head.
        d.irdy_n=1; d.frame_n=0; d.cbe_n=7; d.ad_in=bar+lfb; tick();
        d.irdy_n=0; d.frame_n=1; d.cbe_n=0; d.ad_in=0xf00d;
        for (int i=0;i<10;++i) {
            settle();
            check(d.trdy_n && !d.devsel_n,"full FIFO accepted data");
            if (!d.stop_n) break;
            tick();
        }
        check(!d.stop_n,"expected retry");
        tick(); d.irdy_n=1; tick();
        blocked=false;
        fence();
        for (unsigned i=0;i<64;++i) check(rd(lfb+4*i)==0x11110000+i,"FIFO order");
        blocked=true;
        wr(0x800000,0xabcdef);
        tick();
        check(d.tex_valid && d.tex_write,"no stalled upload");
        reset();
        blocked=false;
        tick();
        check(uploads==0 && !d.busy,"reset leaked an upload");
        cout<<"FIFO, reset, back-to-back PCI, masked LFB and memory-size probe passed\n";
    }
    void texture_modes() {
        boot();
        clip(4,4);
        wr(0x104,0x08000005); wr(0x110,0x301); wr(0xb20,1<<18);
        wr(8,0); wr(12,0); wr(16,16*36); wr(20,0); wr(24,0); wr(28,16*36);
        wr(0x80,0); fence();
        unsigned sum=0;
        for (unsigned y=0;y<4;++y) for (unsigned x=0;x<4;++x)
            sum+=get16(fb,2*(y*640+x));
        // Blue 17 drives the sum of the sixteen quantized 5-bit codes.
        check(sum==33 && !fetches,"TMU configuration readback");
        wr(0xb20,0); wr(0x110,0x201); clip(1,1);
        constexpr unsigned mode=0x08200000|(1<<18)|(1<<13)|(5<<14)|0xa06;
        constexpr unsigned split=(1<<19)|(32<<6);
        wr(0xb00,mode);
        wr(0xb04,split); wr(0xb0c,0);
        wr(0x800000,0xf800f800); wr(0x800200,0x001f001f);
        wr(0xb04,split|(1<<18)); wr(0xb0c,0x10000);
        wr(0x820000,0x07e007e0);
        fp(0xb4,1); fp(0xb8,1); fp(0xd4,1); fp(0xf8,1);
        for (unsigned quarter=0;quarter<4;++quarter) {
            unsigned lod=split|(quarter<<12), f=quarter*64;
            wr(0x10c,0); wr(0xb04,lod); wr(0xb0c,0);
            wr(0xb00,mode|(1<<17)); wr(0x100,0);
            wr(0x10c,0x4410); wr(0xb04,lod|(1<<18)); wr(0xb0c,0x10000);
            wr(0xb00,mode); wr(0x100,0);
            fence();
            unsigned rb=(127*(255-f)/256)>>3;
            unsigned g=(255*f/256)>>2;
            check(get16(fb,0)==(rb<<11|g<<5|rb),"trilinear two-pass result");
        }
        check(fetches==32,"trilinear tap count");
        cout<<"TMU configuration and two-pass trilinear filtering passed\n";
    }
    void distinct_w() {
        boot();
        clip(2,1);
        wr(0x104,0x08000005); wr(0x110,0x609);
        wr(0xb00,0x08241a01); wr(0xb04,0); wr(0xb0c,0);
        wr(0x800000,0x07e0f800); wr(0x800004,0xffff001f);
        fp(0x88,0); fp(0x8c,0); fp(0x90,4); fp(0x94,0); fp(0x98,0); fp(0x9c,4);
        fp(0x8b4,1); fp(0x4b4,0); // FBI-only S must leave TMU S intact.
        fp(0x4bc,0.5); fp(0x4dc,0.25);
        fp(0x8bc,1); fp(0x8dc,-0.5);
        wr(0x100,0);
        check(rd(lfb)==0x001f07e0,"perspective used FBI W");
        wr(0x114,0x80);
        check(rd(lfb)==0x08001000,"depth used TMU W");
        cout<<"Independent FBI and TMU W planes passed\n";
    }
    void formats() {
        boot();
        for (unsigned order=0;order<4;++order) {
            bool reverse=order&1, last=order&2;
            // Encode red with alpha and a distinct depth tag. Start each
            // transfer with known color and auxiliary sentinel words.
            unsigned red565=reverse ? 31 : 0xf800;
            unsigned red555=reverse ? 31 : 0x7c00;
            unsigned red1555=last ? (red555<<1)|1 : red555|0x8000;
            unsigned red888=reverse ? 255 : 0xff0000;
            unsigned red8888=last ? (red888<<8)|0x59 : red888|0x59000000;
            struct Format { unsigned mode, word, color, aux; };
            for (auto f : vector<Format>{
                    {0,red565,0xf800,0x6789}, {1,red1555,0xf800,0x6789},
                    {2,red1555,0xf800,255}, {4,red8888,0xf800,0x6789},
                    {5,red8888,0xf800,0x59}, {12,0xbadc0000|red565,0xf800,0xbadc},
                    {13,0xbadc0000|red1555,0xf800,0xbadc},
                    {14,0xbadc0000|red1555,0xf800,0xbadc},
                    {15,0x0123badc,0x07e0,0xbadc}}) {
                wr(0x110,0); wr(0x114,12); wr(lfb,0x678907e0);
                if (f.mode==2 || f.mode==5) wr(0x110,1<<18);
                wr(0x114,f.mode|(order<<9)); wr(lfb,f.word);
                check((rd(lfb)&65535)==f.color,"LFB channel order");
                wr(0x114,0x80);
                unsigned depth=rd(lfb);
                check((depth&65535)==f.aux,"LFB auxiliary lane");
                if (f.mode==15) check(depth==f.word,"LFB depth pair");
            }
        }
        cout<<"36 framebuffer format and lane combinations passed\n";
    }

    void display() {
        boot();
        wr(0x218,(150<<11)|16);
        wr(0x114,16);
        for (unsigned i=1;i<=3;++i) {
            wr(lfb,0x12340000+i);
            wr(0x128,0);
            fence();
            check(((rd(0)>>10)&3)==i%3 && rd(lfb)==0x12340000+i,"triple swap");
        }
        check(get16(fb,614400)==1 && get16(fb,1228800)==2,"color page overlap");
        // Scan one line covering all 32 red, 64 green and 32 blue codes.
        wr(0x114,0);
        auto pixel=[](unsigned x) { return ((x/2)<<11)|(x<<5)|(31-x%32); };
        for (unsigned x=0;x<64;x+=2) wr(lfb+2*x,pixel(x)|(pixel(x+1)<<16));
        auto ramp=[](unsigned i) { return (i*7<<16)|((252-i*6)<<8)|(i*i%251); };
        for (unsigned i=0;i<=32;++i) wr(0x228,(i<<24)|ramp(i));
        wr(0x208,1<<16); wr(0x20c,(1<<16)|63);
        wr(0x220,(67<<16)|1); wr(0x224,(2<<16)|1);
        fence();
        d.pixel_ce=1;
        unsigned active=0;
        for (int n=0;n<70*3;++n) {
            settle();
            if (d.de) {
                auto channel=[&](unsigned value,unsigned shift) {
                    auto point=[&](unsigned i) { return (ramp(i)>>shift)&255; };
                    unsigned lo=point(value/8), hi=point(value/8+1);
                    return ((lo*(8-value%8)+hi*(value%8))/8)<<shift;
                };
                unsigned r=active/2, g=active, blue=31-active%32;
                unsigned rgb=channel(8*r+r/4,16)|channel(4*g+g/16,8)|channel(8*blue+blue/4,0);
                check(d.rgb==rgb,"interpolated gamma");
                ++active;
            } else check(!d.rgb,"blanking RGB");
            tick();
        }
        check(active==64,"scanline width");
        cout<<"Triple buffering and all RGB565 channel codes through the gamma table passed\n";
    }
    void linear() {
        wr(0x114,0); wr(lfb,0xf80007e0);
        check(rd(lfb) == 0xf80007e0, "RGB565 pair");
        wr(lfb,0x001f,3); check(rd(lfb) == 0xf800001f, "LFB byte masks");
        wr(0x114,0x8000); check(rd(lfb) == 0x001ff800, "LFB read swap");
        wr(0x114,0x1000); wr(lfb,0x12345678); check(rd(lfb) == 0x78563412, "byte swap");
        wr(0x114,5); wr(lfb+4,0x55ffffff); check(rd(lfb) == 0xffff3412, "ARGB");
        wr(0x114,12); wr(lfb,0x123407e0); check(rd(lfb) == 0xffff07e0, "ZRGB color");
        wr(0x114,0x80); check((rd(lfb)&65535) == 0x1234, "ZRGB depth");
        wr(0x114,0x8f); wr(lfb+2048,0x56789abc);
        check(rd(lfb+2048) == 0x56789abc && get16(fb,2*614400+1280) == 0x9abc,
              "auxiliary aperture stride");
        wr(0x114,0x100); clip(1,1); wr(0x110,0x231); wr(0x130,0xffff);
        wr(lfb,0x001f001f); check(rd(lfb)==0xffff07e0, "LFB depth rejection");
        wr(0x130,0x0101); wr(lfb,0x001f001f);
        check(rd(lfb)==0xffff001f, "LFB depth and clip");
        wr(0x114,0);
    }
    void render() {
        check(rd(0x154)==1 && rd(0x14c)==4, "LFB counters");
        wr(0x120,1);
        clip(8,8);
        wr(0x110,0x4601); wr(0x130,0xffff); wr(0x148,0xff0000ff);
        wr(0x124,1);
        // RGB565 texture, point sampling, replace RGB and A with local texel.
        wr(0xb00,0x08241a00); wr(0xb04,0); wr(0xb0c,0);
        for (int y=0; y<8; ++y) for (int x=0; x<8; x+=2)
            wr(0x800000+y*512+x*2, y&1 ? 0xf80007e0 : 0x07e0f800);
        wr(0x110,0x4631); wr(0x104,0x08000005);
        fp(0x88,0); fp(0x8c,0); fp(0x90,8); fp(0x94,0); fp(0x98,0); fp(0x9c,8);
        fp(0xac,10); fp(0xb4,0); fp(0xb8,0); fp(0xd4,1); fp(0xf8,1);
        wr(0x100,0);
        // The far triangle must fail at all 28 previously shaded samples.
        wr(0x104,2); wr(0x148,0xffffffff); fp(0xac,100); wr(0x100,0);
        check(rd(0x154)==28 && rd(0x14c)==56, "depth and input counters");
        check(uploads==32 && fetches==28, "TMU memory transactions");
        wr(0x128,0);
        for (int y=0; y<8; ++y) for (int x=0; x<8; x+=2) {
            auto pixel = [y](int col) {
                return col+y<7 ? ((col+y)&1 ? 0x07e0u : 0xf800u) : 31u;
            };
            check(rd(lfb+y*2048+2*x) == (pixel(x) | pixel(x+1)<<16), "composed frame");
        }
        check((rd(0)&0xc00)==0x400, "front buffer");
        check(retries>0, "read never retried");
    }
    void video() {
        wr(0x208,1<<16); wr(0x20c,(8<<16)|7);
        wr(0x220,(11<<16)|1); wr(0x224,(10<<16)|1);
        fence();
        d.pixel_ce = 1;
        unsigned active=0, horizontal=0, vertical=0;
        for (int n=0; n<14*11; ++n) {
            settle();
            if (d.de) {
                unsigned x = active%8, y = active/8;
                check(d.scan_word == 307200 + y*640+x, "front scan address");
                check(d.rgb == (x+y<7 ? ((x+y)&1 ? 0xff00 : 0xff0000) : 255), "video RGB");
                ++active;
            }
            horizontal += d.hsync;
            vertical += d.vsync;
            tick();
        }
        check(active==64 && horizontal==22 && vertical==14, "video timing");
        wr(0x128,1);
        check(rd(0)&(1<<28), "missing deferred swap");
        fence();
        check(!(rd(0)&0xc00), "synchronized swap");
        wr(0x210,0); fence(); check(d.vga_passthrough, "pass-through");
    }
};
