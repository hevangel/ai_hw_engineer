// IBM System/360 hexadecimal floating-point unit (short and long formats).
//
// Implements all arithmetic, comparison, sign and halve semantics of
// A22-6821-7 (Principles of Operation, eighth edition, pp. 41-52):
//   - Short format (32-bit, P = 6 hex digits): left half of the 64-bit FPR;
//     the right half is preserved on every short operation except MER/ME,
//     which produce a 64-bit long product (p. 48).
//   - Long format (64-bit, P = 14 hex digits): full 64-bit FPR.
//   - Add/Subtract (normalized and unnormalized): 1 hexadecimal guard digit
//     during pre-shift alignment; exponent overflow (code 12, unmasked),
//     exponent underflow (code 13, PSW bit 38), significance (code 14, PSW
//     bit 39).
//   - Compare: exact algebraic comparison via pre-normalized operands.
//   - Multiply: iterative radix-16 (4-bit/cycle) shift-and-add; 6 cycles
//     short, 14 cycles long; condition code unchanged (p. 48).
//   - Divide: iterative restoring binary division (1-bit/cycle); 24 cycles
//     short, 56 cycles long; zero divisor raises code 15 suppressed;
//     condition code unchanged (p. 49).
//   - Halve (HDR/HER): unnormalized 1-bit right shift of fraction, CC
//     unchanged (p. 49).
//   - Load Positive/Negative/Test/Complement: sign manipulation and CC.

`ifndef IBM_S360_FPU_SV
`define IBM_S360_FPU_SV

