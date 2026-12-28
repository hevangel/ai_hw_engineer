`timescale 1ns/1ps
// DEC PDP-7 reconstructed from five Am2901 slices and one Am2910: the full
// instruction set with the Type 177 extended arithmetic element, 32K words
// with the Type 148 extend mode, program interrupt and the standard I/O.
// See spec/spec.md for the sourced contract and the assumption ledger.
`ifndef PDP7_AM29XX_SV
`define PDP7_AM29XX_SV

module pdp7_am29xx (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [17:0] sr_i,          // console ACCUMULATOR switches
    input  logic        resume_i,      // CONTINUE after a halt
    input  logic        tick_i,        // clock line-frequency tick
    input  logic        kbd_valid_i,
    input  logic [7:0]  kbd_data_i,
    output logic        kbd_pop_o,
    input  logic        tape_valid_i,
    input  logic [7:0]  tape_data_i,
    output logic        tape_pop_o,
    output logic [7:0]  tty_data_o,
    output logic        tty_stb_o,
    output logic [7:0]  punch_data_o,
    output logic        punch_stb_o,
    // Architectural state for the panel and the oracle trace.
    output logic [14:0] pc_o,
    output logic [17:0] ac_o,
    output logic [17:0] mq_o,
    output logic        l_o,
    output logic [17:0] ir_o,
    output logic [17:0] mb_o,
    output logic [14:0] ma_o,
    output logic        ion_o,
    output logic        memm_o,
    output logic [5:0]  sc_o,
    output logic        halted_o,
    output logic [31:0] microcycles_o,
    output logic [11:0] microaddr_o,
    // Instruction-start trace (state before execution, SIMH history order).
    output logic        trace_o,
    output logic [14:0] trace_pc_o,
    output logic [17:0] trace_ir_o,
    output logic        trace_l_o,
    output logic [17:0] trace_ac_o,
    output logic [17:0] trace_mq_o,
    // Host memory port.
    input  logic [14:0] host_addr_i,
    input  logic [17:0] host_wdata_i,
    input  logic        host_we_i,
    input  logic        host_pc_we_i,  // panel START address (load PC)
    output logic [17:0] host_rdata_o,
    // Type 24 drum image (host): word address, data a read returns at once.
    output logic [16:0] drm_addr_o,
    input  logic [17:0] drm_rdata_i,
    output logic [17:0] drm_wdata_o,
    output logic        drm_we_o,
    // Type 647 line printer (host holds the line buffer and the paper).
    input  logic        lpt_online_i,
    output logic        lpt_stb_o,
    output logic [2:0]  lpt_cmd_o,
    output logic [17:0] lpt_word_o,
    // Type 550 DECtape, drives 0-7 (host holds the tape images, addressed
    // {drive, block * 256 + word}).
    input  logic [7:0]  dt_att_i,
    input  logic [7:0]  dt_wlk_i,
    output logic [20:0] dt_maddr_o,
    input  logic [17:0] dt_mrdata_i,
    output logic [17:0] dt_mwdata_o,
    output logic        dt_mwe_o,
    output logic        dt_csum_miss_o,
    // Type 340 display: one plotted point per strobe (raster 0-1023).
    output logic        dpy_stb_o,
    output logic [9:0]  dpy_x_o,
    output logic [9:0]  dpy_y_o,
    output logic [2:0]  dpy_int_o
);

  `include "pdp7_defs.svh"

  pdp7_uc_pkg::pdp7_uc_t uc, uc_rom;

  logic [14:0] pc_q, ma_q, ea_q;
  logic [17:0] ir_q, mb_q, mem_rdata;
  logic        l_q, memm_q, emir_q, ion_q, ion_def_q, skp_q;
  logic [5:0]  sc_q;
  logic        sgn_q, linit_q, t_q, cy_q;
  logic        halted_q, g_skip_q;
  logic [31:0] microcycles_q;
  logic [11:0] micro_addr;

  logic [19:0] y_bus, y_q;
  logic [17:0] d_val, ac_m, mq_m;
  logic        shf_lout, cond;
  logic [17:0] io_data;
  logic        io_skip, io_int, io_evt, io_clkinc;
  logic        drm_evt, drm_done, drm_dma, drm_mwe;
  logic        lpt_evt, lpt_done, lpt_err;
  logic        dt_evt, dt_int, dt_iors, dt_skip, dt_sel_q;
  logic [17:0] dt_data;
  logic [14:0] drm_maddr;
  logic [17:0] drm_mwdata;
  logic [11:0] dpy_maddr, dpy_dac;
  logic [17:0] dpy_mrdata;
  logic        dpy_vedge, dpy_hedge, dpy_lphit, dpy_stop;

  wire [3:0] op = ir_q[17:14];
  wire [14:0] pc_next = {pc_q[14:13], pc_q[12:0] + 13'd1};

  // ------------------------------------------------------------ memory
  pdp7_memory memory (
      .clk_i(clk_i),
      .cpu_addr_i(ma_q),
      .cpu_wdata_i(y_q[17:0]),
      .cpu_we_i(uc.mem_we),
      .cpu_rdata_o(mem_rdata),
      .host_addr_i(drm_dma ? drm_maddr : host_addr_i),
      .host_wdata_i(drm_dma ? drm_mwdata : host_wdata_i),
      .host_we_i(drm_dma ? drm_mwe : host_we_i),
      .host_rdata_o(host_rdata_o),
      .dpy_addr_i({3'd0, dpy_maddr}),
      .dpy_rdata_o(dpy_mrdata)
  );

  // ---------------------------------------------------------- datapath
  pdp7_datapath datapath (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .ir_i(ir_q),
      .mb_i(mb_q),
      .mem_i(mem_rdata),
      .pc_i(pc_q),
      .ea_i(ea_q),
      .sr_i(sr_i),
      .jmsw_i({l_q, memm_q, 1'b0, pc_q}),
      .cal20_i(memm_q ? 15'o20 : {pc_q[14:13], 13'o20}),
      .devdata_i(dt_sel_q ? dt_data : io_data),
      .sc_i(sc_q),
      .l_i(l_q),
      .linit_i(linit_q),
      .t_i(t_q),
      .cy_i(cy_q),
      .y_o(y_bus),
      .d_o(d_val),
      .shf_lout_o(shf_lout),
      .ac_o(ac_m),
      .mq_o(mq_m)
  );

  // Y register: the slice Y outputs captured at mid-cycle, when the A/B
  // latches are closed and F is stable. The rising-edge glue (link, EA,
  // memory write data, the sequencer's Y conditions) reads this copy; the
  // live Y bus at the rising edge is not safe because the slice RAM write of
  // the low phase reopens through the transparent A latch.
  always_ff @(negedge clk_i or negedge rst_n_i)
    if (!rst_n_i) y_q <= '0; else y_q <= y_bus;

  // --------------------------------------------------------------- I/O
  pdp7_io io (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .inst_i(uc.trace),
      .strobe_i(uc.io_strobe),
      .ir_i(ir_q),
      .ac_i(ac_m),
      .ion_i(ion_q),
      .evt_ack_i(uc.evt_ack),
      .y_zero_i(y_q[17:0] == 18'd0),
      .drm_done_i(drm_done),
      .lpt_done_i(lpt_done),
      .lpt_err_i(lpt_err),
      .dt_int_i(dt_int),
      .dt_iors_i(dt_iors),
      .dpy_dac_i(dpy_dac),
      .dpy_vedge_i(dpy_vedge),
      .dpy_lphit_i(dpy_lphit),
      .dpy_hedge_i(dpy_hedge),
      .dpy_stop_i(dpy_stop),
      .evt_o(io_evt),
      .clk_inc_o(io_clkinc),
      .data_o(io_data),
      .skip_o(io_skip),
      .int_o(io_int),
      .tick_i(tick_i),
      .kbd_valid_i(kbd_valid_i),
      .kbd_data_i(kbd_data_i),
      .kbd_pop_o(kbd_pop_o),
      .tape_valid_i(tape_valid_i),
      .tape_data_i(tape_data_i),
      .tape_pop_o(tape_pop_o),
      .tty_data_o(tty_data_o),
      .tty_stb_o(tty_stb_o),
      .punch_data_o(punch_data_o),
      .punch_stb_o(punch_stb_o)
  );

  // ------------------------------------------------------ Type 24 drum
  pdp7_drm drum (
      .clk_i(clk_i), .rst_n_i(rst_n_i), .inst_i(uc.trace), .strobe_i(uc.io_strobe),
      .dev_i(ir_q[11:6]), .pulse_i({ir_q[5:4], 1'b0, ir_q[2:0]}), .ac_i(ac_m),
      .evt_ack_i(uc.evt_ack), .evt_o(drm_evt), .done_o(drm_done),
      .dma_o(drm_dma), .addr_o(drm_maddr), .wdata_o(drm_mwdata), .we_o(drm_mwe),
      .rdata_i(host_rdata_o),
      .daddr_o(drm_addr_o), .drdata_i(drm_rdata_i), .dwdata_o(drm_wdata_o), .dwe_o(drm_we_o));

  // ------------------------------------------------- Type 647 printer
  pdp7_lpt lpt (
      .clk_i(clk_i), .rst_n_i(rst_n_i), .inst_i(uc.trace), .strobe_i(uc.io_strobe),
      .dev_i(ir_q[11:6]), .pulse_i({ir_q[5:4], 1'b0, ir_q[2:0]}), .ac_i(ac_m),
      .evt_ack_i(uc.evt_ack), .evt_o(lpt_evt), .done_o(lpt_done), .err_o(lpt_err),
      .online_i(lpt_online_i), .stb_o(lpt_stb_o), .cmd_o(lpt_cmd_o), .word_o(lpt_word_o));

  // ------------------------------------------------- Type 340 display
  pdp7_dpy dpy (
      .clk_i(clk_i), .rst_n_i(rst_n_i), .inst_i(uc.trace), .strobe_i(uc.io_strobe),
      .dev_i(ir_q[11:6]), .pulse_i({ir_q[5:4], 1'b0, ir_q[2:0]}), .ac_i(ac_m),
      .maddr_o(dpy_maddr), .mrdata_i(dpy_mrdata), .dac_o(dpy_dac),
      .vedge_o(dpy_vedge), .hedge_o(dpy_hedge), .lphit_o(dpy_lphit), .stopped_o(dpy_stop),
      .pt_stb_o(dpy_stb_o), .pt_x_o(dpy_x_o), .pt_y_o(dpy_y_o), .pt_int_o(dpy_int_o));

  // ------------------------------------------------ Type 550 DECtape
  pdp7_dt dt (
      .clk_i(clk_i), .rst_n_i(rst_n_i), .inst_i(uc.trace), .strobe_i(uc.io_strobe),
      .dev_i(ir_q[11:6]), .pulse_i({ir_q[5:4], 1'b0, ir_q[2:0]}), .ac_i(ac_m),
      .data_o(dt_data), .skip_o(dt_skip), .evt_o(dt_evt), .evt_ack_i(uc.evt_ack),
      .int_o(dt_int), .iors_o(dt_iors), .att_i(dt_att_i), .wlk_i(dt_wlk_i),
      .maddr_o(dt_maddr_o), .mrdata_i(dt_mrdata_i), .mwdata_o(dt_mwdata_o), .mwe_o(dt_mwe_o),
      .csum_miss_o(dt_csum_miss_o));
  // The IOT result (AC and skip) comes from the DECtape control for its
  // devices, from pdp7_io for the rest.
  always_ff @(posedge clk_i or negedge rst_n_i)
    if (!rst_n_i) dt_sel_q <= 1'b0;
    else if (uc.io_strobe) dt_sel_q <= ir_q[11:6] == 6'o75 || ir_q[11:6] == 6'o76;

  // --------------------------------------------------------- sequencer
  pdp7_microseq sequencer (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .cond_i(cond),
      .ir_i(ir_q),
      .uc_o(uc_rom),
      .addr_o(micro_addr)
  );

  // Control-word pipeline register.
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) uc <= '0;
    else uc <= uc_rom;
  end

  // -------------------------------------------------------- conditions
  // Operate-group skip: SMA (IR6), SZA (IR7), SNL (IR8) ORed, IR9 inverts.
  logic opr_skip;
  assign opr_skip = ir_q[9] ^ ((ir_q[6] & ac_m[17]) | (ir_q[7] & (ac_m == 18'd0)) |
                               (ir_q[8] & l_q));

  always_comb begin
    if (uc.cc >= 6'd32) cond = ir_q[uc.cc[4:0]];
    else begin
      unique case (uc.cc)
        CC_FALSE:   cond = 1'b0;
        CC_TRUE:    cond = 1'b1;
        // Indirect bit of the memory-reference group (CAL resolves its own).
        CC_IND:     cond = ir_q[13] && (op != 4'o00) && (op <= 4'o14);
        CC_AUTOIDX: cond = (ea_q[12:3] == 10'd1);          // 010-017 of a field
        CC_INT:     cond = io_int && ion_q && !ion_def_q;
        CC_HALTED:  cond = halted_q;
        CC_ROT:     cond = ir_q[3] ^ ir_q[4];              // both: no rotate
        CC_Y_ZERO:  cond = (y_q[17:0] == 18'd0);
        CC_Y18:     cond = y_q[18];
        CC_IO_SKIP: cond = (dt_sel_q ? dt_skip : io_skip) | g_skip_q;
        CC_SC_LAST: cond = (sc_q == 6'd1);
        CC_SC_GT1:  cond = (sc_q > 6'd1);
        CC_SC_ZERO: cond = (sc_q == 6'd0);
        CC_T:       cond = t_q;
        CC_MQ0:     cond = mq_m[0];
        CC_NORM:    cond = ac_m[17] ^ ac_m[16];
        CC_SGN:     cond = sgn_q;
        CC_SGNXLI:  cond = sgn_q ^ linit_q;
        CC_EVT:     cond = io_evt || drm_evt || lpt_evt || dt_evt;
        CC_CLKT:    cond = io_clkinc;
        default:    cond = 1'b0;
      endcase
    end
  end

  // ------------------------------------------------------------ registers
  logic memm_eff;
  // SIMH Ia: an indirect JMP with extend-mode restore pending leaves extend
  // mode when bit 16 (numeric) of the pointer is clear.
  assign memm_eff = (op == 4'o14 && emir_q && !y_q[16]) ? 1'b0 : memm_q;

  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      pc_q <= '0; ma_q <= '0; ea_q <= '0; ir_q <= '0; mb_q <= '0;
      l_q <= 1'b0; memm_q <= 1'b0; emir_q <= 1'b0; ion_q <= 1'b0; ion_def_q <= 1'b0;
      skp_q <= 1'b0; sc_q <= '0; sgn_q <= 1'b0; linit_q <= 1'b0; t_q <= 1'b0; cy_q <= 1'b0;
      halted_q <= 1'b0; g_skip_q <= 1'b0; microcycles_q <= '0;
      trace_o <= 1'b0; trace_pc_o <= '0; trace_ir_o <= '0; trace_l_o <= 1'b0;
      trace_ac_o <= '0; trace_mq_o <= '0;
    end else begin
      microcycles_q <= microcycles_q + 32'd1;

      if (resume_i) halted_q <= 1'b0;
      if (uc.halt) halted_q <= 1'b1;

      if (host_pc_we_i) pc_q <= host_wdata_i[14:0];
      else if (uc.pc_load) pc_q <= d_val[14:0];
      else if (uc.pc_inc || uc.skip || (uc.skp_do && skp_q)) pc_q <= pc_next;

      unique case (uc.ma_sel)
        MA_D:  ma_q <= d_val[14:0];
        MA_EA: ma_q <= ea_q;
        MA_PC: ma_q <= pc_q;
        default: ;
      endcase

      if (uc.ir_load) ir_q <= mem_rdata;
      if (uc.mb_load) mb_q <= mem_rdata;

      if (uc.ea_dir) ea_q <= {ma_q[14:13], ir_q[12:0]};
      else if (uc.ea_load) ea_q <= d_val[14:0];
      else if (uc.ea_ind) begin
        ea_q <= memm_eff ? y_q[14:0] : {ea_q[14:13], y_q[12:0]};
        if (op == 4'o14) begin
          memm_q <= memm_eff;
          emir_q <= 1'b0;
        end
      end

      unique case (uc.lop)
        LOP_CLR:   l_q <= 1'b0;
        LOP_SET:   l_q <= 1'b1;
        LOP_TGL18: l_q <= l_q ^ y_q[18];
        LOP_Y18:   l_q <= y_q[18];
        LOP_SHF:   l_q <= shf_lout;
        LOP_OVF:   l_q <= l_q | (~(ac_m[17] ^ mb_q[17]) & (ac_m[17] ^ y_q[17]));
        LOP_OPRL:  l_q <= (ir_q[11] ? 1'b0 : l_q) ^ ir_q[1];
        LOP_AC17:  l_q <= ac_m[17];
        default: ;
      endcase

      if (uc.skp_cap) skp_q <= opr_skip;
      unique case (uc.sc_op)
        SC_LOAD: sc_q <= ir_q[5:0];
        SC_DEC:  sc_q <= sc_q - 6'd1;
        default: ;
      endcase
      if (uc.sgn_cap) sgn_q <= ir_q[11] & ac_m[17];
      if (uc.linit_cap) linit_q <= l_q;
      if (uc.t_cap) t_q <= l_q;
      if (uc.cy_cap) cy_q <= y_q[18];

      // Instruction start (SIMH xct_instr): the ION delay counts down here.
      if (uc.trace && ion_def_q) ion_def_q <= 1'b0;

      // Processor IOTs: interrupt control (00) and extend mode (77).
      if (uc.io_strobe) begin
        g_skip_q <= 1'b0;
        if (ir_q[11:6] == 6'o00) begin
          if ({ir_q[5:4], ir_q[2:0]} == 5'b00_010) ion_q <= 1'b0;          // IOF 700002
          else if ({ir_q[5:4], ir_q[2:0]} == 5'b10_010) begin              // ION 700042
            ion_q <= 1'b1;
            ion_def_q <= 1'b1;
          end
        end else if (ir_q[11:6] == 6'o77) begin
          unique case ({ir_q[5:4], ir_q[2:0]})
            5'b00_001: g_skip_q <= memm_q;                                 // SEM
            5'b00_010: memm_q <= 1'b1;                                     // EEM
            5'b10_010: begin memm_q <= 1'b1; emir_q <= 1'b1; end           // EMIR
            5'b00_100: memm_q <= 1'b0;                                     // LEM
            default: ;
          endcase
        end
      end

      if (uc.int_ack) begin
        ion_q <= 1'b0;
        memm_q <= 1'b0;
        emir_q <= 1'b0;
      end

      trace_o <= uc.trace;
      if (uc.trace) begin
        trace_pc_o <= ma_q;
        trace_ir_o <= ir_q;
        trace_l_o <= l_q;
        trace_ac_o <= ac_m;
        trace_mq_o <= mq_m;
      end
    end
  end

  assign pc_o = pc_q;
  assign ac_o = ac_m;
  assign mq_o = mq_m;
  assign l_o = l_q;
  assign ir_o = ir_q;
  assign mb_o = mb_q;
  assign ma_o = ma_q;
  assign ion_o = ion_q;
  assign memm_o = memm_q;
  assign sc_o = sc_q;
  assign halted_o = halted_q;
  assign microcycles_o = microcycles_q;
  assign microaddr_o = micro_addr;

endmodule

`endif
