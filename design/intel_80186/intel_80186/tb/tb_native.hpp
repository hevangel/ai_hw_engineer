// Native pin-level board model shared by the 80186 and 80188 benches.
// Models only what the package pins can express: a latch-free external memory
// and I/O space driven from ALE/S2:0/RD#/WR#/AD, ARDY/SRDY, HOLD, interrupt
// and DRQ pins.  No design internals are touched; the regs_o/segs_o/ip_o
// observability outputs are read exactly like pins.
#pragma once
#ifdef CHIP_80188
#include "Vintel_80188_chip.h"
using Chip = Vintel_80188_chip;
static constexpr bool kByteBus = true;
#else
#include "Vintel_80186_chip.h"
using Chip = Vintel_80186_chip;
static constexpr bool kByteBus = false;
#endif
#include "verilated.h"
#include <array>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <functional>
#include <iostream>
#include <stdexcept>
#include <string>
#include <vector>

using Registers = std::array<uint16_t,14>;
static inline uint32_t physical(uint16_t segment, uint16_t offset) {
    return ((uint32_t(segment)<<4)+offset)&0xfffff;
}
enum Status {S_INTA=0,S_IO_RD=1,S_IO_WR=2,S_HALT=3,S_FETCH=4,S_MEM_RD=5,S_MEM_WR=6,S_PASSIVE=7};

struct BusCycle {
    uint32_t address=0; uint8_t status=7; bool bhe_n=true; uint16_t data=0;
    unsigned t_cycles=0, wait_states=0; bool dma=false; bool lock=false;
    uint32_t cs_seen=0;      // bit0 UCS#,1 LCS#,2..5 MCS#3:0,6..10 PCS#4:0 asserted at any time in the cycle
    bool write() const {return status==S_IO_WR||status==S_MEM_WR;}
    bool io() const {return status==S_IO_RD||status==S_IO_WR;}
};

class Board {
public:
    Chip dut;
    std::vector<uint8_t> mem=std::vector<uint8_t>(1<<20);
    std::vector<uint8_t> io=std::vector<uint8_t>(1<<16);
    std::vector<BusCycle> log;
    uint64_t x1=0;
    uint8_t intack_vector=0x20;
    bool qsmd=false;
    // Ready injection: returns true to hold ARDY low during this x1 cycle.
    std::function<bool(const BusCycle &)> stall;
    // I/O hook: port, written data, write flag -> returns true if consumed (reads then use read_value).
    std::function<void(Board &,uint16_t port,uint16_t data,unsigned bytes)> io_write_hook;
    std::function<void(Board &,uint16_t port,bool write)> cycle_hook;
    uint16_t read_value_override=0; bool has_override=false;
    bool trace=false;
    unsigned qs_first=0,qs_subsq=0,qs_empty=0;
    unsigned inta_count[2]={0,0};

    Board() {
        dut.x1_i=0; dut.res_n_i=0; dut.ardy_i=1; dut.srdy_i=1; dut.rd_qsmd_n_i=1; dut.hold_i=0;
        dut.nmi_i=0; dut.int_i=0; dut.test_n_i=0; dut.drq_i=0; dut.tmr_in_i=0; dut.ad_i=0;
        dut.eval();
    }
    void set(uint32_t address,uint8_t v){mem[address&0xfffff]=v;}
    uint8_t get(uint32_t address){return mem[address&0xfffff];}
    uint16_t get16(uint32_t a){return get(a)|(uint16_t(get(a+1))<<8);}
    void put16(uint32_t a,uint16_t v){set(a,v);set(a+1,v>>8);}
    void load(uint32_t at,const std::vector<uint8_t> &data){for(size_t i=0;i<data.size();++i) set(at+i,data[i]);}
    static std::vector<uint8_t> file(const std::string &path) {
        std::ifstream in(path,std::ios::binary); if(!in) throw std::runtime_error("missing file "+path);
        return std::vector<uint8_t>((std::istreambuf_iterator<char>(in)),{});
    }

