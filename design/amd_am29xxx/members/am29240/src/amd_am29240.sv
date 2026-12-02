// AMD Am29240 / Am29243 / Am29245 Enhanced High-Performance RISC Microcontrollers
//
// Primary contract: Am29240EH, Am29245EH, and Am29243EH Data Sheet
// (Pub # 20068 Rev. A Amendment /0, May 1997) and Evaluating and Programming
// the 29K RISC Family (1995).
//
// VARIANT parameter:
//   2'd0 = Am29240 (4-KB I-cache, D-cache, HW 32x32 mul, MMU, 4-ch DMA, Video, JTAG 0x00029240)
//   2'd1 = Am29243 (4-KB I-cache, D-cache, HW 32x32 mul, MMU, 4-ch DMA, NO Video, JTAG 0x00029243)
//   2'd2 = Am29245 (4-KB I-cache, NO D-cache, NO HW mul, MMU, 2-ch DMA, Video, JTAG 0x00029245)
//
// ASSUMPTION-240-01: Single synchronous clk; internal peripheral registers map to
//   I/O space (DREQT==2'b01) at 0x8000_0000..0x8000_00FF.
// ASSUMPTION-240-02: Reuses verified 4-KB I-cache (`amd_am29030_icache #(.IS_29035(1))`),
//   write-through D-cache (`amd_am29040_dcache` when HAS_DCACHE=1), and 64-entry MMU.

