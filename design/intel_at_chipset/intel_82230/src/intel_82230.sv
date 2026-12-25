`timescale 1ns/1ps
// Intel 82230 AT-Compatible Support Chip.
// Integrates:
//   - 82284/82288-compatible clock divider, READY sync, and 286 bus command decode
//   - Dual 8259A-compatible PICs (master 20h/21h, slave A0h/A1h, cascaded on IRQ2)
//   - AT CMOS/RTC indexed interface (70h/71h) with NMI mask bit (70h[7])
//   - 80287 coprocessor ERROR# -> IRQ13 latch cleared by write to port F0h
module intel_82230 (
    input  logic        clk,
    input  logic        rst_n,
    // Clock/Ready/Reset
    input  logic        sready_n_i,
    input  logic        aready_n_i,
    output logic        clk_out_o,
    output logic        pclk_o,
    output logic        reset_o,
    output logic        ready_o,
    // 80286 bus status & command decode
    input  logic        s0_n_i,
    input  logic        s1_n_i,
    input  logic        m_io_i,
    input  logic        cod_inta_n_i,
    output logic        mrdc_n_o,
    output logic        mwtc_n_o,
    output logic        iorc_n_o,
    output logic        iowc_n_o,
    output logic        inta_n_o,
    output logic        dt_r_o,
    output logic        den_o,
    output logic        ale_o,
    // I/O register interface
    input  logic        io_rd_i,
    input  logic        io_wr_i,
    input  logic [15:0] io_addr_i,
    input  logic [7:0]  io_wdata_i,
    output logic [7:0]  io_rdata_o,
    output logic        io_hit_o,
    // Interrupts & coprocessor
    input  logic [15:0] irq_i,        // irq_i[13] ORed with latched coproc_err
    input  logic        nmi_in_i,
    input  logic        coproc_err_n_i,
    input  logic        inta_ack_n_i,
    output logic        int_o,
    output logic        nmi_o,
    output logic        coproc_irq13_o,
    output logic        nmi_mask_o
);
  // Clock dividers & ready synchronizer
  logic [1:0] clk_div;
  logic       aready_sync_q;
  logic [2:0] status_code;

  assign clk_out_o   = clk_div[0];
  assign pclk_o      = clk_div[1];
  assign reset_o     = !rst_n;
  assign ready_o     = !sready_n_i || !aready_sync_q;
  assign status_code = {m_io_i, cod_inta_n_i, s1_n_i, s0_n_i} == 4'b0 ? 3'd0 : {m_io_i, s1_n_i, s0_n_i};

  always_comb begin
    mrdc_n_o = 1'b1; mwtc_n_o = 1'b1; iorc_n_o = 1'b1; iowc_n_o = 1'b1;
    inta_n_o = 1'b1; dt_r_o = 1'b0; den_o = 1'b0; ale_o = 1'b0;
    if (rst_n) begin
      if ({s1_n_i, s0_n_i} != 2'b11) begin
        ale_o = !clk_div[0];
        den_o = 1'b1;
      end
      if (!m_io_i && !cod_inta_n_i && {s1_n_i, s0_n_i} != 2'b11) begin
        inta_n_o = 1'b0;
      end else if (m_io_i) begin
        case ({s1_n_i, s0_n_i})
          2'b01: begin mrdc_n_o = 1'b0; dt_r_o = 1'b0; end
          2'b10: begin mwtc_n_o = 1'b0; dt_r_o = 1'b1; end
          2'b00: begin mrdc_n_o = 1'b0; dt_r_o = 1'b0; end // code fetch
          default: ;
        endcase
      end else begin
        case ({s1_n_i, s0_n_i})
          2'b01: begin iorc_n_o = 1'b0; dt_r_o = 1'b0; end
          2'b10: begin iowc_n_o = 1'b0; dt_r_o = 1'b1; end
          default: ;
        endcase
      end
    end
  end

  // Address decode
  logic pic_m_sel, pic_s_sel, cmos_idx_sel, cmos_dat_sel, coproc_clr_sel;
  assign pic_m_sel      = (io_addr_i[15:1] == 15'h0010); // 20h-21h
  assign pic_s_sel      = (io_addr_i[15:1] == 15'h0050); // A0h-A1h
  assign cmos_idx_sel   = (io_addr_i == 16'h0070);
  assign cmos_dat_sel   = (io_addr_i == 16'h0071);
  assign coproc_clr_sel = (io_addr_i == 16'h00F0);

  // Dual 8259A PICs (reused directly from design/intel_8259)
  logic [7:0] pic_m_rdata, pic_s_rdata;
  logic       pic_m_oe, pic_s_oe;
  logic [2:0] cas_m_to_s, cas_m_oe, cas_s_unused, cas_s_oe_unused;
  logic       en_m_unused, en_m_oe_unused, en_s_unused, en_s_oe_unused;
  logic       pic_s_int;
  logic [7:0] master_ir, slave_ir;

  // Coprocessor IRQ13 latch + CMOS/NMI mask
  logic       coproc_irq13_q;
  logic [5:0] cmos_addr;
  logic       nmi_mask_q;
  logic [7:0] cmos_ram [0:63];

  assign coproc_irq13_o = coproc_irq13_q;
  assign nmi_mask_o     = nmi_mask_q;
  assign nmi_o          = nmi_in_i && !nmi_mask_q;

  assign master_ir = {irq_i[7:3], pic_s_int, irq_i[1:0]};
  assign slave_ir  = {irq_i[15:14], irq_i[13] | coproc_irq13_q, irq_i[12:8]};

  intel_8259 pic_master (
      .clk     (clk),
      .rst_n   (rst_n),
      .cs_n    (!pic_m_sel),
      .rd_n    (!io_rd_i),
      .wr_n    (!io_wr_i),
      .a0      (io_addr_i[0]),
      .data_i  (io_wdata_i),
      .data_o  (pic_m_rdata),
      .data_oe (pic_m_oe),
      .ir      (master_ir),
      .level_i (8'h00),
      .int_o   (int_o),
      .inta_n  (inta_ack_n_i),
      .cas_i   (3'b000),
      .cas_o   (cas_m_to_s),
      .cas_oe  (cas_m_oe),
      .sp_n_i  (1'b1),
      .en_n_o  (en_m_unused),
      .en_n_oe (en_m_oe_unused)
  );

  intel_8259 pic_slave (
      .clk     (clk),
      .rst_n   (rst_n),
      .cs_n    (!pic_s_sel),
      .rd_n    (!io_rd_i),
      .wr_n    (!io_wr_i),
      .a0      (io_addr_i[0]),
      .data_i  (io_wdata_i),
      .data_o  (pic_s_rdata),
      .data_oe (pic_s_oe),
      .ir      (slave_ir),
      .level_i (8'h00),
      .int_o   (pic_s_int),
      .inta_n  (inta_ack_n_i),
      .cas_i   (cas_m_to_s),
      .cas_o   (cas_s_unused),
      .cas_oe  (cas_s_oe_unused),
      .sp_n_i  (1'b0),
      .en_n_o  (en_s_unused),
      .en_n_oe (en_s_oe_unused)
  );

  // Read mux
  assign io_hit_o = pic_m_sel || pic_s_sel || cmos_idx_sel || cmos_dat_sel || coproc_clr_sel;
  always_comb begin
    io_rdata_o = 8'hFF;
    if (pic_m_sel)         io_rdata_o = pic_m_rdata;
    else if (pic_s_sel)    io_rdata_o = pic_s_rdata;
    else if (cmos_dat_sel) begin
      if (cmos_addr == 6'h0D) io_rdata_o = {1'b1, cmos_ram[6'h0D][6:0]}; // VRT=1
      else                    io_rdata_o = cmos_ram[cmos_addr];
    end else if (cmos_idx_sel) io_rdata_o = {nmi_mask_q, 1'b0, cmos_addr};
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      clk_div        <= 2'd0;
      aready_sync_q  <= 1'b1;
      coproc_irq13_q <= 1'b0;
      cmos_addr      <= 6'd0;
      nmi_mask_q     <= 1'b1; // NMI masked on reset (AT convention)
      for (int i = 0; i < 64; i++) cmos_ram[i] <= 8'h00;
    end else begin
      clk_div       <= clk_div + 2'd1;
      aready_sync_q <= aready_n_i;

      if (!coproc_err_n_i) coproc_irq13_q <= 1'b1;
      if (io_wr_i && coproc_clr_sel) coproc_irq13_q <= 1'b0;

      if (io_wr_i && cmos_idx_sel) begin
        cmos_addr  <= io_wdata_i[5:0];
        nmi_mask_q <= io_wdata_i[7];
      end
      if (io_wr_i && cmos_dat_sel) begin
        cmos_ram[cmos_addr] <= io_wdata_i;
      end
    end
  end

`ifdef FORMAL
  `include "intel_82230_props.sv"
`endif
endmodule
