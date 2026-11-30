// ALU probe: drive the combinational ALU directly with raw packed-struct
// bits and print the result (debug-only artifact).
#include "Vamd_am29027_alu.h"
#include "verilated.h"
#include <iostream>

static Vamd_am29027_alu* dut;

static void run(const char* name, unsigned long long instr) {
  dut->instr = instr;
  dut->eval();
  // alres_t = {word[63:0], single, flags[6:0], exc[5:0]}: word[k] is
  // struct bit 14+k; single/flags/exc live in the low 14 bits
  unsigned long long w0 = ((unsigned long long)(dut->res[2] & 0x3fff) << 50)
                          | ((unsigned long long)dut->res[1] << 18)
                          | (dut->res[0] >> 14);
  unsigned single = (dut->res[0] >> 13) & 1;
  unsigned flags = (dut->res[0] >> 6) & 0x7f;
  unsigned exc = dut->res[0] & 0x3f;
  std::cout << name << ": word=" << std::hex << w0 << " single=" << single
            << " flags=" << flags << " exc=" << exc << "\n" << std::dec;
}

int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  dut = new Vamd_am29027_alu;
  // instr_t packed order (MSB first): co[4:0] if sip siq sit sif ipr rpr
  // pms[3:0] qms[3:0] tms[3:0] rf rfs[2:0]. Real-layout word 0x101
  // (CO=1 add, SIT=01) = struct-order 0x08100000.
  dut->mode_i = 0;  // PFF=0 IEEE DP, RMS=0
  dut->pw = 0x4000000000000000ULL;  // R = 2.0
  dut->qw = 0x4000000000000000ULL;
  dut->tw = 0x4000000000000000ULL;
  dut->pp = 0; dut->qp = 0; dut->tp = 0;
  dut->t_ov_valid = 0;
  dut->t_ov_word = 0;
  dut->t_ov_prec = 0;
  run("pass P        ", 0x00000000ull);            // co=0: F'=P'
  run("add 2+2       ", 0x08000000ull);            // co=1, sit=0
  run("add 2+(-2)    ", 0x08100000ull);            // co=1, sit=1
  run("mul 2x2       ", 0x10000000ull);            // co=2, qms=0 -> Q=R
  run("int add 2+2   ", 0x08000020ull);            // if=1, co=1, tms=0
  dut->pw = 0x4004000000000000ULL;  // 2.5 (nonzero mantissa)
  dut->tw = 0x4004000000000000ULL;
  run("add 2.5+2.5   ", 0x08000000ull);            // expect 5.0
  dut->pw = 0x4000000000000000ULL;
  dut->tw = 0x4000000000000000ULL;
  // the case-1650 MAC: P=Q=R3=(2+3*2^-51), T override = R1=(2+2^-51):
  // co=8 (0x40000000) | mac, mode 0; expected 0x4018000000000007
  dut->pw = 0x4000000000000003ULL;
  dut->qw = 0x4000000000000003ULL;
  dut->tw = 0x4000000000000001ULL;
  dut->t_ov_valid = 1;
  dut->t_ov_word = 0x4000000000000001ULL;
  run("mac R3*R3+R1  ", 0x40000000ull);
  dut->t_ov_valid = 0;
  dut->pw = 0x4000000000000000ULL;
  dut->qw = 0x4000000000000000ULL;
  dut->tw = 0x4000000000000000ULL;
  // DEC-D MAC 0.5*0.5+(-0.5): struct-order word = co=8 (01000<<27 =
  // 0x40000000) | sit=1 (1<<20) -> 0x40100000; mode pff=1
  dut->mode_i = 1;
  run("mac dec -T    ", 0x40100000ull);
  // the case-1740 scale op: mode word 0x9001 (DEC F single, RMS=2),
  // instr real word 0x2967 (co=7 scale, if=1) -> struct order
  // (7<<27)|(1<<26) = 0x3C000000, P=Q=T=0x00000000462458af, all single
  dut->mode_i = 0x9001;
  dut->pw = 0x00000000462458afULL;
  dut->qw = 0x00000000462458afULL;
  dut->tw = 0x00000000462458afULL;
  dut->pp = 1; dut->qp = 1; dut->tp = 1;
  run("scale 2967    ", 0x3C000000ull);
  dut->pp = 0; dut->qp = 0; dut->tp = 0;
  dut->mode_i = 0;
  // integer -> FP of negative integers: struct word co=6 (6<<27) | if
  // (1<<26) | rpr (1<<16) = 0x34010000 (single result), 0x34000000 double
  dut->pw = 0; dut->qw = 0;
  for (unsigned pff = 0; pff < 4; ++pff) {
    dut->mode_i = pff;
    dut->tw = 0xFFFFFFFFFFFFFFFFULL;              // -1
    dut->tp = 0;
    run("int->fp -1 sng ", 0x34010000ull);
    run("int->fp -1 dbl ", 0x34000000ull);
    dut->tw = 0x8000000000000000ULL;              // -2^63
    run("int->fp -2^63 s", 0x34010000ull);
    run("int->fp -2^63 d", 0x34000000ull);
    dut->tw = 1;
    run("int->fp 1 dbl  ", 0x34000000ull);
  }
  dut->mode_i = 0;
  // case 1222: int add, SIF=3, P=-1 double, T=-2^63 double, single result
  dut->mode_i = 0xbeb4;
  dut->pw = 0xffffffffffffffffULL; dut->pp = 0;
  dut->qw = 0x0000000040000000ULL; dut->qp = 0;
  dut->tw = 0x8000000000000000ULL; dut->tp = 0;
  run("int add 1222  ", 0x0c09307bull);
  // case 1491: int add, SIT=1 SIF=1, P=-2^63, T=+1, single result
  dut->mode_i = 0x908c;
  dut->pw = 0x8000000000000000ULL; dut->pp = 0;
  dut->qw = 0x3122020080401001ULL; dut->qp = 0;
  dut->tw = 0x0000000000000001ULL; dut->tp = 0;
  run("int add 1491  ", 0x0c997042ull);
  // seed 0xC0FFEE case 23540: int scale, Q = DP denormal (R), T = 2^63-1
  dut->mode_i = 0x93d0;
  dut->pw = 0x0000000000001000ULL; dut->pp = 0;
  dut->qw = 0x0000000000001000ULL; dut->qp = 0;
  dut->tw = 0x7fffffffffffffffULL; dut->tp = 0;
  run("int scl 23540 ", 0x3c010011ull);
  // vector line 134: round T=const 2.0 (DEC D), fmt_res = DEC D, rms=0
  // struct word (9<<27)|(13<<24)|(1<<20)|(5<<16)|(8<<4): TMS=5 -> const 2
  dut->mode_i = 0x0001;
  dut->pw = 0; dut->pp = 0;
  dut->qw = 0; dut->qp = 0;
  dut->tw = 0x4100000000000000ULL; dut->tp = 0;
  run("round 2.0 deD ", 0x4800d156ull);
  dut->mode_i = 0;
  return 0;
}
