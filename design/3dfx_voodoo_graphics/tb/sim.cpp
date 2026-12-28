#include "pci_host.h"

static void quake(Board &b, const string &name) {
    b.boot();
    b.clip(12,8);
    b.wr(0xb00,0x08241a00);
    for (unsigned y=0;y<4;++y) for (unsigned x=0;x<4;x+=2)
        b.wr(0x800000+y*512+2*x,y&1 ? 0xf80007e0 : 0x07e0f800);
    ifstream trace(name);
    unsigned reg, value, writes=0;
    while (trace>>hex>>reg>>value) {
        b.wr(reg,value);
        ++writes;
        if (writes%29) continue;
        unsigned draw=writes/29;
        b.fence();
        for (int y=0;y<8;++y) for (int x=0;x<12;++x) {
            bool pic=draw>1 && x>=3 && x<7 && y>=2 && y<6;
            unsigned color=pic ? ((x-3+y-2)&1 ? 0x7e0 : 0xf800) : 31;
            // Black at alpha .8 leaves floor(255 * 52 / 256) = 51.
            if (draw==3) color &= 6<<11 | 12<<5 | 6;
            check(get16(b.fb,2*(y*640+x))==color,"GLQuake pixel");
        }
    }
    check(writes==87 && b.fetches==16 && b.rd(0x14c)==208,"GLQuake coverage");
    cout<<"GLQuake fill, textured picture and fade passed, 87 writes, 208 samples\n";
}

static int replay(Board &b, const string &dir, unsigned last) {
    bool title=last==137;
    check(title || (last>=60 && last<=68),"demo swap out of range");
    ifstream trace(dir+"/sst1.trace", ios::binary);
    unsigned swap=0, writes=0, triangles=0, differences=0;
    uint32_t item[3];
    if (title) {
        // Isolate the palette and texture uploads after the startup sequence.
        // The driver reinitializes rendering and clears before the first title draw.
        b.boot();
        b.wr(0x21c,0x77d0c02f);
        while (swap<136) {
            check(bool(trace.read((char *)item,sizeof(item))),"missing title transition");
            if (item[0]==0x128) ++swap;
        }
    } else {
        b.reset(); b.cfg(16,bar); b.cfg(4,2); b.cfg(0x40,3); b.cfg(0xc0,0);
    }
    b.d.pixel_ce = 1;
    while (trace.read((char *)item,sizeof(item))) {
        unsigned a=item[0], reg=a&1023;
        check(a<0x1000000 && !(a&3) && item[2]==~0u,"unexpected MMIO write");
        b.wr(a,item[1]);
        ++writes;
        if (b.d.fault) { cerr<<"fault near "<<writes<<" address "<<hex<<a<<dec<<endl; return 1; }
        if (a>=lfb) continue;
        if (reg==128 || reg==256) ++triangles;
        if (reg!=0x128) continue;
        if (swap >= 60) {
            b.fence();
            unsigned base=((b.rd(0)>>10)&3)*((b.rd(0x218)>>11)&511)*4096;
            unsigned stride=((b.rd(0x214)>>4)&15)*64;
            check(stride==640,"unexpected width");
            ifstream ref(dir+"/reference_"+to_string(swap)+".rgb565",ios::binary);
            unsigned diff=0, edge=0, nonzero=0, expected=0;
            uint16_t pixel;
            for (unsigned i=0;i<640*480;++i) {
                check(bool(ref.read((char *)&pixel,2)),"truncated reference");
                unsigned actual=get16(b.fb,base+2*i);
                nonzero+=actual!=0;
                expected+=pixel!=0;
                if (pixel!=actual) {
                    ++diff;
                    if (i%640==639) ++edge;
                    else if (diff-edge<=4)
                        cerr<<"mismatch at ("<<i%640<<","<<i/640<<") RTL "<<hex<<actual
                            <<" reference "<<pixel<<dec<<endl;
                }
            }
            cout<<"swap "<<swap<<" writes "<<writes<<" triangles "<<triangles
                <<" cycles "<<b.cycles<<" tex reads "<<b.fetches<<" nonzero "<<nonzero
                <<" expected "<<expected<<" different "<<diff<<" right edge "<<edge<<endl;
            if (swap==136) check(!expected && !triangles && writes==50063,"unexpected title clear");
            else check(expected && triangles && b.fetches,"empty frame");
            if (swap==137) check(writes==138787 && triangles==105 && expected>300000,
                                "unexpected title workload");
            if (swap==60) check(triangles==2674 && writes==70004,"unexpected startup trace");
            differences+=diff;
            if (swap==last) return differences!=0;
        }
        ++swap;
        triangles=0;
    }
    throw runtime_error("incomplete trace");
}

int main(int argc, char **argv) {
    Board b;
    if (argc==2) { quake(b,argv[1]); return 0; }
    if (argc==3) return replay(b,argv[1],stoul(argv[2]));
    Board stress; stress.errors(); stress.stress(); stress.texture_modes();
    Board independent; independent.distinct_w();
    Board display; display.formats(); display.display();
    b.boot(); b.linear(); b.render(); b.video();
    cout << "PCI frame passed, " << b.fb_writes << " writes, " << b.retries
         << " retries, " << b.cycles << " clocks\n";
}
