// DOSBox Pure optional hooks. All guest MMIO reads come from the PCI target.
// The software rasterizer still sees every write and supplies reference pixels.
#include "pci_host.h"
static unsigned reads, lfb_reads, writes, frames, differences;

static Board &device() {
    static Board b;
    static bool booted=false;
    if (!booted) {
        b.reset(); b.cfg(16,bar); b.cfg(4,2);
        b.d.pixel_ce=1;
        booted=true;
    }
    return b;
}
extern "C" void sst_cfg_write(unsigned reg, unsigned value) {
    device().cfg(reg,value);
}
extern "C" void sst_mmio_write(unsigned a, unsigned value, unsigned lanes) {
    auto &b=device();
    unsigned be=0;
    for (int i=0;i<4;++i) if (lanes & (255u<<(i*8))) be |= 1<<i;
    b.wr(a,value,be);
    ++writes;
    check(!b.d.fault,"rejected guest transaction");
}
extern "C" unsigned sst_mmio_read(unsigned a) {
    unsigned result=device().rd(a);
    ++reads;
    if (a>=lfb && a<2*lfb) ++lfb_reads;
    check(reads<20000000,"guest polling timeout");
    return result;
}
extern "C" void sst_compare(unsigned n,const char *name) {
    auto &b=device();
    b.fence();
    check(n==60+frames,"skipped demo swap");
    check(((b.rd(0x214)>>4)&15)==10,"unexpected demo stride");
    unsigned base=((b.rd(0)>>10)&3)*((b.rd(0x218)>>11)&511)*4096;
    ifstream ref(name,ios::binary);
    unsigned diff=0, lit=0;
    uint16_t pixel;
    for (unsigned i=0;i<640*480;++i) {
        check(bool(ref.read((char *)&pixel,2)),"missing reference");
        diff+=get16(b.fb,base+2*i)!=pixel;
        lit+=pixel!=0;
    }
    ++frames;
    differences+=diff;
    cout<<"Live swap "<<n<<" writes "<<writes<<" reads "<<reads<<" LFB "<<lfb_reads
        <<" lit "<<lit<<" different "<<diff<<" cycles "<<b.cycles<<endl;
    check(lit && b.fetches,"empty reference");
    if (n==68) check(writes==534920 && lfb_reads,"incomplete guest transactions");
}
extern "C" bool live_ok() {
    return frames>=9 && reads && lfb_reads && !differences;
}
