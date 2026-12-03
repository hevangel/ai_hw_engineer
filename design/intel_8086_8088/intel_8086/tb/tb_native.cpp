#include "Vintel_8086_chip.h"
#include "Vintel_8086_chip___024root.h"
#include "verilated.h"
#include <array>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <map>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>
using Registers=std::array<uint16_t,14>;
static uint32_t physical(uint16_t s,uint16_t o){return ((uint32_t(s)<<4)+o)&0xfffff;}
static void require(bool condition,const std::string &message){if(!condition)throw std::runtime_error(message);}
class Bench {
public:
    Vintel_8086_chip dut;
    std::vector<uint8_t> memory=std::vector<uint8_t>(1<<20),ports=std::vector<uint8_t>(65536);
    uint64_t cycles=0;
    unsigned acknowledgements=0, waits=0, code_reads=0, write_count=0, grant0=0,grant1=0;
    std::unordered_map<uint32_t,uint8_t> writes;
    std::vector<std::pair<uint32_t,uint8_t>> ordered_writes;
    std::vector<uint32_t> touched;
    bool saw_fetch=false;
    uint32_t first_fetch_address=0,fetch_address=0;
    uint8_t first_fetch_byte=0,fetch_byte=0;
    unsigned qs_seen=0;
    uint64_t eu_pairs=0,eu_direct=0,tw_total=0,last_start_cycle=0,last_start_tw=0;
    uint8_t last_start_status=4;
    // Diagnostic (I8086_PAIR_DIAG): non-direct EU->EU pairs inside one
    // instruction, keyed by opcode, ModRM reg field and the two pin statuses.
    uint64_t retires=0,last_start_retires=0;
    std::map<std::string,uint64_t> slow_pairs;
    unsigned halt_indications=0;
    bool halt_previous=false;
    // Pin-only bus-cycle start monitor (ALE in minimum mode, passive->active
    // S2:S0 in maximum mode). It never looks at the DUT phase.
    bool start_prev_passive=true;
    std::vector<std::pair<uint64_t,uint8_t>> cycle_starts;
    uint32_t address=0;
    uint8_t lanes=0,status=7,external_rqgt=3;
    bool min_mode=true,random_wait=true;
    bool ready_at_t2=true;
    bool vector_mode=false,vector_instruction_done=false;
    bool record_cycles=false;
    std::vector<std::pair<uint8_t,uint32_t>> bus_log;
    std::vector<bool> bus_lock_n;
    std::unordered_map<uint32_t,uint8_t> fixture_code;
    void set(uint32_t a,uint8_t v){a&=0xfffff;memory[a]=v;touched.push_back(a);}
    bool request(){return dut.rootp->intel_8086_chip__DOT__req;}
    void note_start(){
        const uint8_t st=dut.status_o;
        if(st!=4 && last_start_status!=4){
            ++eu_pairs;
            if(cycles-last_start_cycle==4+(tw_total-last_start_tw))++eu_direct;
            else if(retires==last_start_retires){
                auto *r=dut.rootp;char key[64];
                std::snprintf(key,sizeof key,"op %02x /%u st %u->%u gap %llu",unsigned(r->intel_8086_chip__DOT__eu__DOT__opcode),
                    unsigned(r->intel_8086_chip__DOT__eu__DOT__modrm>>3&7),unsigned(last_start_status),unsigned(st),
                    (unsigned long long)(cycles-last_start_cycle-(tw_total-last_start_tw)));
                ++slow_pairs[key];
            }
        }
        last_start_retires=retires;
        last_start_status=st;last_start_cycle=cycles;last_start_tw=tw_total;
    }
    void tick(bool stall=false){
        dut.clk=0;dut.ready_i=!stall && (!random_wait || cycles%11>=3);
        dut.rqgt_n_i=external_rqgt & (dut.rqgt_n_o|(~dut.rqgt_oe_o&3));dut.eval();
        const auto phase=dut.phase_o;
        if(phase==1 && !dut.reset_i){
            require(bool(dut.ad_oe_o)==(dut.status_o!=0) && dut.address_status_oe_o,"T1 address/INTA float");
            address=(uint32_t(dut.address_status_o)<<16)|dut.ad_o;
            lanes=(!(address&1) ? 1:0)|(!dut.bhe_status_n_o ? 2:0);status=dut.status_o;
            require(lanes!=0,"native no active byte lane");
            if(status==0 && acknowledgements==0)require(!dut.bhe_status_n_o,"first INTA BHE must be low");
        }
        auto aligned=address&0xffffe;
        dut.ad_i=status==0 ? 0x20 : status<=2 ? ports[aligned&65535]|uint16_t(ports[(aligned+1)&65535])<<8 :
            memory[aligned]|uint16_t(memory[(aligned+1)&0xfffff])<<8;
        // Match the upstream hardware harness: CODE fetches beyond the
        // instruction are 90h even when data RAM at that address differs.
        // Ordinary native/software tests use unified RAM and exercise real SMC.
        if(vector_mode && status==4){
            dut.ad_i=0;
            for(unsigned lane=0;lane<2;++lane){auto a=(aligned+lane)&0xfffff;
                auto v=!vector_instruction_done && fixture_code.count(a) ? fixture_code[a]:0x90;
                dut.ad_i|=uint16_t(v)<<(lane*8);
            }
        }
        dut.eval();
        if(phase==2)ready_at_t2=dut.ready_i;
        if(!dut.reset_i){
            if(dut.control_oe_o && (phase==1 || phase==2 || phase==3 && !ready_at_t2 || phase==4 && !dut.ready_i))
                require(dut.status_o==status,"active cycle status lost during READY wait");
            if(dut.hlda_o) require(!dut.ad_oe_o && !dut.address_status_oe_o && !dut.control_oe_o && !dut.bhe_oe_o,"HOLD pins did not float");
            if(phase>=2 && phase<=4 && dut.control_oe_o){
                const bool writing=status==2 || status==6;
                require(bool(dut.ad_oe_o)==writing,"native data direction");
                require(bool(dut.rd_n_o)==(writing || status==0),"native RD phase");
                if(min_mode){
                    require(!dut.den_n_o && bool(dut.wr_n_o)==!writing && bool(dut.inta_n_o)==(status!=0),"minimum control phase");
                }
            }
            if(phase==5 && dut.control_oe_o){
                require(bool(dut.ad_oe_o)==(status==2 || status==6),"T4 write-data hold");
                if(min_mode)require(!dut.den_n_o,"T4 data-enable hold");
            }
            // HALT entry: one IDLE clock of S2:S0=011 and, in minimum mode,
            // one ALE with no qualifying strobes (Intel 1979 p. B-7).
            const bool halt_pulse=phase==0 && dut.control_oe_o && dut.status_o==3;
            if(halt_pulse){
                require(dut.halted_o && dut.rd_n_o && dut.wr_n_o && dut.den_n_o && dut.inta_n_o,"HALT indication with bus strobes");
                require(!halt_previous,"HALT status longer than one clock");
                ++halt_indications;
            }
            halt_previous=halt_pulse;
            require(bool(dut.ale_o)==(min_mode && dut.control_oe_o && (phase==1 || halt_pulse)),"ALE timing/mode");
            if(!min_mode) require(dut.wr_n_o && dut.den_n_o && dut.inta_n_o,"minimum controls active in maximum mode");
        }
        if(!dut.reset_i){
            const bool active=dut.control_oe_o && dut.status_o!=7 && dut.status_o!=3;
            if(active && (min_mode ? bool(dut.ale_o) : start_prev_passive)){cycle_starts.emplace_back(cycles,dut.status_o);note_start();}
            start_prev_passive=!active;
        }
        const auto write_data=dut.ad_o;
        auto *root=dut.rootp;
        if(root->intel_8086_chip__DOT__req && root->intel_8086_chip__DOT__fetching && root->intel_8086_chip__DOT__core_ready){
            fetch_address=root->intel_8086_chip__DOT__address+(root->intel_8086_chip__DOT__be==2);
            fetch_byte=uint8_t(root->intel_8086_chip__DOT__read_data >> (root->intel_8086_chip__DOT__be==2 ? 8:0));
            if(!saw_fetch){first_fetch_address=fetch_address;first_fetch_byte=fetch_byte;saw_fetch=true;}
        }
        dut.clk=1;dut.eval();++cycles;
        if(dut.rootp->intel_8086_chip__DOT__eu__DOT__retire_o)++retires;
        if(dut.retire_o)vector_instruction_done=true;
        qs_seen|=1<<dut.qs_o;
        if(phase==4){++waits;++tw_total;}
        if(dut.rqgt_oe_o&1)++grant0;
        if(dut.rqgt_oe_o&2)++grant1;
        if(!dut.reset_i && (phase==3 || phase==4) && dut.phase_o==5){
            if(record_cycles){bus_log.emplace_back(status,address);bus_lock_n.push_back(dut.lock_n_o);}
            if(status==4){require(acknowledgements!=1,"CODE cycle split interrupt acknowledges");++code_reads;}
            if(status==0)++acknowledgements;
            if(status==2 || status==6){
                for(unsigned lane=0;lane<2;++lane)if(lanes&(1<<lane)){
                    if(status==2)ports[(aligned+lane)&65535]=uint8_t(write_data>>(lane*8));
                    else {set(aligned+lane,uint8_t(write_data>>(lane*8)));writes[(aligned+lane)&0xfffff]=uint8_t(write_data>>(lane*8));}
                    ordered_writes.emplace_back(((aligned+lane)&0xfffff)|(status==2 ? 1<<20:0),uint8_t(write_data>>(lane*8)));
                    ++write_count;
                }
            }
        }
        require(dut.queue_count_o<=6,"prefetch overflow");
        require(!dut.fault_o || dut.reset_i,"native unexpected decode fault at IP="+std::to_string(dut.ip_o));
    }
    void reset(){
        for(auto a:touched)memory[a]=0;touched.clear();std::fill(ports.begin(),ports.end(),255);
        cycles=0;acknowledgements=waits=code_reads=write_count=grant0=grant1=qs_seen=0;
        writes.clear();ordered_writes.clear();saw_fetch=false;
        vector_mode=false;vector_instruction_done=false;fixture_code.clear();
        record_cycles=false;bus_log.clear();bus_lock_n.clear();halt_indications=0;halt_previous=false;
        external_rqgt=3;dut.intr_i=0;dut.nmi_i=0;dut.hold_i=0;dut.test_n_i=0;
        dut.min_mode_i=min_mode;dut.reset_i=1;tick();tick();dut.reset_i=0;cycle_starts.clear();start_prev_passive=true;last_start_status=4;
    }
    Registers read(){
        Registers r{};for(unsigned i=0;i<8;++i)r[i]=(dut.regs_o[i/2]>>(16*(i%2)))&65535;
        for(unsigned i=0;i<4;++i)r[8+i]=(dut.segs_o>>(16*i))&65535;
        r[12]=dut.ip_o;r[13]=dut.flags_o;return r;
    }
    void host_registers(const Registers &r){
        for(unsigned i=0;i<8;++i)dut.rootp->intel_8086_chip__DOT__eu__DOT__gpr[i]=r[i];
        for(unsigned i=0;i<4;++i)dut.rootp->intel_8086_chip__DOT__eu__DOT__seg[i]=r[8+i];
        dut.eval();
    }
    void load(const Registers &r){
        host_registers(r);auto *root=dut.rootp;
        root->intel_8086_chip__DOT__eu__DOT__ip=r[12];root->intel_8086_chip__DOT__eu__DOT__flags=r[13];
        root->intel_8086_chip__DOT__biu__DOT__queue_cs=r[9];
        root->intel_8086_chip__DOT__biu__DOT__head_ip=r[12];root->intel_8086_chip__DOT__biu__DOT__fetch_ip=r[12];dut.eval();
    }
    void seed_queue(const std::vector<std::pair<uint32_t,uint8_t>> &bytes){
        auto *root=dut.rootp;unsigned length=0;vector_mode=true;
        for(auto [i,v]:bytes){if(i&(1<<20))fixture_code[i&0xfffff]=v;
            else {require(i<6,"physical initial queue length");root->intel_8086_chip__DOT__biu__DOT__queue[i]=v;++length;}}
        root->intel_8086_chip__DOT__biu__DOT__count=length;
        root->intel_8086_chip__DOT__biu__DOT__tail=length%6;
        root->intel_8086_chip__DOT__biu__DOT__fetch_ip=uint16_t(dut.ip_o+length);dut.eval();
    }
    void retire(){
        saw_fetch=false;
        for(unsigned i=0;i<100000;++i){tick();if(dut.retire_o)return;}
        throw std::runtime_error("native retirement watchdog at IP="+std::to_string(dut.ip_o)+
            " phase="+std::to_string(dut.phase_o)+" queue="+std::to_string(dut.queue_count_o));
    }
    void boot(std::initializer_list<uint8_t> code){
        reset();const uint8_t jump[]={0xea,0,0,0,0x10};
        for(unsigned i=0;i<5;++i)set(0xffff0+i,jump[i]);
        unsigned a=0x10000;for(auto c:code)set(a++,c);
        retire();require(dut.ip_o==0 && read()[9]==0x1000,"native reset far jump");
    }
    void step(uint16_t ip){retire();require(dut.ip_o==ip,"native exact IP actual="+std::to_string(dut.ip_o)+" expected="+std::to_string(ip));}
};
#include "tb_dos.hpp"
#include "tb_vectors_common.hpp"
static void native_tests(Bench &b){
    unsigned cases=0;
    for(bool mode:{true,false}){
        b.min_mode=mode;
        b.boot({0xb8,0,0x20,0x8e,0xd8,0xb8,0x34,0x12,0xa3,0xff,0xff,
                0xb8,0,0,0xa1,0xff,0xff,0xe7,0x21,0xe5,0x21,0xf4});
        for(auto ip:{3,5,8,11,14,17,19})b.step(ip);
        require(b.memory[0x2ffff]==0x34 && b.memory[0x20000]==0x12,"native odd word segment wrap");
        require(b.ports[0x21]==0x34 && b.ports[0x22]==0x12,"native odd word I/O write");
        b.ports[0x21]=0xa5;b.ports[0x22]=0x5a;b.step(21);
        require(b.read()[0]==0x5aa5,"native odd word I/O read");b.step(22);
        require(b.dut.halted_o && b.waits && (b.qs_seen&14)==14,"native HLT/wait/QS coverage");++cases;
        // A busy WAIT permits the six-byte queue to fill. Changing RAM does
        // not change queued bytes; a taken jump flushes and exposes the change.
        b.boot({0x90,0x9b,0x90,0xeb,0xfd,0x90,0x90,0x90,0x90});b.step(1);b.dut.test_n_i=1;
        for(unsigned i=0;i<200 && b.dut.queue_count_o!=6;++i)b.tick();
        require(b.dut.queue_count_o==6,"six-byte queue did not fill");
        b.set(0x10002,0xf4);b.dut.test_n_i=0;b.step(2);b.step(3);
        require(!b.dut.halted_o,"self-modifying RAM invalidated queued instruction");
        b.step(2);b.step(3);require(b.dut.halted_o,"jump failed to flush stale prefetch");++cases;
        // Two INTA bus cycles, interrupt vector entry and IRET through pins.
        b.boot({0xbc,0,0x80,0xfb,0x90,0xf4});
        b.set(0x80,0);b.set(0x81,4);b.set(0x82,0);b.set(0x83,0);
        b.set(0x400,0x43);b.set(0x401,0xcf);
        b.step(3);b.step(4);b.dut.intr_i=1;b.step(5);
        for(unsigned i=0;i<1000 && !(b.read()[9]==0 && b.dut.ip_o==0x400);++i)b.tick();
        require(b.acknowledgements==2 && b.read()[4]==0x7ffa && b.memory[0x7ffa]==5,"native IRQ entry");
        b.dut.intr_i=0;b.step(0x401);b.step(5);b.step(6);++cases;
        // PR 324 review (A11): INTR raised at every offset around a REP STOSW
        // element boundary. The interrupt must be taken at an element
        // boundary with a consistent CX/DI/IP, at most one element after the
        // one in flight (late recognition by one element is the documented
        // A11 behavior), and the string must finish with all 8 words after IRET.
        {
            unsigned worst=0,mid=0;
            auto words=[&](){unsigned n=0;for(auto &w:b.ordered_writes)if(!(w.first>>20) && (w.first&0xfffff)>=0x3000 && (w.first&0xfffff)<0x3010)++n;return n/2;};
            for(unsigned d=0;d<60;++d){
                b.boot({0xbc,0x00,0x80,0xb9,0x08,0x00,0xbf,0x00,0x30,0xb8,0x34,0x12,0xfb,0x90,0xf3,0xab,0xf4});
                b.set(0x80,0);b.set(0x81,4);b.set(0x82,0);b.set(0x83,0);b.set(0x400,0xcf);
                for(unsigned i=0;i<2000 && words()<1;++i)b.tick();
                require(words()>=1,"A11 REP STOSW did not start");
                for(unsigned i=0;i<d;++i)b.tick();
                const unsigned w0=words();b.dut.intr_i=1;
                for(unsigned i=0;i<3000 && b.acknowledgements<2;++i)b.tick();
                b.dut.intr_i=0;
                for(unsigned i=0;i<3000 && !(b.read()[9]==0 && b.dut.ip_o==0x400);++i)b.tick();
                require(b.read()[9]==0 && b.dut.ip_o==0x400,"A11 handler not reached d="+std::to_string(d));
                const unsigned w1=words();const auto r=b.read();
                const unsigned saved_ip=b.memory[0x7ffa]|unsigned(b.memory[0x7ffb])<<8;
                require(w1>=w0 && w1-w0<=1,"A11 elements after INTR d="+std::to_string(d));
                worst=std::max(worst,w1-w0);
                // The loop above stops on the clock edge into T4 of the first
                // element. d=0: INTR is sampled at that T4, the chained offer
                // of the second element is withdrawn and the interrupt is taken
                // at this boundary. d=1: INTR first appears on the clock after
                // T4, when the second element was already handed over, so it is
                // taken one element later (assumption A11).
                if(getenv("A11_DIAG"))std::cout<<"d="<<d<<" extra="<<(w1-w0)<<" ip="<<saved_ip<<"\n";
                if(d==0)require(w1-w0==0,"A11 INTR at element T4 must withdraw the offer, extra="+std::to_string(w1-w0));
                if(d==1)require(w1-w0==1,"A11 INTR after element T4 must be taken one element later, extra="+std::to_string(w1-w0));
                if(saved_ip==14){++mid;require(r[1]==8-w1 && r[7]==0x3000+2*w1,"A11 CX/DI mismatch d="+std::to_string(d));}
                else {
                    // String already done: taken before HLT (16) or from HALT (17).
                    require((saved_ip==16 || saved_ip==17) && w1==8 && r[1]==0,"A11 saved IP d="+std::to_string(d)+" ip="+std::to_string(saved_ip));
                    if(saved_ip==17)continue;
                }
                for(unsigned i=0;i<4000 && !b.dut.halted_o;++i)b.tick();
                require(b.dut.halted_o && words()==8 && b.read()[1]==0 && b.read()[7]==0x3010,"A11 string did not finish d="+std::to_string(d));
                for(unsigned i=0;i<16;++i)require(b.memory[0x3000+i]==((i&1) ? 0x12:0x34),"A11 data d="+std::to_string(d));
            }
            require(mid>0,"A11 no mid-string interrupt");
            std::cout<<"A11 REP STOSW INTR sweep: max elements after INTR "<<worst<<", mid-string interrupts "<<mid<<"\n";
            ++cases;
        }
        // LOCK prevents an arbiter from splitting a read/modify/write cycle.
        b.boot({0xf0,0xff,0x06,0,0x20,0x90,0xf4});
        for(unsigned i=0;i<500 && !(b.dut.phase_o==2 && b.status==5);++i)b.tick();
        if(mode)b.dut.hold_i=1;else b.external_rqgt=2;
        for(unsigned i=0;i<500 && !b.dut.retire_o;++i){b.tick();require(mode ? !b.dut.hlda_o:b.grant0==0,"native grant split LOCK");}
        require(b.memory[0x2000]==1,"native locked INC");
        if(!mode)b.external_rqgt=3;
        for(unsigned i=0;i<100 && b.dut.control_oe_o;++i)b.tick();
        require(!b.dut.control_oe_o && (mode ? b.dut.hlda_o:b.grant0==1),"native arbitration grant");
        for(unsigned i=0;i<20;++i){b.tick();require(!b.dut.ad_oe_o,"bus driven while granted");}
        if(mode)b.dut.hold_i=0;else b.external_rqgt=2;
        b.tick();b.external_rqgt=3;
        for(unsigned i=0;i<100 && !b.dut.control_oe_o;++i)b.tick();
        require(b.dut.control_oe_o,"native arbitration release");++cases;
        // Datasheet RQ/GT rule 2 also protects an unlocked odd-address word.
        b.boot({0xb8,0x34,0x12,0xa3,1,0x20,0x90,0xf4});b.step(3);
        for(unsigned i=0;i<500 && !(b.dut.phase_o==2 && b.status==6);++i)b.tick();
        require(b.address==0x2001,"odd-word arbitration stimulus");
        if(mode)b.dut.hold_i=1;else b.external_rqgt=2;
        for(unsigned i=0;i<500 && b.write_count<2;++i){
            b.tick();require(mode ? !b.dut.hlda_o:b.grant0==0,"grant split unlocked odd word");
            require(b.dut.lock_n_o,"odd-word protection incorrectly asserted LOCK");
            if(b.write_count==1)require(!(b.dut.phase_o==1 && b.dut.status_o==4),"prefetch split odd word");
        }
        require(b.memory[0x2001]==0x34 && b.memory[0x2002]==0x12,"odd word incomplete before grant");
        if(!mode)b.external_rqgt=3;
        for(unsigned i=0;i<100 && b.dut.control_oe_o;++i)b.tick();
        require(!b.dut.control_oe_o,"odd-word pending request lost");++cases;
        // A request arriving after T2 must not release the active cycle in T4.
        b.random_wait=false;b.boot({0x9b,0x90,0xf4});b.dut.test_n_i=1;
        for(unsigned i=0;i<500 && b.dut.phase_o!=3;++i)b.tick();
        require(b.dut.phase_o==3,"late arbitration stimulus");
        if(mode)b.dut.hold_i=1;else b.external_rqgt=2;
        b.tick();require(b.dut.phase_o==5 && b.dut.control_oe_o,"late request grant before T4");
        b.tick();require(b.dut.control_oe_o,"late request incorrectly granted in T4");
        b.tick();require(!b.dut.control_oe_o,"idle pending request not granted");
        b.random_wait=true;++cases;
        // A request at reset release wins before the reset-vector fetch.
        b.reset();if(mode)b.dut.hold_i=1;else b.external_rqgt=2;b.tick();
        require(!b.dut.control_oe_o && b.code_reads==0,"reset-release request priority");++cases;
        // Reset must abort each possible active phase without a late write.
        for(unsigned target:{1,2,3,4,5}){
            b.boot({0xb8,0x55,0xaa,0xa3,0,0x20,0xf4});b.step(3);
            auto target_cycle=[&](){return b.dut.phase_o==target && (target==1 ? b.dut.status_o:b.status)==6;};
            for(unsigned i=0;i<1000 && !target_cycle();++i)b.tick(target==4 && b.status==6);
            require(target_cycle(),"reset-phase coverage target="+std::to_string(target));
            auto writes=b.write_count;b.dut.reset_i=1;b.tick();
            require(b.dut.phase_o==0 && b.dut.queue_count_o==0 && b.dut.ip_o==0 && b.read()[9]==0xffff,"native reset state");
            require(b.write_count==writes,"reset accepted an aborted write");++cases;
        }
    }
    // Maximum-mode RQ/GT0 has priority; a queued RQ/GT1 is granted after release.
    b.min_mode=false;b.boot({0x9b,0x90,0xf4});b.dut.test_n_i=1;b.external_rqgt=0;b.tick();b.external_rqgt=3;
    for(unsigned i=0;i<100 && b.grant0==0;++i)b.tick();
    require(b.grant0==1 && b.grant1==0,"RQ/GT priority");
    b.tick();b.tick();b.external_rqgt=2;b.tick();b.external_rqgt=3;
    for(unsigned i=0;i<100 && b.grant1==0;++i)b.tick();
    require(b.grant1==1,"pending lower-priority RQ/GT lost");++cases;
    // Undocumented POP CS (0Fh), MOV CS (8Eh /1 and /5), and LOCK alias F1h.
    for(bool mode:{true,false}){
        b.min_mode=mode;
        // POP CS redirects BIU and enforces 1-instruction interrupt shadow.
        b.boot({0xbc,0,0x80,0xfb,0x0f,0xf4});
        b.set(0x8000,0x00);b.set(0x8001,0x20);
        b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
        b.set(0x400,0xcf);
        b.set(0x20005,0x90);b.set(0x20006,0xf4);
        b.step(3);b.dut.intr_i=1;b.step(4);
        b.retire();require(b.read()[9]==0x2000 && b.dut.ip_o==5,"native POP CS CS:IP");
        b.retire();require(!b.dut.halted_o && b.read()[9]==0x2000 && b.dut.ip_o==6,"native POP CS shadow/redirect");
        for(unsigned i=0;i<1000 && !(b.read()[9]==0 && b.dut.ip_o==0x400);++i)b.tick();
        require(b.acknowledgements==2 && b.read()[4]==0x7ffc && b.memory[0x7ffc]==6 &&
            b.memory[0x7ffe]==0x00 && b.memory[0x7fff]==0x20,"native POP CS delayed IRQ");
        b.dut.intr_i=0;b.step(6);b.step(7);require(b.dut.halted_o,"native POP CS HLT");++cases;
        // MOV CS (/1 and /5) register and memory forms redirect BIU and hold shadow.
        for(uint8_t modrm:{0xc8,0xe8}){
            b.boot({0xbc,0,0x80,0xb8,0x00,0x20,0xfb,0x8e,modrm,0xf4});
            b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
            b.set(0x400,0xcf);
            b.set(0x20009,0x90);b.set(0x2000a,0xf4);
            b.step(3);b.step(6);b.dut.intr_i=1;b.step(7);b.retire();
            require(b.read()[9]==0x2000 && b.dut.ip_o==9,"native MOV CS reg CS:IP");
            b.retire();require(!b.dut.halted_o && b.read()[9]==0x2000 && b.dut.ip_o==10,"native MOV CS reg redirect");
            for(unsigned i=0;i<1000 && !(b.read()[9]==0 && b.dut.ip_o==0x400);++i)b.tick();
            require(b.acknowledgements==2 && b.read()[4]==0x7ffa && b.memory[0x7ffa]==10 &&
                b.memory[0x7ffc]==0x00 && b.memory[0x7ffd]==0x20,"native MOV CS reg delayed IRQ");
            b.dut.intr_i=0;b.step(10);b.step(11);require(b.dut.halted_o,"native MOV CS HLT");++cases;
        }
        b.boot({0x8e,0x0e,0x00,0x20,0xf4});b.set(0x02000,0x00);b.set(0x02001,0x20);
        b.set(0x20004,0x90);b.set(0x20005,0xf4);
        b.retire();require(b.read()[9]==0x2000 && b.dut.ip_o==4,"native MOV CS mem CS:IP");
        b.retire();require(!b.dut.halted_o && b.read()[9]==0x2000 && b.dut.ip_o==5,"native MOV CS mem redirect");
        b.step(6);require(b.dut.halted_o,"native MOV CS mem HLT");++cases;
        // F1h LOCK alias blocks HOLD/RQ-GT across read-modify-write.
        b.boot({0xf1,0xff,0x06,0,0x20,0x90,0xf4});
        for(unsigned i=0;i<500 && !(b.dut.phase_o==2 && b.status==5);++i)b.tick();
        if(!mode)require(!b.dut.lock_n_o,"F1 LOCK# not asserted");
        if(mode)b.dut.hold_i=1;else b.external_rqgt=2;
        for(unsigned i=0;i<500 && !b.dut.retire_o;++i){b.tick();require(mode ? !b.dut.hlda_o:b.grant0==0,"native grant split F1 LOCK");}
        require(b.memory[0x2000]==1,"native F1 locked INC");
        if(!mode)b.external_rqgt=3;
        for(unsigned i=0;i<100 && b.dut.control_oe_o;++i)b.tick();
        require(!b.dut.control_oe_o && (mode ? b.dut.hlda_o:b.grant0==1),"native F1 arbitration grant");
        for(unsigned i=0;i<20;++i){b.tick();require(!b.dut.ad_oe_o,"F1 bus driven while granted");}
        if(mode)b.dut.hold_i=0;else b.external_rqgt=2;
        b.tick();b.external_rqgt=3;
        for(unsigned i=0;i<100 && !b.dut.control_oe_o;++i)b.tick();
        require(b.dut.control_oe_o,"native F1 arbitration release");++cases;
    }
    // Prefetch must stay suspended across interrupt entry even when the queue is refilling after a jump.
    for(bool mode:{true,false}){
        b.min_mode=mode;
        b.random_wait=false;
        for(unsigned delay:{0u,2u,4u,6u}){
            b.boot({0xbc,0x00,0x80,0xfb,0xeb,0xfe});
            b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
            b.set(0x400,0xf4);
            b.step(3);b.step(4);
            b.record_cycles=true;b.bus_log.clear();
            for(unsigned d=0;d<delay;++d)b.tick();
            b.dut.intr_i=1;
            for(unsigned i=0;i<500 && !b.dut.halted_o;++i)b.tick();
            require(b.dut.halted_o && b.dut.ip_o==0x401,"post-jump INTR handler did not halt");
            bool in_entry=false,saw_handler=false;
            for(auto [st,addr]:b.bus_log){
                if(st==0)in_entry=true;
                if(!in_entry)continue;
                if(st==4 && addr>=0x400 && addr<0x410){saw_handler=true;break;}
                require(st!=4,"abandoned CODE fetch during INTR entry at addr="+std::to_string(addr));
            }
            require(saw_handler,"missing INTR handler fetch");
        }
        ++cases;
        for(unsigned delay:{0u,2u,4u,6u}){
            b.boot({0xbc,0x00,0x80,0xeb,0xfe});
            b.set(0x08,0x10);b.set(0x09,0x04);b.set(0x0a,0x00);b.set(0x0b,0x00);
            b.set(0x410,0xf4);
            b.step(3);
            b.record_cycles=true;b.bus_log.clear();
            for(unsigned d=0;d<delay;++d)b.tick();
            b.dut.nmi_i=1;
            for(unsigned i=0;i<500 && !b.dut.halted_o;++i)b.tick();
            require(b.dut.halted_o && b.dut.ip_o==0x411,"post-jump NMI handler did not halt");
            bool in_entry=false,saw_handler=false;
            for(auto [st,addr]:b.bus_log){
                if(st==5 && addr==0x0008)in_entry=true;
                if(!in_entry)continue;
                if(st==4 && addr>=0x410 && addr<0x420){saw_handler=true;break;}
                require(st!=4,"abandoned CODE fetch during NMI entry at addr="+std::to_string(addr));
            }
            require(saw_handler,"missing NMI handler fetch");
        }
        ++cases;
        b.boot({0xbc,0x00,0x80,0xeb,0x00,0xcd,0x21});
        b.set(0x84,0x20);b.set(0x85,0x04);b.set(0x86,0x00);b.set(0x87,0x00);
        b.set(0x420,0xf4);
        b.step(3);b.step(5);
        b.record_cycles=true;b.bus_log.clear();
        for(unsigned i=0;i<500 && !b.dut.halted_o;++i)b.tick();
        require(b.dut.halted_o && b.dut.ip_o==0x421,"post-jump INT 21h handler did not halt");
        bool in_entry=false,saw_handler=false;
        for(auto [st,addr]:b.bus_log){
            if(st==5 && addr==0x0084)in_entry=true;
            if(!in_entry)continue;
            if(st==4 && addr>=0x420 && addr<0x430){saw_handler=true;break;}
            require(st!=4,"abandoned CODE fetch during INT 21h entry at addr="+std::to_string(addr));
        }
        require(saw_handler,"missing INT 21h handler fetch");++cases;
        b.random_wait=true;
    }
    // NMI held high across reset release must not trigger a spurious edge;
    // a subsequent 0->1 rising edge wakes HLT into vector 2.
    for(bool mode:{true,false}){
        b.min_mode=mode;
        b.reset();
        const uint8_t jump[]={0xea,0x00,0x00,0x00,0x10};
        for(unsigned i=0;i<5;++i)b.set(0xffff0+i,jump[i]);
        const uint8_t prog[]={0xbc,0x00,0x80,0xf4,0x90,0xf4};
        for(unsigned i=0;i<6;++i)b.set(0x10000+i,prog[i]);
        b.set(0x08,0x20);b.set(0x09,0x04);b.set(0x0a,0x00);b.set(0x0b,0x00);
        b.set(0x420,0x43);b.set(0x421,0xcf);
        b.dut.nmi_i=1;b.dut.reset_i=1;b.tick();b.tick();b.dut.reset_i=0;
        for(unsigned i=0;i<600 && !b.dut.halted_o;++i)b.tick();
        require(b.dut.halted_o && b.read()[9]==0x1000 && b.dut.ip_o==4 &&
            b.read()[3]==0 && b.writes.empty(),"spurious NMI on reset release");
        b.dut.nmi_i=0;for(unsigned i=0;i<4;++i)b.tick();
        b.dut.nmi_i=1;b.step(0x421);
        require(b.read()[9]==0 && b.read()[4]==0x7ffa && b.memory[0x7ffa]==4 &&
            b.memory[0x7ffc]==0x00 && b.memory[0x7ffd]==0x10,"post-reset NMI edge stack");
        b.dut.nmi_i=0;b.step(4);b.step(5);b.step(6);
        require(b.dut.halted_o && b.read()[3]==1,"post-NMI re-halt");++cases;
    }
    // Interrupting LOCK REP or LOCK WAIT in maximum mode must release LOCK# before vector/stack entry.
    b.min_mode=false;
    for(bool use_nmi:{false,true}){
        // NOP after STI so the STI shadow (assumption A7) does not cover the string.
        b.boot({0xbc,0x00,0x80,0xb9,0x00,0x10,0xbe,0x00,0x20,0xbf,0x00,0x30,0xfb,0x90,0xf0,0xf3,0xa4,0xf4});
        b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
        b.set(0x08,0x10);b.set(0x09,0x04);b.set(0x0a,0x00);b.set(0x0b,0x00);
        b.set(0x400,0xf4);b.set(0x410,0xf4);
        b.record_cycles=true;b.bus_log.clear();b.bus_lock_n.clear();
        for(unsigned i=0;i<500 && b.write_count==0;++i)b.tick();
        require(b.write_count>0 && !b.dut.lock_n_o,"native LOCK REP did not drive LOCK#");
        if(use_nmi)b.dut.nmi_i=1;else b.dut.intr_i=1;
        for(unsigned i=0;i<1000 && !b.dut.halted_o;++i)b.tick();
        require(b.dut.halted_o && b.dut.ip_o==(use_nmi ? 0x411:0x401),"LOCK REP interrupt handler did not halt");
        unsigned vec_reads=0,stack_writes=0;
        for(size_t i=0;i<b.bus_log.size();++i){
            auto [st,addr]=b.bus_log[i];
            if(st==5 && addr<(use_nmi ? 0x10u:0x100u)){require(b.bus_lock_n[i],"LOCK# still low during interrupt vector read");++vec_reads;}
            if(st==6 && addr>=0x7ff0 && addr<0x8000){require(b.bus_lock_n[i],"LOCK# still low during interrupt stack push");++stack_writes;}
        }
        require(vec_reads==2 && stack_writes==3,"missing LOCK REP interrupt vector/stack cycles");++cases;
    }
    b.boot({0xbc,0x00,0x80,0xfb,0xf0,0x9b,0xf4});
    b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
    b.set(0x400,0xf4);
    b.step(3);b.step(4);b.dut.test_n_i=1;
    for(unsigned i=0;i<30;++i)b.tick();
    require(!b.dut.lock_n_o,"native LOCK WAIT did not drive LOCK#");
    b.record_cycles=true;b.bus_log.clear();b.bus_lock_n.clear();
    b.dut.intr_i=1;
    for(unsigned i=0;i<1000 && !b.dut.halted_o;++i)b.tick();
    require(b.dut.halted_o && b.dut.ip_o==0x401,"LOCK WAIT interrupt handler did not halt");
    unsigned wait_vec=0,wait_stack=0;
    for(size_t i=0;i<b.bus_log.size();++i){
        auto [st,addr]=b.bus_log[i];
        if(st==5 && addr>=0x80 && addr<0x84){require(b.bus_lock_n[i],"LOCK# still low during WAIT vector read");++wait_vec;}
        if(st==6 && addr>=0x7ff0 && addr<0x8000){require(b.bus_lock_n[i],"LOCK# still low during WAIT stack push");++wait_stack;}
    }
    require(wait_vec==2 && wait_stack==3,"missing LOCK WAIT interrupt vector/stack cycles");++cases;
    // HLT entry issues exactly one HALT indication (max: S2:S0=011 for one
    // clock; min: one ALE without strobes) and reissues it when the bus is
    // returned after HOLD/HLDA or RQ/GT while still halted.
    for(bool mode:{true,false}){
        b.min_mode=mode;
        b.boot({0x90,0xf4});b.step(1);
        b.halt_indications=0;b.step(2);
        for(unsigned i=0;i<200;++i)b.tick();
        require(b.dut.halted_o && b.halt_indications==1,
            "HALT indications on entry="+std::to_string(b.halt_indications));
        if(mode)b.dut.hold_i=1;else b.external_rqgt=2;
        b.tick();if(!mode)b.external_rqgt=3;
        for(unsigned i=0;i<100 && b.dut.control_oe_o;++i)b.tick();
        require(!b.dut.control_oe_o,"halted CPU did not grant the bus");
        for(unsigned i=0;i<20;++i)b.tick();
        require(b.halt_indications==1,"HALT indication while bus granted");
        if(mode)b.dut.hold_i=0;else b.external_rqgt=2;
        b.tick();b.external_rqgt=3;
        for(unsigned i=0;i<100 && !b.dut.control_oe_o;++i)b.tick();
        for(unsigned i=0;i<200;++i)b.tick();
        require(b.dut.halted_o && b.halt_indications==2,
            "HALT indications after bus return="+std::to_string(b.halt_indications));
        ++cases;
    }
    // Independent T1 spacing monitor: no READY waits, a busy WAIT keeps the EU
    // from consuming, so every CODE fetch until the queue fills is eligible.
    // Spacing is measured only on bus pins (cycle starts), never on DUT phase.
    {
        const char *spacing_env=std::getenv("I8086_EXPECT_T1_SPACING");
        const unsigned expected=spacing_env ? unsigned(std::atoi(spacing_env)):4;
        for(bool mode:{true,false}){
            b.min_mode=mode;b.random_wait=false;
            b.boot({0x9b,0x90,0x90,0x90,0x90,0x90,0x90,0x90,0x90});
            b.dut.test_n_i=1;b.cycle_starts.clear();
            for(unsigned i=0;i<120;++i)b.tick();
            std::vector<uint64_t> code;
            for(auto [c,st]:b.cycle_starts){if(st==4)code.push_back(c);}
            require(code.size()>=3,"T1 spacing monitor saw too few CODE fetches");
            std::cout<<"T1 spacing 8086 "<<(mode ? "min":"max")<<":";
            for(size_t i=1;i<code.size();++i){
                std::cout<<' '<<code[i]-code[i-1];
                require(code[i]-code[i-1]==expected,"continuous CODE fetch T1 spacing "+std::to_string(code[i]-code[i-1])+" expected "+std::to_string(expected));
            }
            std::cout<<" (clocks, expected "<<expected<<")\n";
            b.dut.test_n_i=0;b.random_wait=true;++cases;
        }
    }
    // Issue 322: EU->EU direct T4->T1 through the lookahead handshake. Pairs the
    // EU can supply before T4 (second half of an odd-address word, memory or
    // I/O, read or write) must start at the minimum T1 spacing; the two INTA
    // cycles keep the datasheet's two idle clocks (T1 spacing 6); every request must take effect exactly once.
    {
        const char *eu_env=std::getenv("I8086_EXPECT_EU_SPACING");
        const unsigned expected=eu_env ? unsigned(std::atoi(eu_env)):4;
        auto run=[&](std::initializer_list<uint8_t> code,bool inta,bool measure,uint8_t status_a,unsigned total,const char *name){
            b.boot(code);b.cycle_starts.clear();
            b.set(0x201,0x34);b.set(0x202,0x12);b.set(0x400,0xf4);
            b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
            b.ports[0x21]=0x56;b.ports[0x22]=0x78;b.ordered_writes.clear();
            if(inta)b.dut.intr_i=1;
            for(unsigned i=0;i<2000 && !b.dut.halted_o;++i)b.tick();
            for(unsigned i=0;i<40;++i)b.tick();
            require(b.dut.halted_o,std::string("EU pair test did not halt: ")+name);
            std::vector<uint64_t> d;
            for(auto [c,st]:b.cycle_starts)if(st==status_a)d.push_back(c);
            require(d.size()==total,std::string(name)+": request count "+std::to_string(d.size())+" expected "+std::to_string(total));
            if(measure){
                // Intel 8086 Family User's Manual (1979) fig. 3E2: the 8086 leaves
                // two idle clocks between its two INTA cycles (T1 spacing 6).
                const unsigned want=status_a==0 ? 6:expected;
                for(size_t i=0;i+1<d.size();i+=2){
                    std::cout<<' '<<d[i+1]-d[i];
                    require(d[i+1]-d[i]==want,std::string(name)+": EU->EU T1 spacing "+std::to_string(d[i+1]-d[i])+" expected "+std::to_string(want));
                }
            }
        };
        for(bool mode:{true,false}){
            b.min_mode=mode;
            for(bool wait:{false,true}){
                b.random_wait=wait;const bool m=!wait;
                std::cout<<"EU->EU T1 spacing "<<(mode ? "min":"max")<<(wait ? " waits":" nowait")<<":";
                // MOV AX,[201h] ; HLT: odd word read pair.
                run({0xa1,0x01,0x02,0xf4},false,m,5,2,"odd read");
                require(b.read()[0]==0x1234,"odd word read value");
                // MOV AX,1234h ; MOV [301h],AX : odd word write pair.
                run({0xb8,0x34,0x12,0xa3,0x01,0x03,0xf4},false,m,6,2,"odd write");
                require(b.memory[0x301]==0x34 && b.memory[0x302]==0x12 && b.ordered_writes.size()==2,"odd word write effect once");
                // Identical bytes and a repeated identical instruction: four cycles, four effects.
                run({0xb8,0xab,0xab,0xa3,0x01,0x03,0xa3,0x01,0x03,0xf4},false,m,6,4,"identical writes");
                require(b.memory[0x301]==0xab && b.memory[0x302]==0xab && b.ordered_writes.size()==4,"identical odd writes, one effect per request");
                // OUT 21h,AX / IN AX,21h: odd port word pair, side effects counted.
                run({0xb8,0x34,0x12,0xe7,0x21,0xf4},false,m,2,2,"odd out");
                require(b.ports[0x21]==0x34 && b.ports[0x22]==0x12 && b.ordered_writes.size()==2,"odd port write effect once");
                run({0xe5,0x21,0xf4},false,m,1,2,"odd in");
                require(b.read()[0]==0x7856,"odd port read value");
                // Two interrupt acknowledges, vector 20h handler halts at 400h.
                run({0xbc,0x00,0x80,0xfb,0x90,0x90,0x90,0xf4},true,m,0,2,"inta pair");
                require(b.dut.ip_o==0x401,"INTA pair vector");
                std::cout<<'\n';++cases;
            }
            b.random_wait=true;
        }
    }
    // PR 324 review item 6: every intra-instruction EU->EU pair whose second
    // request does not depend on the first response starts directly (4 clocks
    // plus READY waits of the first). Dependent pairs (MOVS read->write) keep
    // their gap. Counted from pins; architectural results are also checked.
    {
        struct Pair{const char *name;std::initializer_list<uint8_t> code;unsigned direct,slow;};
        const Pair pairs[]={
            {"XCHG [200h],AX read->write",{0xb8,0x11,0x22,0x87,0x06,0x00,0x02,0xf4},1,0},
            {"LES BX,[200h] read->read",{0xc4,0x1e,0x00,0x02,0xf4},1,0},
            {"CALL near [200h] read->push",{0xbc,0x00,0x80,0xff,0x16,0x00,0x02},1,0},
            {"CALL far [200h] read->read->push->push",{0xbc,0x00,0x80,0xff,0x1e,0x00,0x02},3,0},
            {"CALL far direct push->push",{0xbc,0x00,0x80,0x9a,0x00,0x04,0x00,0x00},1,0},
            {"RETF pop->pop",{0xbc,0x00,0x80,0xcb},1,0},
            {"IRET pop->pop->pop",{0xbc,0x00,0x80,0xcf},2,0},
            {"INT 20h vector reads and pushes",{0xbc,0x00,0x90,0xcd,0x20},4,0},
            {"CMPSW source->destination",{0xbe,0x00,0x02,0xbf,0x00,0x03,0xa7,0xf4},1,0},
            {"REP STOSW write->write",{0xbf,0x00,0x03,0xb9,0x04,0x00,0xf3,0xab,0xf4},3,0},
            {"REP LODSW read->read",{0xbe,0x00,0x02,0xb9,0x04,0x00,0xf3,0xad,0xf4},3,0},
            {"REPE CMPSW source->destination (element repeat depends on ZF)",{0xbe,0x00,0x02,0xbf,0x00,0x02,0xb9,0x04,0x00,0xf3,0xa7,0xf4},4,3},
            {"REP MOVSW write->read (read->write dependent)",{0xbe,0x00,0x02,0xbf,0x00,0x03,0xb9,0x04,0x00,0xf3,0xa5,0xf4},3,4},
        };
        for(bool mode:{true,false}){
            b.min_mode=mode;
            for(bool wait:{false,true}){
                b.random_wait=wait;
                for(const auto &p:pairs){
                    b.boot(p.code);
                    for(unsigned a=0;a<16;++a)b.set(0x200+a,uint8_t(a==0 ? 0x00:a==1 ? 0x04:a==2 || a==3 ? 0x00:0x40+a));
                    b.set(0x8000,0x00);b.set(0x8001,0x04);b.set(0x8002,0x00);b.set(0x8003,0x00);
                    b.set(0x8004,0x02);b.set(0x8005,0xf0);
                    b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
                    b.set(0x400,0xf4);b.set(0x10400,0xf4);
                    b.eu_pairs=b.eu_direct=0;b.last_start_status=4;b.slow_pairs.clear();
                    for(unsigned i=0;i<3000 && !b.dut.halted_o;++i)b.tick();
                    require(b.dut.halted_o,std::string("independent pair test did not halt: ")+p.name);
                    uint64_t slow=0;for(const auto &[k,v]:b.slow_pairs)slow+=v;
                    require(b.eu_direct==p.direct && slow==p.slow,std::string(p.name)+(mode ? " min":" max")+
                        (wait ? " waits":" nowait")+": direct "+std::to_string(b.eu_direct)+" expected "+
                        std::to_string(p.direct)+", dependent "+std::to_string(slow)+" expected "+std::to_string(p.slow));
                }
                // Architectural spot checks on the last-run state of each kind.
                b.boot({0xb8,0x11,0x22,0x87,0x06,0x00,0x02,0xf4});b.set(0x200,0x33);b.set(0x201,0x44);
                for(unsigned i=0;i<3000 && !b.dut.halted_o;++i)b.tick();
                require(b.read()[0]==0x4433 && b.memory[0x200]==0x11 && b.memory[0x201]==0x22,"XCHG chained values");
                ++cases;
            }
            b.random_wait=true;
        }
        std::cout<<"Independent intra-instruction EU->EU pairs: all direct in both modes, with and without READY waits\n";
    }
    std::cout<<"PASS: "<<cases<<" native minimum/maximum-mode bus, prefetch, arbitration and reset scenarios\n";
}
// Issue 322 measurement. EU->EU: two consecutive bus cycles that are both EU
// transfers (not CODE); direct: second T1 exactly 4 clocks after the first plus
// the READY wait clocks of the first. Counted from pins only.
static void report_pairs(const Bench &b,const char *name){
    std::cout<<"EU-PAIRS "<<name<<": adjacent EU->EU bus cycles "<<b.eu_pairs<<", started directly (4 clocks + waits) "<<b.eu_direct<<"\n";
    if(std::getenv("I8086_PAIR_DIAG"))
        for(const auto &[k,v]:b.slow_pairs)std::cout<<"SLOW-PAIR "<<name<<": "<<k<<" x"<<v<<"\n";
}
static void bench_programs(Bench &b){
    struct P{const char *name;std::initializer_list<uint8_t> code;};
    const P programs[]={
        {"aligned word load/store x8",{0xa1,0x00,0x02,0xa3,0x00,0x03,0xa1,0x00,0x02,0xa3,0x00,0x03,0xa1,0x00,0x02,0xa3,0x00,0x03,0xa1,0x00,0x02,0xa3,0x00,0x03,0xf4}},
        {"odd word load/store x4",{0xa1,0x01,0x02,0xa3,0x01,0x03,0xa1,0x01,0x02,0xa3,0x01,0x03,0xa1,0x01,0x02,0xa3,0x01,0x03,0xa1,0x01,0x02,0xa3,0x01,0x03,0xf4}},
        {"odd word load/store, byte-aligned pairs",{0xa1,0x01,0x02,0xa1,0x03,0x02,0xa3,0x01,0x03,0xa3,0x03,0x03,0xf4}},
        {"odd port IN/OUT x4",{0xe5,0x21,0xe7,0x21,0xe5,0x21,0xe7,0x21,0xf4}},
        {"REP MOVSW 16 words, odd SI/DI",{0xbe,0x01,0x02,0xbf,0x01,0x03,0xb9,0x10,0x00,0xf3,0xa5,0xf4}},
        {"REP MOVSW 16 words, even SI/DI",{0xbe,0x00,0x02,0xbf,0x00,0x03,0xb9,0x10,0x00,0xf3,0xa5,0xf4}},
        {"PUSH/POP x4, SP odd",{0xbc,0x01,0x80,0xb8,0x34,0x12,0x50,0x58,0x50,0x58,0x50,0x58,0x50,0x58,0xf4}},
        {"hardware interrupt entry (INTA pair, vector, 3 pushes)",{0xbc,0x00,0x80,0xfb,0x90,0x90,0x90,0xf4}},
    };
    for(bool mode:{true,false}){
        b.min_mode=mode;b.random_wait=false;
        for(const auto &p:programs){
            b.boot(p.code);b.set(0x400,0xf4);
            b.set(0x80,0x00);b.set(0x81,0x04);b.set(0x82,0x00);b.set(0x83,0x00);
            const bool inta=std::string(p.name).find("interrupt")!=std::string::npos;
            b.eu_pairs=b.eu_direct=0;b.last_start_status=4;
            const auto start=b.cycles;
            if(inta)b.dut.intr_i=1;
            for(unsigned i=0;i<4000 && !b.dut.halted_o;++i)b.tick();
            require(b.dut.halted_o,std::string("bench program did not halt: ")+p.name);
            std::cout<<"BENCH "<<(mode ? "min":"max")<<" | "<<p.name<<" | clocks "<<b.cycles-start
                     <<" | EU->EU pairs "<<b.eu_pairs<<" | direct "<<b.eu_direct<<"\n";
        }
    }
    b.random_wait=true;
}
int main(int argc,char **argv){
    Verilated::commandArgs(argc,argv);
    try{
        Bench b;
        if(std::getenv("I8086_NATIVE_MAX"))b.min_mode=false;
        if(argc==2 && std::string(argv[1])=="--bench")bench_programs(b);
        else if(argc==3 && std::string(argv[1])=="--debug"){
            for(bool mode:{true,false}){b.min_mode=mode;debug_software(b,argv[2]);}
            report_pairs(b,"DEBUG.COM (min+max, random READY waits)");
        }else if(argc==3 && std::string(argv[1])=="--vectors"){vectors(b,argv[2]);report_pairs(b,"vector corpus");}
        else native_tests(b);
        b.dut.final();
    }catch(const std::exception &e){std::cerr<<"FAIL: "<<e.what()<<'\n';return 1;}
}
