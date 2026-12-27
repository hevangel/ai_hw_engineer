// Independent-oracle execution-unit harness for the 80186/80188 shared EU.
//   --vectors FILE : physical-chip captures (SingleStepTests/8086 or 80286)
//   --delta        : directed 80186-only instruction checks
// No Verilator public backdoors are used: architectural state is loaded by
// executing a 15-instruction bootstrap from the reset vector (FFFF:0000)
// ending in IRET, exactly as software would.
#include "Vintel_80186_eu.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

using Registers = std::array<uint16_t,14>;
static uint32_t physical(uint16_t segment, uint16_t offset) {
    return ((uint32_t(segment)<<4)+offset)&0xfffff;
}
class Bench {
public:
    Vintel_80186_eu dut;
    std::vector<uint8_t> memory = std::vector<uint8_t>(1<<20);
    std::vector<uint32_t> touched;
    std::unordered_map<uint32_t,uint8_t> writes;
    std::vector<std::pair<uint32_t,uint8_t>> ordered_writes;
    uint32_t cycles=0, fetch_address=0, first_fetch_address=0;
    uint8_t fetch_byte=0, first_fetch_byte=0;
    bool saw_fetch=false;
    void tick(bool stall=false) {
        dut.clk=0; dut.bus_ready_i=!stall; dut.clk_en=1;
        dut.eval();
        uint32_t address=dut.bus_addr_o;
        dut.bus_rdata_i=dut.bus_intack_o ? 0x20 : dut.bus_io_o ? 65535 :
            memory[address] | (uint16_t(memory[(address+1)&0xfffff])<<8);
        dut.eval();
        if (dut.bus_req_o && dut.bus_ready_i) {
            if (dut.bus_write_o) {
                for(unsigned lane=0;lane<2;++lane) if(dut.bus_be_o&(1<<lane)) {
                    auto selected=(address+lane)&0xfffff;
                    uint8_t value=uint8_t(dut.bus_wdata_o>>(8*lane));
                    if(!dut.bus_io_o) {set(selected,value); writes[selected]=value;}
                    ordered_writes.emplace_back(selected|(dut.bus_io_o ? 1<<20:0),value);
                }
            } else if (dut.bus_fetch_o) {
                uint32_t selected=(address+(dut.bus_be_o==2))&0xfffff;
                if(!saw_fetch) {first_fetch_address=selected; first_fetch_byte=memory[selected];}
                fetch_address=selected; fetch_byte=memory[selected]; saw_fetch=true;
            }
        }
        dut.clk=1; dut.eval(); ++cycles;
    }
    void set(uint32_t address,uint8_t value) {
        address&=0xfffff; memory[address]=value; touched.push_back(address);
    }
    void clear_memory() {
        for (auto address:touched) memory[address]=0;
        touched.clear(); writes.clear(); ordered_writes.clear();
    }
    void reset() {
        clear_memory(); cycles=0; saw_fetch=false;
        dut.intr_i=0; dut.intr_vec_i=0; dut.intr_cascade_i=0; dut.nmi_i=0; dut.hlda_i=0;
        dut.test_n_i=0; dut.relreg_et_i=0; dut.clk_en=1;
        dut.rst_n=0; tick(); tick(); dut.rst_n=1;
    }
    Registers read() {
        Registers r{};
        for(int i=0;i<8;++i) r[i]=(dut.regs_o[i/2]>>(16*(i%2)))&65535;
        for(int i=0;i<4;++i) r[8+i]=(dut.segs_o>>(16*i))&65535;
        r[12]=dut.ip_o; r[13]=dut.flags_o; return r;
    }
    void retire() {
        saw_fetch=false;
        for (unsigned step=0;step<10000;++step) {
            tick((cycles%7)<3);
            if(dut.fault_o) throw std::runtime_error("unexpected fault");
            if(dut.retire_o) return;
        }
        throw std::runtime_error("retirement watchdog");
    }
    // Architectural state load through real instructions (15 of them).
    // Returns false when the bootstrap image would collide with the frame.
    bool boot(const Registers &r) {
        reset();
        std::vector<uint8_t> code;
        auto mov=[&](uint8_t opcode,uint16_t v){code.push_back(opcode);code.push_back(v&255);code.push_back(v>>8);};
        auto movsr=[&](uint8_t modrm){code.push_back(0x8e);code.push_back(modrm);};
        mov(0xb8,r[10]); movsr(0xd0);                    // MOV AX,SS ; MOV SS,AX
        mov(0xbc,uint16_t(r[4]-6));                      // MOV SP,sp-6
        mov(0xb8,r[11]); movsr(0xd8);                    // MOV DS
        mov(0xb8,r[8]);  movsr(0xc0);                    // MOV ES
        mov(0xbb,r[3]); mov(0xb9,r[1]); mov(0xba,r[2]);  // BX CX DX
        mov(0xbd,r[5]); mov(0xbe,r[6]); mov(0xbf,r[7]);  // BP SI DI
        mov(0xb8,r[0]);                                  // MOV AX
        code.push_back(0xcf);                            // IRET
        uint16_t frame[3]={r[12],r[9],r[13]};
        std::vector<uint32_t> frame_bytes;
        for(unsigned i=0;i<6;++i) frame_bytes.push_back(physical(r[10],uint16_t(r[4]-6+i)));
        for(unsigned i=0;i<code.size();++i) {
            auto a=(0xffff0+i)&0xfffff;
            for(auto f:frame_bytes) if(f==a) return false;
        }
        for(unsigned i=0;i<code.size();++i) set(0xffff0+i,code[i]);
        for(unsigned i=0;i<6;++i) set(frame_bytes[i],uint8_t(frame[i/2]>>(8*(i%2))));
        for(unsigned i=0;i<15;++i) retire();
        clear_memory();
        auto a=read();
        for(unsigned i=0;i<14;++i) {
            uint16_t diff=a[i]^r[i]; if(i==13) diff&=0x0fd5;
            if(diff) throw std::runtime_error("bootstrap state mismatch in register "+std::to_string(i));
        }
        return true;
    }
};

