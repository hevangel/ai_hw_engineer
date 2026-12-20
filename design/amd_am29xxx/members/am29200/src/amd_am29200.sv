// AMD Am29200 / Am29205 / Am29202 RISC Microcontrollers — Top-Level RTL
//
// Primary contracts:
//   - Am29200 and Am29205 Data Sheet (Pub # 16361 Rev. C)
//   - Am29202 Data Sheet (Pub # 19716 Rev. A, March 1995)
//   - Evaluating and Programming the 29K RISC Family (1995)
//
// VARIANT parameter:
//   2'd0 = Am29200 (32-bit bus, 16-bit PIO, 6 PIA CS, 4 ROM/DRAM banks, Centronics, Video, JTAG 0x00029200)
//   2'd1 = Am29205 (16-bit bus default, 8-bit PIO, 2 PIA CS, 2 ROM/DRAM banks, Centronics, Video, JTAG 0x00029205)
//   2'd2 = Am29202 (32-bit bus, 12-bit PIO, 2 PIA CS, 4 ROM/DRAM banks, IEEE-1284-1994, Video, JTAG 0x00029202)
//
// ASSUMPTION-200-01: Single synchronous clk; internal peripheral registers map to
//   I/O space (DREQT==2'b01) at 0x8000_0000..0x8000_00FF.
// ASSUMPTION-200-02: ROM/DRAM/PIA chip-selects decode active external accesses
//   combinationally from address/space/config registers.

