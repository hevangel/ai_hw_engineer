`timescale 1ns / 1ps
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_timers_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    input  logic [1:0]  tmr_in_i,
    output logic [1:0]  tmr_out_o,
    output logic [2:0]  tmr_irq_pulse_o,
    output logic        t2_mc_pulse_o,
    output logic [15:0] t0_cnt_o, t0_cmpa_o, t0_cmpb_o, t0_con_o,
    output logic [15:0] t1_cnt_o, t1_cmpa_o, t1_cmpb_o, t1_con_o,
    output logic [15:0] t2_cnt_o, t2_cmpa_o, t2_con_o
);
  intel_80186_timers dut (.clk_en(1'b1), .*);

  logic [1:0] ref_div4;
  logic past_valid = 1'b0;
  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    if (!past_valid) assume (!rst_n);
    if (!rst_n) ref_div4 <= 2'd0;
    else        ref_div4 <= ref_div4 + 2'd1;
    if (past_valid && !$past(rst_n)) begin
      assert (t0_con_o == 16'h0002 && t1_con_o == 16'h0002 && t2_con_o == 16'h0000);
      assert (tmr_out_o == 2'b11);
      assert (t0_cnt_o == 16'd0 && t1_cnt_o == 16'd0 && t2_cnt_o == 16'd0);
    end
    if (past_valid && rst_n) begin
      // Reserved/hardwired Timer control bits remain 0
      assert (t0_con_o[14] == 1'b0 && t0_con_o[11:6] == 6'd0);
      assert (t1_con_o[14] == 1'b0 && t1_con_o[11:6] == 6'd0);
      assert (t2_con_o[14] == 1'b0 && t2_con_o[12:6] == 7'd0 && t2_con_o[4:1] == 4'd0);
      // ALT=0 clears RIU
      if (!t0_con_o[1]) assert (!t0_con_o[12]);
      if (!t1_con_o[1]) assert (!t1_con_o[12]);
    end
    if (past_valid && rst_n && $past(rst_n)) begin
      // EN cannot transition 0->1 when CPU writes T*CON without INH=1
      if ($past(pcb_wr_i && pcb_word_addr_i == PCB_W_T0CON && !(pcb_be_i[1] && pcb_wdata_i[14])))
        assert (t0_con_o[15] == 1'b0 || $past(t0_con_o[15]));
      if ($past(pcb_wr_i && pcb_word_addr_i == PCB_W_T1CON && !(pcb_be_i[1] && pcb_wdata_i[14])))
        assert (t1_con_o[15] == 1'b0 || $past(t1_con_o[15]));
      if ($past(pcb_wr_i && pcb_word_addr_i == PCB_W_T2CON && !(pcb_be_i[1] && pcb_wdata_i[14])))
        assert (t2_con_o[15] == 1'b0 || $past(t2_con_o[15]));
      // Sticky MC bit never self-clears without CPU write
      if ($past(t0_con_o[5] && !(pcb_wr_i && pcb_word_addr_i == PCB_W_T0CON && pcb_be_i[0])))
        assert (t0_con_o[5]);
      // Timer 2 CMPA==0 full 16-bit wrap inductive check
      if ($past(t2_con_o[15] && (t2_cnt_o == 16'hFFFF) && (t2_cmpa_o == 16'h0000) &&
                !(pcb_wr_i && (pcb_word_addr_i == PCB_W_T2CNT || pcb_word_addr_i == PCB_W_T2CMPA || pcb_word_addr_i == PCB_W_T2CON))) &&
          $past(ref_div4 == 2'd3)) begin
        assert (t2_cnt_o == 16'h0000 && t2_con_o[5]);
      end
    end

    cover (past_valid && rst_n && t0_con_o[5] && !t0_con_o[1] && tmr_irq_pulse_o[0]);
    cover (past_valid && rst_n && t0_con_o[1] && t0_con_o[12] && !tmr_out_o[0]);
    cover (past_valid && rst_n && t2_mc_pulse_o && tmr_irq_pulse_o[2]);
    cover (past_valid && rst_n && t1_con_o[5] && t1_con_o[3]);  // T1 prescaled by T2
  end
endmodule
