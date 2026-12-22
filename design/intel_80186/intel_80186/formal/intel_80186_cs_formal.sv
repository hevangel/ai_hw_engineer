`timescale 1ns / 1ps
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_cs_formal (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    input  logic        bus_active_i,
    input  logic        bus_latch_t1_i,
    input  logic        bus_ready_sample_i,
    input  logic [19:0] bus_addr_i,
    input  logic        bus_io_i,
    input  logic        bus_intack_i,
    input  logic        ext_ready_i,
    output logic        cs_ready_o,
    output logic        ucs_n_o,
    output logic        lcs_n_o,
    output logic [3:0]  mcs_n_o,
    output logic [4:0]  pcs_n_o,
    output logic        pcs5_a1_o,
    output logic        pcs6_a2_o
);
  logic [15:0] umcs_o, lmcs_o, pacs_o, mmcs_o, mpcs_o;
  intel_80186_cs dut (.clk_en(1'b1), .*);

  logic past_valid = 1'b0;
  logic seen_umcs_wr, seen_lmcs_wr, seen_mmcs_wr, seen_pacs_wr, seen_mpcs_wr;
  logic [1:0] ref_wait;
  logic       ref_use_ext;
  logic       any_cs;
  logic [2:0] rbits;

  always_comb begin
    any_cs = (!ucs_n_o) || (!lcs_n_o) || (mcs_n_o != 4'hF) ||
             (pcs_n_o != 5'h1F) || (mpcs_o[7] && seen_mpcs_wr && (!pcs5_a1_o || !pcs6_a2_o));
    if (!ucs_n_o)                  rbits = umcs_o[2:0];
    else if (!lcs_n_o)             rbits = lmcs_o[2:0];
    else if (mcs_n_o != 4'hF)      rbits = mmcs_o[2:0];
    else if (pcs_n_o[3:0] != 4'hF) rbits = pacs_o[2:0];
    else if (any_cs)               rbits = mpcs_o[2:0];
    else                           rbits = 3'd0;
  end

  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    if (!past_valid) assume (!rst_n);
    if (!rst_n) begin
      seen_umcs_wr <= 1'b0;
      seen_lmcs_wr <= 1'b0;
      seen_mmcs_wr <= 1'b0;
      seen_pacs_wr <= 1'b0;
      seen_mpcs_wr <= 1'b0;
      ref_wait     <= 2'd0;
      ref_use_ext  <= 1'b1;
    end else begin
      if (pcb_wr_i) begin
        case (pcb_word_addr_i)
          PCB_W_UMCS: seen_umcs_wr <= 1'b1;
          PCB_W_LMCS: seen_lmcs_wr <= 1'b1;
          PCB_W_MMCS: seen_mmcs_wr <= 1'b1;
          PCB_W_PACS: seen_pacs_wr <= 1'b1;
          PCB_W_MPCS: seen_mpcs_wr <= 1'b1;
          default: ;
        endcase
      end
      if (bus_latch_t1_i) begin
        ref_wait    <= any_cs ? rbits[1:0] : 2'd0;
        ref_use_ext <= !any_cs || !rbits[2];
      end else if (bus_ready_sample_i && (ref_wait != 2'd0)) begin
        ref_wait <= ref_wait - 2'd1;
      end
    end

    if (past_valid && !$past(rst_n)) begin
      assert (umcs_o == 16'hFFFB);
      assert (lmcs_o == 16'h0000);
      assert (mcs_n_o == 4'hF && pcs_n_o == 5'h1F && lcs_n_o == 1'b1);
    end
    if (past_valid && rst_n) begin
      // Before explicit writes, LCS/MCS/PCS stay disabled
      if (!seen_lmcs_wr) assert (lcs_n_o == 1'b1);
      if (!(seen_mmcs_wr && seen_mpcs_wr)) assert (mcs_n_o == 4'hF);
      if (!(seen_pacs_wr && seen_mpcs_wr)) assert (pcs_n_o == 5'h1F);
      // Reset UMCS covers top 1KB FFC00h-FFFFFh
      if (!seen_umcs_wr && bus_active_i && !bus_intack_i && !bus_io_i && (bus_addr_i >= 20'hFFC00))
        assert (!ucs_n_o);
      // Wait & READY model equivalence
      assert (cs_ready_o == ((ref_wait == 2'd0) && (!ref_use_ext || ext_ready_i)));
      // Active-cycle INTA suppression
      if (!bus_active_i || bus_intack_i) begin
        assert (ucs_n_o && lcs_n_o && (mcs_n_o == 4'hF) && (pcs_n_o == 5'h1F));
      end
      // At most 1 MCS line active and at most 1 PCS line active
      assert ($onehot0(~mcs_n_o));
    end

    cover (past_valid && rst_n && !ucs_n_o);
    cover (past_valid && rst_n && !lcs_n_o && !cs_ready_o && !ext_ready_i && pacs_o[2] == 1'b0);
    cover (past_valid && rst_n && (mcs_n_o == 4'b0111));
    cover (past_valid && rst_n && (pcs_n_o == 5'b01111) && bus_io_i);
    cover (past_valid && rst_n && seen_mpcs_wr && !mpcs_o[7] && pcs5_a1_o && !pcs6_a2_o);
    cover (past_valid && rst_n && (ref_wait == 2'd3) && !ref_use_ext && !ext_ready_i);
  end
endmodule
