`timescale 1ns / 1ps
// Intel 80186/80188 Programmable Interrupt Controller (PCB 20h–3Eh).
// Supports both Master Mode (internal timers/DMA + external INT0..3 with
// Cascade/SFNM, POLL/POLLSTS, EOI) and Slave / iRMX 86 Mode (RELREG[14]=1).
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_pic (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        rst_n,
    input  logic        slave_mode_i,
    // PCB registers
    input  logic        pcb_rd_pulse_i,
    input  logic        pcb_wr_i,
    input  logic [6:0]  pcb_word_addr_i,
    input  logic [15:0] pcb_wdata_i,
    input  logic [1:0]  pcb_be_i,
    output logic [15:0] intvec_o,
    output logic [15:0] poll_o,
    output logic [15:0] pollsts_o,
    output logic [15:0] imask_o,
    output logic [15:0] primsk_o,
    output logic [15:0] inserv_o,
    output logic [15:0] reqst_o,
    output logic [15:0] intsts_o,
    output logic [15:0] tcucon_o,
    output logic [15:0] dma0con_o,
    output logic [15:0] dma1con_o,
    output logic [15:0] i0con_o,
    output logic [15:0] i1con_o,
    output logic [15:0] i2con_o,
    output logic [15:0] i3con_o,
    // Interrupt sources & acknowledgments
    input  logic [2:0]  tmr_irq_pulse_i,
    input  logic [1:0]  dma_irq_pulse_i,
    input  logic [3:0]  int_i,
    input  logic        nmi_ack_i,
    input  logic        cpu_intack_pulse_i,
    // Outputs to EU / BIU / pins
    output logic        cpu_intr_o,
    output logic [7:0]  cpu_vec_o,
    output logic        cpu_cascade_o,
    output logic        cpu_cascade_sel_o,  // 0 = INTA0 (INT0), 1 = INTA1 (INT1)
    output logic        dhlth_o,
    // Slave / iRMX 86 pins (INT3/IRQ, INT1/SELECT, INT2/INTA#)
    output logic        irmx_irq_o,
    output logic        irmx_irq_oe_o,
    output logic [7:0]  irmx_vec_o,
    output logic        irmx_vec_oe_o
);

  logic [7:0]  intvec;
  logic [2:0]  primsk;
  logic [7:0]  inserv;
  logic [7:2]  req_latch;    // Latched bits: [2]=DMA0, [3]=DMA1, [7:4]=edge INT3..0
  logic [2:0]  intsts_tmr;
  logic        intsts_dhlth;
  logic [3:0]  t0con, t1con, t2con;
  logic [3:0]  dma0con, dma1con;
  logic [6:0]  i0con, i1con;
  logic [4:0]  i2con, i3con;
  logic [3:0]  int_sync, int_prev;
  logic        irmx_inta_prev;

  logic [7:0] req_eff;
  logic [7:0] imask_wire;
  logic [2:0] src_prio [0:7];
  logic       win_valid;
  logic [2:0] win_bit;
  logic [7:0] win_vec;
  logic       win_cascade;
  logic       win_cascade_sel;
  logic [1:0] win_tmr_idx;
  logic [2:0] win_slave_id;
  logic [7:0] slave_eoi_clr, master_eoi_clr;
  logic [3:0] highest_inserv, best_prio, master_eoi_top_p;
  logic       sfnm_reenter, eligible, slave_eoi_found, master_eoi_found;
  logic [2:0] master_eoi_top_b;

  assign imask_wire = {
    slave_mode_i ? 1'b0     : i3con[3],
    slave_mode_i ? 1'b0     : i2con[3],
    slave_mode_i ? t2con[3] : i1con[3],
    slave_mode_i ? t1con[3] : i0con[3],
    dma1con[3],
    dma0con[3],
    1'b0,
    t0con[3]
  };

  always_comb begin
    req_eff = 8'd0;
    req_eff[0] = slave_mode_i ? intsts_tmr[0] : (|intsts_tmr);
    req_eff[2] = req_latch[2];
    req_eff[3] = req_latch[3];
    if (slave_mode_i) begin
      req_eff[4] = intsts_tmr[1];
      req_eff[5] = intsts_tmr[2];
    end else begin
      req_eff[4] = i0con[4] ? int_sync[0] : req_latch[4];
      req_eff[5] = i1con[4] ? int_sync[1] : req_latch[5];
      req_eff[6] = i0con[5] ? 1'b0 : (i2con[4] ? int_sync[2] : req_latch[6]); // Disabled when I0CON.C=1
      req_eff[7] = i1con[5] ? 1'b0 : (i3con[4] ? int_sync[3] : req_latch[7]); // Disabled when I1CON.C=1
    end

    src_prio[0] = t0con[2:0];
    src_prio[1] = 3'd7;
    src_prio[2] = dma0con[2:0];
    src_prio[3] = dma1con[2:0];
    src_prio[4] = slave_mode_i ? t1con[2:0] : i0con[2:0];
    src_prio[5] = slave_mode_i ? t2con[2:0] : i1con[2:0];
    src_prio[6] = i2con[2:0];
    src_prio[7] = i3con[2:0];
  end

  // Priority arbitration, nesting & EOI clear-mask decode
  always_comb begin
    highest_inserv = 4'd8;
    for (int b = 0; b < 8; b++) begin
      if (inserv[b] && ({1'b0, src_prio[b]} < highest_inserv))
        highest_inserv = {1'b0, src_prio[b]};
    end

    win_valid = 1'b0;
    win_bit   = 3'd0;
    best_prio = 4'd8;
    sfnm_reenter = 1'b0;
    eligible     = 1'b0;
    for (int b = 0; b < 8; b++) begin
      if (b != 1 && !(slave_mode_i && b >= 6)) begin
        sfnm_reenter = !slave_mode_i &&
            ((b == 4 && i0con[6] && i0con[5]) || (b == 5 && i1con[6] && i1con[5]));
        eligible = req_eff[b] && !imask_wire[b] && (src_prio[b] <= primsk) &&
            ((!inserv[b] && ({1'b0, src_prio[b]} < highest_inserv)) ||
             (sfnm_reenter && ({1'b0, src_prio[b]} <= highest_inserv)));
        if (eligible && ({1'b0, src_prio[b]} < best_prio)) begin
          win_valid = 1'b1;
          win_bit   = b[2:0];
          best_prio = {1'b0, src_prio[b]};
        end
      end
    end

    slave_eoi_clr   = 8'h00;
    slave_eoi_found = 1'b0;
    for (int b = 0; b < 8; b++) begin
      if (!slave_eoi_found && inserv[b] && (src_prio[b] == pcb_wdata_i[2:0])) begin
        slave_eoi_clr[b] = 1'b1;
        slave_eoi_found  = 1'b1;
      end
    end

    master_eoi_clr   = 8'h00;
    master_eoi_top_p = 4'd8;
    master_eoi_top_b = 3'd0;
    master_eoi_found = 1'b0;
    for (int b = 0; b < 8; b++) begin
      if (inserv[b] && ({1'b0, src_prio[b]} < master_eoi_top_p)) begin
        master_eoi_top_p = {1'b0, src_prio[b]};
        master_eoi_top_b = b[2:0];
        master_eoi_found = 1'b1;
      end
    end
    if (master_eoi_found) master_eoi_clr[master_eoi_top_b] = 1'b1;

    win_tmr_idx = 2'd0;
    if (slave_mode_i) begin
      if (win_bit == 3'd4)      win_tmr_idx = 2'd1;
      else if (win_bit == 3'd5) win_tmr_idx = 2'd2;
    end else if (win_bit == 3'd0) begin
      if (intsts_tmr[0])      win_tmr_idx = 2'd0;
      else if (intsts_tmr[1]) win_tmr_idx = 2'd1;
      else                    win_tmr_idx = 2'd2;
    end

    win_slave_id = win_bit;
    win_vec = 8'h00;
    win_cascade = 1'b0;
    win_cascade_sel = 1'b0;
    if (slave_mode_i) begin
      win_vec = {intvec[7:3], win_slave_id};
    end else if (win_valid) begin
      case (win_bit)
        3'd0: win_vec = (win_tmr_idx == 2'd0) ? VEC_T0 : ((win_tmr_idx == 2'd1) ? VEC_T1 : VEC_T2);
        3'd2: win_vec = VEC_DMA0;
        3'd3: win_vec = VEC_DMA1;
        3'd4: begin win_vec = VEC_INT0; win_cascade = i0con[5]; win_cascade_sel = 1'b0; end
        3'd5: begin win_vec = VEC_INT1; win_cascade = i1con[5]; win_cascade_sel = 1'b1; end
        3'd6: win_vec = VEC_INT2;
        3'd7: win_vec = VEC_INT3;
        default: win_vec = 8'h00;
      endcase
    end
  end

  assign intvec_o  = {8'h00, intvec};
  assign pollsts_o = win_valid ? {1'b1, 10'd0, win_vec[4:0]} : 16'h0000;
  assign poll_o    = pollsts_o;
  assign imask_o   = {8'h00, imask_wire};
  assign primsk_o  = {13'd0, primsk};
  assign inserv_o  = {8'h00, inserv};
  assign reqst_o   = {8'h00, req_eff};
  assign intsts_o  = {intsts_dhlth, 12'd0, intsts_tmr};
  assign tcucon_o  = {12'd0, t0con};
  assign dma0con_o = {12'd0, dma0con};
  assign dma1con_o = {12'd0, dma1con};
  assign i0con_o   = slave_mode_i ? {12'd0, t1con} : {9'd0, i0con};
  assign i1con_o   = slave_mode_i ? {12'd0, t2con} : {9'd0, i1con};
  assign i2con_o   = slave_mode_i ? 16'h0000       : {11'd0, i2con};
  assign i3con_o   = slave_mode_i ? 16'h0000       : {11'd0, i3con};
  assign dhlth_o   = intsts_dhlth;

  // CPU INTR routing:
  // Master mode: routed via internal PIC (or Cascade external INTA when C=1)
  // Slave mode: external master interrupts the 80186 directly via INT0 pin
  assign cpu_intr_o        = slave_mode_i ? int_sync[0] : win_valid;
  assign cpu_vec_o         = win_vec;
  assign cpu_cascade_o     = slave_mode_i ? 1'b1 : win_cascade;
  assign cpu_cascade_sel_o = win_cascade_sel;

  // Slave / iRMX 86 external master signals
  // INT3/IRQ asserted HIGH whenever internal slave PIC has an unmasked pending IRQ.
  // External master drives INT1/SELECT HIGH + INT2/INTA# LOW to read vector.
  assign irmx_irq_o    = win_valid;
  assign irmx_irq_oe_o = slave_mode_i;
  assign irmx_vec_o    = win_vec;
  assign irmx_vec_oe_o = slave_mode_i && int_sync[1] && !int_sync[2];

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      intvec         <= 8'h00;
      primsk         <= 3'b111;
      inserv         <= 8'h00;
      req_latch      <= 6'h00;
      intsts_tmr     <= 3'b000;
      intsts_dhlth   <= 1'b0;
      t0con          <= 4'hF;
      t1con          <= 4'hF;
      t2con          <= 4'hF;
      dma0con        <= 4'hF;
      dma1con        <= 4'hF;
      i0con          <= 7'h0F;
      i1con          <= 7'h0F;
      i2con          <= 5'h0F;
      i3con          <= 5'h0F;
      int_sync       <= 4'h0;
      int_prev       <= 4'h0;
      irmx_inta_prev <= 1'b0;
    end else if (clk_en) begin
      int_prev <= int_sync;
      int_sync <= int_i;
      irmx_inta_prev <= slave_mode_i && int_sync[1] && !int_sync[2];

      // Latch Timer/DMA pulses and rising edges on edge-triggered INT0..3
      for (int t = 0; t < 3; t++) begin
        if (tmr_irq_pulse_i[t]) intsts_tmr[t] <= 1'b1;
      end
      if (dma_irq_pulse_i[0]) req_latch[2] <= 1'b1;
      if (dma_irq_pulse_i[1]) req_latch[3] <= 1'b1;
      if (!slave_mode_i) begin
        if (int_sync[0] && !int_prev[0] && !i0con[4]) req_latch[4] <= 1'b1;
        if (int_sync[1] && !int_prev[1] && !i1con[4]) req_latch[5] <= 1'b1;
        if (int_sync[2] && !int_prev[2] && !i2con[4] && !i0con[5]) req_latch[6] <= 1'b1;
        if (int_sync[3] && !int_prev[3] && !i3con[4] && !i1con[5]) req_latch[7] <= 1'b1;
      end

      if (nmi_ack_i) intsts_dhlth <= 1'b1;

      // Acknowledge winning PIC source (Master INTA/POLL, or Slave INTA# trailing edge)
      if ((!slave_mode_i && (cpu_intack_pulse_i || (pcb_rd_pulse_i && pcb_word_addr_i == PCB_W_POLL))) ||
          (slave_mode_i && irmx_inta_prev && (!int_sync[1] || int_sync[2]))) begin
        if (win_valid) begin
          inserv[win_bit] <= 1'b1;
          case (win_bit)
            3'd2: req_latch[2] <= 1'b0;
            3'd3: req_latch[3] <= 1'b0;
            3'd4: if (!slave_mode_i) req_latch[4] <= 1'b0;
            3'd5: if (!slave_mode_i) req_latch[5] <= 1'b0;
            3'd6: if (!slave_mode_i) req_latch[6] <= 1'b0;
            3'd7: if (!slave_mode_i) req_latch[7] <= 1'b0;
            default: ;
          endcase
          if ((!slave_mode_i && win_bit == 3'd0) || (slave_mode_i && (win_bit == 3'd0 || win_bit == 3'd4 || win_bit == 3'd5))) begin
            intsts_tmr[win_tmr_idx] <= 1'b0;
          end
        end
      end

      // CPU writes
      if (pcb_wr_i) begin
        case (pcb_word_addr_i)
          PCB_W_INTVEC: if (slave_mode_i && pcb_be_i[0]) intvec <= pcb_wdata_i[7:0] & 8'hF8;
          PCB_W_EOI: begin
            if (slave_mode_i) begin
              for (int b = 0; b < 8; b++) begin
                if (slave_eoi_clr[b]) inserv[b] <= 1'b0;
              end
            end else if (pcb_wdata_i[15]) begin
              for (int b = 0; b < 8; b++) begin
                if (master_eoi_clr[b]) inserv[b] <= 1'b0;
              end
            end else begin
              // Master Specific EOI by vector type [4:0]
              case ({3'b000, pcb_wdata_i[4:0]})
                VEC_T0, VEC_T1, VEC_T2: inserv[0] <= 1'b0;
                VEC_DMA0:               inserv[2] <= 1'b0;
                VEC_DMA1:               inserv[3] <= 1'b0;
                VEC_INT0:               inserv[4] <= 1'b0;
                VEC_INT1:               inserv[5] <= 1'b0;
                VEC_INT2:               inserv[6] <= 1'b0;
                VEC_INT3:               inserv[7] <= 1'b0;
                default: ;
              endcase
            end
          end
          PCB_W_IMASK: if (pcb_be_i[0]) begin
            t0con[3]   <= pcb_wdata_i[0];
            dma0con[3] <= pcb_wdata_i[2];
            dma1con[3] <= pcb_wdata_i[3];
            if (slave_mode_i) begin
              t1con[3] <= pcb_wdata_i[4];
              t2con[3] <= pcb_wdata_i[5];
            end else begin
              i0con[3] <= pcb_wdata_i[4];
              i1con[3] <= pcb_wdata_i[5];
              i2con[3] <= pcb_wdata_i[6];
              i3con[3] <= pcb_wdata_i[7];
            end
          end
          PCB_W_PRIMSK: if (pcb_be_i[0]) primsk <= pcb_wdata_i[2:0];
          PCB_W_INSERV: if (pcb_be_i[0]) inserv <= pcb_wdata_i[7:0] & (slave_mode_i ? 8'h3D : 8'hFD);
          PCB_W_REQST:  if (pcb_be_i[0]) req_latch[3:2] <= pcb_wdata_i[3:2];
          PCB_W_INTSTS: begin
            if (pcb_be_i[1]) intsts_dhlth <= pcb_wdata_i[15];
            if (pcb_be_i[0]) intsts_tmr   <= pcb_wdata_i[2:0];
          end
          PCB_W_TCUCON:  if (pcb_be_i[0]) t0con   <= pcb_wdata_i[3:0];
          PCB_W_DMA0CON: if (pcb_be_i[0]) dma0con <= pcb_wdata_i[3:0];
          PCB_W_DMA1CON: if (pcb_be_i[0]) dma1con <= pcb_wdata_i[3:0];
          PCB_W_I0CON:   if (pcb_be_i[0]) begin
            if (slave_mode_i) t1con <= pcb_wdata_i[3:0];
            else              i0con <= pcb_wdata_i[6:0];
          end
          PCB_W_I1CON:   if (pcb_be_i[0]) begin
            if (slave_mode_i) t2con <= pcb_wdata_i[3:0];
            else              i1con <= pcb_wdata_i[6:0];
          end
          PCB_W_I2CON:   if (pcb_be_i[0] && !slave_mode_i) i2con <= pcb_wdata_i[4:0];
          PCB_W_I3CON:   if (pcb_be_i[0] && !slave_mode_i) i3con <= pcb_wdata_i[4:0];
          default: ;
        endcase
      end
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic [6:0] unused_pic_wdata_res;
  assign unused_pic_wdata_res = pcb_wdata_i[14:8];
  /* verilator lint_on UNUSEDSIGNAL */
endmodule
