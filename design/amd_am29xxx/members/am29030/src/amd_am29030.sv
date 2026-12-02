// AMD Am29030 (8 KB 2-way I-Cache) and Am29035 (4 KB Direct-Mapped I-Cache)
// Two-Bus RISC Microprocessors
//
// Primary contract: Am29030 and Am29035 Data Sheet (Pub # 18150 Rev. A, Aug 1993)
// and Evaluating and Programming the 29K RISC Family (1995), Section 1.5 & Ch. 5.
//
// Architecture:
//   - Shared 29K integer + MMU core (`amd_am29000` with HAS_MMU=1, HAS_BTC=0).
//   - Replaces 3-bus BTC with on-chip Instruction Cache (`amd_am29030_icache`):
//     8 KB 2-way (Am29030, IS_29035=0) or 4 KB direct-mapped (Am29035, IS_29035=1).
//   - Unified two-bus external interface: 32-bit Address bus `a_o` and shared
//     32-bit Instruction/Data bus `id_in_i`/`id_out_o`/`id_oe_o`.
//   - Programmable bus sizing (`bus_width_i`: 00=32-bit, 01=16-bit, 10=8-bit ROM)
//     transparently splitting/assembling narrow external accesses into 32-bit words.
//   - IEEE 1149.1-1990 (JTAG) 5-pin TAP (`amd_am29030_jtag`).
//
// ASSUMPTION-030-01: Single synchronous rising-edge clk; Scalable Clocking 1x/2x
//   PLL divider is modeled at 1x core clock.
// ASSUMPTION-030-02: Narrow 16-bit and 8-bit external accesses assemble 32-bit
//   words in big-endian byte order (high half-word / MSB at offset +0).

