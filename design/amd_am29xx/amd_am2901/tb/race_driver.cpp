// RAMQD/RAMQU shift-input race regression (one slice, Q shift input wired
// to its own F0/F3 output). Each shift word reads and rewrites the same
// register, so the word written in the low phase has a different F0/F3
// from the one being shifted: Q must take the current word's bit, not the
// bit of the word the A/B latches reopen on at the rising edge.
#include "Vrace_top.h"
#include "verilated.h"
#include <cstdlib>
#include <iostream>

static Vrace_top dut;
static unsigned checks;
static void require(bool ok,const char* what,unsigned got,unsigned want){
  ++checks;
  if(!ok){std::cerr<<"FAIL "<<what<<": got "<<got<<" expected "<<want<<"\n";std::exit(1);}
}
static void word(unsigned instruction,unsigned a,unsigned b,unsigned d=0,unsigned fill=0){
  dut.instruction_i=instruction;dut.a_i=a;dut.b_i=b;dut.d_i=d;dut.cn_i=0;
  dut.ram0_i=fill&1;dut.ram3_i=fill&1;dut.eval();
}
static void cycle(){dut.cp_i=0;dut.eval();dut.cp_i=1;dut.eval();}
// Instruction fields: dest<<6 | function<<3 | source. Function 3 is OR.
enum {QREG=0,NOP=1,RAMF=3,RAMQD=4,RAMQU=6,ZQ=2,ZB=3,DZ=7,OR=3};
static unsigned ins(unsigned dest,unsigned src){return (dest<<6)|(OR<<3)|src;}
static void set_reg(unsigned b,unsigned value){word(ins(RAMF,DZ),0,b,value);cycle();}
static void set_q(unsigned value){word(ins(QREG,DZ),0,0,value);cycle();}
static unsigned read_reg(unsigned a){word(ins(NOP,4),a,0);return dut.y_o;} // source ZA
static unsigned read_q(){word(ins(NOP,ZQ),0,0);return dut.y_o;}

int main(int argc,char** argv){
  Verilated::commandArgs(argc,argv);
  dut.cp_i=1;word(ins(NOP,DZ),0,0);
  // Every register value and Q value, both directions, two consecutive
  // shift words (the second starts from the word the first one wrote).
  for(unsigned value=0;value<16;value++)for(unsigned q0=0;q0<16;q0++)for(unsigned fill=0;fill<2;fill++){
    // RAMQD: F=B; RAM<-{fill,F[3:1]}, Q<-{F0,Q[3:1]}.
    set_reg(5,value);set_q(q0);
    unsigned r=value,q=q0;
    for(unsigned step=0;step<2;step++){
      word(ins(RAMQD,ZB),0,5,0,fill);
      require(dut.y_o==r,"RAMQD F before edge",dut.y_o,r);
      cycle();
      q=((r&1)<<3)|(q>>1); r=(fill<<3)|(r>>1);
      require(read_q()==q,"RAMQD Q15<-F0 of the current word",read_q(),q);
      require(read_reg(5)==r,"RAMQD RAM down shift",read_reg(5),r);
    }
    // RAMQU: F=B; RAM<-{F[2:0],fill}, Q<-{Q[2:0],F3}.
    set_reg(6,value);set_q(q0);
    r=value;q=q0;
    for(unsigned step=0;step<2;step++){
      word(ins(RAMQU,ZB),0,6,0,fill);
      require(dut.y_o==r,"RAMQU F before edge",dut.y_o,r);
      cycle();
      q=((q<<1)&15)|(r>>3); r=((r<<1)&15)|fill;
      require(read_q()==q,"RAMQU Q0<-F3 of the current word",read_q(),q);
      require(read_reg(6)==r,"RAMQU RAM up shift",read_reg(6),r);
    }
  }
  std::cout<<"TEST PASSED: RAMQD/RAMQU shift-input race, "<<checks<<" checks\n";
  dut.final();
}
