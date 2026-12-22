`timescale 1ns/1ps
// Shift-pin race fixture: one native slice whose Q shift input is wired to
// its own RAM shift output, as a slice chain wires Q15 to F0 (RAMQD) or Q0
// to F3 (RAMQU). The wire has no delay, so Q's rising edge and the A/B read
// latches reopening on the RAM word just written meet in one evaluation.
module race_top (
    input logic cp_i,
    input logic [8:0] instruction_i,
    input logic [3:0] a_i, b_i, d_i,
    input logic cn_i,
    input logic ram0_i, ram3_i,
    output logic [3:0] y_o,
    output logic ram0_o, ram3_o,
    output logic q0_o, q3_o,
    output logic [3:0] shift_enabled_o,
    output logic y_oe_o, cn4_o, p_n_o, g_n_o, ovr_o, f3_o, zero_o
);
  amd_am2901 dut (.cp_i(cp_i),.instruction_i(instruction_i),.a_i(a_i),.b_i(b_i),.d_i(d_i),
      .cn_i(cn_i),.oe_n_i(1'b0),.ram0_i(ram0_i),.ram3_i(ram3_i),
      .q0_i(ram3_o),.q3_i(ram0_o),.y_o(y_o),.y_oe_o(y_oe_o),
      .ram0_o(ram0_o),.ram3_o(ram3_o),.q0_o(q0_o),.q3_o(q3_o),
      .ram0_oe_o(shift_enabled_o[0]),.ram3_oe_o(shift_enabled_o[1]),
      .q0_oe_o(shift_enabled_o[2]),.q3_oe_o(shift_enabled_o[3]),
      .cn4_o(cn4_o),.p_n_o(p_n_o),.g_n_o(g_n_o),.ovr_o(ovr_o),.f3_o(f3_o),.zero_o(zero_o));
endmodule