module amd_am29030 #(
  parameter bit         IS_29035    = 1'b0,
  parameter logic [7:0] CFG_PRL_VAL = IS_29035 ? 8'h60 : 8'h40
) (
  input  logic        clk,
  input  logic        rst_n,

  // Mode / Test / Control
  input  logic        test_n_i,
  input  logic [1:0]  cntl_i,

  // Two-bus external interface (Address + unified Instruction/Data)
  output logic [31:0] a_o,
  output logic        bus_oe_o,
  input  logic [31:0] id_in_i,
  output logic [31:0] id_out_o,
  output logic        id_oe_o,

  // Unified channel handshake
  output logic        req_n_o,
  output logic        is_inst_o,    // 1 = instruction fetch, 0 = data access
  output logic        ireqt_o,      // 1 = ROM space, 0 = instruction memory
  output logic [1:0]  dreqt_o,
  output logic [2:0]  opt_o,
  output logic        rw_n_o,       // 1 = read, 0 = write
  input  logic        rdy_n_i,
  input  logic        err_n_i,
  input  logic        cda_n_i,
  output logic        burst_req_n_o,
  input  logic        burst_ack_n_i,

  // Programmable bus width (00=32b, 01=16b, 10=8b ROM)
  input  logic [1:0]  bus_width_i,

  // Arbitration / Interlock
  input  logic        breq_n_i,
  output logic        bgrt_n_o,
  output logic        binv_n_o,
  output logic        lock_n_o,

  // MMU / Status
  output logic [1:0]  mpgm_o,
  output logic        sup_us_n_o,
  output logic [2:0]  stat_o,
  output logic        stat_oe_o,

  // Interrupts / Traps
  input  logic [3:0]  intr_n_i,
  input  logic [1:0]  trap_n_i,
  input  logic        warn_n_i,

  // Master / Slave compare
  input  logic        ms_chk_en_i,
  input  logic [31:0] ms_chk_a_i,
  output logic        mserr_n_o,

  // IEEE 1149.1 JTAG TAP
  input  logic        tck_i,
  input  logic        trst_n_i,
  input  logic        tms_i,
  input  logic        tdi_i,
  output logic        tdo_o,
  output logic        tdo_oe_o,

  // Read-only I-cache hit observation pulse
  output logic        icache_hit_o
);

  // Internal 3-bus core wires
  logic [31:0] c_a, c_d_in, c_d_out, c_i_in;
  logic        c_bus_oe, c_d_oe;
  logic        c_ireq_n, c_ireqt, c_pia_n, c_irdy_n, c_ierr_n, c_ibreq_n, c_iback_n;
  logic        c_dreq_n, c_pda_n, c_rw_n, c_drdy_n, c_derr_n, c_dbreq_n, c_dback_n;
  logic [1:0]  c_dreqt, c_mpgm;
  logic [2:0]  c_opt, c_stat;
  logic        c_bgrt_n, c_binv_n, c_lock_n, c_sup_us_n, c_stat_oe, c_mserr_n;
  logic        core_cd, core_inv;

  amd_am29000 #(
    .HAS_MMU     (1'b1),
    .HAS_BTC     (1'b0),
    .CFG_PRL_VAL (CFG_PRL_VAL),
    .IS_TWO_BUS  (1'b1)
  ) u_core (
    .clk         (clk),
    .rst_n       (rst_n),
    .test_n_i    (test_n_i),
    .cntl_i      (cntl_i),
    .a_o         (c_a),
    .bus_oe_o    (c_bus_oe),
    .d_in_i      (c_d_in),
    .d_out_o     (c_d_out),
    .d_oe_o      (c_d_oe),
    .i_i         (c_i_in),
    .ireq_n_o    (c_ireq_n),
    .ireqt_o     (c_ireqt),
    .pia_n_o     (c_pia_n),
    .irdy_n_i    (c_irdy_n),
    .ierr_n_i    (c_ierr_n),
    .ibreq_n_o   (c_ibreq_n),
    .iback_n_i   (c_iback_n),
    .dreq_n_o    (c_dreq_n),
    .dreqt_o     (c_dreqt),
    .opt_o       (c_opt),
    .pda_n_o     (c_pda_n),
    .rw_n_o      (c_rw_n),
    .drdy_n_i    (c_drdy_n),
    .derr_n_i    (c_derr_n),
    .cda_n_i     (cda_n_i),
    .pen_n_i     (1'b1), // 2-bus bridge serializes onto shared ID bus
    .dbreq_n_o   (c_dbreq_n),
    .dback_n_i   (c_dback_n),
    .breq_n_i    (breq_n_i),
    .bgrt_n_o    (c_bgrt_n),
    .binv_n_o    (c_binv_n),
    .lock_n_o    (c_lock_n),
    .mpgm_o      (c_mpgm),
    .sup_us_n_o  (c_sup_us_n),
    .stat_o      (c_stat),
    .stat_oe_o   (c_stat_oe),
    .intr_n_i    (intr_n_i),
    .trap_n_i    (trap_n_i),
    .warn_n_i    (warn_n_i),
    .ms_chk_en_i (ms_chk_en_i),
    .ms_chk_a_i  (ms_chk_a_i),
    .mserr_n_o   (c_mserr_n),
    .cfg_cd_o    (core_cd),
    .inv_all_o   (core_inv)
  );

  // JTAG TAP
  amd_am29030_jtag #(
    .IDCODE (IS_29035 ? 32'h0002_9035 : 32'h0002_9030)
  ) u_jtag (
    .tck_i    (tck_i),
    .trst_n_i (trst_n_i),
    .tms_i    (tms_i),
    .tdi_i    (tdi_i),
    .tdo_o    (tdo_o),
    .tdo_oe_o (tdo_oe_o)
  );

  // Instruction Cache
  logic        ic_lookup_en;
  logic        ic_hit;
  logic [31:0] ic_hit_data;
  logic        ic_fill_we, ic_fill_done;
  logic [31:0] ic_fill_addr, ic_fill_data;

  // Tap CFG.CD and INV/IRETINV from u_core (standard internal core-to-cache bus)
  // core_cd and core_inv driven cleanly via u_core ports

  amd_am29030_icache #(
    .IS_29035 (IS_29035)
  ) u_icache (
    .clk           (clk),
    .rst_n         (rst_n),
    .cd_i          (core_cd),
    .inv_all_i     (core_inv),
    .lookup_en_i   (ic_lookup_en),
    .lookup_addr_i (c_a),
    .lookup_re_i   (c_ireqt),
    .hit_o         (ic_hit),
    .hit_data_o    (ic_hit_data),
    .fill_we_i     (ic_fill_we),
    .fill_done_i   (ic_fill_done),
    .fill_addr_i   (ic_fill_addr),
    .fill_re_i     (i_re_q),
    .fill_data_i   (ic_fill_data)
  );

  // Two-Bus Bridge & I-Cache Miss Fill FSM
  typedef enum logic [2:0] {
    B_IDLE      = 3'd0,
    B_IC_CHECK  = 3'd1,
    B_IC_FILL   = 3'd2,
    B_IF_DIRECT = 3'd3,
    B_DATA_XFER = 3'd4
  } bus_e;

  bus_e        bst_q;
  logic [31:0] b_addr_q;
  logic        i_re_q;
  logic [1:0]  d_reqt_q;
  logic [2:0]  d_opt_q;
  logic        d_rw_n_q;
  logic [31:0] d_wdata_q;
  logic [1:0]  fill_word_q;    // 0..3 within 4-word cache line
  logic [1:0]  beat_q;         // 0..3 for narrow 16b/8b bus sizing
  logic [1:0]  max_beat_q;     // 0=32b, 1=16b, 3=8b
  logic [31:0] shift_word_q;
  logic [31:0] hit_word_q;
  logic        i_resp_rdy_q, i_resp_err_q;
  logic        d_resp_rdy_q, d_resp_err_q;
  logic [31:0] i_resp_data_q, d_resp_data_q;
  logic        ic_hit_pulse_q;

  assign ic_lookup_en = (bst_q == B_IDLE) && !c_ireq_n && c_dreq_n && !core_cd;

  // Assemble next beat for narrow reads
  logic [31:0] next_read_word;
  always_comb begin
    if (max_beat_q == 2'd0) begin
      next_read_word = id_in_i;
    end else if (max_beat_q == 2'd1) begin
      next_read_word = (beat_q == 2'd0) ? {id_in_i[15:0], shift_word_q[15:0]}
                                        : {shift_word_q[31:16], id_in_i[15:0]};
    end else begin
      case (beat_q)
        2'd0: next_read_word = {id_in_i[7:0], shift_word_q[23:0]};
        2'd1: next_read_word = {shift_word_q[31:24], id_in_i[7:0], shift_word_q[15:0]};
        2'd2: next_read_word = {shift_word_q[31:16], id_in_i[7:0], shift_word_q[7:0]};
        2'd3: next_read_word = {shift_word_q[31:8], id_in_i[7:0]};
      endcase
    end
  end

  logic beat_done;
  assign beat_done = (!rdy_n_i || !err_n_i) && (beat_q == max_beat_q || !err_n_i);

  // Cache fill writes
  assign ic_fill_we   = (bst_q == B_IC_FILL) && !rdy_n_i && err_n_i && (beat_q == max_beat_q);
  assign ic_fill_done = ic_fill_we && (fill_word_q == 2'd3);
  assign ic_fill_addr = {b_addr_q[31:4], fill_word_q, 2'b00};
  assign ic_fill_data = next_read_word;

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bst_q          <= B_IDLE;
      b_addr_q       <= 32'd0;
      i_re_q         <= 1'b0;
      d_reqt_q       <= 2'd0;
      d_opt_q        <= 3'd0;
      d_rw_n_q       <= 1'b1;
      d_wdata_q      <= 32'd0;
      fill_word_q    <= 2'd0;
      beat_q         <= 2'd0;
      max_beat_q     <= 2'd0;
      shift_word_q   <= 32'd0;
      hit_word_q     <= 32'd0;
      i_resp_rdy_q   <= 1'b0;
      i_resp_err_q   <= 1'b0;
      d_resp_rdy_q   <= 1'b0;
      d_resp_err_q   <= 1'b0;
      i_resp_data_q  <= 32'd0;
      d_resp_data_q  <= 32'd0;
      ic_hit_pulse_q <= 1'b0;
    end else begin
      i_resp_rdy_q   <= 1'b0;
      i_resp_err_q   <= 1'b0;
      d_resp_rdy_q   <= 1'b0;
      d_resp_err_q   <= 1'b0;
      ic_hit_pulse_q <= 1'b0;

      case (bst_q)
        B_IDLE: begin
          beat_q       <= 2'd0;
          shift_word_q <= 32'd0;
          if (!c_dreq_n && !d_resp_rdy_q && !d_resp_err_q) begin
            bst_q      <= B_DATA_XFER;
            b_addr_q   <= c_a;
            d_reqt_q   <= c_dreqt;
            d_opt_q    <= c_opt;
            d_rw_n_q   <= c_rw_n;
            d_wdata_q  <= c_d_out;
            // Data bus: 32-bit or 16-bit (only word accesses split on 16-bit bus)
            max_beat_q <= (bus_width_i == 2'b01 && c_opt == 3'b000) ? 2'd1 : 2'd0;
          end else if (!c_ireq_n && !i_resp_rdy_q && !i_resp_err_q) begin
            b_addr_q   <= c_a;
            i_re_q     <= c_ireqt;
            max_beat_q <= (bus_width_i == 2'b10) ? 2'd3 :
                          (bus_width_i == 2'b01) ? 2'd1 : 2'd0;
            if (!core_cd) begin
              bst_q <= B_IC_CHECK;
            end else begin
              bst_q <= B_IF_DIRECT;
            end
          end
        end

        B_IC_CHECK: begin
          if (ic_hit) begin
            i_resp_rdy_q   <= 1'b1;
            i_resp_data_q  <= ic_hit_data;
            ic_hit_pulse_q <= 1'b1;
            bst_q          <= B_IDLE;
          end else begin
            // Cache miss: fill 4-word line from external bus
            bst_q       <= B_IC_FILL;
            fill_word_q <= 2'd0;
            beat_q      <= 2'd0;
          end
        end

        B_IC_FILL: begin
          if (!c_binv_n) begin
            bst_q <= B_IDLE;
          end else if (!err_n_i) begin
            i_resp_err_q <= 1'b1;
            bst_q        <= B_IDLE;
          end else if (!rdy_n_i) begin
            shift_word_q <= next_read_word;
            if (beat_q == max_beat_q) begin
              beat_q <= 2'd0;
              if (fill_word_q == b_addr_q[3:2]) begin
                hit_word_q <= next_read_word;
              end
              if (fill_word_q == 2'd3) begin
                i_resp_rdy_q  <= 1'b1;
                i_resp_data_q <= (fill_word_q == b_addr_q[3:2]) ? next_read_word : hit_word_q;
                bst_q         <= B_IDLE;
              end else begin
                fill_word_q <= fill_word_q + 2'd1;
              end
            end else begin
              beat_q <= beat_q + 2'd1;
            end
          end
        end

        B_IF_DIRECT: begin
          if (!c_binv_n) begin
            bst_q <= B_IDLE;
          end else if (!err_n_i) begin
            i_resp_err_q <= 1'b1;
            bst_q        <= B_IDLE;
          end else if (!rdy_n_i) begin
            shift_word_q <= next_read_word;
            if (beat_q == max_beat_q) begin
              i_resp_rdy_q  <= 1'b1;
              i_resp_data_q <= next_read_word;
              bst_q         <= B_IDLE;
            end else begin
              beat_q <= beat_q + 2'd1;
            end
          end
        end

        B_DATA_XFER: begin
          if (!err_n_i) begin
            d_resp_err_q <= 1'b1;
            bst_q        <= B_IDLE;
          end else if (!rdy_n_i) begin
            shift_word_q <= next_read_word;
            if (beat_q == max_beat_q) begin
              d_resp_rdy_q  <= 1'b1;
              d_resp_data_q <= next_read_word;
              bst_q         <= B_IDLE;
            end else begin
              beat_q <= beat_q + 2'd1;
            end
          end
        end

        default: bst_q <= B_IDLE;
      endcase
    end
  end

  // Drive internal core responses
  assign c_irdy_n  = !i_resp_rdy_q;
  assign c_ierr_n  = !i_resp_err_q;
  assign c_i_in    = i_resp_data_q;
  assign c_iback_n = 1'b1;

  assign c_drdy_n  = !d_resp_rdy_q;
  assign c_derr_n  = !d_resp_err_q;
  assign c_d_in    = d_resp_data_q;
  assign c_dback_n = 1'b1;

  // Drive external two-bus pins
  logic ext_active;
  assign ext_active = (bst_q == B_IC_FILL) || (bst_q == B_IF_DIRECT) || (bst_q == B_DATA_XFER);

  logic [31:0] beat_addr_off;
  assign beat_addr_off = (max_beat_q == 2'd1) ? {30'd0, beat_q[0], 1'b0} :
                         (max_beat_q == 2'd3) ? {30'd0, beat_q} : 32'd0;

  assign a_o           = (bst_q == B_IC_FILL)   ? ({b_addr_q[31:4], fill_word_q, 2'b00} + beat_addr_off) :
                         (bst_q == B_IF_DIRECT) ? (b_addr_q + beat_addr_off) :
                         (bst_q == B_DATA_XFER) ? (b_addr_q + beat_addr_off) : c_a;
  assign req_n_o       = !(ext_active && test_n_i && c_bgrt_n);
  assign is_inst_o     = (bst_q == B_IC_FILL) || (bst_q == B_IF_DIRECT);
  assign ireqt_o       = i_re_q;
  assign dreqt_o       = d_reqt_q;
  assign opt_o         = d_opt_q;
  assign rw_n_o        = (bst_q == B_DATA_XFER) ? d_rw_n_q : 1'b1;
  assign id_out_o      = (max_beat_q == 2'd1 && beat_q == 2'd0) ? {16'd0, d_wdata_q[31:16]} :
                         (max_beat_q == 2'd1 && beat_q == 2'd1) ? {16'd0, d_wdata_q[15:0]}  : d_wdata_q;
  assign id_oe_o       = (bst_q == B_DATA_XFER) && !d_rw_n_q && test_n_i && c_bgrt_n;
  assign bus_oe_o      = c_bus_oe;
  assign burst_req_n_o = !((bst_q == B_IC_FILL) && (fill_word_q != 2'd3) && test_n_i && c_bgrt_n);
  assign bgrt_n_o      = c_bgrt_n;
  assign binv_n_o      = c_binv_n;
  assign lock_n_o      = c_lock_n;
  assign mpgm_o        = c_mpgm;
  assign sup_us_n_o    = c_sup_us_n;
  assign stat_o        = c_stat;
  assign stat_oe_o     = c_stat_oe;
  assign mserr_n_o     = c_mserr_n;
  assign icache_hit_o  = ic_hit_pulse_q;

  logic unused_030;
  assign unused_030 = c_pia_n ^ c_pda_n ^ c_ibreq_n ^ c_dbreq_n ^ c_d_oe ^ burst_ack_n_i ^ beat_done;

`ifdef FORMAL
  `include "amd_am29030_props.sv"
`endif

endmodule
