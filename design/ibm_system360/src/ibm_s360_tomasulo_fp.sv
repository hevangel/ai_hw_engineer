// IBM System/360 Model 91 / 95 / 195 — Tomasulo Out-of-Order Floating-Point
// Execution Engine with Reservation Stations and Common Data Bus (CDB).
//
// Reference:
//   - R. M. Tomasulo, "An Efficient Algorithm for Exploiting Multiple
//     Arithmetic Units", IBM J. Res. Dev., Vol. 11, No. 1, Jan. 1967, pp. 25-33.
//   - IBM System/360 Model 91 Functional Characteristics (A22-6907).
//
// Architecture:
//   - 4 x 64-bit Architectural Floating-Point Registers (FPR 0, 2, 4, 6 -> idx 0..3)
//     with per-register rename tag (reg_tag_q) for WAW/WAR elimination.
//   - 3 Add/Subtract Reservation Stations (tags 1..3) -> u_add_fpu (ibm_s360_fpu)
//   - 2 Multiply/Divide Reservation Stations (tags 4..5) -> u_mul_fpu (ibm_s360_fpu)
//   - Common Data Bus (CDB) broadcasting {cdb_valid, cdb_tag, cdb_data} to all
//     waiting reservation stations and FLRs simultaneously.

`ifndef IBM_S360_TOMASULO_FP_SV
`define IBM_S360_TOMASULO_FP_SV

