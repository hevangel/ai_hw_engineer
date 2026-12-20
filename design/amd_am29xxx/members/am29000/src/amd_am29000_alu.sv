// AMD Am29000 combinational Execution Unit datapath:
// Integer ALU, relational/assert comparators, multiply/divide step primitives,
// funnel/barrel shifter, CLZ prioritizer, byte/half-word insert/extract, constants.

/* verilator lint_off IMPORTSTAR */
import amd_am29000_pkg::*;
/* verilator lint_on IMPORTSTAR */

module amd_am29000_alu (
  input  logic [7:0]  op_i,
  input  logic [7:0]  rc_f_i,
  input  logic [7:0]  rb_f_i,
  input  logic [31:0] srca_i,
  input  logic [31:0] srcb_i,
  input  logic [31:0] q_i,
  input  logic [11:0] sr_i,
  input  logic        bo_i,
  input  logic        sm_i,
  output logic [31:0] result_o,
  output logic        we_rc_o,
  output logic        we_ra_o,
  output logic [31:0] q_next_o,
  output logic        we_q_o,
  output logic [11:0] sr_next_o,
  output logic        sr_update_vncz_o,
  output logic        sr_update_nz_o,
  output logic        sr_update_div0_o,
  output logic        sr_update_div_o,
  output logic        trap_oor_o,
  output logic        trap_assert_o,
  output logic        trap_assert_prot_o,
  output logic [7:0]  assert_vec_o
);

  logic [4:0]  fc;
  logic [1:0]  bp;
  logic        c_in;
  logic        df_in;
  logic        n_in;

  assign fc    = sr_i[4:0];
  assign bp    = sr_i[6:5];
  assign c_in  = sr_i[7];
  assign n_in  = sr_i[9];
  assign df_in = sr_i[11];

  // Unified 32-bit binary adder
  logic [31:0] add_a, add_b;
  logic        add_cin;
  logic [32:0] add_full;
  logic [31:0] add_res;
  logic        add_c, add_v, add_n, add_z;

  assign add_full = {1'b0, add_a} + {1'b0, add_b} + {32'b0, add_cin};
  assign add_res  = add_full[31:0];
  assign add_c    = add_full[32];
  assign add_v    = (add_a[31] == add_b[31]) && (add_res[31] != add_a[31]);
  assign add_n    = add_res[31];
  assign add_z    = (add_res == 32'd0);

  // CLZ count
  logic [5:0] clz_cnt;
  always_comb begin
    clz_cnt = 6'd32;
    for (int i = 0; i < 32; i++) begin
      if (srcb_i[i]) begin
        clz_cnt = 6'd31 - i[5:0];
      end
    end
  end

  // Funnel shifter (high 32 bits of {srca, srcb} << fc)
  logic [31:0] funnel_hi;
  assign funnel_hi = 32'(({srca_i, srcb_i} << fc) >> 32);

  // Byte/Half-word bit shifts under BO (BO=0 big-endian, BO=1 little-endian)
  logic [4:0]  byte_sh;
  logic [4:0]  hw_sh;
  logic [7:0]  shifted_a_byte;
  logic [15:0] shifted_a_hw;
  assign byte_sh        = bo_i ? {bp, 3'b000} : {~bp, 3'b000};
  assign hw_sh          = bo_i ? (bp[1] ? 5'd16 : 5'd0) : (bp[1] ? 5'd0 : 5'd16);
  assign shifted_a_byte = 8'(srca_i >> byte_sh);
  assign shifted_a_hw   = 16'(srca_i >> hw_sh);

  // Relational comparisons
  logic cmp_lt_s, cmp_lt_u, cmp_le_s, cmp_le_u;
  logic cmp_gt_s, cmp_gt_u, cmp_ge_s, cmp_ge_u;
  logic cmp_eq, cmp_neq, cmp_byte;
  assign cmp_lt_s = ($signed(srca_i) <  $signed(srcb_i));
  assign cmp_lt_u = (srca_i <  srcb_i);
  assign cmp_le_s = ($signed(srca_i) <= $signed(srcb_i));
  assign cmp_le_u = (srca_i <= srcb_i);
  assign cmp_gt_s = ($signed(srca_i) >  $signed(srcb_i));
  assign cmp_gt_u = (srca_i >  srcb_i);
  assign cmp_ge_s = ($signed(srca_i) >= $signed(srcb_i));
  assign cmp_ge_u = (srca_i >= srcb_i);
  assign cmp_eq   = (srca_i == srcb_i);
  assign cmp_neq  = (srca_i != srcb_i);
  assign cmp_byte = (srca_i[7:0]   == srcb_i[7:0])   ||
                    (srca_i[15:8]  == srcb_i[15:8])  ||
                    (srca_i[23:16] == srcb_i[23:16]) ||
                    (srca_i[31:24] == srcb_i[31:24]);

  // Helper signals for MUL/DIV
  logic [31:0] mul_opa;
  logic        mul_true_sign;
  logic        div_new_df;
  logic [15:0] imm16;
  logic [15:0] sel_hw;
  logic [31:0] byte_mask;
  logic [31:0] hw_mask;

  assign imm16     = {rc_f_i, rb_f_i};
  assign mul_opa   = q_i[0] ? srca_i : 32'd0;
  assign mul_true_sign = add_res[31] ^ add_v;
  assign div_new_df    = ~(add_c ^ df_in ^ n_in);
  assign sel_hw    = shifted_a_hw;
  assign byte_mask = ~(32'h0000_00FF << byte_sh);
  assign hw_mask   = ~(32'h0000_FFFF << hw_sh);

  always_comb begin
    add_a            = srca_i;
    add_b            = srcb_i;
    add_cin          = 1'b0;
    result_o         = 32'd0;
    we_rc_o          = 1'b0;
    we_ra_o          = 1'b0;
    q_next_o         = q_i;
    we_q_o           = 1'b0;
    sr_next_o        = sr_i;
    sr_update_vncz_o = 1'b0;
    sr_update_nz_o   = 1'b0;
    sr_update_div0_o = 1'b0;
    sr_update_div_o  = 1'b0;
    trap_oor_o       = 1'b0;
    trap_assert_o    = 1'b0;
    trap_assert_prot_o = 1'b0;
    assert_vec_o     = rc_f_i;

    case (op_i)
      // Constants
      8'h01: begin // CONSTN
        result_o = {16'hFFFF, imm16};
        we_ra_o  = 1'b1;
      end
      8'h02: begin // CONSTH
        result_o = {imm16, srca_i[15:0]};
        we_ra_o  = 1'b1;
      end
      8'h03: begin // CONST
        result_o = {16'h0000, imm16};
        we_ra_o  = 1'b1;
      end

      // CLZ / EXBYTE / INBYTE
      8'h08, 8'h09: begin
        result_o = {26'd0, clz_cnt};
        we_rc_o  = 1'b1;
      end
      8'h0A, 8'h0B: begin
        result_o = {srcb_i[31:8], shifted_a_byte};
        we_rc_o  = 1'b1;
      end
      8'h0C, 8'h0D: begin
        result_o = (srca_i & byte_mask) | ({24'd0, srcb_i[7:0]} << byte_sh);
        we_rc_o  = 1'b1;
      end

      // ADD family
      8'h10, 8'h11, 8'h12, 8'h13, 8'h14, 8'h15,
      8'h18, 8'h19, 8'h1A, 8'h1B, 8'h1C, 8'h1D: begin
        add_a   = srca_i;
        add_b   = srcb_i;
        add_cin = op_i[3] ? c_in : 1'b0;
        result_o         = add_res;
        we_rc_o          = 1'b1;
        sr_update_vncz_o = 1'b1;
        sr_next_o[10:7]  = {add_v, add_n, add_z, add_c};
        if ((op_i & 8'hF6) == 8'h10 && add_v) trap_oor_o = 1'b1;
        if ((op_i & 8'hF6) == 8'h12 && add_c) trap_oor_o = 1'b1;
      end

      // SUB family (SRCA + ~SRCB + cin)
      8'h20, 8'h21, 8'h22, 8'h23, 8'h24, 8'h25,
      8'h28, 8'h29, 8'h2A, 8'h2B, 8'h2C, 8'h2D: begin
        add_a   = srca_i;
        add_b   = ~srcb_i;
        add_cin = op_i[3] ? c_in : 1'b1;
        result_o         = add_res;
        we_rc_o          = 1'b1;
        sr_update_vncz_o = 1'b1;
        sr_next_o[10:7]  = {add_v, add_n, add_z, add_c};
        if ((op_i & 8'hF6) == 8'h20 && add_v)  trap_oor_o = 1'b1;
        if ((op_i & 8'hF6) == 8'h22 && !add_c) trap_oor_o = 1'b1;
      end

      // SUBR family (~SRCA + SRCB + cin)
      8'h30, 8'h31, 8'h32, 8'h33, 8'h34, 8'h35,
      8'h38, 8'h39, 8'h3A, 8'h3B, 8'h3C, 8'h3D: begin
        add_a   = ~srca_i;
        add_b   = srcb_i;
        add_cin = op_i[3] ? c_in : 1'b1;
        result_o         = add_res;
        we_rc_o          = 1'b1;
        sr_update_vncz_o = 1'b1;
        sr_next_o[10:7]  = {add_v, add_n, add_z, add_c};
        if ((op_i & 8'hF6) == 8'h30 && add_v)  trap_oor_o = 1'b1;
        if ((op_i & 8'hF6) == 8'h32 && !add_c) trap_oor_o = 1'b1;
      end

      // CPBYTE
      8'h2E, 8'h2F: begin
        result_o = cmp_byte ? TRUE_WORD : FALSE_WORD;
        we_rc_o  = 1'b1;
      end

      // Compares
      8'h40, 8'h41: begin result_o = cmp_lt_s ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h42, 8'h43: begin result_o = cmp_lt_u ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h44, 8'h45: begin result_o = cmp_le_s ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h46, 8'h47: begin result_o = cmp_le_u ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h48, 8'h49: begin result_o = cmp_gt_s ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h4A, 8'h4B: begin result_o = cmp_gt_u ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h4C, 8'h4D: begin result_o = cmp_ge_s ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h4E, 8'h4F: begin result_o = cmp_ge_u ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h60, 8'h61: begin result_o = cmp_eq   ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end
      8'h62, 8'h63: begin result_o = cmp_neq  ? TRUE_WORD : FALSE_WORD; we_rc_o = 1'b1; end

      // Asserts
      8'h50, 8'h51: if (!cmp_lt_s) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h52, 8'h53: if (!cmp_lt_u) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h54, 8'h55: if (!cmp_le_s) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h56, 8'h57: if (!cmp_le_u) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h58, 8'h59: if (!cmp_gt_s) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h5A, 8'h5B: if (!cmp_gt_u) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h5C, 8'h5D: if (!cmp_ge_s) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h5E, 8'h5F: if (!cmp_ge_u) begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h70, 8'h71: if (!cmp_eq)   begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end
      8'h72, 8'h73: if (!cmp_neq)  begin trap_assert_o = 1'b1; trap_assert_prot_o = !sm_i && (rc_f_i < 8'd64); end

      // MUL / MULL / MULU
      8'h64, 8'h65: begin
        add_a   = srcb_i;
        add_b   = mul_opa;
        add_cin = 1'b0;
        result_o         = {mul_true_sign, add_res[31:1]};
        we_rc_o          = 1'b1;
        q_next_o         = {add_res[0], q_i[31:1]};
        we_q_o           = 1'b1;
        sr_update_vncz_o = 1'b1;
        sr_next_o[10:7]  = {add_v, add_n, add_z, add_c};
      end
      8'h66, 8'h67: begin
        add_a   = srcb_i;
        add_b   = ~mul_opa;
        add_cin = 1'b1;
        result_o         = {mul_true_sign, add_res[31:1]};
        we_rc_o          = 1'b1;
        q_next_o         = {add_res[0], q_i[31:1]};
        we_q_o           = 1'b1;
        sr_update_vncz_o = 1'b1;
        sr_next_o[10:7]  = {add_v, add_n, add_z, add_c};
      end
      8'h74, 8'h75: begin
        add_a   = srcb_i;
        add_b   = mul_opa;
        add_cin = 1'b0;
        result_o         = {add_c, add_res[31:1]};
        we_rc_o          = 1'b1;
        q_next_o         = {add_res[0], q_i[31:1]};
        we_q_o           = 1'b1;
        sr_update_vncz_o = 1'b1;
        sr_next_o[10:7]  = {add_v, add_n, add_z, add_c};
      end

      // DIV0 / DIV / DIVL / DIVREM
      8'h68, 8'h69: begin
        result_o         = {srcb_i[30:0], q_i[31]};
        we_rc_o          = 1'b1;
        q_next_o         = {q_i[30:0], 1'b0};
        we_q_o           = 1'b1;
        sr_update_div0_o = 1'b1;
        sr_next_o[11]    = 1'b1;
        sr_next_o[9]     = srcb_i[31];
      end
      8'h6A, 8'h6B: begin
        add_a   = srca_i;
        add_b   = df_in ? ~srcb_i : srcb_i;
        add_cin = df_in ? 1'b1 : 1'b0;
        result_o        = {add_res[30:0], q_i[31]};
        we_rc_o         = 1'b1;
        q_next_o        = {q_i[30:0], div_new_df};
        we_q_o          = 1'b1;
        sr_update_div_o = 1'b1;
        sr_next_o[11]   = div_new_df;
        sr_next_o[10:7] = {add_v, add_n, add_z, add_c};
      end
      8'h6C, 8'h6D: begin
        add_a   = srca_i;
        add_b   = df_in ? ~srcb_i : srcb_i;
        add_cin = df_in ? 1'b1 : 1'b0;
        result_o        = add_res;
        we_rc_o         = 1'b1;
        q_next_o        = {q_i[30:0], div_new_df};
        we_q_o          = 1'b1;
        sr_update_div_o = 1'b1;
        sr_next_o[11]   = div_new_df;
        sr_next_o[10:7] = {add_v, add_n, add_z, add_c};
      end
      8'h6E, 8'h6F: begin
        add_a   = srca_i;
        add_b   = srcb_i;
        add_cin = 1'b0;
        we_rc_o = 1'b1;
        if (df_in) begin
          result_o = srca_i;
        end else begin
          result_o         = add_res;
          sr_update_vncz_o = 1'b1;
          sr_next_o[10:7]  = {add_v, add_n, add_z, add_c};
        end
      end

      // Half-word / Funnel shift / Shifts
      8'h78, 8'h79: begin // INHW
        result_o = (srca_i & hw_mask) | ({16'd0, srcb_i[15:0]} << hw_sh);
        we_rc_o  = 1'b1;
      end
      8'h7A, 8'h7B: begin // EXTRACT
        result_o = funnel_hi;
        we_rc_o  = 1'b1;
      end
      8'h7C, 8'h7D: begin // EXHW
        result_o = {srcb_i[31:16], sel_hw};
        we_rc_o  = 1'b1;
      end
      8'h7E: begin // EXHWS
        result_o = {{16{sel_hw[15]}}, sel_hw};
        we_rc_o  = 1'b1;
      end
      8'h80, 8'h81: begin // SLL
        result_o = srca_i << srcb_i[4:0];
        we_rc_o  = 1'b1;
      end
      8'h82, 8'h83: begin // SRL
        result_o = srca_i >> srcb_i[4:0];
        we_rc_o  = 1'b1;
      end
      8'h86, 8'h87: begin // SRA
        result_o = $unsigned($signed(srca_i) >>> srcb_i[4:0]);
        we_rc_o  = 1'b1;
      end

      // Logical
      8'h90, 8'h91: begin result_o =  (srca_i &  srcb_i); we_rc_o = 1'b1; sr_update_nz_o = 1'b1; sr_next_o[9:8] = {result_o[31], result_o == 32'd0}; end
      8'h92, 8'h93: begin result_o =  (srca_i |  srcb_i); we_rc_o = 1'b1; sr_update_nz_o = 1'b1; sr_next_o[9:8] = {result_o[31], result_o == 32'd0}; end
      8'h94, 8'h95: begin result_o =  (srca_i ^  srcb_i); we_rc_o = 1'b1; sr_update_nz_o = 1'b1; sr_next_o[9:8] = {result_o[31], result_o == 32'd0}; end
      8'h96, 8'h97: begin result_o = ~(srca_i ^  srcb_i); we_rc_o = 1'b1; sr_update_nz_o = 1'b1; sr_next_o[9:8] = {result_o[31], result_o == 32'd0}; end
      8'h98, 8'h99: begin result_o = ~(srca_i |  srcb_i); we_rc_o = 1'b1; sr_update_nz_o = 1'b1; sr_next_o[9:8] = {result_o[31], result_o == 32'd0}; end
      8'h9A, 8'h9B: begin result_o = ~(srca_i &  srcb_i); we_rc_o = 1'b1; sr_update_nz_o = 1'b1; sr_next_o[9:8] = {result_o[31], result_o == 32'd0}; end
      8'h9C, 8'h9D: begin result_o =  (srca_i & ~srcb_i); we_rc_o = 1'b1; sr_update_nz_o = 1'b1; sr_next_o[9:8] = {result_o[31], result_o == 32'd0}; end

      default: ;
    endcase
  end

endmodule
