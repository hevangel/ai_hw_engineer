// Minimal main for the hierarchical debug TB (debug-only artifact).
#include "Valu_dbg.h"
#include "verilated.h"
int main(int argc, char** argv) {
  Verilated::commandArgs(argc, argv);
  Valu_dbg* dut = new Valu_dbg;
  dut->eval();
  while (!Verilated::gotFinish()) dut->eval();
  dut->final();
  delete dut;
  return 0;
}