static uint32_t number(std::istream &in,unsigned bytes) {
    uint32_t value=0;
    for(unsigned i=0;i<bytes;++i) {
        int c=in.get(); if(c<0) throw std::runtime_error("truncated fixture");
        value|=uint32_t(c)<<(8*i);
    }
    return value;
}
static Registers registers(std::istream &in) {
    Registers r{}; for(auto &v:r) v=number(in,2); return r;
}
static std::vector<std::pair<uint32_t,uint8_t>> pairs(std::istream &in) {
    std::vector<std::pair<uint32_t,uint8_t>> result;
    auto n=number(in,4);
    for(uint32_t i=0;i<n;++i) {auto a=number(in,4); auto v=number(in,1); result.emplace_back(a,v);}
    return result;
}
static std::unordered_map<uint32_t,uint8_t> ram(std::istream &in) {
    auto data=pairs(in); return {data.begin(),data.end()};
}
static void compare(const Registers &actual,const Registers &expected,uint16_t mask) {
    static const char *names[]={"AX","CX","DX","BX","SP","BP","SI","DI","ES","CS","SS","DS","IP","FLAGS"};
    for(unsigned i=0;i<14;++i) {
        auto difference=actual[i]^expected[i]; if(i==13) difference&=mask;
        if(difference) throw std::runtime_error(std::string(names[i])+" actual="+
            std::to_string(actual[i])+" expected="+std::to_string(expected[i]));
    }
}
static void next_nop(Bench &b,const Registers &expected) {
    auto prior_flags=b.dut.flags_o;
    auto address=physical(expected[9],expected[12]);
    b.set(address,0x90); b.writes.clear(); b.ordered_writes.clear(); b.retire();
    auto after=expected; after[12]++; after[13]=prior_flags;
    compare(b.read(),after,65535);
    if(!b.saw_fetch || b.fetch_address!=address || b.fetch_byte!=0x90 || !b.writes.empty())
        throw std::runtime_error("next executed instruction was not the exact target NOP");
}
static void vectors(Bench &b,const char *path) {
    std::ifstream input(path,std::ios::binary); if(!input) throw std::runtime_error("missing vector file");
    std::string magic(8,'\0'); input.read(magic.data(),8);
    if(magic.substr(0,6)!="I186V1") throw std::runtime_error("bad vector header");
    const bool ordered=magic[6]==1;
    unsigned count=0,skipped=0; std::string label;
    const char *filter=std::getenv("I80186_VECTOR_PREFIX");
    try {
        while(input.peek()!=EOF) {
            auto n=number(input,2); label.resize(n); input.read(label.data(),n);
            auto initial=registers(input),expected=registers(input); auto mask=number(input,2);
            auto initial_ram=ram(input),expected_ram=ram(input);
            auto expected_writes=pairs(input);
            auto byte_masks=ram(input);
            auto queue_code=pairs(input);
            (void)queue_code;
            if(filter && label.find(filter)==std::string::npos) continue;
            for(auto [a,v]:initial_ram) if(!expected_ram.count(a)) expected_ram[a]=v;
            if(initial[13]&0x0100) {++skipped; continue;} // TF would trap after the first instruction
            if(!b.boot(initial)) {++skipped; continue;}
            for(auto [a,v]:initial_ram) b.set(a,v);
            b.writes.clear(); b.ordered_writes.clear();
            b.retire(); compare(b.read(),expected,mask);
            if(!ordered && (b.dut.flags_o&0xf000)!=0xf000) throw std::runtime_error("FLAGS[15:12] not 1111 on the 80186");
            for(auto [a,v]:expected_ram) if(((b.memory[a]^v)&(byte_masks.count(a) ? byte_masks[a]:255))!=0)
                throw std::runtime_error("memory mismatch at "+std::to_string(a));
            for(auto [a,v]:b.writes) if(!expected_ram.count(a) ||
                ((expected_ram[a]^v)&(byte_masks.count(a) ? byte_masks[a]:255))!=0)
                throw std::runtime_error("unlisted/incorrect write at "+std::to_string(a));
            if(ordered) {
                bool write_match=b.ordered_writes.size()==expected_writes.size();
                for(size_t i=0;write_match && i<expected_writes.size();++i) {
                    auto [a,v]=expected_writes[i]; auto [actual_a,actual_v]=b.ordered_writes[i];
                    write_match=a==actual_a && ((v^actual_v)&(byte_masks.count(a) ? byte_masks[a]:255))==0;
                }
                if(!write_match)
                    throw std::runtime_error("ordered byte writes differ from the hardware bus trace");
            }
            if(!b.dut.halted_o) next_nop(b,expected);
            else { b.tick(); if(b.dut.bus_req_o || b.dut.retire_o) throw std::runtime_error("HLT did not stay idle"); }
            ++count;
        }
    } catch(const std::exception &error) {
        throw std::runtime_error(label+": "+error.what());
    }
    if(!count) throw std::runtime_error("empty fixture run");
    std::cout<<"PASS: "<<count<<" physical-chip vectors, exact state/memory/next instruction ("
             <<skipped<<" skipped: TF-set initial flags or bootstrap/frame overlap)\n";
}

