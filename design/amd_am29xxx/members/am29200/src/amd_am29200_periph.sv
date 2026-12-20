// AMD Am29200 / Am29205 / Am29202 / Am29240 / Am29243 / Am29245
// On-Chip Microcontroller Peripheral Subsystem
//
// Memory-mapped I/O register bank (I/O space DREQT==2'b01, base 0x8000_0000):
//   0x00 ROM_CFG   : ROM bank width/wait config (4 banks)
//   0x04 DRAM_CFG  : DRAM bank width/page-mode config (4 banks)
//   0x08 PIA_CFG   : PIA chip-select config
//   0x10 PIO_DIR   : Programmable I/O direction (1=out, masked to PIO_WIDTH)
//   0x14 PIO_OUT   : Programmable I/O output data
//   0x18 PIO_IN    : Programmable I/O input pin sample (RO)
//   0x1C PIO_IMASK : Programmable I/O interrupt mask
//   0x20 PAR_CTRL  : Parallel port control (bits[2:0]: IEEE-1284 mode when HAS_IEEE1284)
//   0x24 PAR_DATA  : Parallel port TX/RX data
//   0x28 PAR_STAT  : Parallel port status (RO: bit0=tx_rdy, bit1=1284_capable)
//   0x30 SER_CTRL  : Serial port control (bit0=en, bit1=loopback)
//   0x34 SER_TX    : Serial TX data (copies to SER_RX when loopback=1)
//   0x38 SER_RX    : Serial RX data (RO)
//   0x3C SER_STAT  : Serial status (bit0=tx_empty, bit1=rx_valid)
//   0x40 VID_CTRL  : Video serializer/deserializer control (0 when !HAS_VIDEO)
//   0x44 VID_DATA  : Video shift register data (0 when !HAS_VIDEO)
//   0x50..0x6F     : DMA Channel 0..3 (SRC/DST/CNT/CTRL per ch; ch2..3 active if HAS_4CH_DMA)
//   0x70 INT_STAT  : Internal peripheral interrupt status (W1C)
//   0x74 INT_MASK  : Internal peripheral interrupt enable mask
//   0x78 MCU_ID    : Read-only microcontroller part ID (e.g., 32'h0002_9200)

