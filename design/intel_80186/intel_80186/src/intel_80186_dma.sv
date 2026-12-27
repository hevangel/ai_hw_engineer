`timescale 1ns / 1ps
// Intel 80186/80188 Two-Channel Integrated DMA Controller (PCB C0h–DAh).
// Parameter BUS_16BIT=1 supports 8/16-bit transfers (including odd-address split);
// BUS_16BIT=0 (Intel 80188) executes byte-only transfers regardless of B/W.
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_dma #(
    parameter logic BUS_16BIT = 1'b1
) (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        rst_n,
    // PCB registers
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    output logic [15:0] d0_srcl_o, d0_srch_o, d0_dstl_o, d0_dsth_o, d0_tc_o, d0_con_o,
    output logic [15:0] d1_srcl_o, d1_srch_o, d1_dstl_o, d1_dsth_o, d1_tc_o, d1_con_o,
    // Synchronization & status
    input  logic [1:0]  drq_i,
    input  logic        t2_mc_pulse_i,
    input  logic        dhlth_i,
    output logic [1:0]  dma_irq_pulse_o,
    // Bus request channel to BIU
    output logic        dma_req_o,
    output logic        dma_write_o,
    output logic        dma_io_o,
    output logic [19:0] dma_addr_o,
    output logic [1:0]  dma_be_o,
    output logic [15:0] dma_wdata_o,
    input  logic        dma_ack_i,
    input  logic [15:0] dma_rdata_i
);

  typedef enum logic [2:0] {
    DMA_IDLE,
    DMA_FETCH_LO,
    DMA_FETCH_HI,
    DMA_STORE_LO,
    DMA_STORE_HI
  } dma_state_t;

  dma_state_t state;
  logic active_ch, last_ch;
  logic [19:0] src_ptr[0:1], dst_ptr[0:1];
  logic [15:0] tc[0:1], con[0:1];
  logic [1:0]  drq_q, t2_pend;
  logic [15:0] xfer_buf;

  function automatic logic [15:0] merge_bytes(
      input logic [15:0] old_val,
      input logic [15:0] new_val,
      input logic [1:0]  be
  );
    merge_bytes = {be[1] ? new_val[15:8] : old_val[15:8], be[0] ? new_val[7:0] : old_val[7:0]};
  endfunction

  assign d0_srcl_o = src_ptr[0][15:0];
  assign d0_srch_o = {12'd0, src_ptr[0][19:16]};
  assign d0_dstl_o = dst_ptr[0][15:0];
  assign d0_dsth_o = {12'd0, dst_ptr[0][19:16]};
  assign d0_tc_o   = tc[0];
  assign d0_con_o  = con[0];

  assign d1_srcl_o = src_ptr[1][15:0];
  assign d1_srch_o = {12'd0, src_ptr[1][19:16]};
  assign d1_dstl_o = dst_ptr[1][15:0];
  assign d1_dsth_o = {12'd0, dst_ptr[1][19:16]};
  assign d1_tc_o   = tc[1];
  assign d1_con_o  = con[1];

  logic [1:0] ch_eligible, trig_ok;
  logic pick_valid, pick_ch;
  logic eff_word, wr_ch;
  logic [19:0] cur_src, cur_dst, dma_step;
  logic [15:8] cur_con_hi;
  logic        cur_con_bw;
  logic [15:0] dma_next_tc;

  always_comb begin
    trig_ok = 2'b00;
    for (int c = 0; c < 2; c++) begin
      if (con[c][4]) begin
        trig_ok[c] = t2_pend[c];  // TDRQ=1: Timer 2 event latched
      end else begin
        case (con[c][7:6])
          2'b00:   trig_ok[c] = 1'b1;      // Unsynchronized continuous
          2'b01,
          2'b10:   trig_ok[c] = drq_q[c];  // Source or Destination DRQ synchronized
          default: trig_ok[c] = 1'b0;      // SYN=11 reserved
        endcase
      end
      ch_eligible[c] = con[c][1] && !dhlth_i && trig_ok[c];
    end

    pick_valid = |ch_eligible;
    if (ch_eligible == 2'b01)      pick_ch = 1'b0;
    else if (ch_eligible == 2'b10) pick_ch = 1'b1;
    else if (ch_eligible == 2'b11) begin
      if (con[0][5] != con[1][5])  pick_ch = con[1][5];
      else                         pick_ch = !last_ch;
    end else                       pick_ch = 1'b0;
  end

  assign cur_src     = src_ptr[active_ch];
  assign cur_dst     = dst_ptr[active_ch];
  assign cur_con_hi  = con[active_ch][15:8];
  assign cur_con_bw  = con[active_ch][0];
  assign eff_word    = BUS_16BIT && cur_con_bw;
  assign dma_step    = eff_word ? 20'd2 : 20'd1;
  assign dma_next_tc = tc[active_ch] - 16'd1;
  assign wr_ch       = (pcb_word_addr_i >= PCB_W_D1SRCL) ? 1'b1 : 1'b0;

  always_comb begin
    dma_req_o   = 1'b0;
    dma_write_o = 1'b0;
    dma_io_o    = 1'b0;
    dma_addr_o  = 20'd0;
    dma_be_o    = 2'b01;
    dma_wdata_o = 16'd0;

    case (state)
      DMA_FETCH_LO: begin
        dma_req_o   = 1'b1;
        dma_write_o = 1'b0;
        dma_io_o    = !cur_con_hi[12];  // S_M/IO=0 -> I/O
        dma_addr_o  = cur_con_hi[12] ? cur_src : {4'b0000, cur_src[15:0]};
        if (eff_word && !cur_src[0]) dma_be_o = 2'b11;
        else                         dma_be_o = (BUS_16BIT && cur_src[0]) ? 2'b10 : 2'b01;
      end
      DMA_FETCH_HI: begin
        dma_req_o   = 1'b1;
        dma_write_o = 1'b0;
        dma_io_o    = !cur_con_hi[12];
        dma_addr_o  = cur_con_hi[12] ? (cur_src + 20'd1) : {4'b0000, (cur_src[15:0] + 16'd1)};
        dma_be_o    = 2'b01;  // src[0] was 1, so src+1 is even low byte on 80186
      end
      DMA_STORE_LO: begin
        dma_req_o   = 1'b1;
        dma_write_o = 1'b1;
        dma_io_o    = !cur_con_hi[15];  // D_M/IO=0 -> I/O
        dma_addr_o  = cur_con_hi[15] ? cur_dst : {4'b0000, cur_dst[15:0]};
        if (eff_word && !cur_dst[0]) begin
          dma_be_o    = 2'b11;
          dma_wdata_o = xfer_buf;
        end else if (BUS_16BIT && cur_dst[0]) begin
          dma_be_o    = 2'b10;
          dma_wdata_o = {xfer_buf[7:0], 8'h00};
        end else begin
          dma_be_o    = 2'b01;
          dma_wdata_o = {8'h00, xfer_buf[7:0]};
        end
      end
      DMA_STORE_HI: begin
        dma_req_o   = 1'b1;
        dma_write_o = 1'b1;
        dma_io_o    = !cur_con_hi[15];
        dma_addr_o  = cur_con_hi[15] ? (cur_dst + 20'd1) : {4'b0000, (cur_dst[15:0] + 16'd1)};
        dma_be_o    = 2'b01;
        dma_wdata_o = {8'h00, xfer_buf[15:8]};
      end
      default: ;
    endcase
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      dma_irq_pulse_o <= 2'b00;
      state     <= DMA_IDLE;
      active_ch <= 1'b0;
      last_ch   <= 1'b1;
      drq_q     <= 2'b00;
      t2_pend   <= 2'b00;
      xfer_buf  <= 16'h0000;
      for (int c = 0; c < 2; c++) begin
        src_ptr[c] <= 20'd0;
        dst_ptr[c] <= 20'd0;
        tc[c]      <= 16'd0;
        con[c]     <= 16'd0;
      end
    end else if (clk_en) begin
      dma_irq_pulse_o <= 2'b00;
      drq_q <= drq_i;
      for (int c = 0; c < 2; c++) begin
        if (t2_mc_pulse_i && con[c][4] && con[c][1]) t2_pend[c] <= 1'b1;
        if (!con[c][1] || !con[c][4]) t2_pend[c] <= 1'b0;
      end

      case (state)
        DMA_IDLE: begin
          if (pick_valid) begin
            active_ch <= pick_ch;
            last_ch   <= pick_ch;
            t2_pend[pick_ch] <= 1'b0;
            state     <= DMA_FETCH_LO;
          end
        end
        DMA_FETCH_LO: begin
          if (dma_ack_i) begin
            if (eff_word && !cur_src[0]) begin
              xfer_buf <= dma_rdata_i;
              state    <= DMA_STORE_LO;
            end else begin
              xfer_buf[7:0] <= (BUS_16BIT && cur_src[0]) ? dma_rdata_i[15:8] : dma_rdata_i[7:0];
              state <= eff_word ? DMA_FETCH_HI : DMA_STORE_LO;
            end
          end
        end
        DMA_FETCH_HI: begin
          if (dma_ack_i) begin
            xfer_buf[15:8] <= dma_rdata_i[7:0];
            state <= DMA_STORE_LO;
          end
        end
        DMA_STORE_LO: begin
          if (dma_ack_i) begin
            if (eff_word && cur_dst[0]) begin
              state <= DMA_STORE_HI;
            end else begin
              if (cur_con_hi[10] ^ cur_con_hi[11])
                src_ptr[active_ch] <= cur_con_hi[10] ? (cur_src + dma_step) : (cur_src - dma_step);
              if (cur_con_hi[13] ^ cur_con_hi[14])
                dst_ptr[active_ch] <= cur_con_hi[13] ? (cur_dst + dma_step) : (cur_dst - dma_step);
              tc[active_ch] <= dma_next_tc;
              if (dma_next_tc == 16'd0) begin
                if (cur_con_hi[9]) con[active_ch][1] <= 1'b0;   // TC stop
                if (cur_con_hi[8]) dma_irq_pulse_o[active_ch] <= 1'b1;
              end
              state <= DMA_IDLE;
            end
          end
        end
        DMA_STORE_HI: begin
          if (dma_ack_i) begin
            if (cur_con_hi[10] ^ cur_con_hi[11])
              src_ptr[active_ch] <= cur_con_hi[10] ? (cur_src + 20'd2) : (cur_src - 20'd2);
            if (cur_con_hi[13] ^ cur_con_hi[14])
              dst_ptr[active_ch] <= cur_con_hi[13] ? (cur_dst + 20'd2) : (cur_dst - 20'd2);
            tc[active_ch] <= dma_next_tc;
            if (dma_next_tc == 16'd0) begin
              if (cur_con_hi[9]) con[active_ch][1] <= 1'b0;
              if (cur_con_hi[8]) dma_irq_pulse_o[active_ch] <= 1'b1;
            end
            state <= DMA_IDLE;
          end
        end
        default: state <= DMA_IDLE;
      endcase

      if (pcb_wr_i) begin
        case (pcb_word_addr_i)
          PCB_W_D0SRCL, PCB_W_D1SRCL: src_ptr[wr_ch][15:0]  <= merge_bytes(src_ptr[wr_ch][15:0],  pcb_wdata_i, pcb_be_i);
          PCB_W_D0SRCH, PCB_W_D1SRCH: if (pcb_be_i[0]) src_ptr[wr_ch][19:16] <= pcb_wdata_i[3:0];
          PCB_W_D0DSTL, PCB_W_D1DSTL: dst_ptr[wr_ch][15:0]  <= merge_bytes(dst_ptr[wr_ch][15:0],  pcb_wdata_i, pcb_be_i);
          PCB_W_D0DSTH, PCB_W_D1DSTH: if (pcb_be_i[0]) dst_ptr[wr_ch][19:16] <= pcb_wdata_i[3:0];
          PCB_W_D0TC,   PCB_W_D1TC:   tc[wr_ch]             <= merge_bytes(tc[wr_ch],             pcb_wdata_i, pcb_be_i);
          PCB_W_D0CON,  PCB_W_D1CON: begin
            if (pcb_be_i[1]) con[wr_ch][15:8] <= pcb_wdata_i[15:8];
            if (pcb_be_i[0]) begin
              con[wr_ch][7:4] <= pcb_wdata_i[7:4];
              con[wr_ch][3:2] <= 2'b00;  // Reserved / CHG always reads 0
              if (pcb_wdata_i[2]) con[wr_ch][1] <= pcb_wdata_i[1];
              con[wr_ch][0]   <= pcb_wdata_i[0];
            end
          end
          default: ;
        endcase
      end
    end
  end
endmodule