    Registers read() {
        Registers r{};
        for(int i=0;i<8;++i) r[i]=(dut.regs_o[i/2]>>(16*(i%2)))&65535;
        for(int i=0;i<4;++i) r[8+i]=(dut.segs_o>>(16*i))&65535;
        r[12]=dut.ip_o; r[13]=dut.flags_o; return r;
    }

    // ---- bus cycle tracking state ----
    bool in_cycle=false, prev_ale=false, prev_wr_low=false, rd_driving=false;
    BusCycle cur; uint16_t wr_data=0; unsigned last_phase=0;
    uint32_t latch_address=0;

    uint32_t pin_cs() {
        uint32_t m=0;
        if(!dut.ucs_n_o) m|=1; if(!dut.lcs_n_o) m|=2;
        for(int i=0;i<4;++i) if(!((dut.mcs_n_o>>i)&1)) m|=4u<<i;
        for(int i=0;i<5;++i) if(!((dut.pcs_n_o>>i)&1)) m|=64u<<i;
        return m;
    }
    uint16_t memory_word(uint32_t a){return get(a&~1u)|(uint16_t(get(a|1))<<8);}
    uint16_t io_word(uint32_t a){return io[a&0xfffe]|(uint16_t(io[(a&0xfffe)|1])<<8);}

    void begin_cycle() {
#ifdef CHIP_80188
        uint32_t a=(uint32_t(dut.a_s_o&15)<<16)|(uint32_t(dut.a_high_o)<<8)|dut.ad_o;
        cur=BusCycle(); cur.bhe_n=true;
#else
        uint32_t a=(uint32_t(dut.a_s_o&15)<<16)|dut.ad_o;
        cur=BusCycle(); cur.bhe_n=dut.bhe_s7_n_o;
#endif
        cur.address=a; cur.status=dut.s_n_o&7; cur.t_cycles=0; cur.wait_states=0;
        cur.lock=!dut.lock_n_o;
        in_cycle=cur.status!=S_HALT && cur.status!=S_PASSIVE;
        if(cur.status==S_INTA) {
            // INTA0#/INTA1# reflect which cascade controller; vector rides on AD7:0.
        }
        uint16_t word=0; bool io_space=cur.io();
        switch(cur.status) {
            case S_IO_RD: word=io_word(a); break;
            case S_FETCH: case S_MEM_RD: word=memory_word(a); break;
            case S_INTA: word=intack_vector; break;
            default: break;
        }
        if(has_override && io_space && cur.status==S_IO_RD) word=read_value_override;
#ifdef CHIP_80188
        dut.ad_i=(a&1)? (word>>8) : (word&255);
        // 80188 is byte-wide: the addressed byte alone appears on AD7:0.
        if(cur.status==S_IO_RD) dut.ad_i=io[a&0xffff];
        else if(cur.status==S_FETCH||cur.status==S_MEM_RD) dut.ad_i=get(a);
        else if(cur.status==S_INTA) dut.ad_i=intack_vector;
#else
        dut.ad_i=word;
#endif
    }

    void end_cycle() {
        if(!in_cycle) return;
        in_cycle=false;
        BusCycle c=cur;
        if(c.status==S_INTA) {
            // counted separately from observed INTA pins
        }
        uint32_t a=c.address;
        if(c.write()) {
            bool is_io=c.io();
#ifdef CHIP_80188
            uint8_t v=wr_data&255;
            if(is_io) io[a&0xffff]=v; else set(a,v);
            c.data=v;
#else
            bool low=!(a&1), high=!c.bhe_n;
            uint32_t base=a&~1u;
            if(low) {if(is_io) io[base&0xffff]=wr_data&255; else set(base&0xfffff,wr_data&255);}
            if(high){if(is_io) io[(base|1)&0xffff]=wr_data>>8; else set((base|1)&0xfffff,wr_data>>8);}
            c.data=wr_data;
#endif
            if(is_io && io_write_hook) {
                uint16_t port=a&0xffff;
                io_write_hook(*this,port,c.data,kByteBus||c.bhe_n||(a&1)?1:2);
            }
        } else {
            c.data=dut.ad_i;
        }
        log.push_back(c);
        if(cycle_hook) cycle_hook(*this,c.address&0xffff,c.write());
    }

