`timescale 1ns/1ps
module tb;
  logic a_i, b_i, y_o;
  audit_and dut (.*);
  initial begin
    a_i = 0; b_i = 0; #1; assert (y_o == 0) else $fatal(1, "00");
    a_i = 1; b_i = 0; #1; assert (y_o == 0) else $fatal(1, "10");
    a_i = 1; b_i = 1; #1; assert (y_o == 1) else $fatal(1, "11");
`ifdef AUDIT_FST
    $dumpfile("audit.fst");
`else
    $dumpfile("audit.vcd");
`endif
    $dumpvars(0, tb);
    a_i = 0; #1; a_i = 1; #1;
    $display("AUDIT PASS"); $finish;
  end
endmodule
