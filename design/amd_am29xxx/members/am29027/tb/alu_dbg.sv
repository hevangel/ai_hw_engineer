// Debug TB: drive the ALU and display internal decode/encode state via
// hierarchical references (debug-only artifact).
`timescale 1ns/1ps
module alu_dbg;
  import amd_am29027_pkg::*;
  logic [63:0] pw, qw, tw;
  logic pp, qp, tp;
  logic t_ov_valid;
  logic [63:0] t_ov_word;
  logic t_ov_prec;
  modealu_t mode_i;
  instr_t instr;
  alres_t res;

  amd_am29027_alu u (
    .instr(instr), .mode_i(mode_i), .pw(pw), .qw(qw), .tw(tw),
    .pp(pp), .qp(qp), .tp(tp),
    .t_ov_valid(t_ov_valid), .t_ov_word(t_ov_word), .t_ov_prec(t_ov_prec),
    .res(res)
  );

  task run(input [31:0] w, input string name);
    begin
      instr = w;
      #1;
      $display("%s: co=%0d sit=%0d | P.kind=%0d P.exp=%0d P.frac=%h | res=%h flags=%b exc=%b | fmt_res=%0d",
               name, u.instr.co, u.instr.sit, u.P.kind, u.P.exp, u.P.frac,
               res.word, res.flags, res.exc, u.fmt_res);
    end
  endtask

  initial begin
    pw = 64'h4000000000000000; qw = 64'h4000000000000000; tw = 64'h4000000000000000;
    pp = 0; qp = 0; tp = 0;
    t_ov_valid = 0; t_ov_word = 0; t_ov_prec = 0;
    mode_i = '0;
    run(32'h00000000, "passP ");
    run(32'h08000000, "add   ");
    run(32'h08100000, "addT- ");
    run(32'h10000000, "mul   ");
    $finish;
  end
endmodule