module amd_am29240 #(
  parameter logic [1:0] VARIANT = 2'd0
) (
  input  logic        clk,
  input  logic        rst_n,

  input  logic        test_n_i,
  input  logic [1:0]  cntl_i,

  output logic [31:0] a_o,
  output logic        bus_oe_o,
  input  logic [31:0] id_in_i,
  output logic [31:0] id_out_o,
  output logic        id_oe_o,
  output logic        req_n_o,
  output logic        is_inst_o,
  output logic        ireqt_o,
  output logic [1:0]  dreqt_o,
  output logic [2:0]  opt_o,
  output logic        rw_n_o,
  input  logic        rdy_n_i,
  input  logic        err_n_i,
  input  logic [1:0]  bus_width_i,

  output logic [3:0]  rom_cs_n_o,
  output logic [3:0]  ras_n_o,
  output logic [3:0]  cas_n_o,
  output logic [5:0]  pia_cs_n_o,

  input  logic [15:0] pio_in_i,
  output logic [15:0] pio_out_o,
  output logic [15:0] pio_oe_o,
  output logic [7:0]  par_data_o,
  output logic [2:0]  par_mode_o,
  output logic        vid_active_o,
  output logic        vid_bit_o,

  input  logic        breq_n_i,
  output logic        bgrt_n_o,
  output logic        binv_n_o,
  output logic        lock_n_o,
  output logic [1:0]  mpgm_o,
  output logic [2:0]  stat_o,
  output logic        stat_oe_o,
  input  logic [3:0]  intr_n_i,
  input  logic [1:0]  trap_n_i,
  input  logic        warn_n_i,

  input  logic        tck_i,
  input  logic        trst_n_i,
  input  logic        tms_i,
  input  logic        tdi_i,
  output logic        tdo_o,
  output logic        tdo_oe_o,

  output logic        icache_hit_o,
  output logic        dcache_hit_o
);

  localparam bit          HAS_DCACHE  = (VARIANT != 2'd2);
  localparam bit          HAS_HW_MUL  = (VARIANT != 2'd2);
  localparam bit          HAS_4CH_DMA = (VARIANT != 2'd2);
  localparam bit          HAS_VIDEO   = (VARIANT != 2'd1);
  localparam logic [31:0] ID_VAL      = (VARIANT == 2'd1) ? 32'h0002_9243 :
                                        (VARIANT == 2'd2) ? 32'h0002_9245 : 32'h0002_9240;
  localparam logic [7:0]  PRL_VAL     = (VARIANT == 2'd1) ? 8'hC3 :
                                        (VARIANT == 2'd2) ? 8'hC5 : 8'hC0;

  logic [31:0] c_a, c_d_in, c_d_out, c_i_in;
  logic        c_bus_oe, c_d_oe;
  logic        c_ireq_n, c_ireqt, c_pia_n, c_irdy_n, c_ierr_n, c_ibreq_n;
  logic        c_dreq_n, c_pda_n, c_rw_n, c_drdy_n, c_derr_n, c_dbreq_n;
  logic [1:0]  c_dreqt, c_mpgm;
  logic [2:0]  c_opt, c_stat;
  logic        c_bgrt_n, c_binv_n, c_lock_n, c_sup_us_n, c_stat_oe, c_mserr_n;
  logic        core_cd, core_inv, periph_irq;

  logic [3:0] eff_intr_n;
  assign eff_intr_n = {intr_n_i[3] & ~periph_irq, intr_n_i[2:0]};

  amd_am29000 #(
    .HAS_MMU     (1'b1),
    .HAS_BTC     (1'b0),
    .HAS_HW_MUL  (HAS_HW_MUL),
    .CFG_PRL_VAL (PRL_VAL),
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
    .iback_n_i   (1'b1),
    .dreq_n_o    (c_dreq_n),
    .dreqt_o     (c_dreqt),
    .opt_o       (c_opt),
    .pda_n_o     (c_pda_n),
    .rw_n_o      (c_rw_n),
    .drdy_n_i    (c_drdy_n),
    .derr_n_i    (c_derr_n),
    .cda_n_i     (1'b1),
    .pen_n_i     (1'b1),
    .dbreq_n_o   (c_dbreq_n),
    .dback_n_i   (1'b1),
    .breq_n_i    (breq_n_i),
    .bgrt_n_o    (c_bgrt_n),
    .binv_n_o    (c_binv_n),
    .lock_n_o    (c_lock_n),
    .mpgm_o      (c_mpgm),
    .sup_us_n_o  (c_sup_us_n),
    .stat_o      (c_stat),
    .stat_oe_o   (c_stat_oe),
    .intr_n_i    (eff_intr_n),
    .trap_n_i    (trap_n_i),
    .warn_n_i    (warn_n_i),
    .ms_chk_en_i (1'b0),
    .ms_chk_a_i  (32'd0),
    .mserr_n_o   (c_mserr_n),
    .cfg_cd_o    (core_cd),
    .inv_all_o   (core_inv)
  );

  // On-chip 4-KB I-Cache
  logic        ic_lookup_en, ic_hit;
  logic [31:0] ic_hit_data;
  logic        ic_fill_we, ic_fill_done;
  logic [31:0] ic_fill_addr, ic_fill_data;

  amd_am29030_icache #(.IS_29035(1'b1)) u_icache (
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

  // Optional Data Cache (present on Am29240 & Am29243; omitted on Am29245)
  logic        dc_lookup_en, dc_hit;
  logic [31:0] dc_hit_data;
  logic        dc_fill_we, dc_fill_done, dc_wt_upd;
  logic [31:0] dc_fill_addr, dc_fill_data;

  generate
    if (HAS_DCACHE) begin : gen_dcache
      logic dc_hit_way;
      amd_am29040_dcache u_dcache (
        .clk           (clk),
        .rst_n         (rst_n),
        .cd_i          (core_cd),
        .inv_all_i     (core_inv),
        .lookup_en_i   (dc_lookup_en),
        .lookup_addr_i (c_a),
        .hit_o         (dc_hit),
        .hit_way_o     (dc_hit_way),
        .hit_data_o    (dc_hit_data),
        .fill_we_i     (dc_fill_we),
        .fill_done_i   (dc_fill_done),
        .wt_update_i   (dc_wt_upd),
        .wt_way_i      (dc_hit_way),
        .fill_addr_i   (dc_fill_addr),
        .fill_data_i   (dc_fill_data)
      );
    end else begin : gen_no_dcache
      logic unused_ndc;
      assign unused_ndc  = dc_lookup_en ^ dc_fill_we ^ dc_fill_done ^ dc_wt_upd ^ (^dc_fill_addr) ^ (^dc_fill_data);
      assign dc_hit      = 1'b0;
      assign dc_hit_data = 32'd0;
    end
  endgenerate

  // On-chip Peripheral Subsystem
  logic        p_reg_en, p_reg_we;
  logic [31:0] p_reg_rdata, rom_cfg, dram_cfg, pia_cfg;

  amd_am29200_periph #(
    .PIO_WIDTH    (16),
    .HAS_IEEE1284 (1'b0),
    .HAS_VIDEO    (HAS_VIDEO),
    .HAS_4CH_DMA  (HAS_4CH_DMA),
    .MCU_ID_VAL   (ID_VAL)
  ) u_periph (
    .clk          (clk),
    .rst_n        (rst_n),
    .reg_en_i     (p_reg_en),
    .reg_we_i     (p_reg_we),
    .reg_addr_i   (c_a[7:0]),
    .reg_wdata_i  (c_d_out),
    .reg_rdata_o  (p_reg_rdata),
    .rom_cfg_o    (rom_cfg),
    .dram_cfg_o   (dram_cfg),
    .pia_cfg_o    (pia_cfg),
    .pio_in_i     (pio_in_i),
    .pio_out_o    (pio_out_o),
    .pio_oe_o     (pio_oe_o),
    .par_data_o   (par_data_o),
    .par_mode_o   (par_mode_o),
    .vid_active_o (vid_active_o),
    .vid_bit_o    (vid_bit_o),
    .periph_irq_o (periph_irq)
  );

  // JTAG TAP
  amd_am29030_jtag #(.IDCODE(ID_VAL)) u_jtag (
    .tck_i    (tck_i),
    .trst_n_i (trst_n_i),
    .tms_i    (tms_i),
    .tdi_i    (tdi_i),
    .tdo_o    (tdo_o),
    .tdo_oe_o (tdo_oe_o)
  );

  // Unified Two-Bus + I/D Cache + Peripheral Bridge
  typedef enum logic [2:0] {
    B_IDLE      = 3'd0,
    B_IC_CHECK  = 3'd1,
    B_IC_FILL   = 3'd2,
    B_IF_DIRECT = 3'd3,
    B_DC_CHECK  = 3'd4,
    B_DC_FILL   = 3'd5,
    B_DATA_XFER = 3'd6
  } bus_e;

  bus_e        bst_q;
  logic [31:0] b_addr_q, d_wdata_q, shift_word_q, hit_word_q;
  logic        i_re_q, d_rw_n_q;
  logic [1:0]  d_reqt_q, fill_word_q, beat_q, max_beat_q;
  logic [2:0]  d_opt_q;
  logic        i_resp_rdy_q, i_resp_err_q, d_resp_rdy_q, d_resp_err_q;
  logic [31:0] i_resp_data_q, d_resp_data_q;
  logic        ic_hit_pulse_q, dc_hit_pulse_q;

  logic is_int_periph, d_cacheable;
  assign is_int_periph = !c_dreq_n && (c_dreqt == 2'b01) && (c_a[31:8] == 24'h800000);
  assign p_reg_en      = (bst_q == B_IDLE) && is_int_periph && !d_resp_rdy_q && !d_resp_err_q;
  assign p_reg_we      = !c_rw_n;
  assign d_cacheable   = HAS_DCACHE && !core_cd && (c_dreqt == 2'b00) && (c_opt == 3'b000) && c_lock_n;
  assign ic_lookup_en  = (bst_q == B_IDLE) && !c_ireq_n && c_dreq_n && !core_cd;
  assign dc_lookup_en  = (bst_q == B_IDLE) && !c_dreq_n && !is_int_periph && !d_resp_rdy_q && !d_resp_err_q && d_cacheable;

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

  assign ic_fill_we   = (bst_q == B_IC_FILL) && !rdy_n_i && err_n_i && (beat_q == max_beat_q);
  assign ic_fill_done = ic_fill_we && (fill_word_q == 2'd3);
  assign ic_fill_addr = {b_addr_q[31:4], fill_word_q, 2'b00};
  assign ic_fill_data = next_read_word;

  assign dc_wt_upd    = HAS_DCACHE && (bst_q == B_DC_CHECK) && !d_rw_n_q && dc_hit;
  assign dc_fill_we   = dc_wt_upd || (HAS_DCACHE && (bst_q == B_DC_FILL) && !rdy_n_i && err_n_i && (beat_q == max_beat_q));
  assign dc_fill_done = HAS_DCACHE && (bst_q == B_DC_FILL) && !rdy_n_i && err_n_i && (beat_q == max_beat_q) && (fill_word_q == 2'd3);
  assign dc_fill_addr = dc_wt_upd ? b_addr_q : {b_addr_q[31:4], fill_word_q, 2'b00};
  assign dc_fill_data = dc_wt_upd ? d_wdata_q : next_read_word;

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
      dc_hit_pulse_q <= 1'b0;
    end else begin
      i_resp_rdy_q   <= 1'b0;
      i_resp_err_q   <= 1'b0;
      d_resp_rdy_q   <= 1'b0;
      d_resp_err_q   <= 1'b0;
      ic_hit_pulse_q <= 1'b0;
      dc_hit_pulse_q <= 1'b0;

      case (bst_q)
        B_IDLE: begin
          beat_q       <= 2'd0;
          shift_word_q <= 32'd0;
          if (!c_dreq_n && !d_resp_rdy_q && !d_resp_err_q) begin
            if (is_int_periph) begin
              d_resp_rdy_q  <= 1'b1;
              d_resp_data_q <= p_reg_rdata;
            end else begin
              b_addr_q   <= c_a;
              d_reqt_q   <= c_dreqt;
              d_opt_q    <= c_opt;
              d_rw_n_q   <= c_rw_n;
              d_wdata_q  <= c_d_out;
              max_beat_q <= (bus_width_i == 2'b01 && c_opt == 3'b000) ? 2'd1 : 2'd0;
              if (d_cacheable) bst_q <= B_DC_CHECK;
              else             bst_q <= B_DATA_XFER;
            end
          end else if (!c_ireq_n && !i_resp_rdy_q && !i_resp_err_q) begin
            b_addr_q   <= c_a;
            i_re_q     <= c_ireqt;
            max_beat_q <= (bus_width_i == 2'b10) ? 2'd3 :
                          (bus_width_i == 2'b01) ? 2'd1 : 2'd0;
            if (!core_cd) bst_q <= B_IC_CHECK;
            else          bst_q <= B_IF_DIRECT;
          end
        end

        B_IC_CHECK: begin
          if (ic_hit) begin
            i_resp_rdy_q   <= 1'b1;
            i_resp_data_q  <= ic_hit_data;
            ic_hit_pulse_q <= 1'b1;
            bst_q          <= B_IDLE;
          end else begin
            bst_q       <= B_IC_FILL;
            fill_word_q <= 2'd0;
            beat_q      <= 2'd0;
          end
        end

        B_IC_FILL: begin
          if (!c_binv_n) bst_q <= B_IDLE;
          else if (!err_n_i) begin i_resp_err_q <= 1'b1; bst_q <= B_IDLE; end
          else if (!rdy_n_i) begin
            shift_word_q <= next_read_word;
            if (beat_q == max_beat_q) begin
              beat_q <= 2'd0;
              if (fill_word_q == b_addr_q[3:2]) hit_word_q <= next_read_word;
              if (fill_word_q == 2'd3) begin
                i_resp_rdy_q  <= 1'b1;
                i_resp_data_q <= (fill_word_q == b_addr_q[3:2]) ? next_read_word : hit_word_q;
                bst_q         <= B_IDLE;
              end else fill_word_q <= fill_word_q + 2'd1;
            end else beat_q <= beat_q + 2'd1;
          end
        end

        B_IF_DIRECT: begin
          if (!c_binv_n) bst_q <= B_IDLE;
          else if (!err_n_i) begin i_resp_err_q <= 1'b1; bst_q <= B_IDLE; end
          else if (!rdy_n_i) begin
            shift_word_q <= next_read_word;
            if (beat_q == max_beat_q) begin
              i_resp_rdy_q  <= 1'b1;
              i_resp_data_q <= next_read_word;
              bst_q         <= B_IDLE;
            end else beat_q <= beat_q + 2'd1;
          end
        end

        B_DC_CHECK: begin
          if (d_rw_n_q) begin
            if (dc_hit) begin
              d_resp_rdy_q   <= 1'b1;
              d_resp_data_q  <= dc_hit_data;
              dc_hit_pulse_q <= 1'b1;
              bst_q          <= B_IDLE;
            end else begin
              bst_q       <= B_DC_FILL;
              fill_word_q <= 2'd0;
              beat_q      <= 2'd0;
            end
          end else begin
            bst_q <= B_DATA_XFER;
          end
        end

        B_DC_FILL: begin
          if (!err_n_i) begin d_resp_err_q <= 1'b1; bst_q <= B_IDLE; end
          else if (!rdy_n_i) begin
            shift_word_q <= next_read_word;
            if (beat_q == max_beat_q) begin
              beat_q <= 2'd0;
              if (fill_word_q == b_addr_q[3:2]) hit_word_q <= next_read_word;
              if (fill_word_q == 2'd3) begin
                d_resp_rdy_q  <= 1'b1;
                d_resp_data_q <= (fill_word_q == b_addr_q[3:2]) ? next_read_word : hit_word_q;
                bst_q         <= B_IDLE;
              end else fill_word_q <= fill_word_q + 2'd1;
            end else beat_q <= beat_q + 2'd1;
          end
        end

        B_DATA_XFER: begin
          if (!err_n_i) begin d_resp_err_q <= 1'b1; bst_q <= B_IDLE; end
          else if (!rdy_n_i) begin
            shift_word_q <= next_read_word;
            if (beat_q == max_beat_q) begin
              d_resp_rdy_q  <= 1'b1;
              d_resp_data_q <= next_read_word;
              bst_q         <= B_IDLE;
            end else beat_q <= beat_q + 2'd1;
          end
        end

        default: bst_q <= B_IDLE;
      endcase
    end
  end

  assign c_irdy_n = !i_resp_rdy_q;
  assign c_ierr_n = !i_resp_err_q;
  assign c_i_in   = i_resp_data_q;
  assign c_drdy_n = !d_resp_rdy_q;
  assign c_derr_n = !d_resp_err_q;
  assign c_d_in   = d_resp_data_q;

  logic ext_active;
  assign ext_active = (bst_q == B_IC_FILL) || (bst_q == B_IF_DIRECT) || (bst_q == B_DC_FILL) || (bst_q == B_DATA_XFER);

  logic [31:0] beat_addr_off;
  assign beat_addr_off = (max_beat_q == 2'd1) ? {30'd0, beat_q[0], 1'b0} :
                         (max_beat_q == 2'd3) ? {30'd0, beat_q} : 32'd0;

  assign a_o          = (bst_q == B_IC_FILL || bst_q == B_DC_FILL) ? ({b_addr_q[31:4], fill_word_q, 2'b00} + beat_addr_off) :
                        (bst_q == B_IF_DIRECT || bst_q == B_DATA_XFER) ? (b_addr_q + beat_addr_off) : c_a;
  assign req_n_o      = !(ext_active && test_n_i && c_bgrt_n);
  assign is_inst_o    = (bst_q == B_IC_FILL) || (bst_q == B_IF_DIRECT);
  assign ireqt_o      = i_re_q;
  assign dreqt_o      = (bst_q == B_DC_FILL) ? 2'b00 : d_reqt_q;
  assign opt_o        = (bst_q == B_DC_FILL) ? 3'b000 : d_opt_q;
  assign rw_n_o       = (bst_q == B_DATA_XFER) ? d_rw_n_q : 1'b1;
  assign id_out_o     = (max_beat_q == 2'd1 && beat_q == 2'd0) ? {16'd0, d_wdata_q[31:16]} :
                        (max_beat_q == 2'd1 && beat_q == 2'd1) ? {16'd0, d_wdata_q[15:0]}  : d_wdata_q;
  assign id_oe_o      = (bst_q == B_DATA_XFER) && !d_rw_n_q && test_n_i && c_bgrt_n;
  assign bus_oe_o     = c_bus_oe;
  assign bgrt_n_o     = c_bgrt_n;
  assign binv_n_o     = c_binv_n;
  assign lock_n_o     = c_lock_n;
  assign mpgm_o       = c_mpgm;
  assign stat_o       = c_stat;
  assign stat_oe_o    = c_stat_oe;
  assign icache_hit_o = ic_hit_pulse_q;
  assign dcache_hit_o = dc_hit_pulse_q;

  always_comb begin
    logic [2:0] psel;
    logic [1:0] dsel;
    psel       = 3'd0;
    dsel       = 2'd0;
    rom_cs_n_o = 4'b1111;
    ras_n_o    = 4'b1111;
    cas_n_o    = 4'b1111;
    pia_cs_n_o = 6'b111111;
    if (!req_n_o) begin
      if ((is_inst_o && ireqt_o) || (!is_inst_o && dreqt_o == 2'b10)) begin
        rom_cs_n_o[b_addr_q[23:22]] = 1'b0;
      end else if (!is_inst_o && dreqt_o == 2'b01) begin
        psel = (b_addr_q[14:12] >= 3'd6) ? (b_addr_q[14:12] - 3'd6) : b_addr_q[14:12];
        pia_cs_n_o[psel] = 1'b0;
      end else begin
        dsel = b_addr_q[25:24];
        ras_n_o[dsel] = 1'b0;
        cas_n_o[dsel] = 1'b0;
      end
    end
  end

  logic unused_240;
  assign unused_240 = c_pia_n ^ c_pda_n ^ c_ibreq_n ^ c_dbreq_n ^ c_d_oe ^
                      c_sup_us_n ^ c_mserr_n ^ (^rom_cfg) ^ (^dram_cfg) ^ (^pia_cfg);

`ifdef FORMAL
  `include "amd_am29240_props.sv"
`endif

endmodule