    // One full X1 period (CLKOUT toggles every X1 rising edge).
    void tick() {
        bool hold_ardy=stall && in_cycle && stall(cur);
        dut.ardy_i=!hold_ardy; dut.srdy_i=!hold_ardy;
        dut.x1_i=0; dut.eval();
        dut.x1_i=1; dut.eval(); ++x1;
        observe();
    }
    void observe() {
        unsigned phase=dut.phase_o;
        bool ale=dut.ale_qs0_o;
        if (qsmd) {
            unsigned qs=(dut.wr_qs1_n_o?2:0)|(dut.ale_qs0_o?1:0);
            if(qs==1) ++qs_first; else if(qs==3) ++qs_subsq; else if(qs==2) ++qs_empty;
            if(phase==1 && (dut.s_n_o&7)==S_FETCH) {
#ifdef CHIP_80188
                uint32_t a=(uint32_t(dut.a_s_o&15)<<16)|(uint32_t(dut.a_high_o)<<8)|dut.ad_o;
                dut.ad_i=get(a);
#else
                uint32_t a=(uint32_t(dut.a_s_o&15)<<16)|dut.ad_o;
                dut.ad_i=memory_word(a);
#endif
            }
            return;
        }
        if (ale && !prev_ale) {
            if (in_cycle) end_cycle();
            begin_cycle();
        }
        prev_ale=ale;
        if(in_cycle) {
            if(phase!=last_phase || cur.t_cycles==0) {
                if(phase==4) ++cur.wait_states;
                ++cur.t_cycles;
            }
            cur.cs_seen|=pin_cs();
            if(((dut.a_s_o>>3)&1) && phase>=2) cur.dma=true;
            if(!dut.lock_n_o) cur.lock=true;
            bool wr_low=!dut.wr_qs1_n_o;
            if(wr_low) {
#ifdef CHIP_80188
                wr_data=dut.ad_o;
#else
                wr_data=dut.ad_o;
#endif
            }
            if(!dut.inta_n_o) {
                if(!(dut.inta_n_o&1)) {if(!prev_inta0){++inta_count[0];prev_inta0=true;}} else prev_inta0=false;
                if(!(dut.inta_n_o&2)) {if(!prev_inta1){++inta_count[1];prev_inta1=true;}} else prev_inta1=false;
            }
            if(prev_wr_low && !wr_low) {commit_pending=true;}
            prev_wr_low=wr_low;
            if(phase==0 && last_phase!=0) {end_cycle(); commit_pending=false;}
            else if(phase==1 && last_phase!=1 && last_phase!=0) {/* back-to-back cycle */}
        }
        last_phase=phase;
    }
    bool prev_inta0=false,prev_inta1=false,commit_pending=false;

    void run_x1(uint64_t n){for(uint64_t i=0;i<n;++i) tick();}
    void run_clkout(uint64_t n){run_x1(2*n);}
    bool run_until(const std::function<bool()> &predicate,uint64_t limit_x1) {
        for(uint64_t i=0;i<limit_x1;++i) {tick(); if(predicate()) return true;}
        return false;
    }
    void reset(bool quiet_qs=true) {
        dut.res_n_i=0; dut.rd_qsmd_n_i=qsmd?0:1; dut.hold_i=0; dut.nmi_i=0; dut.int_i=0; dut.drq_i=0; dut.tmr_in_i=0;
        in_cycle=false; prev_ale=false; log.clear(); last_phase=0; prev_wr_low=false;
        for(int i=0;i<8;++i) tick();
        dut.res_n_i=1;
        for(int i=0;i<12;++i) tick();
        (void)quiet_qs;
    }
};
