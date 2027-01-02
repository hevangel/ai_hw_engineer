`timescale 1ns/1ps
// Intel 82231 AT-Compatible Support Chip.
// Integrates:
//   - 8254-compatible 3-channel PIT (40h-43h)
//   - Dual 8237A-compatible DMA controllers (master 00h-0Fh, slave C0h-DFh)
//   - DMA page registers (80h-8Fh)
//   - Port 61h system control B & refresh toggle/request arbitration
module intel_82231 (
    input  logic        clk,
    input  logic        rst_n,
    // Timer clock & gate inputs
    input  logic        pit_clk_i,
    input  logic        ch2_gate_ext_i,
    output logic [2:0]  pit_out_o,
    output logic        speaker_out_o,
    output logic        refresh_req_o,
    // I/O register interface
    input  logic        io_rd_i,
    input  logic        io_wr_i,
    input  logic [15:0] io_addr_i,
    input  logic [7:0]  io_wdata_i,
    output logic [7:0]  io_rdata_o,
    output logic        io_hit_o,
    // DMA external signals
    input  logic [7:0]  dreq_i,
    output logic [7:0]  dack_o,
    input  logic        hlda_i,
    output logic        hrq_o,
    input  logic        dma_ready_i,
    output logic [23:0] dma_addr_o,
    output logic        dma_memr_n_o,
    output logic        dma_memw_n_o
);
  logic pit_sel, dma_m_sel, dma_s_sel, page_sel, port61_sel;
  assign pit_sel    = (io_addr_i[15:2] == 14'h0010); // 40h-43h
  assign dma_m_sel  = (io_addr_i[15:4] == 12'h000);  // 00h-0Fh
  assign dma_s_sel  = (io_addr_i[15:5] == 11'h006);  // C0h-DFh
  assign page_sel   = (io_addr_i[15:4] == 12'h008);  // 80h-8Fh
  assign port61_sel = (io_addr_i == 16'h0061);

  // Port 61h System Control B
  logic [7:0] port61_q;
  logic       pit_ch1_prev, refresh_toggle;
  assign speaker_out_o = port61_q[1] && pit_out_o[2];
  assign refresh_req_o = pit_out_o[1];

  // PIT (reused directly from design/intel_8253_8254)
  logic [7:0] pit_rdata;
  logic       pit_oe;
  intel_8253_8254 #(.IS_8254(1'b1)) pit (
      .clk           (clk),
      .rst_n         (rst_n),
      .cs_n          (!pit_sel),
      .rd_n          (!io_rd_i),
      .wr_n          (!io_wr_i),
      .addr          (io_addr_i[1:0]),
      .data_i        (io_wdata_i),
      .data_o        (pit_rdata),
      .data_oe       (pit_oe),
      .counter_clk_i ({3{pit_clk_i}}),
      .gate_i        ({port61_q[0] & ch2_gate_ext_i, 2'b11}),
      .out_o         (pit_out_o)
  );

  // DMA page registers (80h-8Fh)
  logic [7:0] page_reg [0:15];

  // Dual 8237A DMA (reused directly from design/intel_8237)
  logic [7:0]  dma_m_rdata, dma_s_rdata;
  logic        dma_m_oe, dma_s_oe;
  logic [3:0]  dma_m_dack, dma_s_dack;
  logic        dma_s_hrq;
  logic [15:0] dma_m_addr, dma_s_addr;
  logic        dma_m_aoe, dma_s_aoe, dma_m_adstb, dma_s_adstb, dma_m_aen, dma_s_aen;
  logic        dma_m_memr_n, dma_m_memw_n, dma_s_memr_n, dma_s_memw_n;
  logic        dma_m_ior_n, dma_m_iow_n, dma_s_ior_n, dma_s_iow_n;
  logic        dma_m_eop_n, dma_s_eop_n, dma_m_tv, dma_s_tv;
  logic [1:0]  dma_m_tc, dma_s_tc;

  intel_8237 #(.MASK_READ(1'b1)) dma_master (
      .by_bytes(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .single_byte(), /* verilator lint_on PINCONNECTEMPTY */ .preempt(1'b0), .cascade_access(1'b0), .req_hide(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .req_active(), .req_pending(), /* verilator lint_on PINCONNECTEMPTY */ .clk              (clk),
      .rst_n            (rst_n),
      .cs_n             (!dma_m_sel),
      .ior_n            (!io_rd_i),
      .iow_n            (!io_wr_i),
      .reg_addr         (io_addr_i[3:0]),
      .data_i           (io_wdata_i),
      .data_o           (dma_m_rdata),
      .data_oe          (dma_m_oe),
      .dreq             (dreq_i[3:0]),
      .dack             (dma_m_dack),
      .hrq              (hrq_o),
      .hlda             (hlda_i),
      .ready            (dma_ready_i),
      .eop_n            (1'b1),
      .eop_out_n        (dma_m_eop_n),
      .dma_addr         (dma_m_addr),
      .addr_oe          (dma_m_aoe),
      .adstb            (dma_m_adstb),
      .aen              (dma_m_aen),
      .memr_n           (dma_m_memr_n),
      .memw_n           (dma_m_memw_n),
      .dma_ior_n        (dma_m_ior_n),
      .dma_iow_n        (dma_m_iow_n),
      .transfer_valid   (dma_m_tv),
      .transfer_channel (dma_m_tc)
  );

  intel_8237 #(.MASK_READ(1'b1)) dma_slave (
      .by_bytes(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .single_byte(), /* verilator lint_on PINCONNECTEMPTY */ .preempt(1'b0), .cascade_access(1'b0), .req_hide(4'h0), /* verilator lint_off PINCONNECTEMPTY */ .req_active(), .req_pending(), /* verilator lint_on PINCONNECTEMPTY */ .clk              (clk),
      .rst_n            (rst_n),
      .cs_n             (!dma_s_sel),
      .ior_n            (!io_rd_i),
      .iow_n            (!io_wr_i),
      .reg_addr         (io_addr_i[4:1]),
      .data_i           (io_wdata_i),
      .data_o           (dma_s_rdata),
      .data_oe          (dma_s_oe),
      .dreq             ({dreq_i[7:5], 1'b0}),
      .dack             (dma_s_dack),
      .hrq              (dma_s_hrq),
      .hlda             (1'b0),
      .ready            (dma_ready_i),
      .eop_n            (1'b1),
      .eop_out_n        (dma_s_eop_n),
      .dma_addr         (dma_s_addr),
      .addr_oe          (dma_s_aoe),
      .adstb            (dma_s_adstb),
      .aen              (dma_s_aen),
      .memr_n           (dma_s_memr_n),
      .memw_n           (dma_s_memw_n),
      .dma_ior_n        (dma_s_ior_n),
      .dma_iow_n        (dma_s_iow_n),
      .transfer_valid   (dma_s_tv),
      .transfer_channel (dma_s_tc)
  );

  assign dack_o       = {dma_s_dack[3:1], dma_s_hrq, dma_m_dack};
  assign dma_addr_o   = {page_reg[4'h7], dma_m_addr};
  assign dma_memr_n_o = dma_m_memr_n & dma_s_memr_n;
  assign dma_memw_n_o = dma_m_memw_n & dma_s_memw_n;

  // Read mux
  assign io_hit_o = pit_sel || dma_m_sel || dma_s_sel || page_sel || port61_sel;
  always_comb begin
    io_rdata_o = 8'hFF;
    if (pit_sel)         io_rdata_o = pit_rdata;
    else if (dma_m_sel)  io_rdata_o = dma_m_rdata;
    else if (dma_s_sel)  io_rdata_o = dma_s_rdata;
    else if (page_sel)   io_rdata_o = page_reg[io_addr_i[3:0]];
    else if (port61_sel) io_rdata_o = {port61_q[7:6], pit_out_o[2], refresh_toggle, port61_q[3:0]};
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      port61_q       <= 8'h00;
      pit_ch1_prev   <= 1'b0;
      refresh_toggle <= 1'b0;
      for (int i = 0; i < 16; i++) page_reg[i] <= 8'h00;
    end else begin
      pit_ch1_prev <= pit_out_o[1];
      if (!pit_ch1_prev && pit_out_o[1]) refresh_toggle <= ~refresh_toggle;
      if (io_wr_i && page_sel)   page_reg[io_addr_i[3:0]] <= io_wdata_i;
      if (io_wr_i && port61_sel) port61_q <= io_wdata_i;
    end
  end

`ifdef FORMAL
  `include "intel_82231_props.sv"
`endif
endmodule
