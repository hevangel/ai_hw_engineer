// AMD Am29C327 CMOS double-precision floating-point processor — top module.
//
// Contract: AMD Am29C327 datasheet (Advance Information, Pub# 09418 Rev. B,
// November 1987), 1988 Am29C300/29300 Data Book pages 4-133..4-174 (BD007610).
//
// Features:
// - 8 input bus demux modes (M16..M14): 32/64-bit, single/double-cycle,
//   LSW/MSW or R/S first with temp registers (RT/ST) clocked on falling (M15=0)
//   or rising (M15=1) edges.
// - 65-bit R and S input registers, 8x65-bit RF0..RF7 register file, 30-bit I
//   instruction register, 32-bit M mode register (Load Mode = I[4:0]=11111),
//   64-bit F and 7-bit Status registers with M17/M18 transparent feedthrough.
// - M20..M19 Flow-Through (0X), Single-Pipeline (10), and Double-Pipeline MAC
//   (11) execution, FSEL MSW/LSW output mux, OEF/OES/SLAVE pad splits, MSERR.
/* verilator lint_off UNUSED */

module amd_am29c327 (
  input  logic        clk_i,
  input  logic [31:0] r_i,
  input  logic [31:0] s_i,
  input  logic        sdr_i,
  input  logic        sds_i,
  input  logic        enr_n_i,
  input  logic        ens_n_i,
  input  logic [3:0]  psel_i,
  input  logic [3:0]  qsel_i,
  input  logic [3:0]  tsel_i,
  input  logic [2:0]  rm_i,
  input  logic [13:0] instr_i,
  input  logic        sdf_i,
  input  logic        eni_n_i,
  input  logic [2:0]  rfsel_i,
  input  logic        enrf_n_i,
  input  logic        enf_n_i,
  input  logic        fsel_i,
  input  logic        oef_n_i,
  input  logic        oes_n_i,
  input  logic        slave_n_i,
  input  logic [31:0] f_ext_i,
  input  logic [6:0]  flags_ext_i,
  output logic [31:0] f_o,
  output logic        f_oe_o,
  output logic [6:0]  flags_o,       // {SIGN, FLAG6..FLAG1} per Table 6
  output logic        flags_oe_o,
  output logic        mserr_o
`ifdef FORMAL
  , input logic fml_clk_i
`endif
);

  `include "amd_am29c327_defs.svh"

  // =========================================================================
  // Registers (no reset pin; simulator clears via --x-initial 0)
  // =========================================================================
  logic [31:0] mode_q;
  logic [31:0] rt_neg_q, st_neg_q;
  logic [31:0] rt_pos_q, st_pos_q;
  logic [63:0] r_q, s_q;
  logic        rp_q, sp_q;
  logic [7:0][63:0] rf_q;
  logic [7:0]       rfp_q;
  logic [29:0] i_q;
  logic [63:0] f_q;
  logic [6:0]  status_q;

  // ALU pipeline stage registers (M20..M19)
  logic [29:0] s1_instr_q, s2_instr_q;
  logic [63:0] s1_pw_q, s1_qw_q, s1_tw_q;
  logic        s1_pp_q, s1_qp_q, s1_tp_q;
  logic [63:0] s2_pw_q, s2_qw_q, s2_tw_q;
  logic        s2_pp_q, s2_qp_q, s2_tp_q;

  // =========================================================================
  // Constants and Operand Selection Multiplexers (Table 3)
  // =========================================================================
  function automatic logic [63:0] fp_const_word(input logic [1:0] fam,
                                                input logic [3:0] sel);
    case ({fam, sel})
      {2'd0, 4'b0011}: fp_const_word = 64'h3FE0_0000_0000_0000;  // IEEE 0.5
      {2'd0, 4'b0100}: fp_const_word = 64'h3FF0_0000_0000_0000;  // IEEE 1
      {2'd0, 4'b0101}: fp_const_word = 64'h4000_0000_0000_0000;  // IEEE 2
      {2'd0, 4'b0110}: fp_const_word = 64'h4008_0000_0000_0000;  // IEEE 3
      {2'd0, 4'b0111}: fp_const_word = 64'h4009_21FB_5444_2D18;  // IEEE pi
      {2'd1, 4'b0011}: fp_const_word = 64'h4000_0000_0000_0000;  // DEC D 0.5
      {2'd1, 4'b0100}: fp_const_word = 64'h4080_0000_0000_0000;  // DEC D 1
      {2'd1, 4'b0101}: fp_const_word = 64'h4100_0000_0000_0000;  // DEC D 2
      {2'd1, 4'b0110}: fp_const_word = 64'h4140_0000_0000_0000;  // DEC D 3
      {2'd1, 4'b0111}: fp_const_word = 64'h4149_0FDA_A221_68C2;  // DEC D pi
      {2'd2, 4'b0011}: fp_const_word = 64'h4000_0000_0000_0000;  // DEC G 0.5
      {2'd2, 4'b0100}: fp_const_word = 64'h4010_0000_0000_0000;  // DEC G 1
      {2'd2, 4'b0101}: fp_const_word = 64'h4020_0000_0000_0000;  // DEC G 2
      {2'd2, 4'b0110}: fp_const_word = 64'h4028_0000_0000_0000;  // DEC G 3
      {2'd2, 4'b0111}: fp_const_word = 64'h4029_21FB_5444_2D18;  // DEC G pi
      {2'd3, 4'b0011}: fp_const_word = 64'h4080_0000_0000_0000;  // IBM 0.5
      {2'd3, 4'b0100}: fp_const_word = 64'h4110_0000_0000_0000;  // IBM 1
      {2'd3, 4'b0101}: fp_const_word = 64'h4120_0000_0000_0000;  // IBM 2
      {2'd3, 4'b0110}: fp_const_word = 64'h4130_0000_0000_0000;  // IBM 3
      {2'd3, 4'b0111}: fp_const_word = 64'h4132_43F6_A888_5A31;  // IBM pi
      default:         fp_const_word = 64'b0;
    endcase
  endfunction

  function automatic logic [63:0] int_const_word(input logic [3:0] sel);
    case (sel)
      4'b0011: int_const_word = 64'hFFFF_FFFF_FFFF_FFFF;          // -1
      4'b0100: int_const_word = 64'h0000_0000_0000_0001;          // 1
      4'b0101: int_const_word = 64'h0000_0000_0000_0002;          // 2
      4'b0110: int_const_word = 64'h0000_0000_0000_0003;          // 3
      4'b0111: int_const_word = 64'h8000_0000_0000_0000;          // -2^63
      default: int_const_word = 64'b0;
    endcase
  endfunction

  function automatic logic [63:0] op_mux_w(
      input logic [3:0] sel, input logic is_int, input logic [1:0] fam,
      input logic [63:0] rval, input logic [63:0] sval,
      input logic [7:0][63:0] rfval);
    if (sel == 4'b0000)      op_mux_w = rval;
    else if (sel == 4'b0001) op_mux_w = sval;
    else if (sel[3])         op_mux_w = rfval[sel[2:0]];
    else if (is_int)         op_mux_w = int_const_word(sel);
    else                     op_mux_w = fp_const_word(fam, sel);
  endfunction

  function automatic logic op_mux_p(
      input logic [3:0] sel, input logic rpval, input logic spval,
      input logic [7:0] rfpval);
    if (sel == 4'b0000)      op_mux_p = rpval;
    else if (sel == 4'b0001) op_mux_p = spval;
    else if (sel[3])         op_mux_p = rfpval[sel[2:0]];
    else                     op_mux_p = 1'b0;  // constants are double precision
  endfunction

  // =========================================================================
  // Operand Router & Temp/Input Registers (M16..M14)
  // =========================================================================
  always_ff @(negedge clk_i) begin
    rt_neg_q <= r_i;
    st_neg_q <= s_i;
  end
  always_ff @(posedge clk_i) begin
    rt_pos_q <= r_i;
    st_pos_q <= s_i;
  end

  wire [31:0] rt_eff = mode_q[15] ? rt_pos_q : rt_neg_q;
  wire [31:0] st_eff = mode_q[15] ? st_pos_q : st_neg_q;

  logic [63:0] r_next, s_next;
  always_comb begin
    case (mode_q[16:14])
      3'd0, 3'd2: begin r_next = {r_i, rt_eff};    s_next = {s_i, st_eff};    end  // LSW first
      3'd1, 3'd3: begin r_next = {rt_eff, r_i};    s_next = {st_eff, s_i};    end  // MSW first
      3'd4, 3'd6: begin r_next = {rt_eff, st_eff}; s_next = {r_i, s_i};       end  // 64b R first
      default:    begin r_next = {r_i, s_i};       s_next = {rt_eff, st_eff}; end  // 64b S first
    endcase
  end

  // =========================================================================
  // Live Instruction & Operand Selection + Pipeline Control (M20..M19)
  // =========================================================================
  wire [1:0]  cur_fam = (`IN_CO(i_q) == 5'b01100 && !`IN_IF_INT(i_q)) ? mode_q[3:2] : mode_q[1:0];
  wire [63:0] pw_cur  = op_mux_w(`IN_PMS(i_q), `IN_IF_INT(i_q), cur_fam, r_q, s_q, rf_q);
  wire [63:0] qw_cur  = op_mux_w(`IN_QMS(i_q), `IN_IF_INT(i_q), cur_fam, r_q, s_q, rf_q);
  wire [63:0] tw_cur  = op_mux_w(`IN_TMS(i_q), `IN_IF_INT(i_q), cur_fam, r_q, s_q, rf_q);
  wire        pp_cur  = op_mux_p(`IN_PMS(i_q), rp_q, sp_q, rfp_q);
  wire        qp_cur  = op_mux_p(`IN_QMS(i_q), rp_q, sp_q, rfp_q);
  wire        tp_cur  = op_mux_p(`IN_TMS(i_q), rp_q, sp_q, rfp_q);

  wire mode_pl1  = mode_q[20] && !mode_q[19];
  wire mode_pl2  = mode_q[20] &&  mode_q[19];
  wire s1_is_mac = !`IN_IF_INT(s1_instr_q) && (`IN_CO(s1_instr_q) == 5'b01000);
  wire s2_is_mac = !`IN_IF_INT(s2_instr_q) && (`IN_CO(s2_instr_q) == 5'b01000);

  logic [29:0] alu_instr;
  logic [63:0] alu_pw, alu_qw, alu_tw;
  logic        alu_pp, alu_qp, alu_tp;
  logic        alu_t_ov_valid;

  always_comb begin
    if (!mode_q[20]) begin
      // Flow-through (M20 = 0)
      alu_instr      = i_q;
      alu_pw         = pw_cur;
      alu_qw         = qw_cur;
      alu_tw         = tw_cur;
      alu_pp         = pp_cur;
      alu_qp         = qp_cur;
      alu_tp         = tp_cur;
      alu_t_ov_valid = 1'b0;
    end else if (mode_pl2 && s2_is_mac) begin
      // Double-pipeline MAC: Stage 2 -> Renormalize
      alu_instr      = s2_instr_q;
      alu_pw         = s2_pw_q;
      alu_qw         = s2_qw_q;
      alu_tw         = s2_tw_q;
      alu_pp         = s2_pp_q;
      alu_qp         = s2_qp_q;
      alu_tp         = s2_tp_q;
      alu_t_ov_valid = 1'b0;
    end else begin
      // Single-pipeline (or non-MAC in double-pipeline mode)
      alu_instr      = s1_instr_q;
      alu_pw         = s1_pw_q;
      alu_qw         = s1_qw_q;
      alu_tw         = s1_tw_q;
      alu_pp         = s1_pp_q;
      alu_qp         = s1_qp_q;
      alu_tp         = s1_tp_q;
      alu_t_ov_valid = mode_pl1 && s1_is_mac;
    end
  end

  logic [15:0] mode_alu;
  always_comb begin
    `MA_RMS(mode_alu) = `IN_RMS(alu_instr);
    `MA_MF(mode_alu)  = mode_q[13:12];
    `MA_MS(mode_alu)  = mode_q[11];
    `MA_BU(mode_alu)  = mode_q[9];
    `MA_BS(mode_alu)  = mode_q[8];
    `MA_SU(mode_alu)  = mode_q[7];
    `MA_TRP(mode_alu) = mode_q[6];
    `MA_AP(mode_alu)  = mode_q[5];
    `MA_SAT(mode_alu) = mode_q[4];
    `MA_AFF(mode_alu) = mode_q[3:2];
    `MA_PFF(mode_alu) = mode_q[1:0];
  end

  logic [71:0] alu_res;
  amd_am29c327_alu u_alu (
    .instr      (alu_instr),
    .mode_i     (mode_alu),
    .pw         (alu_pw),
    .qw         (alu_qw),
    .tw         (alu_tw),
    .pp         (alu_pp),
    .qp         (alu_qp),
    .tp         (alu_tp),
    .t_ov_valid (alu_t_ov_valid),
    .t_ov_word  (tw_cur),
    .t_ov_prec  (tp_cur),
    .res        (alu_res)
  );

  // Sequential updates on rising CLK
  always_ff @(posedge clk_i) begin
    if (!enr_n_i) begin
      r_q  <= r_next;
      rp_q <= sdr_i;
    end
    if (!ens_n_i) begin
      s_q  <= s_next;
      sp_q <= sds_i;
    end
    if (!eni_n_i) begin
      `IN_PMS(i_q)    <= psel_i;
      `IN_QMS(i_q)    <= qsel_i;
      `IN_TMS(i_q)    <= tsel_i;
      `IN_RMS(i_q)    <= rm_i;
      `IN_SIP(i_q)    <= instr_i[13:12];
      `IN_SIQ(i_q)    <= instr_i[11:10];
      `IN_SIT(i_q)    <= instr_i[9:8];
      `IN_SIF(i_q)    <= instr_i[7:6];
      `IN_IF_INT(i_q) <= instr_i[5];
      `IN_CO(i_q)     <= instr_i[4:0];
      `IN_RPR(i_q)    <= sdf_i;
    end
    // Load Mode Register (not pipelined; immediate once latched in I_q)
    if (`IN_CO(i_q) == 5'b11111) mode_q <= r_i;

    // Pipeline stage captures
    s1_instr_q <= i_q;
    s1_pw_q    <= pw_cur;
    s1_qw_q    <= qw_cur;
    s1_tw_q    <= tw_cur;
    s1_pp_q    <= pp_cur;
    s1_qp_q    <= qp_cur;
    s1_tp_q    <= tp_cur;

    s2_instr_q <= s1_instr_q;
    s2_pw_q    <= s1_pw_q;
    s2_qw_q    <= s1_qw_q;
    s2_tw_q    <= s1_is_mac ? tw_cur : s1_tw_q;
    s2_pp_q    <= s1_pp_q;
    s2_qp_q    <= s1_qp_q;
    s2_tp_q    <= s1_is_mac ? tp_cur : s1_tp_q;

    // Result & Status outputs
    if (!enf_n_i) f_q <= `AR_WORD(alu_res);
    status_q <= `AR_FLAGS(alu_res);
    if (!enrf_n_i) begin
      rf_q[rfsel_i]  <= `AR_WORD(alu_res);
      rfp_q[rfsel_i] <= `AR_SINGLE(alu_res);
    end
  end

  // Output multiplexer, three-state pad split, and Master/Slave comparator
  wire [63:0] f_mux_word = mode_q[17] ? `AR_WORD(alu_res)  : f_q;
  wire [6:0]  flags_mux  = mode_q[18] ? `AR_FLAGS(alu_res) : status_q;

  assign f_o        = fsel_i ? f_mux_word[63:32] : f_mux_word[31:0];
  assign flags_o    = flags_mux;
  assign f_oe_o     = slave_n_i && !oef_n_i;
  assign flags_oe_o = slave_n_i && !oes_n_i;
  assign mserr_o    = (!oef_n_i && (f_ext_i != f_o)) ||
                      (!oes_n_i && (flags_ext_i != flags_o));

`ifdef FORMAL
  `include "amd_am29c327_props.sv"
`endif
endmodule
/* verilator lint_on UNUSED */