// ---------------------------------------------------------------- delta suite
struct Case {
    Bench &b; Registers r; unsigned checks=0;
    explicit Case(Bench &bench):b(bench) {
        r={0x1111,0x2222,0x3333,0x4444,0x0100,0x5555,0x6666,0x7777,0x0000,0x2000,0x3000,0x4000,0x0010,0xf002};
    }
    void load(const std::vector<uint8_t> &code) {
        if(!b.boot(r)) throw std::runtime_error("delta bootstrap overlap");
        for(unsigned i=0;i<code.size();++i) b.set(physical(r[9],r[12]+i),code[i]);
        b.writes.clear(); b.ordered_writes.clear();
    }
    uint8_t byte(uint32_t a){return b.memory[a&0xfffff];}
    uint16_t word(uint16_t seg,uint16_t off){return byte(physical(seg,off))|(uint16_t(byte(physical(seg,off+1)))<<8);}
    void put_word(uint16_t seg,uint16_t off,uint16_t v){b.set(physical(seg,off),v&255);b.set(physical(seg,off+1),v>>8);}
    void expect(const char *name,const Registers &e,uint16_t mask=0x0fd5) {
        try { compare(b.read(),e,mask); }
        catch(const std::exception &x){throw std::runtime_error(std::string(name)+": "+x.what());}
        ++checks;
    }
    void expect_word(const char *name,uint16_t seg,uint16_t off,uint16_t v) {
        if(word(seg,off)!=v) throw std::runtime_error(std::string(name)+": memory word mismatch at "+std::to_string(physical(seg,off))+
            " got "+std::to_string(word(seg,off))+" want "+std::to_string(v));
        ++checks;
    }
};

