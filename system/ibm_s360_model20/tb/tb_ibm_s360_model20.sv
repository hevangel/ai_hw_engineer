// Self-checking system testbench for IBM System/360 Model 20 (2020).
`timescale 1ns/1ps

module tb_ibm_s360_model20;

  logic clk;
  initial clk = 1'b0;
  always #5 clk = ~clk;

  logic        rst_n;
  logic        panel_sys_reset_pulse, panel_start_pulse, panel_stop_pulse, panel_store_btn;
  logic [15:0] panel_addr;
  logic [7:0]  panel_data_in, panel_data_out;
  logic        lamp_system, lamp_manual, lamp_wait, lamp_check;
  logic [31:0] psw, insn_count;
  logic [15:0] gpr_r8, gpr_r9, gpr_r10, gpr_r11, gpr_r12, gpr_r13, gpr_r14, gpr_r15;

  logic        mfcm_online, mfcm_rd_pulse, prt2203_online, prt2203_valid;
  logic [7:0]  mfcm_rx_data, prt2203_data;

  // Simulated 2560 MFCM hopper & 2203 printer capture
  logic [7:0] card_buf [0:7];
  int         card_idx;
  logic [7:0] prt_buf [0:15];
  int         prt_cnt;

  assign mfcm_rx_data = (card_idx < 8) ? card_buf[card_idx] : 8'h40;
  always_ff @(posedge clk) begin
    if (!rst_n) begin
      card_idx <= 0;
      prt_cnt  <= 0;
    end else begin
      if (mfcm_rd_pulse) card_idx <= card_idx + 1;
      if (prt2203_valid) begin
        if (prt_cnt < 16) prt_buf[prt_cnt] <= prt2203_data;
        prt_cnt <= prt_cnt + 1;
      end
    end
  end

  ibm_s360_model20 #(.MEM_BYTES(16384)) dut (
      .clk                   (clk),
      .rst_n                 (rst_n),
      .panel_sys_reset_pulse (panel_sys_reset_pulse),
      .panel_start_pulse     (panel_start_pulse),
      .panel_stop_pulse      (panel_stop_pulse),
      .panel_addr            (panel_addr),
      .panel_data_in         (panel_data_in),
      .panel_store_btn       (panel_store_btn),
      .panel_data_out        (panel_data_out),
      .lamp_system           (lamp_system),
      .lamp_manual           (lamp_manual),
      .lamp_wait             (lamp_wait),
      .lamp_check            (lamp_check),
      .psw                   (psw),
      .insn_count            (insn_count),
      .gpr_r8                (gpr_r8),
      .gpr_r9                (gpr_r9),
      .gpr_r10               (gpr_r10),
      .gpr_r11               (gpr_r11),
      .gpr_r12               (gpr_r12),
      .gpr_r13               (gpr_r13),
      .gpr_r14               (gpr_r14),
      .gpr_r15               (gpr_r15),
      .mfcm_online           (mfcm_online),
      .mfcm_rx_data          (mfcm_rx_data),
      .mfcm_rd_pulse         (mfcm_rd_pulse),
      .prt2203_online        (prt2203_online),
      .prt2203_valid         (prt2203_valid),
      .prt2203_data          (prt2203_data)
  );

  int checks = 0, errors = 0;
  task automatic check(input bit cond, input string msg);
    checks++;
    if (!cond) begin
      $display("FAIL: %0s", msg);
      errors++;
    end
  endtask

  task automatic panel_store_byte(input logic [15:0] addr, input logic [7:0] val);
    panel_addr = addr; panel_data_in = val; panel_store_btn = 1'b1;
    @(posedge clk); #1;
    panel_store_btn = 1'b0;
  endtask

  task automatic panel_store_w(input logic [15:0] addr, input logic [31:0] val);
    panel_store_byte(addr,          val[31:24]);
    panel_store_byte(addr + 16'd1,  val[23:16]);
    panel_store_byte(addr + 16'd2,  val[15:8]);
    panel_store_byte(addr + 16'd3,  val[7:0]);
  endtask

  task automatic panel_store_h(input logic [15:0] addr, input logic [15:0] val);
    panel_store_byte(addr,         val[15:8]);
    panel_store_byte(addr + 16'd1, val[7:0]);
  endtask

  initial begin
    rst_n = 1'b0;
    panel_sys_reset_pulse = 1'b0; panel_start_pulse = 1'b0; panel_stop_pulse = 1'b0;
    panel_store_btn = 1'b0; panel_addr = 16'd0; panel_data_in = 8'd0;
    mfcm_online = 1'b1; prt2203_online = 1'b1;
    card_buf[0] = 8'hD4; // 'M'
    card_buf[1] = 8'hF2; // '2'
    card_buf[2] = 8'hF0; // '0'
    for (int i = 3; i < 8; i++) card_buf[i] = 8'h40;

    repeat (3) @(posedge clk); #1;
    rst_n = 1'b1;

    check(lamp_manual && !lamp_system, "2020 powers up in MANUAL state");

    // Load Model 20 program via 2020 panel STORE buttons!
    panel_store_w(16'h0200, 32'h0020_0000); // Wait PSW
    panel_store_h(16'h0210, 16'h0019);      // 25
    panel_store_h(16'h0212, 16'h0011);      // 17
    panel_store_w(16'h0000, 32'h47F0_0030); // BC 15,0x0030
    panel_store_w(16'h0030, 32'h4180_0210); // LA R8,0x0210
    panel_store_w(16'h0034, 32'h4890_8000); // LH R9,0(R8)  -> 25
    panel_store_w(16'h0038, 32'h4A90_8002); // AH R9,2(R8)  -> 42
    panel_store_w(16'h003C, 32'h4DE0_0100); // BAS R14,0x0100
    panel_store_w(16'h0040, 32'h9CD4_000E); // Write 'M' to 2203 printer
    panel_store_w(16'h0044, 32'h9CF2_000E); // Write '2' to 2203 printer
    panel_store_w(16'h0048, 32'h9CF0_000E); // Write '0' to 2203 printer
    panel_store_w(16'h004C, 32'h9D00_000C); // Read 'M' from 2560 MFCM into R8[7:0]
    panel_store_w(16'h0050, 32'h8200_0200); // LPSW Wait

    // Subroutine at 0x0100: R10 = R9 + R9 = 84
    panel_store_h(16'h0100, 16'h18A9);
    panel_store_h(16'h0102, 16'h1AA9);
    panel_store_h(16'h0104, 16'h07FE);

    // Panel display readback check
    panel_addr = 16'h0210; #1;
    check(panel_data_out == 8'h00, "2020 panel display reads stored high byte");
    panel_addr = 16'h0211; #1;
    check(panel_data_out == 8'h19, "2020 panel display reads stored low byte 0x19");

    // Press START
    panel_start_pulse = 1'b1; @(posedge clk); #1; panel_start_pulse = 1'b0;
    for (int c = 0; c < 4000; c++) begin
      @(posedge clk);
      if (lamp_wait || lamp_check) break;
    end
    #1;

    check(lamp_wait && !lamp_check, "Model 20 completed program into Wait state");
    check(gpr_r9 == 16'd42, "16-bit halfword arithmetic R9 = 42");
    check(gpr_r10 == 16'd84 && gpr_r14 == 16'h0040, "BAS/BCR subroutine R10 = 84, R14 = 0x0040");
    check(prt_cnt == 3 && prt_buf[0] == 8'hD4 && prt_buf[1] == 8'hF2 && prt_buf[2] == 8'hF0, "2203 printer captured 'M20'");
    check(gpr_r8[7:0] == 8'hD4 && card_idx == 1, "2560 MFCM read byte 'M' into R8");
    check(insn_count == 32'd13, "Exact 13 instructions retired");

    // Test STOP & SYSTEM RESET
    panel_sys_reset_pulse = 1'b1; @(posedge clk); #1; panel_sys_reset_pulse = 1'b0; #1;
    check(lamp_manual && psw == 32'h0 && gpr_r9 == 16'd0, "SYSTEM RESET clears PSW/GPRs and enters MANUAL");

    if (errors == 0) begin
      $display("IBM S360 MODEL 20 SYSTEM TESTS PASSED (%0d checks)", checks);
      $finish;
    end else begin
      $display("IBM S360 MODEL 20 SYSTEM TESTS FAILED: %0d error(s) in %0d checks", errors, checks);
      $fatal(1, "Model 20 system testbench failures");
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic _unused_ok;
  assign _unused_ok = &{1'b0, gpr_r8[15:8], gpr_r11, gpr_r12, gpr_r13, gpr_r15};
  /* verilator lint_on UNUSEDSIGNAL */

endmodule
