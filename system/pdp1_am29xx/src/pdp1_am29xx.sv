`timescale 1ns/1ps
// DEC PDP-1 reconstructed from five Am2901 slices and one Am2910, with the
// 1961 instruction set, 4K-64K words of core memory with the Type 15
// memory extension control (extend mode), console and standard I/O.
// See spec/spec.md for the sourced contract and the assumption ledger.
`ifndef PDP1_AM29XX_SV
`define PDP1_AM29XX_SV

module pdp1_am29xx (
    input  logic        clk_i,
    input  logic        rst_n_i,
    input  logic [17:0] tw_i,
    input  logic [5:0]  ss_i,
    input  logic        resume_i,       // CONTINUE
    // Console keys (F-15D "Console Lever Switches"). STOP halts at the next
    // instruction boundary. The others act while the machine is halted.
    input  logic        stop_i,
    input  logic        key_stb_i,
    input  logic [1:0]  key_i,          // 0 START, 1 EXAMINE, 2 DEPOSIT, 3 READ IN
    input  logic        key_up_i,       // START pushed up: enter sequence break mode
    input  logic [15:0] ta_i,           // extension (15:12) and address switches
    input  logic        ext_sw_i,       // EXTEND switch
    output logic        key_busy_o,     // key action in progress
    output logic        readin_o,       // READ IN light
    // Paper tape and keyboard queues from the host bridge.
    input  logic        tape_valid_i,
    input  logic [17:0] tape_data_i,
    output logic        tape_pop_o,
    input  logic        kbd_valid_i,
    input  logic [17:0] kbd_data_i,
    output logic        kbd_pop_o,
    // Device outputs.
    output logic [17:0] tty_data_o,
    output logic        tty_stb_o,
    output logic [17:0] punch_data_o,
    output logic        punch_stb_o,
    output logic [7:0]  lpt_char_o,
    output logic        lpt_stb_o,
    output logic [9:0]  dpy_x_o,
    output logic [9:0]  dpy_y_o,
    output logic [2:0]  dpy_int_o,
    output logic        dpy_stb_o,
    // Sequence-break request from a device model (display frame).
    input  logic        sbs_req_i,
    input  logic        sbs16_i,
    input  logic        drp_sel_i,      // Type 23 parallel drum in place of the Type 24
    input  logic        tick_i,
    input  logic [17:0] ctl_i,
    input  logic        pen_en_i,
    input  logic [9:0]  pen_x_i,
    input  logic [9:0]  pen_y_i,
    output logic [17:0] dt_maddr_o,
    input  logic [17:0] dt_mrdata_i,
    output logic [17:0] dt_mwdata_o,
    output logic        dt_mwe_o,
    output logic        dt_csum_miss_o,
    output logic [16:0] drm_maddr_o,
    input  logic [17:0] drm_mrdata_i,
    output logic [17:0] drm_mwdata_o,
    output logic        drm_mwe_o,
    // Architectural state for the panel and the oracle trace.
    input  logic [4:0]  mem_banks_i,    // fitted 4K core banks, 1-16 (strap)
    output logic [15:0] pc_o,
    output logic [17:0] ac_o,
    output logic [17:0] io_o,
    output logic [17:0] ir_o,
    output logic [17:0] mb_o,
    output logic [15:0] ma_o,
    output logic        ov_o,
    output logic        halted_o,
    output logic        illegal_o,
    output logic        sbs_enb_o,
    output logic        sbs_pending_o,
    output logic [5:0]  flag_o,
    output logic [31:0] microcycles_o,
    output logic [31:0] core_cycles_o,
    output logic [11:0] microaddr_o,
    output logic [17:0] dbg_d_o,
    output logic [19:0] dbg_y_o,
    output logic [32:0] dbg_uc_o,
    // Instruction-start trace (state before execution).
    output logic        trace_o,
    output logic [15:0] trace_pc_o,
    output logic [17:0] trace_ir_o,
    output logic [17:0] trace_ac_o,
    output logic [17:0] trace_io_o,
    output logic        trace_ov_o,
    output logic [5:0]  trace_pf_o,
    output logic [31:0] trace_micro_o,
    // Host memory loader port.
    input  logic [15:0] host_addr_i,
    input  logic [17:0] host_wdata_i,
    input  logic        host_we_i,
    output logic [17:0] host_rdata_o
);

  `include "pdp1_defs.svh"

  pdp1_uc_pkg::pdp1_uc_t uc, uc_rom;
  logic [99:0] uc_dbg;

  logic [11:0] micro_addr;
  logic [15:0] pc_q, ma_q;
  // Type 15 memory extension (SIMH extm, EPCMASK): PC<15:12> is the bank of
  // every direct address; in extend mode an indirect word supplies a 16-bit
  // address in one level. eabank_q is the bank of the effective address
  // being formed (IR<11:0> holds its low twelve bits).
  logic        extm_q, ind_ext_q;
  logic [3:0]  eabank_q;
  logic [17:0] ir_q, mb_q, mem_rdata;
  logic        ov_q, halted_q, illegal_q;
  logic [3:0]  nfc_q;
  logic [31:0] microcycles_q, core_cycles_q;
  logic        trace_q;
  logic [15:0] trace_pc_q;
  logic [17:0] trace_ir_q, trace_ac_q, trace_io_q;
  // Break dismissal: JMP I 0001 executed (SIMH 1-channel DBK test on the
  // instruction word captured at instruction start).
  logic sbs_dbk;
  logic [3:0] sbs_lvl;
  logic       sbs_on, ind_ov_q;
  // SIMH: JMP I 00x1 with SBS on (16-ch: any level x; 1-ch: x = 0) dismisses
  // the break and restores OV from bit 0 of the saved word.
  // The JMP must be in bank 0. Its indirect word is read in one level and
  // carries OV (bit 0), extend mode (bit 1) and a 16-bit PC (SIMH).
  logic dbk_cand;
  assign dbk_cand = sbs_on && pc_q[15:12] == 4'd0 && (trace_ir_q[17:13] == 5'o30) && trace_ir_q[12] &&
                    ((trace_ir_q[11:0] & 12'o7703) == 12'o0001) && (sbs16_i || trace_ir_q[5:2] == 4'd0);
  assign sbs_dbk = uc.pc_load && dbk_cand;
  logic        trace_ov_q;
  logic [5:0]  trace_pf_q;
  logic [31:0] trace_micro_q;

  logic [19:0] y_bus, ac_mirror, io_mirror;
  logic [17:0] shf_value, d_eff;
  logic        alu_zero, ov_next, cond;
  logic [5:0]  flag_q;
  logic [5:0]  flag_set, flag_clr;
  logic [17:0] devdata;
  logic        io_ready, rdr_busy, tti_flag;
  logic        lpt_busy;
  // ------------------------------------------------ Type 550 DECtape
  logic        dt_strobe, dt_due, dt_req, dt_sel_q;
  logic [17:0] dt_data, io_devdata;
  assign dt_strobe = uc.io_strobe && !rim && ir_q[5:0] == 6'o01 && ir_q[10:6] != 5'd0;
  pdp1_dt dectape (
      .clk_i(clk_i), .rst_n_i(rst_n_i),
      .inst_i(uc.ir_load && uc.pc_inc),
      .strobe_i(dt_strobe), .pulse_i(ir_q[10:6]), .io_i(io_mirror[17:0]),
      .data_o(dt_data), .due_o(dt_due),
      .ph_a_i(micro_addr == 12'h0F0), .ph_b_i(micro_addr == 12'h0F1),
      .req_o(dt_req),
      .maddr_o(dt_maddr_o), .mrdata_i(dt_mrdata_i), .mwdata_o(dt_mwdata_o), .mwe_o(dt_mwe_o),
      .csum_miss_o(dt_csum_miss_o));
  always_ff @(posedge clk_i or negedge rst_n_i)
    if (!rst_n_i) dt_sel_q <= 1'b0; else if (uc.io_strobe) dt_sel_q <= dt_strobe;
  assign devdata = dt_sel_q ? dt_data : io_devdata;
  logic        io_skip;
  logic        drp_hold;
  localparam logic [11:0] EVT_ADDR = 12'h00B;   // microcode EVT (pdp1_uc.lst)
  logic        drm_dma, drm_we_o;
  logic [15:0] drm_addr_o;
  logic [17:0] drm_wdata_o;
  logic        skip_cond, skip_true;
  logic        mr_indirect;
  logic [3:0]  nfc_next;
  logic [5:0]  flag_mask;
  logic [2:0]  flag_sel_eff;

  // ----------------------------------------------------------- console keys
  // A key pressed while halted is held until the microcode takes it (KEYS in
  // pdp1_uc.uc). READ IN stays held for the whole read-in, which borrows the
  // reader's rpb-with-wait path and takes instruction words from the reader.
  logic       key_pend_q, key_up_q, stop_q, rim, key_start;
  logic [1:0] key_q;
  assign rim = key_pend_q && key_q == 2'd3;
  assign key_start = uc.key_run && key_q == 2'd0;
  assign key_busy_o = key_pend_q;
  assign readin_o = rim;
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      key_pend_q <= 1'b0; key_q <= 2'd0; key_up_q <= 1'b0; stop_q <= 1'b0;
    end else begin
      if (uc.key_ack) key_pend_q <= 1'b0;
      else if (key_stb_i && halted_q && !key_pend_q) begin
        key_pend_q <= 1'b1; key_q <= key_i; key_up_q <= key_up_i;
      end
      if (uc.halt || uc.illegal || uc.key_ack || (halted_q && !rim)) stop_q <= 1'b0;
      else if (stop_i) stop_q <= 1'b1;
    end
  end

  // ---------------------------------------------------------------- memory
  logic cpu_we;
  assign cpu_we = (uc.mem_op == MEM_WRITE);

  pdp1_memory memory (
      .clk_i(clk_i),
      .banks_i(mem_banks_i),
      .cpu_addr_i(ma_q),
      .cpu_wdata_i(y_bus[17:0]),
      .cpu_we_i(cpu_we),
      .cpu_rdata_o(mem_rdata),
      .host_addr_i(drm_dma ? drm_addr_o : host_addr_i),
      .host_wdata_i(drm_dma ? drm_wdata_o : host_wdata_i),
      .host_we_i(drm_dma ? drm_we_o : host_we_i),
      .host_rdata_o(host_rdata_o)
  );

  // ------------------------------------------------------------- datapath
  pdp1_datapath datapath (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .ir_i(ir_q),
      .mb_i(mb_q),
      .mem_i(mem_rdata),
      .pc_i(pc_q),
      .ma_i(ma_q),
      .eabank_i(eabank_q),
      .tw_i(tw_i),
      .ta_i(ta_i),
      .ss_i(ss_i),
      .status_i({12'd0, sbs_lvl, 2'b00} | {16'd0, uc.imm[1:0]}),
      .epc_i({ov_q, extm_q, pc_q}),
      .devdata_i(devdata),
      .y_o(y_bus),
      .shf_o(shf_value),
      .d_o(d_eff),
      .alu_zero_o(alu_zero),
      .ov_next_o(ov_next),
      .ac_o(ac_mirror),
      .io_o(io_mirror)
  );

  // ---------------------------------------------------------------- console
  pdp1_io console (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .tw_i(tw_i),
      .ss_i(ss_i),
      .dev_strobe_i(uc.io_strobe),
      .dev_i(rim ? 6'o02 : ir_q[5:0]),
      .pulse_i(rim ? 6'd0 : ir_q[11:6]),
      .iot_wait_i(rim || ir_q[12]),
      .rdr_busy_o(rdr_busy),
      .tti_flag_o(tti_flag),
      .io_i(io_mirror[17:0]),
      .ac_i(ac_mirror[17:0]),
      .devdata_o(io_devdata),
      .kbd_valid_i(kbd_valid_i),
      .kbd_data_i(kbd_data_i),
      .kbd_pop_o(kbd_pop_o),
      .tape_valid_i(tape_valid_i),
      .tape_data_i(tape_data_i),
      .tape_pop_o(tape_pop_o),
      .tty_data_o(tty_data_o),
      .tty_stb_o(tty_stb_o),
      .punch_data_o(punch_data_o),
      .punch_stb_o(punch_stb_o),
      .lpt_char_o(lpt_char_o),
      .lpt_stb_o(lpt_stb_o),
      .lpt_busy_o(lpt_busy),
      .dpy_x_o(dpy_x_o),
      .dpy_y_o(dpy_y_o),
      .dpy_int_o(dpy_int_o),
      .dpy_stb_o(dpy_stb_o),
      .flag_set_i(flag_set),
      .flag_clr_i(flag_clr),
      .flag_o(flag_q),
      .sbs_set_i(key_start && key_up_q),
      .sbs_clr_i(key_start && !key_up_q),
      .sbs_enb_o(sbs_enb_o),
      .sbs_req_i(sbs_req_i),
      .tick_i(tick_i),
      .ctl_i(ctl_i),
      .pen_en_i(pen_en_i),
      .pen_x_i(pen_x_i),
      .pen_y_i(pen_y_i),
      .dt_req_i(dt_req),
      .drp_sel_i(drp_sel_i),
      .drp_go_i(micro_addr == EVT_ADDR),
      .drp_hold_o(drp_hold),
      .inst_i(uc.ir_load && uc.pc_inc),
      .io_skip_o(io_skip),
      .drm_dma_o(drm_dma),
      .drm_addr_o(drm_addr_o),
      .drm_wdata_o(drm_wdata_o),
      .drm_we_o(drm_we_o),
      .drm_rdata_i(host_rdata_o),
      .drm_maddr_o(drm_maddr_o),
      .drm_mrdata_i(drm_mrdata_i),
      .drm_mwdata_o(drm_mwdata_o),
      .drm_mwe_o(drm_mwe_o),
      .sbs_pending_o(sbs_pending_o),
      .sbs_ack_i(uc.sbs_vec),
      .sbs_dbk_i(sbs_dbk),
      .sbs_dbk_lvl_i(trace_ir_q[5:2]),
      .sbs16_i(sbs16_i),
      .sbs_lvl_o(sbs_lvl),
      .sbs_on_o(sbs_on),
      .status_o()
  );

  // ------------------------------------------------------------ sequencer
  pdp1_microseq sequencer (
      .clk_i(clk_i),
      .rst_n_i(rst_n_i),
      .uc_i(uc),
      .cond_i(cond),
      .opcode_i(ir_q[17:13]),
      .device_i(ir_q[5:0]),
      .sft_i(ir_q[12:9]),
      .uc_o(uc_rom),
      .addr_o(micro_addr)
  );
  assign microaddr_o = micro_addr;
  assign dbg_d_o = d_eff;
  assign dbg_y_o = y_bus;
  assign dbg_uc_o = {uc.seq, uc.cc, uc.dest, uc.src, uc.fn, uc.d, uc.a, uc.b, uc.cn};

  // Control-word pipeline register (the microcode pipeline stage).
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    // Reset drives the documented power-up word (JZ) and the sequencer then
    // jumps to microaddress 0 for the reset sequence.
    if (!rst_n_i) uc <= '0;
    else uc <= uc_rom;
  end

  // Bit 5 (IR[12]) is the indirect bit only for memory-reference opcodes.
  // For the skip group it inverts the test, for shifts it is the direction,
  // for LAW it selects the complement, and for IOT it is the wait bit.
  always_comb begin
    unique case (ir_q[17:13])
      // Opcode 7 is CAL when bit 5 is clear and JDA when it is set; that bit
      // is not an indirect request, so it is resolved in the handler instead.
      OP_AND, OP_IOR, OP_XOR, OP_XCT, OP_LAC, OP_LIO, OP_DAC,
      OP_DAP, OP_DIP, OP_DIO, OP_DZM, OP_ADD, OP_SUB, OP_IDX, OP_ISP,
      OP_SAD, OP_SAS, OP_MUS, OP_DIS, OP_JMP, OP_JSP:
        mr_indirect = ir_q[12];
      default: mr_indirect = 1'b0;
    endcase
  end

  // ------------------------------------------------------------- conditions
  always_comb begin
    cond = 1'b0;
    unique case (uc.cc)
      CC_FALSE:      cond = 1'b0;
      CC_TRUE:       cond = 1'b1;
      CC_DRP_HOLD:   cond = drp_hold;
      CC_IR_IND:     cond = mr_indirect;
      CC_KEY:        cond = key_pend_q;
      CC_AC_SIGN:    cond = ac_mirror[17];
      CC_KEY_B:      cond = key_q[1];
      CC_IO_LSB:     cond = io_mirror[0];
      CC_STOP:       cond = stop_q;
      CC_KEY_A:      cond = key_q[0];
      CC_NFC_ZERO:   cond = (nfc_q == 4'd0);
      CC_EAC:        cond = ac_mirror[18];
      CC_IO_READY:   cond = io_ready;
      CC_SBS_REQ:    cond = sbs_pending_o || dt_due || drp_hold || stop_q;
      CC_DT_DUE:     cond = dt_due;
      CC_IO_SKIP:    cond = io_skip;
      CC_IR_A7:      cond = ir_q[7];
      CC_IR_A8:      cond = ir_q[8];
      CC_IR_A9:      cond = ir_q[9];
      CC_IR_A10:     cond = ir_q[10];
      CC_IR_A11:     cond = ir_q[11];
      CC_IR_A5:      cond = ir_q[5];
      CC_IR_A3:      cond = ir_q[3];
      CC_IR_A12:     cond = ir_q[12];
      CC_IR_A6:      cond = ir_q[6];
      CC_IR_A2_0:    cond = (ir_q[2:0] != 3'd0);
      CC_IR_A5_3:    cond = (ir_q[5:3] != 3'd0);
      CC_RIM_JMP:    cond = (ir_q[17:13] == OP_JMP);
      // ASSUMPTION A16: dac is taken as dio, as in SIMH (some tapes have it).
      CC_RIM_DIO:    cond = (ir_q[17:13] == OP_DIO) || (ir_q[17:13] == OP_DAC);
      CC_SKIP_ANY:   cond = skip_true;
      CC_HALTED:     cond = halted_q;
      CC_RESULT_ZERO: cond = alu_zero;
      default:       cond = 1'b0;
    endcase
  end

  // Skip group: address-field conditions ORed together, then inverted by
  // bit 5 (IR[12]); szo clears overflow whenever it is selected.
  always_comb begin
    logic pf_cond, ss_cond;
    logic [2:0] fsel, ssel;
    fsel = ir_q[2:0];
    ssel = ir_q[5:3];
    pf_cond = 1'b0;
    if (fsel != 3'd0) begin
      if (fsel == 3'd7) pf_cond = (flag_q == 6'd0);
      else pf_cond = ~flag_q[fsel - 3'd1];
    end
    ss_cond = 1'b0;
    if (ssel != 3'd0) begin
      if (ssel == 3'd7) ss_cond = (ss_i == 6'd0);
      else ss_cond = ~ss_i[ssel - 3'd1];
    end
    skip_cond = (ir_q[6] && (ac_mirror[17:0] == 18'd0)) ||
                (ir_q[7] && !ac_mirror[17]) ||
                (ir_q[8] && ac_mirror[17]) ||
                (ir_q[9] && !ov_q) ||
                (ir_q[10] && !io_mirror[17]) ||
                pf_cond || ss_cond;
    skip_true = skip_cond ^ ir_q[12];
  end

  // I/O readiness: input devices hold the machine in its wait loop until the
  // host bridge supplies a character or tape word.
  always_comb begin
    unique case (ir_q[5:0])
      // rpa/rpb: with a completion pulse (IR bits 5 and 6 differ) the
      // processor waits for the word; without one it goes on at once.
      6'o01, 6'o02:  io_ready = !rdr_busy || !(ir_q[12] ^ ir_q[11]);
      6'o04: io_ready = tti_flag;   // tyi with wait (SIMH stops instead)
      6'o45: io_ready = !lpt_busy;
      default: io_ready = 1'b1;
    endcase
    if (rim) io_ready = !rdr_busy;
    // STOP frees an instruction that waits for a device, so it can end.
    if (stop_q) io_ready = 1'b1;
  end

  // Program-flag set/clear masks (operate group).
  assign flag_sel_eff = uc.flag_dyn ? ir_q[2:0] : uc.flag_sel;

  always_comb begin
    flag_mask = 6'd0;
    if (flag_sel_eff != 3'd0) begin
      for (int i = 0; i < 6; i++) begin
        if (flag_sel_eff == 3'd7 || flag_sel_eff == 3'(i + 1)) flag_mask[i] = 1'b1;
      end
    end
    // operate group: IR bit 3 selects set (stf) or clear (clf)
    flag_set = (uc.flag_we && (uc.flag_dyn ? ir_q[3] : uc.flag_set)) ? flag_mask : 6'd0;
    flag_clr = (uc.flag_we && !(uc.flag_dyn ? ir_q[3] : uc.flag_set)) ? flag_mask : 6'd0;
  end

  // Shift count = number of ONE bits in IR<8:0>.
  always_comb begin
    nfc_next = 4'd0;
    for (int i = 0; i < 9; i++) nfc_next = nfc_next + 4'(ir_q[i]);
  end

  // ------------------------------------------------------------- registers
  always_ff @(posedge clk_i or negedge rst_n_i) begin
    if (!rst_n_i) begin
      pc_q <= 16'd0;
      ma_q <= 16'd0;
      extm_q <= 1'b0;   // SIMH extm_init
      ind_ext_q <= 1'b0;
      eabank_q <= 4'd0;
      ir_q <= 18'd0;
      mb_q <= 18'd0;
      ov_q <= 1'b0;
      ind_ov_q <= 1'b0;
      halted_q <= 1'b0;
      illegal_q <= 1'b0;
      nfc_q <= 4'd0;
      microcycles_q <= 32'd0;
      core_cycles_q <= 32'd0;
      trace_q <= 1'b0;
      trace_pc_q <= 16'd0;
      trace_ir_q <= 18'd0;
      trace_ac_q <= 18'd0;
      trace_io_q <= 18'd0;
      trace_ov_q <= 1'b0;
      trace_pf_q <= 6'd0;
      trace_micro_q <= 32'd0;
    end else begin
      microcycles_q <= microcycles_q + 32'd1;
      if (uc.core) core_cycles_q <= core_cycles_q + 32'd1;

      if (resume_i && !key_pend_q) halted_q <= 1'b0;
      if (uc.key_run) begin
        halted_q <= 1'b0;
        illegal_q <= 1'b0;
      end
      if (uc.halt) halted_q <= 1'b1;
      if (uc.illegal) begin
        illegal_q <= 1'b1;
        halted_q <= 1'b1;
      end

      // PC counts within its bank (SIMH INCR_ADDR).
      if (uc.pc_load) pc_q <= d_eff[15:0];
      else if (uc.pc_inc || uc.skip) pc_q <= {pc_q[15:12], pc_q[11:0] + 12'd1};

      if (uc.ma_load) ma_q <= d_eff[15:0];
      if (uc.ir_load) begin
        ir_q <= rim ? devdata : mem_rdata;
        eabank_q <= rim ? ta_i[15:12] : pc_q[15:12];
      end
      // An indirect step replaces only the address field (and carries the
      // indirect bit forward); the opcode belongs to the original word. In
      // extend mode (and for a break-dismissing JMP I) the word is a 16-bit
      // address and the chain ends after one level.
      if (uc.ir_ind) begin
        if (extm_q || dbk_cand) begin
          ir_q <= {ir_q[17:13], 1'b0, mem_rdata[11:0]};
          eabank_q <= mem_rdata[15:12];
        end else begin
          ir_q <= {ir_q[17:13], mem_rdata[12:0]};
          eabank_q <= pc_q[15:12];
        end
        ind_ext_q <= mem_rdata[16];
      end
      if (uc.mb_load) mb_q <= mem_rdata;

      // EEM (IOT 74 with IR<6>, numeric bit 11) / LEM; a break clears extend
      // mode and its dismissal restores it.
      if (uc.io_strobe && !rim && ir_q[5:0] == 6'o74) extm_q <= ir_q[11];
      if (uc.key_run) extm_q <= ext_sw_i;
      if (uc.sbs_vec) extm_q <= 1'b0;
      if (sbs_dbk) extm_q <= ind_ext_q;

      if (uc.ir_ind) ind_ov_q <= mem_rdata[17];
      if (sbs_dbk) ov_q <= ind_ov_q;
      else if (uc.ov_clr) ov_q <= 1'b0;
      else if (uc.ov_upd) ov_q <= ov_q | ov_next;  // sticky until szo/clear

      if (uc.nfc_load) nfc_q <= nfc_next;
      else if (uc.nfc_dec) nfc_q <= nfc_q - 4'd1;

      trace_q <= uc.trace;
      if (uc.trace) begin
        trace_pc_q <= {pc_q[15:12], pc_q[11:0] - 12'd1};
        trace_ir_q <= ir_q;
        trace_ac_q <= ac_mirror[17:0];
        trace_io_q <= io_mirror[17:0];
        trace_ov_q <= ov_q;
        trace_pf_q <= flag_q;
        trace_micro_q <= microcycles_q;
      end
    end
  end

  assign pc_o = pc_q;
  assign ac_o = ac_mirror[17:0];
  assign io_o = io_mirror[17:0];
  assign ir_o = ir_q;
  assign mb_o = mb_q;
  assign ma_o = ma_q;
  assign ov_o = ov_q;
  assign halted_o = halted_q;
  assign illegal_o = illegal_q;
  assign flag_o = flag_q;
  assign microcycles_o = microcycles_q;
  assign core_cycles_o = core_cycles_q;
  assign trace_o = trace_q;
  assign trace_pc_o = trace_pc_q;
  assign trace_ir_o = trace_ir_q;
  assign trace_ac_o = trace_ac_q;
  assign trace_io_o = trace_io_q;
  assign trace_ov_o = trace_ov_q;
  assign trace_pf_o = trace_pf_q;
  assign trace_micro_o = trace_micro_q;

endmodule

`endif
