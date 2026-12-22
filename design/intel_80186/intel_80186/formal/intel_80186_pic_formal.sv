`timescale 1ns / 1ps
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_pic_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        slave_mode_i,
    input  logic        pcb_rd_pulse_i,
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    input  logic [2:0]  tmr_irq_pulse_i,
    input  logic [1:0]  dma_irq_pulse_i,
    input  logic [3:0]  int_i,
    input  logic        nmi_ack_i,
    input  logic        cpu_intack_pulse_i,
    output logic        cpu_intr_o,
    output logic [7:0]  cpu_vec_o,
    output logic        cpu_cascade_o,
    output logic        cpu_cascade_sel_o,
    output logic        dhlth_o,
    output logic        irmx_irq_o,
    output logic        irmx_irq_oe_o,
    output logic [7:0]  irmx_vec_o,
    output logic        irmx_vec_oe_o
);
  logic [15:0] intvec_o, poll_o, pollsts_o, imask_o, primsk_o, inserv_o, reqst_o, intsts_o;
  logic [15:0] tcucon_o, dma0con_o, dma1con_o, i0con_o, i1con_o, i2con_o, i3con_o;

  intel_80186_pic dut (.clk_en(1'b1), .*);

  logic past_valid = 1'b0;
  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    if (!past_valid) assume (!rst_n);
    if (past_valid && !$past(rst_n)) begin
      assert (primsk_o == 16'h0007 && inserv_o == 16'h0000);
      assert ((imask_o[7:0] & (slave_mode_i ? 8'h3D : 8'hFD)) == (slave_mode_i ? 8'h3D : 8'hFD));
    end
    if (past_valid && rst_n) begin
      // IMASK coherence with *CON.MSK
      assert (imask_o[0] == tcucon_o[3]);
      assert (imask_o[1] == 1'b0);
      assert (imask_o[2] == dma0con_o[3]);
      assert (imask_o[3] == dma1con_o[3]);
      if (slave_mode_i) begin
        assert (imask_o[5:4] == {i1con_o[3], i0con_o[3]});
        assert (imask_o[7:6] == 2'b00);
        assert (irmx_irq_oe_o == 1'b1);
        assert (irmx_vec_o[7:3] == intvec_o[7:3]);
      end else begin
        assert (imask_o[7:4] == {i3con_o[3], i2con_o[3], i1con_o[3], i0con_o[3]});
        assert (!irmx_irq_oe_o && !irmx_vec_oe_o);
        assert (cpu_intr_o == pollsts_o[15]);
        assert (poll_o == pollsts_o);
        if (pollsts_o[15]) assert (pollsts_o[4:0] == cpu_vec_o[4:0]);
      end
      // An active winning PIC IRQ requires at least one unmasked pending source
      if (irmx_irq_o) begin
        assert (|(reqst_o[7:0] & ~imask_o[7:0]));
      end
    end

    cover (past_valid && rst_n && !slave_mode_i && cpu_intr_o && cpu_vec_o == VEC_INT0 && cpu_cascade_o);
    cover (past_valid && rst_n && !slave_mode_i && pollsts_o[15] && pcb_rd_pulse_i && pcb_word_addr_i == PCB_W_POLL);
    cover (past_valid && rst_n && !slave_mode_i && (inserv_o[7:0] != 8'h00) && pcb_wr_i && pcb_word_addr_i == PCB_W_EOI);
    cover (past_valid && rst_n && slave_mode_i && irmx_irq_o && irmx_vec_oe_o);
    cover (past_valid && rst_n && dhlth_o);
  end
endmodule