`timescale 1ns/1ps

module ibm_s360_fpu (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,
    input  logic [3:0]  op,
    input  logic        is_long,
    input  logic [63:0] a,
    input  logic [63:0] b,
    input  logic        unf_mask,    // PSW bit 38 (program mask bit 1)
    input  logic        sig_mask,    // PSW bit 39 (program mask bit 0)
    output logic        done,
    output logic [63:0] result,
    output logic        wr_fpr,
    output logic        set_cc,
    output logic [1:0]  cc,
    output logic        exc_valid,
    output logic [15:0] exc_code,
    output logic        exc_suppress
);

  `include "ibm_s360_defs.svh"

  localparam logic [15:0] CODE_FP_OVF  = 16'd12;
  localparam logic [15:0] CODE_FP_UNF  = 16'd13;
  localparam logic [15:0] CODE_FP_SIG  = 16'd14;
  localparam logic [15:0] CODE_FP_DIV  = 16'd15;

  // Count leading zero hexadecimal digits in a 56-bit (14-digit) fraction.
  function automatic logic [3:0] hex_clz14(input logic [55:0] f);
    if      (f[55:52] != 4'd0) hex_clz14 = 4'd0;
    else if (f[51:48] != 4'd0) hex_clz14 = 4'd1;
    else if (f[47:44] != 4'd0) hex_clz14 = 4'd2;
    else if (f[43:40] != 4'd0) hex_clz14 = 4'd3;
    else if (f[39:36] != 4'd0) hex_clz14 = 4'd4;
    else if (f[35:32] != 4'd0) hex_clz14 = 4'd5;
    else if (f[31:28] != 4'd0) hex_clz14 = 4'd6;
    else if (f[27:24] != 4'd0) hex_clz14 = 4'd7;
    else if (f[23:20] != 4'd0) hex_clz14 = 4'd8;
    else if (f[19:16] != 4'd0) hex_clz14 = 4'd9;
    else if (f[15:12] != 4'd0) hex_clz14 = 4'd10;
    else if (f[11:8]  != 4'd0) hex_clz14 = 4'd11;
    else if (f[7:4]   != 4'd0) hex_clz14 = 4'd12;
    else if (f[3:0]   != 4'd0) hex_clz14 = 4'd13;
    else                       hex_clz14 = 4'd14;
  endfunction

  // Count leading zero hexadecimal digits in a 60-bit (15-digit, with guard)
  // magnitude.
  function automatic logic [3:0] hex_clz15(input logic [59:0] f);
    if      (f[59:56] != 4'd0) hex_clz15 = 4'd0;
    else if (f[55:52] != 4'd0) hex_clz15 = 4'd1;
    else if (f[51:48] != 4'd0) hex_clz15 = 4'd2;
    else if (f[47:44] != 4'd0) hex_clz15 = 4'd3;
    else if (f[43:40] != 4'd0) hex_clz15 = 4'd4;
    else if (f[39:36] != 4'd0) hex_clz15 = 4'd5;
    else if (f[35:32] != 4'd0) hex_clz15 = 4'd6;
    else if (f[31:28] != 4'd0) hex_clz15 = 4'd7;
    else if (f[27:24] != 4'd0) hex_clz15 = 4'd8;
    else if (f[23:20] != 4'd0) hex_clz15 = 4'd9;
    else if (f[19:16] != 4'd0) hex_clz15 = 4'd10;
    else if (f[15:12] != 4'd0) hex_clz15 = 4'd11;
    else if (f[11:8]  != 4'd0) hex_clz15 = 4'd12;
    else if (f[7:4]   != 4'd0) hex_clz15 = 4'd13;
    else if (f[3:0]   != 4'd0) hex_clz15 = 4'd14;
    else                       hex_clz15 = 4'd15;
  endfunction

  // Pack a short or long value into the 64-bit register image, preserving
  // low_keep[31:0] when long_res is 0.
  function automatic logic [63:0] fp_pack(
      input logic        s,
      input logic [6:0]  e,
      input logic [55:0] f56,
      input logic        long_res,
      input logic [31:0] low_keep);
    if (long_res) begin
      fp_pack = {s, e, f56};
    end else begin
      fp_pack = {s, e, f56[55:32], low_keep};
    end
  endfunction

  // ---------------------------------------------------------------------------
  // Unpack operands (short left-aligned into 56-bit fraction)
  // ---------------------------------------------------------------------------
  logic        sa, sb;
  logic [6:0]  ea, eb;
  logic [55:0] fa, fb;

  assign sa = a[63];
  assign ea = a[62:56];
  assign fa = is_long ? a[55:0] : {a[55:32], 32'd0};

  assign sb = b[63];
  assign eb = b[62:56];
  assign fb = is_long ? b[55:0] : {b[55:32], 32'd0};

  // Pre-normalized operands for Compare, Multiply, and Divide.
  logic [3:0]        clz_a, clz_b;
  logic [55:0]       fa_norm, fb_norm;
  logic signed [8:0] ea_norm, eb_norm;

  assign clz_a   = hex_clz14(fa);
  assign clz_b   = hex_clz14(fb);
  assign fa_norm = fa << ({2'd0, clz_a} << 2);
  assign fb_norm = fb << ({2'd0, clz_b} << 2);
  assign ea_norm = $signed({2'b00, ea}) - $signed({5'd0, clz_a});
  assign eb_norm = $signed({2'b00, eb}) - $signed({5'd0, clz_b});

  // ---------------------------------------------------------------------------
  // Combinational Add / Subtract (normalized and unnormalized, pp. 44-47)
  // Also computes Compare (CER/CE/CDR/CD) using the guard-digit subtraction
  // rule of A22-6821-7 pp. 46-47: operands are equal iff the intermediate sum
  // including the guard digit is zero; otherwise sign of (a - b) sets CC.
  // ---------------------------------------------------------------------------
  logic        add_sub, add_norm;
  logic        sb_eff;
  logic        swap_ab;
  logic        s_hi, s_lo;
  logic [6:0]  e_hi, e_lo;
  logic [59:0] f_hi, f_lo;
  logic [6:0]  e_diff;
  logic [59:0] f_lo_shr, f_lo_aligned;
  logic [60:0] add_sum61;
  logic [59:0] add_mag;
  logic        add_res_s;
  logic signed [8:0] add_res_e;
  logic        add_zero_inter;
  logic [3:0]  add_clz;
  // Guard digit [3:0] is discarded after normalization.
  /* verilator lint_off UNUSEDSIGNAL */
  logic [59:0] add_norm_mag;
  /* verilator lint_on UNUSEDSIGNAL */
  logic signed [8:0] add_norm_e;
  logic [55:0] add_final_f;
  logic        add_final_zero;

  assign add_sub  = (op == FPU_SUBN) || (op == FPU_SUBU) || (op == FPU_CMP);
  assign add_norm = (op == FPU_ADDN) || (op == FPU_SUBN);
  assign sb_eff   = add_sub ? ~sb : sb;
  assign swap_ab  = (ea < eb);
  assign s_hi     = swap_ab ? sb_eff : sa;
  assign s_lo     = swap_ab ? sa     : sb_eff;
  assign e_hi     = swap_ab ? eb     : ea;
  assign e_lo     = swap_ab ? ea     : eb;
  assign f_hi     = swap_ab ? {fb, 4'd0} : {fa, 4'd0};
  assign f_lo     = swap_ab ? {fa, 4'd0} : {fb, 4'd0};
  assign e_diff   = e_hi - e_lo;

  always_comb begin
    if (e_diff > (is_long ? 7'd14 : 7'd6)) begin
      f_lo_shr = 60'd0;
    end else begin
      f_lo_shr = f_lo >> ({1'b0, e_diff[3:0], 2'b00});
    end
    f_lo_aligned = is_long ? f_lo_shr : {f_lo_shr[59:32], 32'd0};

    add_sum61      = 61'd0;
    add_mag        = 60'd0;
    add_res_s      = s_hi;
    add_res_e      = $signed({2'b00, e_hi});
    add_zero_inter = 1'b0;

    if (s_hi == s_lo) begin
      add_sum61 = {1'b0, f_hi} + {1'b0, f_lo_aligned};
      if (add_sum61[60]) begin
        add_mag   = add_sum61[60:1] >> 3;  // shift right 4 bits total
        add_res_e = $signed({2'b00, e_hi}) + 9'sd1;
      end else begin
        add_mag   = add_sum61[59:0];
      end
      add_zero_inter = (add_mag == 60'd0);
    end else begin
      if (f_hi >= f_lo_aligned) begin
        add_mag   = f_hi - f_lo_aligned;
        add_res_s = s_hi;
      end else begin
        add_mag   = f_lo_aligned - f_hi;
        add_res_s = s_lo;
      end
      add_zero_inter = (add_mag == 60'd0);
    end

    add_clz = hex_clz15(add_mag);
    if (add_norm && !add_zero_inter) begin
      add_norm_mag = add_mag << ({2'd0, add_clz} << 2);
      add_norm_e   = add_res_e - $signed({5'd0, add_clz});
    end else begin
      add_norm_mag = add_mag;
      add_norm_e   = add_res_e;
    end

    add_final_f    = is_long ? add_norm_mag[59:4] : {add_norm_mag[59:36], 32'd0};
    add_final_zero = (add_final_f == 56'd0);
  end

  // Compare condition code from guard-digit subtraction (pp. 46-47).
  logic [1:0] cmp_cc;
  assign cmp_cc = add_zero_inter ? 2'd0 : (add_res_s ? 2'd1 : 2'd2);

  // Combinational Halve (HDR/HER, A22-6821-7 p. 48):
  // Shift fraction right 1 bit into P+1 hex digits (preserving guard digit),
  // normalize with the guard digit participating, and route through underflow.
  logic [59:0]       hlv_mag;
  logic [3:0]        hlv_clz;
  /* verilator lint_off UNUSEDSIGNAL */
  logic [59:0]       hlv_norm_mag;
  /* verilator lint_on UNUSEDSIGNAL */
  logic signed [8:0] hlv_norm_e;
  logic [55:0]       hlv_final_f;
  assign hlv_mag      = {1'b0, fb, 3'b000};
  assign hlv_clz      = hex_clz15(hlv_mag);
  assign hlv_norm_mag = hlv_mag << ({2'd0, hlv_clz} << 2);
  assign hlv_norm_e   = $signed({2'b00, eb}) - $signed({5'd0, hlv_clz});
  assign hlv_final_f  = is_long ? hlv_norm_mag[59:4] : {hlv_norm_mag[59:36], 32'd0};

  // ---------------------------------------------------------------------------
  // Iterative Multiply & Divide state machine
  // ---------------------------------------------------------------------------
  typedef enum logic [1:0] {
    F_IDLE = 2'd0,
    F_MUL  = 2'd1,
    F_DIV  = 2'd2
  } fstate_e;

  fstate_e           fstate;
  logic              op_long_q;
  logic [31:0]       low_keep_q;
  logic              res_s_q;
  logic signed [8:0] res_e_q;
  logic              unf_mask_q;
  logic [5:0]        step_q;

  // Multiply registers
  logic [55:0]  mul_a_q;
  logic [55:0]  mul_b_q;
  // Low/high shifted-out bits of the iterative multiply/divide registers are
  // intentionally discarded each cycle.
  /* verilator lint_off UNUSEDSIGNAL */
  logic [111:0] mul_acc_q;

  // Divide registers
  logic [60:0]  div_rem_q;
  logic [60:0]  div_div_q;
  logic [55:0]  div_quo_q;
  /* verilator lint_on UNUSEDSIGNAL */

  // Outputs registered on completion
  logic        done_q;
  logic [63:0] result_q;
  logic        wr_fpr_q;
  logic        set_cc_q;
  logic [1:0]  cc_q;
  logic        exc_valid_q;
  logic [15:0] exc_code_q;
  logic        exc_suppress_q;

  // Next-step combinational wires for multiply and divide
  logic [59:0]  mul_pp60;
  logic [59:0]  mul_sum60;
  logic [111:0] mul_acc_next;

  assign mul_pp60     = {4'd0, mul_a_q} * {56'd0, mul_b_q[3:0]};
  assign mul_sum60    = {4'd0, mul_acc_q[111:56]} + mul_pp60;
  assign mul_acc_next = {mul_sum60, mul_acc_q[55:4]};

  logic [60:0] div_rem_sh;
  logic        div_ge;
  logic [60:0] div_rem_next;
  logic [55:0] div_quo_next;

  assign div_rem_sh   = {div_rem_q[59:0], 1'b0};
  assign div_ge       = (div_rem_sh >= div_div_q);
  assign div_rem_next = div_ge ? (div_rem_sh - div_div_q) : div_rem_sh;
  assign div_quo_next = {div_quo_q[54:0], div_ge};

  // Post-normalization for multiply (at most 1 hex digit shift left).
  logic [55:0]       mul_f56_fin;
  logic signed [8:0] mul_e_fin;
  always_comb begin
    if (mul_acc_next[111:108] == 4'd0) begin
      mul_f56_fin = mul_acc_next[107:52];
      mul_e_fin   = res_e_q - 9'sd1;
    end else begin
      mul_f56_fin = mul_acc_next[111:56];
      mul_e_fin   = res_e_q;
    end
  end

  // Helper task to finalize a non-zero normalized/unnormalized result with
  // exponent overflow/underflow checks (codes 12 and 13).
  task automatic finish_result(
      input logic              s_in,
      input logic signed [8:0] e_in,
      input logic [55:0]       f_in,
      input logic              long_out,
      input logic [31:0]       low_in,
      input logic              do_cc,
      input logic              um_in
  );
    done_q         <= 1'b1;
    wr_fpr_q       <= 1'b1;
    set_cc_q       <= do_cc;
    exc_valid_q    <= 1'b0;
    exc_code_q     <= 16'd0;
    exc_suppress_q <= 1'b0;
    if (f_in == 56'd0) begin
      result_q <= fp_pack(1'b0, 7'd0, 56'd0, long_out, low_in);
      cc_q     <= 2'd0;
    end else if (e_in > 9'sd127) begin
      result_q    <= fp_pack(s_in, e_in[6:0], f_in, long_out, low_in);
      cc_q        <= s_in ? 2'd1 : 2'd2;
      exc_valid_q <= 1'b1;
      exc_code_q  <= CODE_FP_OVF;
    end else if (e_in < 9'sd0) begin
      if (um_in) begin
        result_q    <= fp_pack(s_in, e_in[6:0], f_in, long_out, low_in);
        cc_q        <= s_in ? 2'd1 : 2'd2;
        exc_valid_q <= 1'b1;
        exc_code_q  <= CODE_FP_UNF;
      end else begin
        result_q <= fp_pack(1'b0, 7'd0, 56'd0, long_out, low_in);
        cc_q     <= 2'd0;
      end
    end else begin
      result_q <= fp_pack(s_in, e_in[6:0], f_in, long_out, low_in);
      cc_q     <= s_in ? 2'd1 : 2'd2;
    end
  endtask

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      fstate         <= F_IDLE;
      op_long_q      <= 1'b0;
      low_keep_q     <= 32'd0;
      res_s_q        <= 1'b0;
      res_e_q        <= 9'sd0;
      unf_mask_q     <= 1'b0;
      step_q         <= 6'd0;
      mul_a_q        <= 56'd0;
      mul_b_q        <= 56'd0;
      mul_acc_q      <= 112'd0;
      div_rem_q      <= 61'd0;
      div_div_q      <= 61'd0;
      div_quo_q      <= 56'd0;
      done_q         <= 1'b0;
      result_q       <= 64'd0;
      wr_fpr_q       <= 1'b0;
      set_cc_q       <= 1'b0;
      cc_q           <= 2'd0;
      exc_valid_q    <= 1'b0;
      exc_code_q     <= 16'd0;
      exc_suppress_q <= 1'b0;
    end else begin
      done_q <= 1'b0;
      unique case (fstate)
        F_IDLE: begin
          if (start) begin
            op_long_q  <= is_long;
            low_keep_q <= a[31:0];
            unf_mask_q <= unf_mask;
            unique case (op)
              FPU_LP: begin
                done_q         <= 1'b1;
                wr_fpr_q       <= 1'b1;
                set_cc_q       <= 1'b1;
                result_q       <= fp_pack(1'b0, eb, fb, is_long, a[31:0]);
                cc_q           <= (fb == 56'd0) ? 2'd0 : 2'd2;
                exc_valid_q    <= 1'b0;
                exc_code_q     <= 16'd0;
                exc_suppress_q <= 1'b0;
              end
              FPU_LN: begin
                done_q         <= 1'b1;
                wr_fpr_q       <= 1'b1;
                set_cc_q       <= 1'b1;
                result_q       <= fp_pack(1'b1, eb, fb, is_long, a[31:0]);
                cc_q           <= (fb == 56'd0) ? 2'd0 : 2'd1;
                exc_valid_q    <= 1'b0;
                exc_code_q     <= 16'd0;
                exc_suppress_q <= 1'b0;
              end
              FPU_LT: begin
                done_q         <= 1'b1;
                wr_fpr_q       <= 1'b1;
                set_cc_q       <= 1'b1;
                result_q       <= fp_pack(sb, eb, fb, is_long, a[31:0]);
                cc_q           <= (fb == 56'd0) ? 2'd0 : (sb ? 2'd1 : 2'd2);
                exc_valid_q    <= 1'b0;
                exc_code_q     <= 16'd0;
                exc_suppress_q <= 1'b0;
              end
              FPU_LC: begin
                done_q         <= 1'b1;
                wr_fpr_q       <= 1'b1;
                set_cc_q       <= 1'b1;
                result_q       <= fp_pack(~sb, eb, fb, is_long, a[31:0]);
                cc_q           <= (fb == 56'd0) ? 2'd0 : ((~sb) ? 2'd1 : 2'd2);
                exc_valid_q    <= 1'b0;
                exc_code_q     <= 16'd0;
                exc_suppress_q <= 1'b0;
              end
              FPU_HLV: begin
                // A22-6821-7 p. 48: shift right 1 bit into P+1 digits (guard
                // digit), normalize with guard digit participating, true zero
                // on zero fraction, underflow via common path, CC unchanged.
                if (hlv_mag == 60'd0) begin
                  done_q         <= 1'b1;
                  wr_fpr_q       <= 1'b1;
                  set_cc_q       <= 1'b0;
                  result_q       <= fp_pack(1'b0, 7'd0, 56'd0, is_long, a[31:0]);
                  cc_q           <= 2'd0;
                  exc_valid_q    <= 1'b0;
                  exc_code_q     <= 16'd0;
                  exc_suppress_q <= 1'b0;
                end else begin
                  finish_result(sb, hlv_norm_e, hlv_final_f,
                                is_long, a[31:0], 1'b0, unf_mask);
                end
              end
              FPU_CMP: begin
                done_q         <= 1'b1;
                wr_fpr_q       <= 1'b0;
                set_cc_q       <= 1'b1;
                result_q       <= a;
                cc_q           <= cmp_cc;
                exc_valid_q    <= 1'b0;
                exc_code_q     <= 16'd0;
                exc_suppress_q <= 1'b0;
              end
              FPU_ADDN, FPU_SUBN, FPU_ADDU, FPU_SUBU: begin
                if (add_zero_inter || add_final_zero) begin
                  done_q         <= 1'b1;
                  wr_fpr_q       <= 1'b1;
                  set_cc_q       <= 1'b1;
                  cc_q           <= 2'd0;
                  exc_suppress_q <= 1'b0;
                  if (sig_mask) begin
                    // Unmasked significance (p. 45): characteristic kept,
                    // sign plus, fraction zero, code 14.
                    result_q    <= fp_pack(1'b0, add_res_e[6:0], 56'd0, is_long, a[31:0]);
                    exc_valid_q <= 1'b1;
                    exc_code_q  <= CODE_FP_SIG;
                  end else begin
                    // Masked significance: true zero, no interruption.
                    result_q    <= fp_pack(1'b0, 7'd0, 56'd0, is_long, a[31:0]);
                    exc_valid_q <= 1'b0;
                    exc_code_q  <= 16'd0;
                  end
                end else begin
                  finish_result(add_res_s, add_norm_e, add_final_f,
                                is_long, a[31:0], 1'b1, unf_mask);
                end
              end
              FPU_MUL: begin
                // MER/ME and MDR/MD always write a 64-bit long product (p. 48)
                // and leave the condition code unchanged.
                if ((fa == 56'd0) || (fb == 56'd0)) begin
                  done_q         <= 1'b1;
                  wr_fpr_q       <= 1'b1;
                  set_cc_q       <= 1'b0;
                  result_q       <= 64'd0;
                  cc_q           <= 2'd0;
                  exc_valid_q    <= 1'b0;
                  exc_code_q     <= 16'd0;
                  exc_suppress_q <= 1'b0;
                end else begin
                  res_s_q   <= sa ^ sb;
                  res_e_q   <= ea_norm + eb_norm - 9'sd64;
                  mul_a_q   <= fa_norm;
                  mul_b_q   <= is_long ? fb_norm : {32'd0, fb_norm[55:32]};
                  mul_acc_q <= 112'd0;
                  step_q    <= is_long ? 6'd13 : 6'd5;
                  fstate    <= F_MUL;
                end
              end
              FPU_DIV: begin
                if (fb == 56'd0) begin
                  // Floating-point divide exception (code 15), suppressed.
                  done_q         <= 1'b1;
                  wr_fpr_q       <= 1'b0;
                  set_cc_q       <= 1'b0;
                  result_q       <= a;
                  cc_q           <= 2'd0;
                  exc_valid_q    <= 1'b1;
                  exc_code_q     <= CODE_FP_DIV;
                  exc_suppress_q <= 1'b1;
                end else if (fa == 56'd0) begin
                  done_q         <= 1'b1;
                  wr_fpr_q       <= 1'b1;
                  set_cc_q       <= 1'b0;
                  result_q       <= fp_pack(1'b0, 7'd0, 56'd0, is_long, a[31:0]);
                  cc_q           <= 2'd0;
                  exc_valid_q    <= 1'b0;
                  exc_code_q     <= 16'd0;
                  exc_suppress_q <= 1'b0;
                end else begin
                  res_s_q   <= sa ^ sb;
                  div_quo_q <= 56'd0;
                  step_q    <= is_long ? 6'd55 : 6'd23;
                  if (fa_norm >= fb_norm) begin
                    res_e_q   <= ea_norm - eb_norm + 9'sd65;
                    div_rem_q <= {5'd0, fa_norm};
                    div_div_q <= {1'b0, fb_norm, 4'd0};
                  end else begin
                    res_e_q   <= ea_norm - eb_norm + 9'sd64;
                    div_rem_q <= {5'd0, fa_norm};
                    div_div_q <= {5'd0, fb_norm};
                  end
                  fstate <= F_DIV;
                end
              end
              default: begin
                done_q         <= 1'b1;
                wr_fpr_q       <= 1'b0;
                set_cc_q       <= 1'b0;
                exc_valid_q    <= 1'b0;
                exc_suppress_q <= 1'b0;
              end
            endcase
          end
        end

        F_MUL: begin
          mul_acc_q <= mul_acc_next;
          mul_b_q   <= {4'd0, mul_b_q[55:4]};
          if (step_q == 6'd0) begin
            fstate <= F_IDLE;
            finish_result(res_s_q, mul_e_fin, mul_f56_fin,
                          1'b1, low_keep_q, 1'b0, unf_mask_q);
          end else begin
            step_q <= step_q - 6'd1;
          end
        end

        F_DIV: begin
          div_rem_q <= div_rem_next;
          div_quo_q <= div_quo_next;
          if (step_q == 6'd0) begin
            fstate <= F_IDLE;
            finish_result(res_s_q, res_e_q,
                          op_long_q ? div_quo_next : {div_quo_next[23:0], 32'd0},
                          op_long_q, low_keep_q, 1'b0, unf_mask_q);
          end else begin
            step_q <= step_q - 6'd1;
          end
        end

        default: fstate <= F_IDLE;
      endcase
    end
  end

  assign done         = done_q;
  assign result       = result_q;
  assign wr_fpr       = wr_fpr_q;
  assign set_cc       = set_cc_q;
  assign cc           = cc_q;
  assign exc_valid    = exc_valid_q;
  assign exc_code     = exc_code_q;
  assign exc_suppress = exc_suppress_q;

endmodule

`endif
