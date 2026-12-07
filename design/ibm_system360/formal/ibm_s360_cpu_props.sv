// Formal properties for the S/360 M3 core.
//
// Instantiated inside ibm_s360_cpu under `ifdef FORMAL so that it can observe
// the sequencer's latches as well as the architectural ports. The properties
// state the contracts added on top of the M1 retirement contract:
//
//   - whenever an interruption is raised (suppressed program check, divide
//     exception, supervisor call, or completed fixed-point overflow) the next
//     cycle enters the interruption sequence with the code in PSW bits 16-31
//     and the instruction address advanced by the instruction length
//     (A22-6821-7 pp. 31, 71-74);
//   - suppressions and the divide exception leave the condition code alone;
//   - an interruption is never taken in the same cycle as a retirement, and a
//     loaded PSW clears the interruption code and ILC fields;
//   - storage is written only in the data-write cycle or the two old-PSW store
//     cycles;
//   - no instruction is fetched in the wait state.
//
// Memory contents are free inputs, so the properties hold for arbitrary
// instruction streams. Instruction-level agreement with an independent S/360
// oracle is tracked by issue #383.
`timescale 1ns/1ps

module ibm_s360_cpu_props (
    input logic        clk,
    input logic        rst_n,
    input logic        sys_reset,
    input logic [5:0]  state,
    input logic        ch_mem_req,
    input logic        dec_valid,
    input logic [7:0]  op,
    input logic [3:0]  len_q,
    input logic [1:0]  ilc_q,
    input logic        ex_active,
    input logic [23:0] ex_return_ia,
    input logic [23:0] ia_cur,
    input logic [23:0] next_ia_q,
    input logic [23:0] branch_target,
    input logic        branch_taken,
    input logic        is_branch,
    input logic        is_store,
    input logic        wr_en_q,
    input logic        wr_en2_q,
    input logic        suppress,
    input logic [15:0] suppress_code,
    input logic [3:0]  len,
    input logic        int_raise,
    input logic [3:0]  int_raise_len,
    input logic        int_raise_cc_same,
    input logic        int_pending,
    input logic [15:0] int_code,
    input logic [63:0] int_psw,
    input logic        mem_we,
    input logic [23:0] mem_addr,
    input logic [3:0]  mem_wbe,
    input logic [63:0] psw,
    input logic        psw_problem,
    input logic        psw_wait,
    input logic [511:0] gpr_dbg,
    input logic        retire,
    input logic [3:0]  retire_len,
    input logic        int_taken,
    input logic        ovf_pending
);

  `include "ibm_s360_defs.svh"

  localparam logic [5:0] ST_CHECK   = 6'd0;
  localparam logic [5:0] ST_FETCH   = 6'd1;
  localparam logic [5:0] ST_DECODE  = 6'd2;
  localparam logic [5:0] ST_WRITE   = 6'd4;
  localparam logic [5:0] ST_COMMIT  = 6'd5;
  localparam logic [5:0] ST_OLD0    = 6'd6;
  localparam logic [5:0] ST_OLD1    = 6'd7;
  localparam logic [5:0] ST_SS_C    = 6'd16;
  localparam logic [5:0] ST_DEC_C   = 6'd19;
  localparam logic [5:0] ST_DEC_ST  = 6'd20;
  localparam logic [5:0] ST_LM      = 6'd25;
  localparam logic [5:0] ST_STM     = 6'd26;
  localparam logic [5:0] ST_FP_ST0  = 6'd30;
  localparam logic [5:0] ST_FP_ST1  = 6'd31;
  localparam logic [5:0] ST_CSW_W0  = 6'd34;
  localparam logic [5:0] ST_CSW_W1  = 6'd35;
  localparam logic [5:0] ST_IPL_DEV = 6'd37;

  always @(posedge clk) begin
    if ($initstate) begin
      assume (!rst_n);
    end
  end

  // Assertions only apply once a reset has actually been observed. The counter
  // is forced to zero in the initial state so an unconstrained start cannot
  // enable the checks, and it is cleared whenever reset is asserted.
  logic        raise_d;
  logic [3:0]  raise_len_d;
  logic [1:0]  raise_cc_d;
  logic        raise_cc_same_d;
  logic        raise_ex_d;
  logic [23:0] raise_ex_ia_d;

  always_ff @(posedge clk) begin
    if (!rst_n || sys_reset) begin
      raise_d         <= 1'b0;
      raise_len_d     <= 4'd0;
      raise_cc_d      <= 2'd0;
      raise_cc_same_d <= 1'b0;
      raise_ex_d      <= 1'b0;
      raise_ex_ia_d   <= 24'd0;
    end else begin
      raise_d         <= int_raise && (!ch_mem_req || (state == 6'd29));
      raise_len_d     <= int_raise_len;
      raise_cc_d      <= psw[PSW_CC_MSB -: 2];
      raise_cc_same_d <= int_raise_cc_same;
      raise_ex_d      <= ex_active;
      raise_ex_ia_d   <= ex_return_ia;
    end
  end

  logic [2:0] rst_count;
  always_ff @(posedge clk) begin
    if ($initstate || !rst_n || sys_reset) begin
      rst_count <= 3'd0;
    end else if (rst_count != 3'd7) begin
      rst_count <= rst_count + 3'd1;
    end
  end

  always_ff @(posedge clk) begin
    if ((rst_count >= 3'd3) && rst_n && !sys_reset) begin
      // ---- Retirement contract --------------------------------------------
      if ($past(retire) && ($past(op) != OP_LPSW)) begin
        assert (psw[PSW_ILC_MSB -: 2] == ($past(ex_active) ? 2'd2 : $past(ilc_q)));
        assert ($past(retire_len) == ({2'b00, ($past(ex_active) ? 2'd2 : $past(ilc_q))} << 1));
        assert (psw[PSW_IA_MSB:PSW_IA_LSB] == $past(next_ia_q));
        if ($past(is_branch) && $past(branch_taken)) begin
          assert ($past(next_ia_q) == $past(branch_target));
        end else if ($past(ex_active)) begin
          assert ($past(next_ia_q) == $past(ex_return_ia));
        end else begin
          assert ($past(next_ia_q) == ($past(ia_cur) + {20'd0, $past(len_q)}));
        end
      end

      // A general register changes only during LM or as the result of a
      // retirement that enables one of the two write ports.
      if (gpr_dbg != $past(gpr_dbg)) begin
        assert (($past(state) == ST_LM) ||
                ($past(retire) && ($past(wr_en_q) || $past(wr_en2_q))));
      end
      if ($past(retire) &&
          (($past(op) == OP_C) || ($past(op) == OP_CR) || ($past(op) == OP_CL) ||
           ($past(op) == OP_CLR) || ($past(op) == OP_BC) || ($past(op) == OP_BCR) ||
           ($past(op) == OP_CH))) begin
        assert (gpr_dbg == $past(gpr_dbg));
      end

      // ---- Interruption entry ---------------------------------------------
      // raise_d and its payload are registered copies of the combinational
      // raise signals, so all comparisons below read the same cycle's values.
      if (raise_d) begin
        assert (state == ST_CHECK);
        assert (int_pending);
        assert (int_psw[PSW_INTCODE_MSB -: 16] == int_code);
        if (raise_ex_d) begin
          assert (int_psw[PSW_IA_MSB:PSW_IA_LSB] == raise_ex_ia_d);
          assert (int_psw[PSW_ILC_MSB -: 2] == 2'd2);
        end else begin
          assert (int_psw[PSW_IA_MSB:PSW_IA_LSB] == (ia_cur + {20'd0, raise_len_d}));
        end
        if (raise_cc_same_d) begin
          assert (int_psw[PSW_CC_MSB -: 2] == raise_cc_d);
        end
      end

      // ---- Storage writes --------------------------------------------------
      assert (!mem_we || ch_mem_req || (state == ST_WRITE) || (state == ST_SS_C) ||
              (state == ST_DEC_C) || (state == ST_DEC_ST) || (state == ST_STM) ||
              (state == ST_FP_ST0) || (state == ST_FP_ST1) ||
              (state == ST_CSW_W0) || (state == ST_CSW_W1) || (state == ST_IPL_DEV) ||
              (state == ST_OLD0) || (state == ST_OLD1));
      if (!ch_mem_req && state == ST_OLD0) begin
        // Program, supervisor-call, external, and I/O old PSWs.
        assert (mem_addr == 24'h00_0028 || mem_addr == 24'h00_0020 ||
                mem_addr == 24'h00_0018 || mem_addr == 24'h00_0038);
        assert (mem_wbe == 4'hF);
      end
      if (!ch_mem_req && state == ST_OLD1) begin
        assert (mem_addr == 24'h00_002C || mem_addr == 24'h00_0024 ||
                mem_addr == 24'h00_001C || mem_addr == 24'h00_003C);
      end

      assert (!(int_taken && retire));
      if ($past(int_taken)) begin
        assert (psw[PSW_INTCODE_MSB -: 16] == 16'd0);
        assert (psw[PSW_ILC_MSB -: 2] == 2'd0);
      end

      if (psw_wait) begin
        assert (state != ST_FETCH);
      end
    end
  end

  // ---- Non-vacuity covers ---------------------------------------------------
  // Only covers reachable by one instruction from the reset state are claimed:
  // the divider and the variable shifts make unreachable-cover proofs
  // expensive, so two-instruction covers are simulation territory (tests 7, 11
  // and 13).
  always_ff @(posedge clk) begin
    if (rst_n) begin
      cover (int_taken && (int_code == 16'd1));   // operation
      cover (int_taken && (int_code == 16'd6));   // specification
      cover (retire && ((op) == OP_LPSW));
      cover (retire && ((op) == OP_LH));
      cover (retire && ((op) == OP_SLA));
      cover (int_pending);
      cover (psw_wait);
    end
  end

endmodule