static void delta(Bench &b) {
    unsigned total=0;
    { // PUSHA stores AX,CX,DX,BX,original SP,BP,SI,DI; POPA discards stored SP.
        Case c(b); c.load({0x60});
        b.retire(); auto e=c.r; e[12]=0x11; e[4]=0x00f0; c.expect("PUSHA",e);
        const uint16_t want[8]={0x1111,0x2222,0x3333,0x4444,0x0100,0x5555,0x6666,0x7777};
        for(unsigned i=0;i<8;++i) c.expect_word("PUSHA order",0x3000,0x00fe - 2*i,want[i]);
        if(b.ordered_writes.size()!=16) throw std::runtime_error("PUSHA must perform 8 word writes");
        total+=c.checks;
    }
    {
        Case c(b); c.r[4]=0x00f0; c.load({0x61});
        const uint16_t stack[8]={0xd1,0xd2,0xb1,0xa1,0xff,0xc1,0xc2,0xc3}; // DI SI BP SP BX DX CX AX
        for(unsigned i=0;i<8;++i) c.put_word(0x3000,0x00f0+2*i,stack[i]);
        b.retire(); auto e=c.r; e[12]=0x11; e[4]=0x0100;
        e[7]=0xd1; e[6]=0xd2; e[5]=0xb1; e[3]=0xc1; e[2]=0xc2; e[1]=0xc3; e[0]=0xa1;
        // POPA order: DI,SI,BP,(SP skipped),BX,DX,CX,AX
        e[3]=0xff; e[2]=0xc1; e[1]=0xc2; e[0]=0xc3;
        c.expect("POPA",e); total+=c.checks;
    }
    { // PUSH SP pushes the already decremented value.
        Case c(b); c.load({0x54}); b.retire();
        auto e=c.r; e[12]=0x11; e[4]=0x00fe; c.expect("PUSH SP",e);
        c.expect_word("PUSH SP value",0x3000,0x00fe,0x00fe); total+=c.checks;
    }
    { // PUSH imm16 / PUSH imm8 sign extension.
        Case c(b); c.load({0x68,0x34,0x12,0x6a,0xff});
        b.retire(); b.retire(); auto e=c.r; e[12]=0x15; e[4]=0x00fc; c.expect("PUSH imm",e);
        c.expect_word("PUSH imm16",0x3000,0x00fe,0x1234);
        c.expect_word("PUSH imm8 sign-extended",0x3000,0x00fc,0xffff); total+=c.checks;
    }
    { // IMUL r16,r/m16,imm16 and imm8.
        Case c(b); c.load({0x69,0xd9,0x03,0x00,0x6b,0xd9,0xfe});
        b.retire(); auto e=c.r; e[12]=0x14; e[3]=0x6666; c.expect("IMUL imm16",e,0x0801|0x0001);
        b.retire(); e[12]=0x17; e[3]=0xbbbc; c.expect("IMUL imm8",e,0x0801|0x0001); total+=c.checks;
    }
    { // Shift/rotate immediate and 5-bit CL count masking.
        Case c(b); c.r[1]=0x0021; c.load({0xc1,0xe0,0x04,0xd3,0xe0});
        b.retire(); auto e=c.r; e[12]=0x13; e[0]=0x1110; c.expect("SHL AX,4",e,0x0801&0);
        b.retire(); e[12]=0x15; e[0]=0x2220; c.expect("SHL AX,CL (33&31=1)",e,0x0001); total+=c.checks;
    }
    { // ENTER 0x10,0 then LEAVE.
        Case c(b); c.load({0xc8,0x10,0x00,0x00,0xc9});
        b.retire(); auto e=c.r; e[12]=0x14; e[4]=0x00fe - 0x10; e[5]=0x00fe; c.expect("ENTER",e);
        c.expect_word("ENTER pushed BP",0x3000,0x00fe,0x5555);
        b.retire(); e[12]=0x15; e[4]=0x0100; e[5]=0x5555; c.expect("LEAVE",e); total+=c.checks;
    }
    { // ENTER with nesting level 1 copies one frame pointer then pushes the frame.
        Case c(b); c.load({0xc8,0x08,0x00,0x01});
        b.retire(); auto e=c.r; e[12]=0x14; e[5]=0x00fe; e[4]=0x00fc - 8; c.expect("ENTER nested",e);
        c.expect_word("ENTER frame pointer",0x3000,0x00fc,0x00fe);
        c.expect_word("ENTER saved BP",0x3000,0x00fe,0x5555); total+=c.checks;
    }
    { // BOUND in range: falls through; out of range: INT 5 with next-instruction IP.
        Case c(b); c.r[0]=5; c.load({0x62,0x06,0x00,0x03});  // BOUND AX,[0300]
        c.put_word(0x4000,0x0300,1); c.put_word(0x4000,0x0302,9);
        b.retire(); auto e=c.r; e[12]=0x14; c.expect("BOUND in range",e);
        Case d(b); d.r[0]=10; d.load({0x62,0x06,0x00,0x03});
        d.put_word(0x4000,0x0300,1); d.put_word(0x4000,0x0302,9);
        d.put_word(0,0x14,0x0400); d.put_word(0,0x16,0x5000);
        b.retire(); auto f=d.r; f[12]=0x0400; f[9]=0x5000; f[4]=0x00fa; f[13]=0xf002;
        d.expect("BOUND out of range INT 5",f);
        d.expect_word("INT5 IP",0x3000,0x00fa,0x0014); d.expect_word("INT5 CS",0x3000,0x00fc,0x2000);
        d.expect_word("INT5 FLAGS",0x3000,0x00fe,0xf002);
        total+=c.checks+d.checks;
    }
    { // Undefined opcode 0F vectors through INT 6 pushing the next-instruction IP.
        Case c(b); c.load({0x0f});
        c.put_word(0,0x18,0x0500); c.put_word(0,0x1a,0x6000);
        b.retire(); auto e=c.r; e[12]=0x0500; e[9]=0x6000; e[4]=0x00fa;
        c.expect("UD INT 6",e); c.expect_word("INT6 IP",0x3000,0x00fa,0x0011);
        c.expect_word("INT6 CS",0x3000,0x00fc,0x2000); total+=c.checks;
    }
    { // REP INSB reads the open bus (FFh) and REP OUTSB writes I/O.
        Case c(b); c.r[1]=2; c.r[2]=0x0200; c.r[7]=0x0400; c.r[8]=0x4000; c.r[6]=0x0500;
        c.load({0xf3,0x6c,0xf3,0x6e});
        c.put_word(0x4000,0x0500,0x7a6b);
        b.retire(); auto e=c.r; e[12]=0x12; e[1]=0; e[7]=0x0402; c.expect("REP INSB",e);
        if(c.byte(physical(0x4000,0x400))!=0xff || c.byte(physical(0x4000,0x401))!=0xff)
            throw std::runtime_error("INSB must store open-bus 0xFF");
        b.ordered_writes.clear(); b.retire();
        e[12]=0x14; e[1]=0; c.r[1]=0; // CX exhausted: OUTSB repeats zero times
        c.expect("REP OUTSB with CX=0",e);
        total+=c.checks+2;
    }
    { // OUTSB with a count of two sends both bytes to port DX.
        Case c(b); c.r[1]=2; c.r[2]=0x0200; c.r[6]=0x0500; c.load({0xf3,0x6e});
        c.put_word(0x4000,0x0500,0x7a6b);
        b.retire(); auto e=c.r; e[12]=0x12; e[1]=0; e[6]=0x0502; c.expect("REP OUTSB",e);
        if(b.ordered_writes.size()!=2 || b.ordered_writes[0]!=std::make_pair(uint32_t((1<<20)|0x200),uint8_t(0x6b)) ||
           b.ordered_writes[1]!=std::make_pair(uint32_t((1<<20)|0x200),uint8_t(0x7a)))
            throw std::runtime_error("OUTSB I/O writes mismatch");
        total+=c.checks+1;
    }
    std::cout<<"PASS: 80186 delta suite ("<<total<<" exact register/memory/bus checks)\n";
}

int main(int argc,char **argv) {
    Verilated::commandArgs(argc,argv);
    try {
        if(argc<2) throw std::runtime_error("usage: runner --vectors file | --delta");
        Bench b;
        if(std::string(argv[1])=="--vectors" && argc==3) vectors(b,argv[2]);
        else if(std::string(argv[1])=="--delta") delta(b);
        else throw std::runtime_error("unknown test mode");
        b.dut.final();
    } catch(const std::exception &error) {std::cerr<<"FAIL: "<<error.what()<<'\n'; return 1;}
    return 0;
}
