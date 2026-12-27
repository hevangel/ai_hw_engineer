`timescale 1ns/1ps
module audit_and (
  input logic a_i,
  input logic b_i,
  output logic y_o
);
  assign y_o = a_i & b_i;
endmodule
