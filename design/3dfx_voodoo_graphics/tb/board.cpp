// Independent asynchronous memory models observe row and column strobes.
// No internal addresses or data paths are inspected.
#include "Vsst1_board.h"
#include <cstdint>
#include <iostream>
#include <stdexcept>
#include <vector>
using namespace std;

static void check(bool value, const char *message) {
    if (!value) throw runtime_error(message);
}

struct Bank {
    vector<uint64_t> words = vector<uint64_t>(1 << 18);
    unsigned row=0, column=0, ras_age=0, cas_age=0, idle=2;
    unsigned reads=0, writes=0, refreshes=0;
    uint8_t enables=0;
    uint64_t saved=0;
    uint64_t pins(unsigned ma, bool ras, unsigned cas, bool we, bool oe,
                  bool drive, uint64_t data) {
        check(!drive || (oe && !we), "DQ contention");
        if (ras) {
            check(cas==255 && !drive && oe && we, "non-idle precharge");
            if (ras_age) {
                check(ras_age>=4, "short RAS");
                if (!cas_age) {
                    check(row==(refreshes%512), "refresh order");
                    ++refreshes;
                } else check(cas_age>=2, "short CAS");
            }
            ras_age=cas_age=0;
            ++idle;
            return 0;
        }
        if (!ras_age) {
            check(idle>=2, "missing precharge");
            row=ma; idle=0;
        }
        ++ras_age;
        if (cas==255) return 0;
        check(ras_age>=3, "early column");
        if (!cas_age) {
            column=ma; enables=cas; saved=data;
            if (we) ++reads;
            else ++writes;
        }
        ++cas_age;
        check(column==ma && enables==cas, "unstable column");
        auto &word=words[row*512+column];
        if (we) {
            check(!oe && !drive && !cas, "bad read strobes");
            return cas_age>=2 ? word : 0;
        }
        check(drive && oe && data==saved, "bad write strobes");
        for (unsigned i=0;i<8;++i) if (!(cas & (1<<i))) {
            uint64_t field=uint64_t(255)<<(i*8);
            word=(word&~field)|(data&field);
        }
        return 0;
    }
};

struct Test {
    Vsst1_board d;
    Bank frame, tex;
    unsigned cycles=0;
    uint32_t tick() {
        d.eval();
        d.fb_dq_in=frame.pins(d.fb_ma,d.fb_ras_n,d.fb_cas_n,d.fb_we_n,d.fb_oe_n,d.fb_dq_oe,d.fb_dq_out);
        d.tex_dq_in=tex.pins(d.tex_ma,d.tex_ras_n,d.tex_cas_n,d.tex_we_n,d.tex_oe_n,d.tex_dq_oe,d.tex_dq_out);
        d.eval();
        uint32_t bus=d.ad_out;
        unsigned par=__builtin_parity(d.ad_in ^ d.cbe_n);
        d.clk=1; d.eval();
        d.parity_in=par;
        d.clk=0; d.eval();
        ++cycles;
        check(!d.fault && !d.underrun, "diagnostic fault or missed display fetch");
        return bus;
    }
    void fence() {
        for (int i=0;i<100000 && d.busy;++i) tick();
        check(!d.busy, "stuck command");
    }
    void write(unsigned reg, unsigned val, bool cfg=false, unsigned be=15) {
        d.ad_in=cfg ? reg : 0xe0000000+reg;
        d.cbe_n=cfg ? 11 : 7;
        d.idsel=cfg; d.frame_n=0; d.irdy_n=1; tick();
        d.frame_n=1; d.irdy_n=0; d.idsel=0;
        d.cbe_n=be^15; d.ad_in=val; d.eval();
        check(!d.devsel_n && !d.trdy_n, "unexpected PCI wait");
        tick(); d.irdy_n=1; tick();
    }
    uint32_t read(unsigned reg) {
        fence();
        d.ad_in=0xe0000000+reg; d.cbe_n=6;
        d.frame_n=0; d.irdy_n=1; tick();
        d.frame_n=1; d.irdy_n=0; d.cbe_n=0;
        for (unsigned wait=0;wait<32;++wait) {
            d.eval();
            check(!d.devsel_n && d.stop_n, "unexpected PCI read termination");
            if (!d.trdy_n) {
                check(d.ad_oe, "PCI read bus not driven");
                unsigned result=tick();
                check(d.parity_oe && d.parity_out==__builtin_parity(result), "PCI read parity");
                d.irdy_n=1; tick();
                return result;
            }
            tick();
        }
        throw runtime_error("EDO read timeout");
    }
    void run() {
        d.rst_n=0; d.frame_n=d.irdy_n=1; d.pixel_ce=0;
        tick(); tick(); d.rst_n=1; tick();
        write(16,0xe0000000,true); write(4,2,true); write(0x40,3,true);
        write(0xc0,0,true); write(0x210,1);
        write(0x214,0xa8); write(0x218,(1<<22)|(150<<11));
        write(0x400000,0x12345678); write(0x400004,0xabcdef01);
        write(0x400004,0x11223344,false,6);
        fence();
        check(frame.words[0]==0xab22330112345678ULL, "byte lanes");
        check(read(0x400000)==0x12345678 && read(0x400004)==0xab223301, "EDO to PCI lanes");
        write(0xb00,0x300); write(0x80000c,0xdeadbeef); fence();
        check(tex.words[0]==0xbeef000000000000ULL && tex.words[1]==0xdead, "split upload");
        write(0xb00,0x08241a00); write(0x800000,0x07e0f800);
        write(0x118,2); write(0x11c,2); write(0x110,0x201);
        write(0x104,0x08000005);
        write(8,0); write(12,0); write(16,32); write(20,0); write(24,0); write(28,32);
        write(0x80,0); fence();
        check((frame.words[0]&65535)==0xf800 && tex.reads==1, "texture path");

        check(read(0x400000)==0x1234f800, "textured EDO pixel readback");
        // Front = red, green, blue, white. Start a competing back buffer
        // fill at the first visible line. Scan two complete VGA frames.
        for (int i=0;i<640*480/4;++i) frame.words[i]=0xffff001f07e0f800ULL;
        write(0x118,640); write(0x11c,480); write(0x110,0x4201); write(0x148,0xffff0000);
        fence();
        unsigned active=0;
        const unsigned rgb[4]={0xff0000,0xff00,0xff,0xffffff};
        for (unsigned i=0;i<2*800*525*2;++i) {
            if (i==32*800*2) write(0x124,1);
            d.pixel_ce=(i&1); d.eval();
            if (d.pixel_ce && d.de) {
                check(d.rgb==rgb[active%4],"display color");
                ++active;
            }
            tick();
        }
        check(active==2*640*480, "VGA pixel count");
        check(frame.refreshes>3000 && tex.refreshes>3000, "refresh starvation");
        check(frame.writes>10000 && frame.words[76800]==0xf800f800f800f800ULL, "renderer starvation");
        cout<<"EDO passed, "<<active<<" displayed pixels, "<<frame.writes<<" writes, "
            <<frame.refreshes<<"/"<<tex.refreshes<<" refresh cycles\n";
    }
};

int main() { Test t; t.run(); }
