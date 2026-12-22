`timescale 1ns / 1ps
// Intel 80186/80188 Programmable Timer Unit: Timers 0, 1, and 2 (PCB 50h–66h).
// Base internal tick = CLKOUT / 4. Timers 0/1 reset ALT=1 (TMR OUT HIGH);
// Timer 2 hardwires ALT=EXT=P=RTG=RIU=0 and feeds prescale/TDRQ on maxcount.
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_timers (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        rst_n,
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    input  logic [1:0]  tmr_in_i,
    output logic [1:0]  tmr_out_o,
    output logic [2:0]  tmr_irq_pulse_o,
    output logic        t2_mc_pulse_o,
    output logic [15:0] t0_cnt_o,  t0_cmpa_o, t0_cmpb_o, t0_con_o,
    output logic [15:0] t1_cnt_o,  t1_cmpa_o, t1_cmpb_o, t1_con_o,
    output logic [15:0] t2_cnt_o,  t2_cmpa_o, t2_con_o
);

  logic [15:0] cnt[0:2], cmpa[0:2], cmpb[0:1], con[0:2];
  logic [1:0] prescale_div4;
  logic div4_tick;
  logic [1:0] tmr_in_q, tmr_in_prev, rtg_armed, tin_rise;
  logic [1:0] alt_pulse_low;

  logic [15:0] t2_next_cnt;
  logic t2_step, t2_tc_hit;
  logic [1:0] t01_step, t01_tc_hit, t01_retrig;
  logic [15:0] t01_limit[0:1], t01_next_cnt[0:1];

  function automatic logic [15:0] merge_bytes(
      input logic [15:0] old_val,
      input logic [15:0] new_val,
      input logic [1:0]  be
  );
    merge_bytes = {be[1] ? new_val[15:8] : old_val[15:8], be[0] ? new_val[7:0] : old_val[7:0]};
  endfunction

  assign t0_cnt_o  = cnt[0];  assign t0_cmpa_o = cmpa[0]; assign t0_cmpb_o = cmpb[0]; assign t0_con_o = con[0];
  assign t1_cnt_o  = cnt[1];  assign t1_cmpa_o = cmpa[1]; assign t1_cmpb_o = cmpb[1]; assign t1_con_o = con[1];
  assign t2_cnt_o  = cnt[2];  assign t2_cmpa_o = cmpa[2]; assign t2_con_o  = con[2];

  assign div4_tick = (prescale_div4 == 2'd3);
  assign tin_rise  = tmr_in_q & ~tmr_in_prev;

  always_comb begin
    // Timer 2 ticks purely on CLKOUT/4 when enabled.
    t2_step = con[2][15] && div4_tick;
    t2_next_cnt = cnt[2] + 16'd1;
    t2_tc_hit = t2_step && (t2_next_cnt == cmpa[2]);

    // Timers 0 and 1
    for (int i = 0; i < 2; i++) begin
      t01_retrig[i] = con[i][15] && !con[i][2] && !con[i][3] && con[i][4] && tin_rise[i];
      t01_step[i] = 1'b0;
      if (con[i][15]) begin
        if (con[i][2])        t01_step[i] = tin_rise[i];                  // EXT=1: external rising edge
        else if (con[i][3])   t01_step[i] = t2_tc_hit;                    // P=1: Timer 2 prescaled
        else if (!con[i][4])  t01_step[i] = div4_tick && tmr_in_q[i];     // RTG=0: gated by TMR IN HIGH
        else                  t01_step[i] = div4_tick && rtg_armed[i] && !tin_rise[i];
      end
      t01_limit[i] = (con[i][1] && con[i][12]) ? cmpb[i] : cmpa[i];
      t01_next_cnt[i] = cnt[i] + 16'd1;
      t01_tc_hit[i] = t01_step[i] && (t01_next_cnt[i] == t01_limit[i]);
    end
  end

  assign t2_mc_pulse_o = clk_en && t2_tc_hit;
  assign tmr_irq_pulse_o[0] = clk_en && t01_tc_hit[0] && con[0][13];
  assign tmr_irq_pulse_o[1] = clk_en && t01_tc_hit[1] && con[1][13];
  assign tmr_irq_pulse_o[2] = clk_en && t2_tc_hit && con[2][13];

  // Timer outputs: ALT=1 drives HIGH during Maxcount A (RIU=0) and LOW during B (RIU=1).
  // ALT=0 drives HIGH except for a 1-CLKOUT active-low pulse upon terminal count.
  assign tmr_out_o[0] = con[0][1] ? !con[0][12] : !alt_pulse_low[0];
  assign tmr_out_o[1] = con[1][1] ? !con[1][12] : !alt_pulse_low[1];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      prescale_div4 <= 2'd0;
      tmr_in_q      <= 2'b11;
      tmr_in_prev   <= 2'b11;
      rtg_armed     <= 2'b00;
      alt_pulse_low <= 2'b00;
      for (int i = 0; i < 3; i++) begin
        cnt[i]  <= 16'h0000;
        cmpa[i] <= 16'h0000;
        con[i]  <= (i < 2) ? 16'h0002 : 16'h0000;  // T0/T1 ALT=1 -> TMR OUT HIGH
      end
      cmpb[0] <= 16'h0000;
      cmpb[1] <= 16'h0000;
    end else if (clk_en) begin
      prescale_div4 <= prescale_div4 + 2'd1;
      tmr_in_prev   <= tmr_in_q;
      tmr_in_q      <= tmr_in_i;
      alt_pulse_low <= 2'b00;

      // Timer 2 progression
      if (t2_tc_hit) begin
        cnt[2] <= 16'h0000;
        con[2][5] <= 1'b1;  // MC sticky
        if (!con[2][0]) con[2][15] <= 1'b0;  // Single-shot CONT=0 stops EN
      end else if (t2_step) begin
        cnt[2] <= t2_next_cnt;
      end

      // Timers 0 and 1 progression
      for (int i = 0; i < 2; i++) begin
        if (t01_retrig[i]) begin
          cnt[i] <= 16'h0000;
          rtg_armed[i] <= 1'b1;
        end else if (t01_tc_hit[i]) begin
          cnt[i] <= 16'h0000;
          con[i][5] <= 1'b1;  // MC sticky
          if (con[i][1]) begin
            // ALT=1: alternate A -> B -> (done or A)
            if (!con[i][12]) begin
              con[i][12] <= 1'b1;  // Switch to Maxcount B
            end else begin
              con[i][12] <= 1'b0;  // Return to Maxcount A
              if (!con[i][0]) begin
                con[i][15] <= 1'b0;
                rtg_armed[i] <= 1'b0;
              end
            end
          end else begin
            // ALT=0: 1-CLKOUT LOW pulse on TMR OUT
            alt_pulse_low[i] <= 1'b1;
            if (!con[i][0]) begin
              con[i][15] <= 1'b0;
              rtg_armed[i] <= 1'b0;
            end
          end
        end else if (t01_step[i]) begin
          cnt[i] <= t01_next_cnt[i];
        end
        if (!con[i][15]) rtg_armed[i] <= 1'b0;
      end

      // CPU writes take explicit precedence over background counter updates.
      if (pcb_wr_i) begin
        case (pcb_word_addr_i)
          PCB_W_T0CNT:  cnt[0]  <= merge_bytes(cnt[0],  pcb_wdata_i, pcb_be_i);
          PCB_W_T0CMPA: cmpa[0] <= merge_bytes(cmpa[0], pcb_wdata_i, pcb_be_i);
          PCB_W_T0CMPB: cmpb[0] <= merge_bytes(cmpb[0], pcb_wdata_i, pcb_be_i);
          PCB_W_T1CNT:  cnt[1]  <= merge_bytes(cnt[1],  pcb_wdata_i, pcb_be_i);
          PCB_W_T1CMPA: cmpa[1] <= merge_bytes(cmpa[1], pcb_wdata_i, pcb_be_i);
          PCB_W_T1CMPB: cmpb[1] <= merge_bytes(cmpb[1], pcb_wdata_i, pcb_be_i);
          PCB_W_T2CNT:  cnt[2]  <= merge_bytes(cnt[2],  pcb_wdata_i, pcb_be_i);
          PCB_W_T2CMPA: cmpa[2] <= merge_bytes(cmpa[2], pcb_wdata_i, pcb_be_i);
          PCB_W_T0CON: begin
            if (pcb_be_i[1]) begin
              if (pcb_wdata_i[14]) begin
                con[0][15] <= pcb_wdata_i[15];
                if (!pcb_wdata_i[15]) rtg_armed[0] <= 1'b0;
              end
              con[0][13] <= pcb_wdata_i[13];
            end
            if (pcb_be_i[0]) begin
              con[0][5:0] <= pcb_wdata_i[5:0];
              if (!pcb_wdata_i[1]) con[0][12] <= 1'b0;
            end
          end
          PCB_W_T1CON: begin
            if (pcb_be_i[1]) begin
              if (pcb_wdata_i[14]) begin
                con[1][15] <= pcb_wdata_i[15];
                if (!pcb_wdata_i[15]) rtg_armed[1] <= 1'b0;
              end
              con[1][13] <= pcb_wdata_i[13];
            end
            if (pcb_be_i[0]) begin
              con[1][5:0] <= pcb_wdata_i[5:0];
              if (!pcb_wdata_i[1]) con[1][12] <= 1'b0;
            end
          end
          PCB_W_T2CON: begin
            if (pcb_be_i[1]) begin
              if (pcb_wdata_i[14]) con[2][15] <= pcb_wdata_i[15];
              con[2][13] <= pcb_wdata_i[13];
            end
            if (pcb_be_i[0]) begin
              con[2][5] <= pcb_wdata_i[5];
              con[2][0] <= pcb_wdata_i[0];
            end
          end
          default: ;
        endcase
      end
    end
  end
endmodule
