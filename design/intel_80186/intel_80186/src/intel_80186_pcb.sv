`timescale 1ns / 1ps
// Intel 80186/80188 Peripheral Control Block (PCB) Decoder & RELREG (FEh).
// Maps a 256-byte internal register block into I/O (default FF00h-FFFFh) or
// 20-bit Memory space (RELREG[12]). DMA accesses bypass the PCB.
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_pcb (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        rst_n,
    // Incoming bus lookup from BIU
    input  logic [19:0] addr_i,
    input  logic        addr_io_i,
    input  logic        is_dma_i,
    output logic        pcb_hit_o,
    // Commit / Readback from BIU
    input  logic        pcb_rd_pulse_i,
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    output logic [15:0] pcb_rdata_o,
    output logic [15:0] relreg_o,
    // Submodule readbacks
    input  logic [15:0] intvec_i, poll_i, pollsts_i, imask_i, primsk_i, inserv_i, reqst_i, intsts_i,
    input  logic [15:0] tcucon_i, dma0con_i, dma1con_i, i0con_i, i1con_i, i2con_i, i3con_i,
    input  logic [15:0] t0_cnt_i, t0_cmpa_i, t0_cmpb_i, t0_con_i,
    input  logic [15:0] t1_cnt_i, t1_cmpa_i, t1_cmpb_i, t1_con_i,
    input  logic [15:0] t2_cnt_i, t2_cmpa_i, t2_con_i,
    input  logic [15:0] umcs_i, lmcs_i, pacs_i, mmcs_i, mpcs_i,
    input  logic [15:0] d0_srcl_i, d0_srch_i, d0_dstl_i, d0_dsth_i, d0_tc_i, d0_con_i,
    input  logic [15:0] d1_srcl_i, d1_srch_i, d1_dstl_i, d1_dsth_i, d1_tc_i, d1_con_i
);

  logic [15:0] relreg;

  function automatic logic [15:0] merge_bytes(
      input logic [15:0] old_val,
      input logic [15:0] new_val,
      input logic [1:0]  be
  );
    merge_bytes = {be[1] ? new_val[15:8] : old_val[15:8], be[0] ? new_val[7:0] : old_val[7:0]};
  endfunction

  assign relreg_o = relreg;
  assign pcb_hit_o = !is_dma_i && (relreg[12] ?
      (!addr_io_i && (addr_i[19:8] == relreg[11:0])) :
      ( addr_io_i && (addr_i[15:8] == relreg[7:0])));

  always_comb begin
    case (addr_i[7:1])
      PCB_W_INTVEC:  pcb_rdata_o = relreg[14] ? intvec_i : 16'h0000;
      PCB_W_EOI:     pcb_rdata_o = 16'h0000;
      PCB_W_POLL:    pcb_rdata_o = relreg[14] ? 16'h0000 : poll_i;
      PCB_W_POLLSTS: pcb_rdata_o = relreg[14] ? 16'h0000 : pollsts_i;
      PCB_W_IMASK:   pcb_rdata_o = imask_i;
      PCB_W_PRIMSK:  pcb_rdata_o = primsk_i;
      PCB_W_INSERV:  pcb_rdata_o = inserv_i;
      PCB_W_REQST:   pcb_rdata_o = reqst_i;
      PCB_W_INTSTS:  pcb_rdata_o = intsts_i;
      PCB_W_TCUCON:  pcb_rdata_o = tcucon_i;
      PCB_W_DMA0CON: pcb_rdata_o = dma0con_i;
      PCB_W_DMA1CON: pcb_rdata_o = dma1con_i;
      PCB_W_I0CON:   pcb_rdata_o = i0con_i;
      PCB_W_I1CON:   pcb_rdata_o = i1con_i;
      PCB_W_I2CON:   pcb_rdata_o = i2con_i;
      PCB_W_I3CON:   pcb_rdata_o = i3con_i;

      PCB_W_T0CNT:   pcb_rdata_o = t0_cnt_i;
      PCB_W_T0CMPA:  pcb_rdata_o = t0_cmpa_i;
      PCB_W_T0CMPB:  pcb_rdata_o = t0_cmpb_i;
      PCB_W_T0CON:   pcb_rdata_o = t0_con_i;
      PCB_W_T1CNT:   pcb_rdata_o = t1_cnt_i;
      PCB_W_T1CMPA:  pcb_rdata_o = t1_cmpa_i;
      PCB_W_T1CMPB:  pcb_rdata_o = t1_cmpb_i;
      PCB_W_T1CON:   pcb_rdata_o = t1_con_i;
      PCB_W_T2CNT:   pcb_rdata_o = t2_cnt_i;
      PCB_W_T2CMPA:  pcb_rdata_o = t2_cmpa_i;
      PCB_W_T2CON:   pcb_rdata_o = t2_con_i;

      PCB_W_UMCS:    pcb_rdata_o = umcs_i;
      PCB_W_LMCS:    pcb_rdata_o = lmcs_i;
      PCB_W_PACS:    pcb_rdata_o = pacs_i;
      PCB_W_MMCS:    pcb_rdata_o = mmcs_i;
      PCB_W_MPCS:    pcb_rdata_o = mpcs_i;

      PCB_W_D0SRCL:  pcb_rdata_o = d0_srcl_i;
      PCB_W_D0SRCH:  pcb_rdata_o = d0_srch_i;
      PCB_W_D0DSTL:  pcb_rdata_o = d0_dstl_i;
      PCB_W_D0DSTH:  pcb_rdata_o = d0_dsth_i;
      PCB_W_D0TC:    pcb_rdata_o = d0_tc_i;
      PCB_W_D0CON:   pcb_rdata_o = d0_con_i;
      PCB_W_D1SRCL:  pcb_rdata_o = d1_srcl_i;
      PCB_W_D1SRCH:  pcb_rdata_o = d1_srch_i;
      PCB_W_D1DSTL:  pcb_rdata_o = d1_dstl_i;
      PCB_W_D1DSTH:  pcb_rdata_o = d1_dsth_i;
      PCB_W_D1TC:    pcb_rdata_o = d1_tc_i;
      PCB_W_D1CON:   pcb_rdata_o = d1_con_i;

      PCB_W_RELREG:  pcb_rdata_o = relreg;
      default:       pcb_rdata_o = 16'h0000;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      relreg <= RST_RELREG;
    end else if (clk_en && pcb_wr_i && (pcb_word_addr_i == PCB_W_RELREG)) begin
      relreg <= merge_bytes(relreg, pcb_wdata_i, pcb_be_i) | 16'h2000;  // bit 13 reserved=1
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic [1:0] unused_pcb_sigs;
  assign unused_pcb_sigs = {pcb_rd_pulse_i, addr_i[0]};
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
