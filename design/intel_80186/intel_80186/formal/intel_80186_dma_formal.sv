`timescale 1ns / 1ps
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_dma_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    input  logic [1:0]  drq_i,
    input  logic        t2_mc_pulse_i,
    input  logic        dhlth_i,
    input  logic        dma_ack_i,
    input  logic [15:0] dma_rdata_i,
    output logic [1:0]  dma_irq_pulse_o,
    output logic        dma_req_o,
    output logic        dma_write_o,
    output logic        dma_io_o,
    output logic [19:0] dma_addr_o,
    output logic [1:0]  dma_be_o,
    output logic [15:0] dma_wdata_o
);
  logic [15:0] d0_srcl_o, d0_srch_o, d0_dstl_o, d0_dsth_o, d0_tc_o, d0_con_o;
  logic [15:0] d1_srcl_o, d1_srch_o, d1_dstl_o, d1_dsth_o, d1_tc_o, d1_con_o;

  intel_80186_dma #(.BUS_16BIT(1'b1)) dut (.clk_en(1'b1), .*);

  logic past_valid = 1'b0;
  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    if (!past_valid) assume (!rst_n);
    if (past_valid && !$past(rst_n)) begin
      assert (!dma_req_o && dma_irq_pulse_o == 2'b00);
      assert (d0_con_o == 16'h0000 && d1_con_o == 16'h0000);
    end
    if (past_valid && rst_n) begin
      // Reserved / CHG bits [3:2] always read as 0
      assert (d0_con_o[3:2] == 2'b00 && d1_con_o[3:2] == 2'b00);
      assert (d0_srch_o[15:4] == 12'd0 && d0_dsth_o[15:4] == 12'd0);
      assert (d1_srch_o[15:4] == 12'd0 && d1_dsth_o[15:4] == 12'd0);
    end
    if (past_valid && rst_n && $past(rst_n)) begin
      // CHG=0 write must not flip ST/STOP bit[1] (absent simultaneous TC stop)
      if ($past(pcb_wr_i && pcb_word_addr_i == PCB_W_D0CON && !(pcb_be_i[0] && pcb_wdata_i[2]))) begin
        if ($past(!d0_con_o[1])) assert (!d0_con_o[1]);
      end
      if ($past(pcb_wr_i && pcb_word_addr_i == PCB_W_D1CON && !(pcb_be_i[0] && pcb_wdata_i[2]))) begin
        if ($past(!d1_con_o[1])) assert (!d1_con_o[1]);
      end
      // Active unacknowledged request stays completely stable absent concurrent PCB write
      if ($past(dma_req_o && !dma_ack_i && !pcb_wr_i)) begin
        assert (dma_req_o);
        assert ($stable({dma_write_o, dma_io_o, dma_addr_o, dma_be_o, dma_wdata_o}));
      end
      // DHLTH=1 prevents leaving IDLE to assert a new dma_req_o
      if ($past(dhlth_i && !dma_req_o)) assert (!dma_req_o);
    end

    cover (past_valid && rst_n && dma_req_o && !dma_write_o && dma_be_o == 2'b11);
    cover (past_valid && rst_n && dma_req_o && !dma_write_o && dma_be_o == 2'b10);  // Odd word split
    cover (past_valid && rst_n && dma_irq_pulse_o[0]);
    cover (past_valid && rst_n && dma_irq_pulse_o[1]);
    cover (past_valid && rst_n && dut.active_ch == 1'b1 && dma_req_o && d0_con_o[1] && d1_con_o[1]);
  end
endmodule
