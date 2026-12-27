// Self-checking unit testbench for ibm_s360_tomasulo_fp (Model 91/95/195 Tomasulo OOO FP).
//
// Proves:
//   1. Out-of-order completion: independent ADR F4,F6 finishes BEFORE long DDR F0,F2!
//   2. RAW hazard via CDB forwarding: dependent ADR F4,F0 waits for DDR F0,F2 CDB broadcast.
//   3. WAR hazard elimination: overwriting F2 with ADR F2,F6 while DDR F0,F2 is in flight
//      does NOT corrupt DDR F0,F2.
//   4. WAW hazard elimination: issuing two writes to F0 ensures the later write wins in FLR0.
`timescale 1ns/1ps

module tb_ibm_s360_tomasulo_fp;

  `include "ibm_s360_defs.svh"

  logic clk = 1'b0;
  always #5 clk = ~clk;

  logic         rst_n = 1'b0;
  logic         issue_valid = 1'b0;
  logic         issue_ready;
  logic [3:0]   issue_op = 4'd0;
  logic         issue_is_long = 1'b1;
  logic [1:0]   issue_dst = 2'd0;
  logic [1:0]   issue_src1 = 2'd0;
  logic [1:0]   issue_src2 = 2'd0;
  logic         issue_use_imm = 1'b0;
  logic [63:0]  issue_imm_b = 64'd0;
  logic         load_we = 1'b0;
  logic [1:0]   load_idx = 2'd0;
  logic [63:0]  load_data = 64'd0;

  logic         cdb_valid;
  logic [2:0]   cdb_tag;
  logic [63:0]  cdb_data;
  logic         all_idle;
  logic [255:0] flr_dbg;

  ibm_s360_tomasulo_fp dut (
      .clk           (clk),
      .rst_n         (rst_n),
      .issue_valid   (issue_valid),
      .issue_ready   (issue_ready),
      .issue_op      (issue_op),
      .issue_is_long (issue_is_long),
      .issue_dst     (issue_dst),
      .issue_src1    (issue_src1),
      .issue_src2    (issue_src2),
      .issue_use_imm (issue_use_imm),
      .issue_imm_b   (issue_imm_b),
      .load_we       (load_we),
      .load_idx      (load_idx),
      .load_data     (load_data),
      .cdb_valid     (cdb_valid),
      .cdb_tag       (cdb_tag),
      .cdb_data      (cdb_data),
      .all_idle      (all_idle),
      .flr_dbg       (flr_dbg)
  );

  int checks = 0, errors = 0;
  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  task automatic preload(input logic [1:0] idx, input logic [63:0] val);
    load_we = 1'b1; load_idx = idx; load_data = val;
    @(posedge clk); #1; load_we = 1'b0;
  endtask

  task automatic issue(input logic [3:0] op, input logic [1:0] dst,
                       input logic [1:0] s1, input logic [1:0] s2);
    while (!issue_ready) @(posedge clk);
    issue_valid = 1'b1; issue_op = op; issue_is_long = 1'b1;
    issue_dst = dst; issue_src1 = s1; issue_src2 = s2; issue_use_imm = 1'b0;
    @(posedge clk); #1;
    issue_valid = 1'b0;
  endtask

  // Track CDB completion order
  logic [2:0] cdb_log [0:7];
  int         cdb_cnt = 0;
  always @(posedge clk) begin
    if (rst_n && cdb_valid && cdb_cnt < 8) begin
      cdb_log[cdb_cnt] <= cdb_tag;
      cdb_cnt <= cdb_cnt + 1;
    end
  end

  initial begin
    rst_n = 1'b0;
    repeat (2) @(posedge clk);
    rst_n = 1'b1;
    @(posedge clk);

    // Preload FLRs (HFP long):
    //   F0 = 6.0 (4160_0000_0000_0000)
    //   F2 = 2.0 (4120_0000_0000_0000)
    //   F4 = 1.0 (4110_0000_0000_0000)
    //   F6 = 3.0 (4130_0000_0000_0000)
    preload(2'd0, 64'h4160_0000_0000_0000);
    preload(2'd1, 64'h4120_0000_0000_0000);
    preload(2'd2, 64'h4110_0000_0000_0000);
    preload(2'd3, 64'h4130_0000_0000_0000);

    // Issue textbook Model 91 OOO + RAW + WAR sequence:
    //   I1: DDR F0, F2  -> 6.0 / 2.0 = 3.0 (tag 4, ~58 cycles)
    //   I2: ADR F4, F6  -> 1.0 + 3.0 = 4.0 (tag 1, independent -> finishes FIRST OOO!)
    //   I3: ADR F2, F6  -> 2.0 + 3.0 = 5.0 (tag 2, WAR on F2 -> finishes SECOND OOO, must NOT corrupt I1!)
    //   I4: ADR F4, F0  -> 4.0 + 3.0 = 7.0 (tag 3, RAW on I1 F0 & I2 F4 -> waits for CDB tag 4!)
    issue(FPU_DIV,  2'd0, 2'd0, 2'd1); // I1: F0 = 3.0 (tag 4)
    issue(FPU_ADDN, 2'd2, 2'd2, 2'd3); // I2: F4 = 4.0 (tag 1)
    issue(FPU_ADDN, 2'd1, 2'd1, 2'd3); // I3: F2 = 5.0 (tag 2, WAR on I1's src2 F2)
    issue(FPU_ADDN, 2'd2, 2'd2, 2'd0); // I4: F4 = 7.0 (tag 3, RAW on I1 F0)

    repeat (120) @(posedge clk);
    check(all_idle, "Tomasulo engine drained all 4 instructions");
    check(cdb_cnt == 4, "Exactly 4 CDB broadcasts occurred");
    check(cdb_log[0] == 3'd1, "Out-of-order: I2 (ADR F4,F6, tag 1) completed BEFORE I1 (DDR, tag 4)");
    check(cdb_log[1] == 3'd2, "Out-of-order + WAR: I3 (ADR F2,F6, tag 2) completed BEFORE I1 (DDR, tag 4)");
    check(cdb_log[2] == 3'd4, "I1 (DDR F0,F2, tag 4) completed third");
    check(cdb_log[3] == 3'd3, "RAW dependency: I4 (ADR F4,F0, tag 3) completed AFTER DDR broadcast");

    check(flr_dbg[63:0]    === 64'h4130_0000_0000_0000, "FLR0 = 3.0 (DDR unaffected by WAR on F2)");
    check(flr_dbg[127:64]  === 64'h4150_0000_0000_0000, "FLR2 = 5.0 (WAR write succeeded)");
    check(flr_dbg[191:128] === 64'h4170_0000_0000_0000, "FLR4 = 7.0 (RAW forwarded 3.0 + 4.0)");

    // WAW test: issue slow DDR F0, F2 (3.0 / 5.0) then fast ADR F0, F6 (3.0 + 3.0 = 6.0)
    // Later instruction (ADR -> 6.0) MUST win in FLR0 even though DDR completes later!
    issue(FPU_DIV,  2'd0, 2'd0, 2'd1); // slow write to F0
    issue(FPU_ADDN, 2'd0, 2'd3, 2'd3); // fast write to F0: 3.0 + 3.0 = 6.0
    repeat (100) @(posedge clk);
    check(all_idle, "WAW sequence drained");
    check(flr_dbg[63:0] === 64'h4160_0000_0000_0000, "WAW hazard: later ADR (6.0) won over slower DDR in FLR0");

    if (errors == 0) begin
      $display("IBM S360 M19 TOMASULO FP TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 M19 TOMASULO FP TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "tomasulo testbench failures");
    end
  end

endmodule