module amd_am29200 #(
  parameter logic [1:0] VARIANT = 2'd0
) (
  input  logic        clk,
  input  logic        rst_n,

  input  logic        test_n_i,
  input  logic [1:0]  cntl_i,

  // Unified external bus (Address + Instruction/Data)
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

  // Glueless memory & peripheral chip-selects
  output logic [3:0]  rom_cs_n_o,
  output logic [3:0]  ras_n_o,
  output logic [3:0]  cas_n_o,
  output logic [5:0]  pia_cs_n_o,

  // On-chip peripherals: PIO, Parallel (Centronics / IEEE-1284), Video
  input  logic [15:0] pio_in_i,
  output logic [15:0] pio_out_o,
  output logic [15:0] pio_oe_o,
  output logic [7:0]  par_data_o,
  output logic [2:0]  par_mode_o,
  output logic        vid_active_o,
  output logic        vid_bit_o,

  // Arbitration / Status / Interrupts
  input  logic        breq_n_i,
  output logic        bgrt_n_o,
  output logic        binv_n_o,
  output logic        lock_n_o,
  output logic [2:0]  stat_o,
  output logic        stat_oe_o,
  input  logic [3:0]  intr_n_i,
  input  logic [1:0]  trap_n_i,
  input  logic        warn_n_i,

  // IEEE 1149.1 JTAG TAP
  input  logic        tck_i,
  input  logic        trst_n_i,
  input  logic        tms_i,
  input  logic        tdi_i,
  output logic        tdo_o,
  output logic        tdo_oe_o
);

  localparam int          PIO_W     = (VARIANT == 2'd1) ? 8 : (VARIANT == 2'd2) ? 12 : 16;
  localparam bit          HAS_1284  = (VARIANT == 2'd2);
  localparam logic [31:0] ID_VAL    = (VARIANT == 2'd1) ? 32'h0002_9205 :
                                      (VARIANT == 2'd2) ? 32'h0002_9202 : 32'h0002_9200;
  localparam logic [7:0]  PRL_VAL   = (VARIANT == 2'd1) ? 8'hA1 :
                                      (VARIANT == 2'd2) ? 8'hA2 : 8'hA0;

  // Internal core wires (no MMU, no BTC -> Am29200/205/202 core)
  logic [31:0] c_a, c_d_in, c_d_out, c_i_in;
  logic        c_bus_oe, c_d_oe;
  logic        c_ireq_n, c_ireqt, c_pia_n, c_irdy_n, c_ierr_n, c_ibreq_n;
  logic        c_dreq_n, c_pda_n, c_rw_n, c_drdy_n, c_derr_n, c_dbreq_n;
  logic [1:0]  c_dreqt, c_mpgm;
  logic [2:0]  c_opt, c_stat;
  logic        c_bgrt_n, c_binv_n, c_lock_n, c_sup_us_n, c_stat_oe, c_mserr_n;
  logic        core_cd, core_inv;
  logic        periph_irq;

  // Combine external INTR_n[3:0] with internal peripheral IRQ on INTR_n[3]
  logic [3:0] eff_intr_n;
  assign eff_intr_n = {intr_n_i[3] & ~periph_irq, intr_n_i[2:0]};

  amd_am29000 #(
    .HAS_MMU     (1'b0),
    .HAS_BTC     (1'b0),
    .HAS_HW_MUL  (1'b0),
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

  // On-chip peripheral subsystem
  logic        p_reg_en, p_reg_we;
  logic [31:0] p_reg_rdata, rom_cfg, dram_cfg, pia_cfg;

  amd_am29200_periph #(
    .PIO_WIDTH    (PIO_W),
    .HAS_IEEE1284 (HAS_1284),
    .HAS_VIDEO    (1'b1),
    .HAS_4CH_DMA  (1'b0),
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

  // Unified Two-Bus Bridge (with internal peripheral decode at I/O 0x8000_00xx)
  typedef enum logic [1:0] {
    B_IDLE = 2'd0,
    B_INST = 2'd1,
    B_DATA = 2'd2
  } bus_e;

  bus_e        bst_q;
  logic [31:0] b_addr_q, d_wdata_q, shift_word_q;
  logic        i_re_q, d_rw_n_q;
  logic [1:0]  d_reqt_q, beat_q, max_beat_q;
  logic [2:0]  d_opt_q;
  logic        i_resp_rdy_q, i_resp_err_q, d_resp_rdy_q, d_resp_err_q;
  logic [31:0] i_resp_data_q, d_resp_data_q;

  logic is_int_periph;
  assign is_int_periph = !c_dreq_n && (c_dreqt == 2'b01) && (c_a[31:8] == 24'h800000);
  assign p_reg_en      = (bst_q == B_IDLE) && is_int_periph && !d_resp_rdy_q && !d_resp_err_q;
  assign p_reg_we      = !c_rw_n;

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

  always_ff @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      bst_q         <= B_IDLE;
      b_addr_q      <= 32'd0;
      d_wdata_q     <= 32'd0;
      shift_word_q  <= 32'd0;
      i_re_q        <= 1'b0;
      d_rw_n_q      <= 1'b1;
      d_reqt_q      <= 2'd0;
      d_opt_q       <= 3'd0;
      beat_q        <= 2'd0;
      max_beat_q    <= 2'd0;
      i_resp_rdy_q  <= 1'b0;
      i_resp_err_q  <= 1'b0;
      d_resp_rdy_q  <= 1'b0;
      d_resp_err_q  <= 1'b0;
      i_resp_data_q <= 32'd0;
      d_resp_data_q <= 32'd0;
    end else begin
      i_resp_rdy_q <= 1'b0;
      i_resp_err_q <= 1'b0;
      d_resp_rdy_q <= 1'b0;
      d_resp_err_q <= 1'b0;

      case (bst_q)
        B_IDLE: begin
          beat_q       <= 2'd0;
          shift_word_q <= 32'd0;
          if (!c_dreq_n && !d_resp_rdy_q && !d_resp_err_q) begin
            if (is_int_periph) begin
              // 1-cycle internal peripheral register access
              d_resp_rdy_q  <= 1'b1;
              d_resp_data_q <= p_reg_rdata;
            end else begin
              bst_q      <= B_DATA;
              b_addr_q   <= c_a;
              d_reqt_q   <= c_dreqt;
              d_opt_q    <= c_opt;
              d_rw_n_q   <= c_rw_n;
              d_wdata_q  <= c_d_out;
              max_beat_q <= ((bus_width_i == 2'b01 || VARIANT == 2'd1) && c_opt == 3'b000) ? 2'd1 : 2'd0;
            end
          end else if (!c_ireq_n && !i_resp_rdy_q && !i_resp_err_q) begin
            bst_q      <= B_INST;
            b_addr_q   <= c_a;
            i_re_q     <= c_ireqt;
            max_beat_q <= (bus_width_i == 2'b10) ? 2'd3 :
                          (bus_width_i == 2'b01 || VARIANT == 2'd1) ? 2'd1 : 2'd0;
          end
        end

        B_INST: begin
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

        B_DATA: begin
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

  assign c_irdy_n = !i_resp_rdy_q;
  assign c_ierr_n = !i_resp_err_q;
  assign c_i_in   = i_resp_data_q;
  assign c_drdy_n = !d_resp_rdy_q;
  assign c_derr_n = !d_resp_err_q;
  assign c_d_in   = d_resp_data_q;

  logic ext_active;
  assign ext_active = (bst_q == B_INST) || (bst_q == B_DATA);

  logic [31:0] beat_addr_off;
  assign beat_addr_off = (max_beat_q == 2'd1) ? {30'd0, beat_q[0], 1'b0} :
                         (max_beat_q == 2'd3) ? {30'd0, beat_q} : 32'd0;

  assign a_o        = ext_active ? (b_addr_q + beat_addr_off) : c_a;
  assign req_n_o    = !(ext_active && test_n_i && c_bgrt_n);
  assign is_inst_o  = (bst_q == B_INST);
  assign ireqt_o    = i_re_q;
  assign dreqt_o    = d_reqt_q;
  assign opt_o      = d_opt_q;
  assign rw_n_o     = (bst_q == B_DATA) ? d_rw_n_q : 1'b1;
  assign id_out_o   = (max_beat_q == 2'd1 && beat_q == 2'd0) ? {16'd0, d_wdata_q[31:16]} :
                      (max_beat_q == 2'd1 && beat_q == 2'd1) ? {16'd0, d_wdata_q[15:0]}  : d_wdata_q;
  assign id_oe_o    = (bst_q == B_DATA) && !d_rw_n_q && test_n_i && c_bgrt_n;
  assign bus_oe_o   = c_bus_oe;
  assign bgrt_n_o   = c_bgrt_n;
  assign binv_n_o   = c_binv_n;
  assign lock_n_o   = c_lock_n;
  assign stat_o     = c_stat;
  assign stat_oe_o  = c_stat_oe;

  // Glueless ROM / DRAM / PIA chip-select decode (active-LOW)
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
        rom_cs_n_o[b_addr_q[23:22] & ((VARIANT == 2'd1) ? 2'b01 : 2'b11)] = 1'b0;
      end else if (!is_inst_o && dreqt_o == 2'b01) begin
        psel = (VARIANT == 2'd0) ? ((b_addr_q[14:12] >= 3'd6) ? (b_addr_q[14:12] - 3'd6) : b_addr_q[14:12])
                                 : {2'b00, b_addr_q[12]};
        pia_cs_n_o[psel] = 1'b0;
      end else begin
        dsel = b_addr_q[25:24] & ((VARIANT == 2'd1) ? 2'b01 : 2'b11);
        ras_n_o[dsel] = 1'b0;
        cas_n_o[dsel] = 1'b0;
      end
    end
  end

  logic unused_200;
  assign unused_200 = c_pia_n ^ c_pda_n ^ c_ibreq_n ^ c_dbreq_n ^ c_d_oe ^
                      (^c_mpgm) ^ c_sup_us_n ^ c_mserr_n ^ core_cd ^ core_inv ^
                      (^rom_cfg) ^ (^dram_cfg) ^ (^pia_cfg);

`ifdef FORMAL
  `include "amd_am29200_props.sv"
`endif

endmodule