`timescale 1ns/1ps

module ibm_s360_tomasulo_fp (
    input  logic         clk,
    input  logic         rst_n,

    // Instruction issue interface
    input  logic         issue_valid,
    output logic         issue_ready,
    input  logic [3:0]   issue_op,      // s360_fpu_op_e
    input  logic         issue_is_long,
    input  logic [1:0]   issue_dst,     // FPR index 0..3 (0,2,4,6)
    input  logic [1:0]   issue_src1,    // FPR index 0..3
    input  logic [1:0]   issue_src2,    // FPR index 0..3
    input  logic         issue_use_imm, // 1 = RX operand in issue_imm_b, 0 = RR src2
    input  logic [63:0]  issue_imm_b,

    // Direct register preload (e.g., LD/LE) when idle
    input  logic         load_we,
    input  logic [1:0]   load_idx,
    input  logic [63:0]  load_data,

    // CDB & architectural observability
    output logic         cdb_valid,
    output logic [2:0]   cdb_tag,
    output logic [63:0]  cdb_data,
    output logic         all_idle,
    output logic [255:0] flr_dbg
);

  `include "ibm_s360_defs.svh"

  localparam int N_RS = 5; // 0..2 = Add/Sub (tags 1..3), 3..4 = Mul/Div (tags 4..5)

  // Architectural FLRs + rename tags (tag 0 = value ready in FLR)
  logic [63:0] flr_q     [0:3];
  logic [2:0]  reg_tag_q [0:3];

  // Reservation stations
  logic [N_RS-1:0] rs_busy_q;
  logic [N_RS-1:0] rs_dispatched_q;
  logic [3:0]      rs_op_q      [0:N_RS-1];
  logic [N_RS-1:0] rs_long_q;
  logic [63:0]     rs_vj_q      [0:N_RS-1];
  logic [63:0]     rs_vk_q      [0:N_RS-1];
  logic [2:0]      rs_qj_q      [0:N_RS-1];
  logic [2:0]      rs_qk_q      [0:N_RS-1];

  // Two independent IBM S/360 FPU execution pipelines
  logic        add_start, add_done, add_busy_q;
  logic [2:0]  add_tag_q;
  logic [3:0]  add_op_q;
  logic        add_long_q;
  logic [63:0] add_a_q, add_b_q, add_res;
  /* verilator lint_off UNUSEDSIGNAL */
  logic        add_wr_u, add_setcc_u, add_exc_u, add_sup_u;
  logic [1:0]  add_cc_u;
  logic [15:0] add_ecode_u;
  /* verilator lint_on UNUSEDSIGNAL */

  ibm_s360_fpu u_add_fpu (
      .clk          (clk),
      .rst_n        (rst_n),
      .start        (add_start),
      .op           (add_op_q),
      .is_long      (add_long_q),
      .a            (add_a_q),
      .b            (add_b_q),
      .unf_mask     (1'b0),
      .sig_mask     (1'b0),
      .done         (add_done),
      .result       (add_res),
      .wr_fpr       (add_wr_u),
      .set_cc       (add_setcc_u),
      .cc           (add_cc_u),
      .exc_valid    (add_exc_u),
      .exc_code     (add_ecode_u),
      .exc_suppress (add_sup_u)
  );

  logic        mul_start, mul_done, mul_busy_q;
  logic [2:0]  mul_tag_q;
  logic [3:0]  mul_op_q;
  logic        mul_long_q;
  logic [63:0] mul_a_q, mul_b_q, mul_res;
  /* verilator lint_off UNUSEDSIGNAL */
  logic        mul_wr_u, mul_setcc_u, mul_exc_u, mul_sup_u;
  logic [1:0]  mul_cc_u;
  logic [15:0] mul_ecode_u;
  /* verilator lint_on UNUSEDSIGNAL */

  ibm_s360_fpu u_mul_fpu (
      .clk          (clk),
      .rst_n        (rst_n),
      .start        (mul_start),
      .op           (mul_op_q),
      .is_long      (mul_long_q),
      .a            (mul_a_q),
      .b            (mul_b_q),
      .unf_mask     (1'b0),
      .sig_mask     (1'b0),
      .done         (mul_done),
      .result       (mul_res),
      .wr_fpr       (mul_wr_u),
      .set_cc       (mul_setcc_u),
      .cc           (mul_cc_u),
      .exc_valid    (mul_exc_u),
      .exc_code     (mul_ecode_u),
      .exc_suppress (mul_sup_u)
  );

  // CDB arbitration (buffer one completed result if both pipelines finish same cycle)
  logic        buf_valid_q;
  logic [2:0]  buf_tag_q;
  logic [63:0] buf_data_q;

  always_comb begin
    cdb_valid = 1'b0;
    cdb_tag   = 3'd0;
    cdb_data  = 64'd0;
    if (mul_done) begin
      cdb_valid = 1'b1;
      cdb_tag   = mul_tag_q;
      cdb_data  = mul_res;
    end else if (add_done) begin
      cdb_valid = 1'b1;
      cdb_tag   = add_tag_q;
      cdb_data  = add_res;
    end else if (buf_valid_q) begin
      cdb_valid = 1'b1;
      cdb_tag   = buf_tag_q;
      cdb_data  = buf_data_q;
    end
  end

  // Issue allocation
  logic        is_mul_div;
  logic        free_found;
  logic [2:0]  free_slot;
  assign is_mul_div = (issue_op == FPU_MUL) || (issue_op == FPU_DIV);

  always_comb begin
    free_found = 1'b0;
    free_slot  = 3'd0;
    if (is_mul_div) begin
      if (!rs_busy_q[3])      begin free_found = 1'b1; free_slot = 3'd3; end
      else if (!rs_busy_q[4]) begin free_found = 1'b1; free_slot = 3'd4; end
    end else begin
      if (!rs_busy_q[0])      begin free_found = 1'b1; free_slot = 3'd0; end
      else if (!rs_busy_q[1]) begin free_found = 1'b1; free_slot = 3'd1; end
      else if (!rs_busy_q[2]) begin free_found = 1'b1; free_slot = 3'd2; end
    end
  end

  assign issue_ready = free_found;
  assign all_idle    = (rs_busy_q == 5'd0) && !add_busy_q && !mul_busy_q && !buf_valid_q;

  // Dispatch selection for each execution unit
  logic       add_disp_found, mul_disp_found;
  logic [2:0] add_disp_slot, mul_disp_slot;
  always_comb begin
    add_disp_found = 1'b0;
    add_disp_slot  = 3'd0;
    if (!add_busy_q && !buf_valid_q) begin
      if (rs_busy_q[0] && !rs_dispatched_q[0] && rs_qj_q[0] == 3'd0 && rs_qk_q[0] == 3'd0) begin
        add_disp_found = 1'b1; add_disp_slot = 3'd0;
      end else if (rs_busy_q[1] && !rs_dispatched_q[1] && rs_qj_q[1] == 3'd0 && rs_qk_q[1] == 3'd0) begin
        add_disp_found = 1'b1; add_disp_slot = 3'd1;
      end else if (rs_busy_q[2] && !rs_dispatched_q[2] && rs_qj_q[2] == 3'd0 && rs_qk_q[2] == 3'd0) begin
        add_disp_found = 1'b1; add_disp_slot = 3'd2;
      end
    end

    mul_disp_found = 1'b0;
    mul_disp_slot  = 3'd3;
    if (!mul_busy_q) begin
      if (rs_busy_q[3] && !rs_dispatched_q[3] && rs_qj_q[3] == 3'd0 && rs_qk_q[3] == 3'd0) begin
        mul_disp_found = 1'b1; mul_disp_slot = 3'd3;
      end else if (rs_busy_q[4] && !rs_dispatched_q[4] && rs_qj_q[4] == 3'd0 && rs_qk_q[4] == 3'd0) begin
        mul_disp_found = 1'b1; mul_disp_slot = 3'd4;
      end
    end
  end

  logic add_start_q, mul_start_q;
  assign add_start = add_start_q;
  assign mul_start = mul_start_q;

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      rs_busy_q       <= 5'd0;
      rs_dispatched_q <= 5'd0;
      rs_long_q       <= 5'd0;
      add_busy_q      <= 1'b0;
      add_start_q     <= 1'b0;
      add_tag_q       <= 3'd0;
      add_op_q        <= 4'd0;
      add_long_q      <= 1'b0;
      add_a_q         <= 64'd0;
      add_b_q         <= 64'd0;
      mul_busy_q      <= 1'b0;
      mul_start_q     <= 1'b0;
      mul_tag_q       <= 3'd0;
      mul_op_q        <= 4'd0;
      mul_long_q      <= 1'b0;
      mul_a_q         <= 64'd0;
      mul_b_q         <= 64'd0;
      buf_valid_q     <= 1'b0;
      buf_tag_q       <= 3'd0;
      buf_data_q      <= 64'd0;
      for (int i = 0; i < 4; i++) begin
        flr_q[i]     <= 64'd0;
        reg_tag_q[i] <= 3'd0;
      end
      for (int i = 0; i < N_RS; i++) begin
        rs_op_q[i] <= 4'd0;
        rs_vj_q[i] <= 64'd0;
        rs_vk_q[i] <= 64'd0;
        rs_qj_q[i] <= 3'd0;
        rs_qk_q[i] <= 3'd0;
      end
    end else begin
      add_start_q <= 1'b0;
      mul_start_q <= 1'b0;

      // 1. Direct FLR preload (when no rename pending)
      if (load_we) begin
        flr_q[load_idx]     <= load_data;
        reg_tag_q[load_idx] <= 3'd0;
      end

      // 2. CDB broadcast & completion cleanup
      if (mul_done) mul_busy_q <= 1'b0;
      if (add_done) add_busy_q <= 1'b0;

      if (mul_done && add_done) begin
        // Mul took CDB; buffer Add result for next cycle
        buf_valid_q <= 1'b1;
        buf_tag_q   <= add_tag_q;
        buf_data_q  <= add_res;
      end else if (!mul_done && !add_done && buf_valid_q) begin
        buf_valid_q <= 1'b0;
      end

      if (cdb_valid) begin
        // Free the producing RS
        if (cdb_tag >= 3'd1 && cdb_tag <= 3'd5) begin
          rs_busy_q[cdb_tag - 3'd1]       <= 1'b0;
          rs_dispatched_q[cdb_tag - 3'd1] <= 1'b0;
        end
        // Snoop CDB into waiting reservation stations (RAW resolution)
        for (int i = 0; i < N_RS; i++) begin
          if (rs_busy_q[i]) begin
            if (rs_qj_q[i] == cdb_tag) begin
              rs_vj_q[i] <= cdb_data;
              rs_qj_q[i] <= 3'd0;
            end
            if (rs_qk_q[i] == cdb_tag) begin
              rs_vk_q[i] <= cdb_data;
              rs_qk_q[i] <= 3'd0;
            end
          end
        end
        // Update matching FLRs (WAW-safe: only if reg_tag still matches cdb_tag)
        for (int i = 0; i < 4; i++) begin
          if (reg_tag_q[i] == cdb_tag) begin
            flr_q[i]     <= cdb_data;
            reg_tag_q[i] <= 3'd0;
          end
        end
      end

      // 3. Dispatch ready RS to Add/Sub and Mul/Div pipelines
      if (add_disp_found) begin
        rs_dispatched_q[add_disp_slot] <= 1'b1;
        add_busy_q  <= 1'b1;
        add_start_q <= 1'b1;
        add_tag_q   <= add_disp_slot + 3'd1;
        add_op_q    <= rs_op_q[add_disp_slot];
        add_long_q  <= rs_long_q[add_disp_slot];
        add_a_q     <= rs_vj_q[add_disp_slot];
        add_b_q     <= rs_vk_q[add_disp_slot];
      end

      if (mul_disp_found) begin
        rs_dispatched_q[mul_disp_slot] <= 1'b1;
        mul_busy_q  <= 1'b1;
        mul_start_q <= 1'b1;
        mul_tag_q   <= mul_disp_slot + 3'd1;
        mul_op_q    <= rs_op_q[mul_disp_slot];
        mul_long_q  <= rs_long_q[mul_disp_slot];
        mul_a_q     <= rs_vj_q[mul_disp_slot];
        mul_b_q     <= rs_vk_q[mul_disp_slot];
      end

      // 4. Issue new instruction into free RS (with same-cycle CDB bypass)
      if (issue_valid && free_found) begin
        rs_busy_q[free_slot]       <= 1'b1;
        rs_dispatched_q[free_slot] <= 1'b0;
        rs_op_q[free_slot]         <= issue_op;
        rs_long_q[free_slot]       <= issue_is_long;

        // Source 1
        if (reg_tag_q[issue_src1] == 3'd0) begin
          rs_vj_q[free_slot] <= flr_q[issue_src1];
          rs_qj_q[free_slot] <= 3'd0;
        end else if (cdb_valid && (reg_tag_q[issue_src1] == cdb_tag)) begin
          rs_vj_q[free_slot] <= cdb_data;
          rs_qj_q[free_slot] <= 3'd0;
        end else begin
          rs_qj_q[free_slot] <= reg_tag_q[issue_src1];
        end

        // Source 2 (or RX immediate)
        if (issue_use_imm) begin
          rs_vk_q[free_slot] <= issue_imm_b;
          rs_qk_q[free_slot] <= 3'd0;
        end else if (reg_tag_q[issue_src2] == 3'd0) begin
          rs_vk_q[free_slot] <= flr_q[issue_src2];
          rs_qk_q[free_slot] <= 3'd0;
        end else if (cdb_valid && (reg_tag_q[issue_src2] == cdb_tag)) begin
          rs_vk_q[free_slot] <= cdb_data;
          rs_qk_q[free_slot] <= 3'd0;
        end else begin
          rs_qk_q[free_slot] <= reg_tag_q[issue_src2];
        end

        // Rename destination FLR to this RS tag
        reg_tag_q[issue_dst] <= free_slot + 3'd1;
      end
    end
  end

  always_comb begin
    for (int i = 0; i < 4; i++) begin
      flr_dbg[64*i +: 64] = flr_q[i];
    end
  end

endmodule

`endif