module amd_am29200_periph #(
  parameter int          PIO_WIDTH    = 16,
  parameter bit          HAS_IEEE1284 = 1'b0,
  parameter bit          HAS_VIDEO    = 1'b1,
  parameter bit          HAS_4CH_DMA  = 1'b0,
  parameter logic [31:0] MCU_ID_VAL   = 32'h0002_9200
) (
  input  logic        clk,
  input  logic        rst_n,

  // Register bus (word-aligned offset [7:2])
  input  logic        reg_en_i,
  input  logic        reg_we_i,
  input  logic [7:0]  reg_addr_i,
  input  logic [31:0] reg_wdata_i,
  output logic [31:0] reg_rdata_o,

  // Config outputs to memory controller
  output logic [31:0] rom_cfg_o,
  output logic [31:0] dram_cfg_o,
  output logic [31:0] pia_cfg_o,

  // External PIO pins
  input  logic [15:0] pio_in_i,
  output logic [15:0] pio_out_o,
  output logic [15:0] pio_oe_o,

  // Parallel port pins
  output logic [7:0]  par_data_o,
  output logic [2:0]  par_mode_o,

  // Video serializer output
  output logic        vid_active_o,
  output logic        vid_bit_o,

  // Combined internal interrupt request (active-HIGH)
  output logic        periph_irq_o
);

  localparam logic [15:0] PIO_MASK = (PIO_WIDTH == 8)  ? 16'h00FF :
                                     (PIO_WIDTH == 12) ? 16'h0FFF : 16'hFFFF;

  logic [31:0] rom_cfg_q, dram_cfg_q, pia_cfg_q;
  logic [15:0] pio_dir_q, pio_out_q, pio_imask_q;
  logic [7:0]  par_ctrl_q, par_data_q;
  logic [7:0]  ser_ctrl_q, ser_tx_q, ser_rx_q;
  logic        ser_rx_valid_q;
  logic [7:0]  vid_ctrl_q;
  logic [31:0] vid_shift_q;
  logic [31:0] dma_src_q  [0:3];
  logic [31:0] dma_dst_q  [0:3];
  logic [15:0] dma_cnt_q  [0:3];
  logic [3:0]  dma_en_q;
  logic [7:0]  int_stat_q, int_mask_q;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      rom_cfg_q      <= 32'd0;
      dram_cfg_q     <= 32'd0;
      pia_cfg_q      <= 32'd0;
      pio_dir_q      <= 16'd0;
      pio_out_q      <= 16'd0;
      pio_imask_q    <= 16'd0;
      par_ctrl_q     <= 8'd0;
      par_data_q     <= 8'd0;
      ser_ctrl_q     <= 8'd0;
      ser_tx_q       <= 8'd0;
      ser_rx_q       <= 8'd0;
      ser_rx_valid_q <= 1'b0;
      vid_ctrl_q     <= 8'd0;
      vid_shift_q    <= 32'd0;
      for (int c = 0; c < 4; c = c + 1) begin
        dma_src_q[c] <= 32'd0;
        dma_dst_q[c] <= 32'd0;
        dma_cnt_q[c] <= 16'd0;
      end
      dma_en_q       <= 4'd0;
      int_stat_q     <= 8'd0;
      int_mask_q     <= 8'd0;
    end else begin
      // Video serializer shift when enabled
      if (HAS_VIDEO && vid_ctrl_q[0]) begin
        vid_shift_q <= {vid_shift_q[30:0], 1'b0};
      end

      // DMA channel countdown & terminal-count interrupt
      for (int c = 0; c < 4; c = c + 1) begin
        if (dma_en_q[c] && (c < 2 || HAS_4CH_DMA)) begin
          if (dma_cnt_q[c] <= 16'd1) begin
            dma_cnt_q[c] <= 16'd0;
            dma_en_q[c]  <= 1'b0;
            int_stat_q[c] <= 1'b1; // DMA TC IRQ bit c
          end else begin
            dma_cnt_q[c] <= dma_cnt_q[c] - 16'd1;
            dma_src_q[c] <= dma_src_q[c] + 32'd4;
            dma_dst_q[c] <= dma_dst_q[c] + 32'd4;
          end
        end
      end

      // PIO input interrupt trigger
      if (|(pio_in_i & pio_imask_q & PIO_MASK)) begin
        int_stat_q[4] <= 1'b1;
      end

      // Register writes
      if (reg_en_i && reg_we_i) begin
        case (reg_addr_i[7:2])
          6'h00: rom_cfg_q   <= reg_wdata_i;
          6'h01: dram_cfg_q  <= reg_wdata_i;
          6'h02: pia_cfg_q   <= reg_wdata_i;
          6'h04: pio_dir_q   <= reg_wdata_i[15:0] & PIO_MASK;
          6'h05: pio_out_q   <= reg_wdata_i[15:0] & PIO_MASK;
          6'h07: pio_imask_q <= reg_wdata_i[15:0] & PIO_MASK;
          6'h08: par_ctrl_q  <= HAS_IEEE1284 ? reg_wdata_i[7:0] : {reg_wdata_i[7:3], 3'b000};
          6'h09: begin
            par_data_q <= reg_wdata_i[7:0];
            if (par_ctrl_q[7]) int_stat_q[5] <= 1'b1; // Parallel IRQ
          end
          6'h0C: ser_ctrl_q  <= reg_wdata_i[7:0];
          6'h0D: begin
            ser_tx_q <= reg_wdata_i[7:0];
            if (ser_ctrl_q[1]) begin // loopback
              ser_rx_q       <= reg_wdata_i[7:0];
              ser_rx_valid_q <= 1'b1;
              int_stat_q[6]  <= 1'b1;
            end
          end
          6'h10: if (HAS_VIDEO) vid_ctrl_q  <= reg_wdata_i[7:0];
          6'h11: if (HAS_VIDEO) vid_shift_q <= reg_wdata_i;
          // DMA Ch0..3: base 0x50 (6'h14) + 2 words per channel (0x50=SRC, 0x54=DST, 0x58=CNT/EN for ch0; 0x5C/60/64 ch1; etc.)
          6'h14: dma_src_q[0] <= reg_wdata_i;
          6'h15: dma_dst_q[0] <= reg_wdata_i;
          6'h16: begin dma_cnt_q[0] <= reg_wdata_i[15:0]; dma_en_q[0] <= reg_wdata_i[16]; end
          6'h17: dma_src_q[1] <= reg_wdata_i;
          6'h18: dma_dst_q[1] <= reg_wdata_i;
          6'h19: begin dma_cnt_q[1] <= reg_wdata_i[15:0]; dma_en_q[1] <= reg_wdata_i[16]; end
          6'h1A: if (HAS_4CH_DMA) dma_src_q[2] <= reg_wdata_i;
          6'h1B: if (HAS_4CH_DMA) begin dma_cnt_q[2] <= reg_wdata_i[15:0]; dma_en_q[2] <= reg_wdata_i[16]; end
          6'h1C: int_stat_q <= int_stat_q & ~reg_wdata_i[7:0]; // W1C
          6'h1D: int_mask_q <= reg_wdata_i[7:0];
          default: ;
        endcase
      end else if (reg_en_i && !reg_we_i && reg_addr_i[7:2] == 6'h0E) begin
        ser_rx_valid_q <= 1'b0;
      end
    end
  end

  // Combinational register readback
  always_comb begin
    reg_rdata_o = 32'd0;
    case (reg_addr_i[7:2])
      6'h00: reg_rdata_o = rom_cfg_q;
      6'h01: reg_rdata_o = dram_cfg_q;
      6'h02: reg_rdata_o = pia_cfg_q;
      6'h04: reg_rdata_o = {16'd0, pio_dir_q};
      6'h05: reg_rdata_o = {16'd0, pio_out_q};
      6'h06: reg_rdata_o = {16'd0, pio_in_i & PIO_MASK};
      6'h07: reg_rdata_o = {16'd0, pio_imask_q};
      6'h08: reg_rdata_o = {24'd0, par_ctrl_q};
      6'h09: reg_rdata_o = {24'd0, par_data_q};
      6'h0A: reg_rdata_o = {30'd0, HAS_IEEE1284, 1'b1};
      6'h0C: reg_rdata_o = {24'd0, ser_ctrl_q};
      6'h0D: reg_rdata_o = {24'd0, ser_tx_q};
      6'h0E: reg_rdata_o = {24'd0, ser_rx_q};
      6'h0F: reg_rdata_o = {30'd0, ser_rx_valid_q, 1'b1};
      6'h10: reg_rdata_o = HAS_VIDEO ? {24'd0, vid_ctrl_q} : 32'd0;
      6'h11: reg_rdata_o = HAS_VIDEO ? vid_shift_q : 32'd0;
      6'h14: reg_rdata_o = dma_src_q[0];
      6'h15: reg_rdata_o = dma_dst_q[0];
      6'h16: reg_rdata_o = {15'd0, dma_en_q[0], dma_cnt_q[0]};
      6'h17: reg_rdata_o = dma_src_q[1];
      6'h18: reg_rdata_o = dma_dst_q[1];
      6'h19: reg_rdata_o = {15'd0, dma_en_q[1], dma_cnt_q[1]};
      6'h1A: reg_rdata_o = HAS_4CH_DMA ? dma_src_q[2] : 32'd0;
      6'h1B: reg_rdata_o = HAS_4CH_DMA ? {15'd0, dma_en_q[2], dma_cnt_q[2]} : 32'd0;
      6'h1C: reg_rdata_o = {24'd0, int_stat_q};
      6'h1D: reg_rdata_o = {24'd0, int_mask_q};
      6'h1E: reg_rdata_o = MCU_ID_VAL;
      default: reg_rdata_o = 32'd0;
    endcase
  end

  assign rom_cfg_o    = rom_cfg_q;
  assign dram_cfg_o   = dram_cfg_q;
  assign pia_cfg_o    = pia_cfg_q;
  assign pio_out_o    = pio_out_q & PIO_MASK;
  assign pio_oe_o     = pio_dir_q & PIO_MASK;
  assign par_data_o   = par_data_q;
  assign par_mode_o   = HAS_IEEE1284 ? par_ctrl_q[2:0] : 3'b000;
  assign vid_active_o = HAS_VIDEO && vid_ctrl_q[0];
  assign vid_bit_o    = HAS_VIDEO ? vid_shift_q[31] : 1'b0;
  assign periph_irq_o = |(int_stat_q & int_mask_q);

  logic unused_p;
  assign unused_p = (^reg_addr_i[1:0]) ^ (^dma_dst_q[2]) ^ (^dma_src_q[3]) ^ (^dma_dst_q[3]) ^ (^dma_cnt_q[3]);

endmodule
