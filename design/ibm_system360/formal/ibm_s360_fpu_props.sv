// Formal verification harness for ibm_s360_fpu (A22-6821-7 pp. 41-52).
//
// Proves architectural contracts for LP/LN/LT/LC/HLV/CMP/ADD/SUB and
// divide-by-zero, short-operand right-half preservation, exception-mask
// gating (codes 12/13/14/15), and non-vacuity covers including iterative
// short multiply completion.
module ibm_s360_fpu_props (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        start,
    input  logic [3:0]  op_in,
    input  logic        is_long,
    input  logic [63:0] op_a,
    input  logic [63:0] op_b,
    input  logic        unf_mask,
    input  logic        sig_mask
);

  `include "ibm_s360_defs.svh"

  logic        done;
  logic [63:0] result;
  logic        wr_fpr;
  logic        set_cc;
  logic [1:0]  cc;
  logic        exc_valid;
  logic [15:0] exc_code;
  logic        exc_suppress;

  ibm_s360_fpu dut (
      .clk         (clk),
      .rst_n       (rst_n),
      .start       (start),
      .op          (op_in),
      .is_long     (is_long),
      .a           (op_a),
      .b           (op_b),
      .unf_mask    (unf_mask),
      .sig_mask    (sig_mask),
      .done        (done),
      .result      (result),
      .wr_fpr      (wr_fpr),
      .set_cc      (set_cc),
      .cc          (cc),
      .exc_valid   (exc_valid),
      .exc_code    (exc_code),
      .exc_suppress(exc_suppress)
  );

  // Track the active request issued to the FPU.
  logic        f_past_valid;
  logic        inflight_q;
  logic [3:0]  req_op_q;
  logic        req_long_q;
  logic [63:0] req_a_q;
  logic [63:0] req_b_q;
  logic        req_unf_q;
  logic        req_sig_q;

  initial f_past_valid = 1'b0;
  always_ff @(posedge clk) begin
    f_past_valid <= 1'b1;
  end

  always_comb begin
    if (!f_past_valid) begin
      assume (!rst_n);
    end else begin
      assume (rst_n);
    end
    // Valid s360_fpu_op_e encodings (0..11) and protocol: start only when idle.
    assume (op_in <= 4'd11);
    if (inflight_q && !done) begin
      assume (!start);
    end
  end

  logic [55:0] req_frac_b;
  assign req_frac_b = req_long_q ? req_b_q[55:0] : {req_b_q[55:32], 32'd0};

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      inflight_q <= 1'b0;
      req_op_q   <= 4'd0;
      req_long_q <= 1'b0;
      req_a_q    <= 64'd0;
      req_b_q    <= 64'd0;
      req_unf_q  <= 1'b0;
      req_sig_q  <= 1'b0;
    end else begin
      if (f_past_valid && $past(!rst_n)) begin
        assert (!done);
      end
      if (start && (!inflight_q || done)) begin
        inflight_q <= 1'b1;
        req_op_q   <= op_in;
        req_long_q <= is_long;
        req_a_q    <= op_a;
        req_b_q    <= op_b;
        req_unf_q  <= unf_mask;
        req_sig_q  <= sig_mask;
      end else if (done) begin
        inflight_q <= 1'b0;
      end

      if (done) begin
        assert (inflight_q);

        // CC is never 3 for any S/360 floating-point instruction (pp. 44-49).
        if (set_cc) begin
          assert (cc != 2'd3);
        end

        // Exception codes are strictly 12..15 and respect PSW mask bits 38/39.
        if (exc_valid) begin
          assert (exc_code == 16'd12 || exc_code == 16'd13 ||
                  exc_code == 16'd14 || exc_code == 16'd15);
          if (exc_code == 16'd13) assert (req_unf_q);
          if (exc_code == 16'd14) assert (req_sig_q);
          if (exc_code == 16'd15) assert (exc_suppress && !wr_fpr && !set_cc);
          else                    assert (!exc_suppress);
        end

        case (req_op_q)
          FPU_LP: begin
            assert (wr_fpr && set_cc && !exc_valid);
            assert (result[63] == 1'b0);
            assert (result[62:32] == req_b_q[62:32]);
            assert (result[31:0] == (req_long_q ? req_b_q[31:0] : req_a_q[31:0]));
            assert (cc == ((req_frac_b == 56'd0) ? 2'd0 : 2'd2));
          end
          FPU_LN: begin
            assert (wr_fpr && set_cc && !exc_valid);
            assert (result[63] == 1'b1);
            assert (result[62:32] == req_b_q[62:32]);
            assert (result[31:0] == (req_long_q ? req_b_q[31:0] : req_a_q[31:0]));
            assert (cc == ((req_frac_b == 56'd0) ? 2'd0 : 2'd1));
          end
          FPU_LT: begin
            assert (wr_fpr && set_cc && !exc_valid);
            assert (result[63:32] == req_b_q[63:32]);
            assert (result[31:0] == (req_long_q ? req_b_q[31:0] : req_a_q[31:0]));
            assert (cc == ((req_frac_b == 56'd0) ? 2'd0 : (req_b_q[63] ? 2'd1 : 2'd2)));
          end
          FPU_LC: begin
            assert (wr_fpr && set_cc && !exc_valid);
            assert (result[63] == ~req_b_q[63]);
            assert (result[62:32] == req_b_q[62:32]);
            assert (result[31:0] == (req_long_q ? req_b_q[31:0] : req_a_q[31:0]));
            assert (cc == ((req_frac_b == 56'd0) ? 2'd0 : (~req_b_q[63] ? 2'd1 : 2'd2)));
          end
          FPU_HLV: begin
            assert (wr_fpr && !set_cc);
            assert (!exc_valid || (exc_code == 16'd13 && !exc_suppress));
            if (req_frac_b == 56'd0) begin
              assert (result[63:32] == 32'd0);
              if (req_long_q) begin
                assert (result[31:0] == 32'd0);
              end
            end
            if (!req_long_q) begin
              assert (result[31:0] == req_a_q[31:0]);
            end
          end
          FPU_CMP: begin
            assert (!wr_fpr && set_cc && !exc_valid);
            if (req_a_q == req_b_q) begin
              assert (cc == 2'd0);
            end
          end
          FPU_ADDN, FPU_SUBN, FPU_ADDU, FPU_SUBU: begin
            assert (wr_fpr && set_cc);
            if (!req_long_q) begin
              assert (result[31:0] == req_a_q[31:0]);
            end
          end
          FPU_MUL: begin
            assert (wr_fpr && !set_cc);
          end
          FPU_DIV: begin
            assert (!set_cc);
            if (req_frac_b == 56'd0) begin
              assert (!wr_fpr && exc_valid && exc_code == 16'd15 && exc_suppress);
            end
          end
          default: ;
        endcase
      end

      // Non-vacuity cover points.
      cover (done && req_op_q == FPU_LP && req_frac_b != 56'd0);
      cover (done && req_op_q == FPU_HLV && !req_long_q);
      cover (done && req_op_q == FPU_CMP && cc == 2'd1);
      cover (done && req_op_q == FPU_ADDN && exc_valid && exc_code == 16'd12);
      cover (done && req_op_q == FPU_SUBN && exc_valid && exc_code == 16'd13);
      cover (done && req_op_q == FPU_SUBN && exc_valid && exc_code == 16'd14);
      cover (done && req_op_q == FPU_DIV && exc_valid && exc_code == 16'd15);
      cover (done && req_op_q == FPU_MUL && !req_long_q && wr_fpr && !exc_valid);
    end
  end

endmodule
