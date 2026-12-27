`timescale 1ns / 1ps
// Intel 80186 / 80188 Execution Unit (EU).
// Implements the complete 8086/8088 ISA plus all 10 Intel 80186 instruction
// extensions (PUSHA, POPA, BOUND, PUSH imm, IMUL imm, INS, OUTS, C0/C1 shifts,
// ENTER, LEAVE) and 80186 exception/control deltas:
// - 5-bit shift count mask (& 1Fh) with /6 = SHL alias
// - IDIV range -128..+127 (8-bit) and -32768..+32767 (16-bit)
// - #UD (INT 6) for 0Fh, 63h-67h, F1h, FEh /2..7, FFh /7, 8Eh /1,/5, invalid mod=3
// - ESC trap (INT 7) controlled by RELREG[15] with segment-override IP preservation
// - Interrupted multi-prefix REP strings restart at the first prefix byte
// - LOCK# asserts at the first data cycle of the locked instruction
/* verilator lint_off IMPORTSTAR */
import intel_80186_pkg::*;
/* verilator lint_on IMPORTSTAR */
module intel_80186_eu (
    input  logic        clk,
    input  logic        clk_en,
    input  logic        rst_n,
    // BIU transaction interface
    input  logic        bus_ready_i,
    input  logic [15:0] bus_rdata_i,
    output logic        bus_req_o,
    output logic        bus_write_o,
    output logic        bus_fetch_o,
    output logic        bus_first_o,
    output logic        bus_io_o,
    output logic        bus_intack_o,
    output logic [19:0] bus_addr_o,
    output logic [1:0]  bus_be_o,
    output logic [15:0] bus_wdata_o,
    // External / PIC / DMA coordination
    input  logic        intr_i,
    input  logic [7:0]  intr_vec_i,
    input  logic        intr_cascade_i,
    input  logic        nmi_i,
    input  logic        hlda_i,
    input  logic        test_n_i,
    input  logic        relreg_et_i,
    output logic        intack_pulse_o,
    output logic        nmi_ack_o,
    // Status & BIU control
    output logic        halted_o,
    output logic        fault_o,
    output logic        retire_o,
    output logic        lock_o,
    output logic        redirect_o,
    output logic        prefetch_suspend_o,
    output logic        arbitration_inhibit_o,
    output logic        esc_valid_o,
    output logic [5:0]  esc_opcode_o,
    output logic [19:0] esc_address_o,
    // Verification observability
    output logic [127:0] regs_o,
    output logic [63:0]  segs_o,
    output logic [15:0]  ip_o,
    output logic [15:0]  flags_o
);

  typedef enum logic [5:0] {
    BOUNDARY, FETCH, FETCH_DONE, DECODE, BUS,
    IMM_FETCH, IMM_BYTE, MODRM_FETCH, MODRM_DONE, DISP_DONE,
    PREPARE, OPERAND_DONE, EXECUTE, WRITEBACK,
    MEM_REQUEST, MEM_FIRST_DONE, MEM_SECOND_REQUEST, MEM_SECOND_DONE,
    POP_ADVANCE, POP_DONE, MOFFS, IO_DONE,
    FAR_POINTER, FAR_POINTER_DONE, CALL_PUSH_IP, TRANSFER,
    RET_IP, RET_CS, RET_FLAGS,
    INT_START, INT_READ_IP, INT_READ_CS, INT_SAVE_FLAGS, INT_PUSH_CS, INT_PUSH_IP, INT_DONE,
    IRQ_FIRST, IRQ_SECOND, IRQ_VECTOR,
    SHIFT_STEP, DIVIDE,
    STRING_START, STRING_SOURCE, STRING_COMPARE, STRING_UPDATE,
    PUSHA_EXEC, POPA_EXEC, POPA_STORE,
    BOUND_CHECK,
    ENTER_AFTER_BP, ENTER_LOOP_RD, ENTER_LOOP_WR, ENTER_PUSH_FRAME, ENTER_FINISH,
    LEAVE_DONE,
    WAITING, HALTED, FAULT
  } state_t;

  state_t state, continuation, immediate_continuation, memory_continuation, pop_continuation;

  logic [15:0] gpr[0:7], seg[0:3];
  logic [15:0] ip, flags, instruction_ip;
  logic [15:0] esc_ret_ip, esc_seg_prefix_ip;
  logic        esc_seg_prefix_valid;
  logic [7:0]  opcode, modrm, read_byte;
  logic [15:0] read_word;
  logic        wide, override_valid;
  logic [1:0]  override_seg, ea_seg, default_seg;
  logic [15:0] ea, rm_value, reg_value, write_value, effective_base;
  logic [31:0] immediate;
  logic [2:0]  immediate_count, immediate_pos;

  logic [19:0] transfer_addr;
  logic [1:0]  transfer_be;
  logic        transfer_write, transfer_fetch, transfer_first, transfer_io, transfer_intack;
  logic [15:0] transfer_data;

  logic [19:0] memory_addr, memory_next_addr;
  logic        memory_write, memory_wide, memory_io, memory_pair_active;
  logic [15:0] memory_data, memory_result;

  logic [2:0]  alu_kind;
  logic [15:0] alu_lhs, alu_rhs, alu_value, alu_flags;
  logic        alu_wide;

  logic [15:0] shift_value, shift_flags, shifted_value, shifted_flags;
  logic [7:0]  shift_count;

  logic [15:0] mul_lhs, mul_rhs, mul_ax, mul_dx;
  logic        mul_carry, divide_error, divide_start, divide_done;
  logic [7:0]  aam_quotient, aam_remainder;

  logic [15:0] decimal_ax, decimal_flags;
  logic [7:0]  adjusted_al;
  logic        decimal_error;

  logic [15:0] target_ip, target_cs, string_source;
  logic [7:0]  vector_number;
  logic [15:0] interrupt_return_ip;
  logic        interrupt_instruction, interrupt_entry;
  logic [1:0]  repeat_kind;
  logic        lock_armed, lock_data_active, acknowledge_lock;
  logic        nmi_previous, nmi_pending, tf_start, trap_pending;
  logic        mask_shadow, all_shadow;
  logic        instruction_mask_shadow, instruction_all_shadow;
  logic        intr_committed;
  logic [2:0]  wait_count;
  logic        string_more;

  logic [2:0]  pusha_step, popa_step;
  logic [15:0] pusha_sp, pusha_mux, string_step;
  logic [4:0]  enter_level, enter_rem;
  logic [15:0] frame_temp;

  assign string_step = wide ? 16'd2 : 16'd1;
  always_comb begin
    case (pusha_step)
      3'd0:    pusha_mux = gpr[0];
      3'd1:    pusha_mux = gpr[1];
      3'd2:    pusha_mux = gpr[2];
      3'd3:    pusha_mux = gpr[3];
      3'd4:    pusha_mux = pusha_sp;
      3'd5:    pusha_mux = gpr[5];
      3'd6:    pusha_mux = gpr[6];
      default: pusha_mux = gpr[7];
    endcase
  end


  function automatic logic [15:0] get_register(input logic [2:0] num, input logic is_word);
    if (is_word)      get_register = gpr[num];
    else if (num[2])  get_register = {8'h00, gpr[{1'b0, num[1:0]}][15:8]};
    else              get_register = {8'h00, gpr[num][7:0]};
  endfunction

  function automatic logic [15:0] merged_register(
      input logic [15:0] old_val,
      input logic        high_byte,
      input logic        is_word,
      input logic [15:0] new_val
  );
    if (is_word)        merged_register = new_val;
    else if (high_byte) merged_register = {new_val[7:0], old_val[7:0]};
    else                merged_register = {old_val[15:8], new_val[7:0]};
  endfunction

  function automatic logic cond_met(input logic [3:0] cc);
    case (cc)
      4'h0: cond_met = flags[11];
      4'h1: cond_met = !flags[11];
      4'h2: cond_met = flags[0];
      4'h3: cond_met = !flags[0];
      4'h4: cond_met = flags[6];
      4'h5: cond_met = !flags[6];
      4'h6: cond_met = flags[0] || flags[6];
      4'h7: cond_met = !flags[0] && !flags[6];
      4'h8: cond_met = flags[7];
      4'h9: cond_met = !flags[7];
      4'hA: cond_met = flags[2];
      4'hB: cond_met = !flags[2];
      4'hC: cond_met = (flags[7] != flags[11]);
      4'hD: cond_met = (flags[7] == flags[11]);
      4'hE: cond_met = flags[6] || (flags[7] != flags[11]);
      4'hF: cond_met = !flags[6] && (flags[7] == flags[11]);
    endcase
  endfunction

  assign regs_o  = {gpr[7], gpr[6], gpr[5], gpr[4], gpr[3], gpr[2], gpr[1], gpr[0]};
  assign segs_o  = {seg[3], seg[2], seg[1], seg[0]};
  assign ip_o    = ip;
  assign flags_o = (flags & 16'h0FD5) | 16'hF002;

  assign bus_req_o    = rst_n && !hlda_i && (state == BUS);
  assign bus_addr_o   = {transfer_addr[19:1], 1'b0};
  assign bus_be_o     = transfer_be;
  assign bus_write_o  = transfer_write;
  assign bus_fetch_o  = transfer_fetch;
  assign bus_first_o  = transfer_first;
  assign bus_io_o     = transfer_io;
  assign bus_intack_o = transfer_intack;
  assign bus_wdata_o  = transfer_data;

  assign halted_o              = (state == HALTED);
  assign fault_o               = (state == FAULT);
  assign lock_o                = lock_data_active || acknowledge_lock;
  assign arbitration_inhibit_o = memory_pair_active;
  assign esc_opcode_o          = {opcode[2:0], modrm[5:3]};
  assign esc_address_o         = {seg[ea_seg], 4'b0000} + {4'b0000, ea};

  assign prefetch_suspend_o = interrupt_entry ||
      (state == BOUNDARY && !all_shadow &&
       (nmi_pending || intr_committed || (intr_i && flags[9] && !mask_shadow) || trap_pending));

  assign string_more = (repeat_kind != 2'd0) && (gpr[1] != 16'd1) &&
      (!(opcode == 8'hA6 || opcode == 8'hA7 || opcode == 8'hAE || opcode == 8'hAF) ||
       (flags[6] == (repeat_kind == 2'd2)));

  always_comb begin
    case (read_byte[2:0])
      3'd0: effective_base = gpr[3] + gpr[6];
      3'd1: effective_base = gpr[3] + gpr[7];
      3'd2: effective_base = gpr[5] + gpr[6];
      3'd3: effective_base = gpr[5] + gpr[7];
      3'd4: effective_base = gpr[6];
      3'd5: effective_base = gpr[7];
      3'd6: effective_base = (read_byte[7:6] == 2'd0) ? 16'd0 : gpr[5];
      3'd7: effective_base = gpr[3];
    endcase
    default_seg = (read_byte[2:0] == 3'd2 || read_byte[2:0] == 3'd3 ||
                  (read_byte[2:0] == 3'd6 && read_byte[7:6] != 2'd0)) ? 2'd2 : 2'd3;

    alu_kind = opcode[5:3];
    alu_lhs  = rm_value;
    alu_rhs  = reg_value;
    alu_wide = wide;
    if (opcode <= 8'h3D) begin
      if (opcode[2])      begin alu_lhs = get_register(3'd0, wide); alu_rhs = immediate[15:0]; end
      else if (opcode[1]) begin alu_lhs = reg_value; alu_rhs = rm_value; end
    end else if (opcode >= 8'h40 && opcode <= 8'h4F) begin
      alu_kind = opcode[3] ? 3'd5 : 3'd0;
      alu_lhs  = gpr[opcode[2:0]];
      alu_rhs  = 16'd1;
      alu_wide = 1'b1;
    end else if (opcode >= 8'h80 && opcode <= 8'h83) begin
      alu_kind = modrm[5:3];
      alu_rhs  = (opcode == 8'h83) ? {{8{immediate[7]}}, immediate[7:0]} : immediate[15:0];
    end else if (opcode == 8'hA8 || opcode == 8'hA9) begin
      alu_kind = 3'd4;
      alu_lhs  = get_register(3'd0, wide);
      alu_rhs  = immediate[15:0];
    end else if (opcode == 8'h84 || opcode == 8'h85) begin
      alu_kind = 3'd4;
    end else if (opcode == 8'hF6 || opcode == 8'hF7) begin
      alu_kind = (modrm[5:3] == 3'd3) ? 3'd5 : 3'd4;
      alu_lhs  = (modrm[5:3] == 3'd3) ? 16'd0 : rm_value;
      alu_rhs  = (modrm[5:3] == 3'd3) ? rm_value : immediate[15:0];
    end else if (opcode == 8'hFE || opcode == 8'hFF) begin
      alu_kind = modrm[3] ? 3'd5 : 3'd0;
      alu_lhs  = rm_value;
      alu_rhs  = 16'd1;
    end
    if (state == STRING_COMPARE) begin
      alu_kind = 3'd5;
      alu_lhs  = opcode[3] ? get_register(3'd0, wide) : string_source;
      alu_rhs  = memory_result;
    end

    if (opcode == 8'h69 || opcode == 8'h6B) begin
      mul_lhs = rm_value;
      mul_rhs = (opcode == 8'h6B) ? {{8{immediate[7]}}, immediate[7:0]} : immediate[15:0];
    end else begin
      mul_lhs = gpr[0];
      mul_rhs = rm_value;
    end
  end

  intel_80186_alu alu (
      .wide_i  (alu_wide),
      .kind_i  (alu_kind),
      .lhs_i   (alu_lhs),
      .rhs_i   (alu_rhs),
      .flags_i (flags_o),
      .value_o (alu_value),
      .flags_o (alu_flags)
  );

  intel_80186_shift shifter (
      .wide_i  (wide),
      .kind_i  (modrm[5:3]),
      .value_i (shift_value),
      .flags_i (shift_flags),
      .value_o (shifted_value),
      .flags_o (shifted_flags)
  );

  intel_80186_muldiv muldiv (
      .clk            (clk),
      .clk_en         (clk_en),
      .rst_n          (rst_n),
      .start_i        (divide_start),
      .aam_i          (opcode == 8'hD4),
      .wide_i         (wide),
      .kind_i         ((opcode == 8'h69 || opcode == 8'h6B) ? 2'd1 : modrm[4:3]),
      .lhs_i          (mul_lhs),
      .operand_i      (mul_rhs),
      .dx_i           (gpr[2]),
      .aam_divisor_i  (immediate[7:0]),
      .ax_o           (mul_ax),
      .dx_o           (mul_dx),
      .carry_o        (mul_carry),
      .divide_error_o (divide_error),
      .divide_done_o  (divide_done),
      .aam_quotient_o (aam_quotient),
      .aam_remainder_o(aam_remainder)
  );

  always_comb begin
    decimal_ax    = gpr[0];
    decimal_flags = flags_o;
    adjusted_al   = gpr[0][7:0];
    decimal_error = 1'b0;
    case (opcode)
      8'h27: begin
        decimal_flags[4] = (gpr[0][3:0] > 4'd9) || flags[4];
        if (decimal_flags[4]) adjusted_al = adjusted_al + 8'd6;
        decimal_flags[0] = (gpr[0][7:0] > (flags[4] ? 8'h9F : 8'h99)) || flags[0];
        if (decimal_flags[0]) adjusted_al = adjusted_al + 8'h60;
        decimal_ax[7:0] = adjusted_al;
      end
      8'h2F: begin
        decimal_flags[4] = (gpr[0][3:0] > 4'd9) || flags[4];
        decimal_flags[0] = flags[0];
        if (decimal_flags[4]) adjusted_al = adjusted_al - 8'd6;
        if ((gpr[0][7:0] > (flags[4] ? 8'h9F : 8'h99)) || flags[0]) begin
          adjusted_al = adjusted_al - 8'h60;
          decimal_flags[0] = 1'b1;
        end
        decimal_ax[7:0] = adjusted_al;
      end
      8'h37, 8'h3F: begin
        decimal_flags[4] = (gpr[0][3:0] > 4'd9) || flags[4];
        decimal_flags[0] = decimal_flags[4];
        if (decimal_flags[4]) begin
          adjusted_al = (opcode == 8'h37) ? (adjusted_al + 8'd6) : (adjusted_al - 8'd6);
          decimal_ax[15:8] = (opcode == 8'h37) ? (gpr[0][15:8] + 8'd1) : (gpr[0][15:8] - 8'd1);
        end
        decimal_ax[7:0] = adjusted_al & 8'h0F;
      end
      8'hD4: begin
        if (immediate[7:0] == 8'd0) begin
          decimal_error = 1'b1;
          adjusted_al   = 8'd0;
        end else begin
          decimal_ax[15:8] = aam_quotient;
          adjusted_al      = aam_remainder;
          decimal_ax[7:0]  = adjusted_al;
        end
      end
      8'hD5: begin
        adjusted_al = gpr[0][7:0] + gpr[0][15:8] * immediate[7:0];
        decimal_ax  = {8'h00, adjusted_al};
      end
      default: ;
    endcase
    if (opcode == 8'h27 || opcode == 8'h2F || opcode == 8'hD4 || opcode == 8'hD5) begin
      decimal_flags[2] = ~^adjusted_al;
      decimal_flags[6] = (adjusted_al == 8'd0);
      decimal_flags[7] = adjusted_al[7];
    end
  end

`define I186_SEG(sid) ((((sid) & 3'd4) != 3'd0) ? 16'h0000 : seg[2'(sid)])
`define I186_PHYS(base, off) ({(base), 4'b0000} + {4'b0000, (off)})
`define I186_MEM(sid, off, wr, is_word, val, next_s, is_io) begin \
    memory_addr         <= `I186_PHYS(`I186_SEG(sid), (off)); \
    memory_next_addr    <= `I186_PHYS(`I186_SEG(sid), (off) + 16'd1); \
    memory_write        <= (wr); \
    memory_wide         <= (is_word); \
    memory_data         <= (val); \
    memory_io           <= (is_io); \
    memory_pair_active  <= (is_word) && (((16'(off)) & 16'h0001) != 16'd0); \
    memory_continuation <= (next_s); \
    if (lock_armed) lock_data_active <= 1'b1; \
    state               <= MEM_REQUEST; \
  end
`define I186_PUSH(val, next_s) begin \
    `I186_MEM(3'd2, gpr[4] - 16'd2, 1'b1, 1'b1, (val), (next_s), 1'b0) \
    gpr[4] <= gpr[4] - 16'd2; \
  end
`define I186_POP(next_s) begin \
    `I186_MEM(3'd2, gpr[4], 1'b0, 1'b1, 16'd0, POP_ADVANCE, 1'b0) \
    pop_continuation <= (next_s); \
  end
`define I186_IMM(cnt, next_s) begin \
    immediate              <= 32'd0; \
    immediate_pos          <= 3'd0; \
    immediate_count        <= (cnt); \
    immediate_continuation <= (next_s); \
    state                  <= IMM_FETCH; \
  end
`define I186_INT(vec, ret_ip, is_insn) begin \
    vector_number         <= (vec); \
    interrupt_return_ip   <= (ret_ip); \
    interrupt_instruction <= (is_insn); \
    interrupt_entry       <= 1'b1; \
    lock_armed            <= 1'b0; \
    lock_data_active      <= 1'b0; \
    state                 <= INT_START; \
  end
`define I186_FINISH begin \
    state            <= BOUNDARY; \
    retire_o         <= 1'b1; \
    trap_pending     <= tf_start; \
    lock_armed       <= 1'b0; \
    lock_data_active <= 1'b0; \
  end

  always_ff @(posedge clk) begin
    if (!rst_n) begin
      state                  <= BOUNDARY;
      continuation           <= BOUNDARY;
      immediate_continuation <= BOUNDARY;
      memory_continuation    <= BOUNDARY;
      pop_continuation       <= BOUNDARY;
      for (int i = 0; i < 8; i++) gpr[i] <= 16'h0000;
      seg[0]                 <= 16'h0000;
      seg[1]                 <= 16'hFFFF;
      seg[2]                 <= 16'h0000;
      seg[3]                 <= 16'h0000;
      ip                     <= 16'h0000;
      flags                  <= RST_FLAGS;
      instruction_ip         <= 16'h0000;
      esc_ret_ip             <= 16'h0000;
      esc_seg_prefix_ip      <= 16'h0000;
      esc_seg_prefix_valid   <= 1'b0;
      opcode                 <= 8'h00;
      modrm                  <= 8'h00;
      read_byte              <= 8'h00;
      read_word              <= 16'h0000;
      wide                   <= 1'b0;
      override_valid         <= 1'b0;
      override_seg           <= 2'd0;
      ea_seg                 <= 2'd0;
      ea                     <= 16'h0000;
      rm_value               <= 16'h0000;
      reg_value              <= 16'h0000;
      write_value            <= 16'h0000;
      immediate              <= 32'd0;
      immediate_count        <= 3'd0;
      immediate_pos          <= 3'd0;
      transfer_addr          <= 20'd0;
      transfer_be            <= 2'b01;
      transfer_write         <= 1'b0;
      transfer_fetch         <= 1'b0;
      transfer_first         <= 1'b0;
      transfer_io            <= 1'b0;
      transfer_intack        <= 1'b0;
      transfer_data          <= 16'h0000;
      memory_addr            <= 20'd0;
      memory_next_addr       <= 20'd0;
      memory_write           <= 1'b0;
      memory_wide            <= 1'b0;
      memory_io              <= 1'b0;
      memory_pair_active     <= 1'b0;
      memory_data            <= 16'h0000;
      memory_result          <= 16'h0000;
      shift_value            <= 16'h0000;
      shift_flags            <= 16'h0000;
      shift_count            <= 8'h00;
      target_ip              <= 16'h0000;
      target_cs              <= 16'h0000;
      string_source          <= 16'h0000;
      vector_number          <= 8'h00;
      interrupt_return_ip    <= 16'h0000;
      interrupt_instruction  <= 1'b0;
      interrupt_entry        <= 1'b0;
      repeat_kind            <= 2'd0;
      lock_armed             <= 1'b0;
      lock_data_active       <= 1'b0;
      acknowledge_lock       <= 1'b0;
      nmi_previous           <= nmi_i;
      nmi_pending            <= 1'b0;
      tf_start               <= 1'b0;
      trap_pending           <= 1'b0;
      mask_shadow            <= 1'b0;
      all_shadow             <= 1'b0;
      instruction_mask_shadow<= 1'b0;
      instruction_all_shadow <= 1'b0;
      intr_committed         <= 1'b0;
      wait_count             <= 3'd0;
      pusha_step             <= 3'd0;
      popa_step              <= 3'd0;
      pusha_sp               <= 16'h0000;
      enter_level            <= 5'd0;
      enter_rem              <= 5'd0;
      frame_temp             <= 16'h0000;
      retire_o               <= 1'b0;
      redirect_o             <= 1'b0;
      esc_valid_o            <= 1'b0;
      divide_start           <= 1'b0;
      intack_pulse_o         <= 1'b0;
      nmi_ack_o              <= 1'b0;
    end else if (clk_en) begin
      retire_o       <= 1'b0;
      redirect_o     <= 1'b0;
      esc_valid_o    <= 1'b0;
      divide_start   <= 1'b0;
      intack_pulse_o <= 1'b0;
      nmi_ack_o      <= 1'b0;

      nmi_previous <= nmi_i;
      if (nmi_i && !nmi_previous) nmi_pending <= 1'b1;

      case (state)
        BOUNDARY: begin
          intr_committed <= 1'b0;
          if (nmi_pending && !all_shadow) begin
            if (!(nmi_i && !nmi_previous)) nmi_pending <= 1'b0;
            nmi_ack_o <= 1'b1;
            `I186_INT(VEC_NMI, ip, 1'b0)
          end else if ((intr_committed || (intr_i && flags[9] && !mask_shadow)) && !all_shadow) begin
            if (intr_cascade_i) begin
              acknowledge_lock      <= 1'b1;
              interrupt_return_ip   <= ip;
              interrupt_instruction <= 1'b0;
              interrupt_entry       <= 1'b1;
              state                 <= IRQ_FIRST;
            end else begin
              intack_pulse_o <= 1'b1;
              `I186_INT(intr_vec_i, ip, 1'b0)
            end
          end else if (trap_pending && !all_shadow) begin
            trap_pending <= 1'b0;
            `I186_INT(VEC_DB, ip, 1'b0)
          end else begin
            instruction_ip          <= ip;
            esc_seg_prefix_valid    <= 1'b0;
            tf_start                <= flags[8];
            trap_pending            <= 1'b0;
            instruction_mask_shadow <= mask_shadow;
            instruction_all_shadow  <= all_shadow;
            mask_shadow             <= 1'b0;
            all_shadow              <= 1'b0;
            override_valid          <= 1'b0;
            repeat_kind             <= 2'd0;
            lock_armed              <= 1'b0;
            lock_data_active        <= 1'b0;
            state                   <= FETCH;
          end
        end

        FETCH: begin
          transfer_addr   <= `I186_PHYS(seg[1], ip);
          transfer_be     <= ip[0] ? 2'b10 : 2'b01;
          transfer_write  <= 1'b0;
          transfer_fetch  <= 1'b1;
          transfer_first  <= 1'b1;
          transfer_io     <= 1'b0;
          transfer_intack <= 1'b0;
          transfer_data   <= 16'd0;
          continuation    <= FETCH_DONE;
          state           <= BUS;
        end

        BUS: if (bus_ready_i) begin
          read_word <= bus_rdata_i;
          read_byte <= (transfer_be == 2'b10) ? bus_rdata_i[15:8] : bus_rdata_i[7:0];
          state     <= continuation;
        end

        FETCH_DONE: begin
          opcode <= read_byte;
          ip     <= ip + 16'd1;
          // Track return IP for ESC trap: immediately preceding segment override or ESC opcode itself.
          if (read_byte == 8'h26 || read_byte == 8'h2E || read_byte == 8'h36 || read_byte == 8'h3E) begin
            esc_seg_prefix_ip    <= ip;
            esc_seg_prefix_valid <= 1'b1;
          end else if (read_byte == 8'hF0 || read_byte == 8'hF2 || read_byte == 8'hF3) begin
            esc_seg_prefix_valid <= 1'b0;
          end else begin
            esc_ret_ip <= esc_seg_prefix_valid ? esc_seg_prefix_ip : ip;
          end
          state <= DECODE;
        end

        DECODE: begin
          wide <= opcode[0];
          if (opcode == 8'h26 || opcode == 8'h2E || opcode == 8'h36 || opcode == 8'h3E) begin
            override_valid <= 1'b1;
            override_seg   <= opcode[4:3];
            state          <= FETCH;
          end else if (opcode == 8'hF0) begin
            lock_armed <= 1'b1;
            state      <= FETCH;
          end else if (opcode == 8'hF2 || opcode == 8'hF3) begin
            repeat_kind <= opcode[0] ? 2'd2 : 2'd1;
            state       <= FETCH;
          end else if (opcode == 8'h0F || (opcode >= 8'h63 && opcode <= 8'h67) || opcode == 8'hF1) begin
            `I186_INT(VEC_UD, ip, 1'b1)
          end else if (opcode >= 8'hD8 && opcode <= 8'hDF && relreg_et_i) begin
            `I186_INT(VEC_NM, esc_ret_ip, 1'b1)
          end else if (opcode <= 8'h3D && opcode[2:0] <= 3'd5) begin
            if (opcode[2]) `I186_IMM(opcode[0] ? 3'd2 : 3'd1, EXECUTE)
            else state <= MODRM_FETCH;
          end else if (opcode >= 8'h40 && opcode <= 8'h4F) begin
            state <= EXECUTE;
          end else if ((opcode >= 8'h50 && opcode <= 8'h57) || opcode == 8'h06 || opcode == 8'h0E ||
                       opcode == 8'h16 || opcode == 8'h1E || opcode == 8'h9C) begin
            if (opcode == 8'h9C)     `I186_PUSH(flags_o, BOUNDARY)
            else if (opcode[6])      `I186_PUSH(opcode == 8'h54 ? (gpr[4] - 16'd2) : gpr[opcode[2:0]], BOUNDARY)
            else                     `I186_PUSH(seg[opcode[4:3]], BOUNDARY)
          end else if ((opcode >= 8'h58 && opcode <= 8'h5F) || opcode == 8'h07 ||
                       opcode == 8'h17 || opcode == 8'h1F || opcode == 8'h9D) begin
            `I186_POP(POP_DONE)
          end else if (opcode == 8'h60) begin
            pusha_sp   <= gpr[4];
            pusha_step <= 3'd0;
            state      <= PUSHA_EXEC;
          end else if (opcode == 8'h61) begin
            popa_step <= 3'd0;
            state     <= POPA_EXEC;
          end else if (opcode == 8'h68) begin
            `I186_IMM(3'd2, EXECUTE)
          end else if (opcode == 8'h6A) begin
            `I186_IMM(3'd1, EXECUTE)
          end else if (opcode >= 8'h6C && opcode <= 8'h6F) begin
            state <= STRING_START;
          end else if (opcode >= 8'h70 && opcode <= 8'h7F) begin
            `I186_IMM(3'd1, EXECUTE)
          end else if (opcode == 8'h62 || opcode == 8'h69 || opcode == 8'h6B ||
                       (opcode >= 8'h80 && opcode <= 8'h8F) ||
                       opcode == 8'hC0 || opcode == 8'hC1 || opcode == 8'hC4 || opcode == 8'hC5 ||
                       opcode == 8'hC6 || opcode == 8'hC7 || (opcode >= 8'hD0 && opcode <= 8'hD3) ||
                       (opcode >= 8'hD8 && opcode <= 8'hDF) || opcode == 8'hF6 || opcode == 8'hF7 ||
                       opcode == 8'hFE || opcode == 8'hFF) begin
            if (opcode == 8'h62 || opcode == 8'h69 || opcode == 8'h6B ||
                opcode == 8'h8C || opcode == 8'h8D || opcode == 8'h8E || opcode == 8'h8F ||
                opcode == 8'hC4 || opcode == 8'hC5 || (opcode >= 8'hD8 && opcode <= 8'hDF)) wide <= 1'b1;
            if (opcode == 8'h82) wide <= 1'b0;
            state <= MODRM_FETCH;
          end else if ((opcode >= 8'h90 && opcode <= 8'h99) || opcode == 8'h9E || opcode == 8'h9F) begin
            state <= EXECUTE;
          end else if (opcode == 8'h9A || opcode == 8'hEA) begin
            `I186_IMM(3'd4, EXECUTE)
          end else if (opcode >= 8'hA0 && opcode <= 8'hA3) begin
            `I186_IMM(3'd2, MOFFS)
          end else if (opcode >= 8'hA4 && opcode <= 8'hAF && opcode != 8'hA8 && opcode != 8'hA9) begin
            state <= STRING_START;
          end else if (opcode == 8'hA8 || opcode == 8'hA9) begin
            `I186_IMM(opcode[0] ? 3'd2 : 3'd1, EXECUTE)
          end else if (opcode >= 8'hB0 && opcode <= 8'hBF) begin
            wide <= opcode[3];
            `I186_IMM(opcode[3] ? 3'd2 : 3'd1, EXECUTE)
          end else if (opcode == 8'hC2 || opcode == 8'hCA || opcode == 8'hE8 || opcode == 8'hE9) begin
            `I186_IMM(3'd2, EXECUTE)
          end else if (opcode == 8'hC8) begin
            `I186_IMM(3'd3, EXECUTE)
          end else if (opcode == 8'hCD || opcode == 8'hD4 || opcode == 8'hD5 ||
                       (opcode >= 8'hE0 && opcode <= 8'hE7) || opcode == 8'hEB) begin
            `I186_IMM(3'd1, EXECUTE)
          end else if (opcode == 8'hC3 || opcode == 8'hC9 || opcode == 8'hCB ||
                       opcode == 8'hCC || opcode == 8'hCE || opcode == 8'hCF ||
                       opcode == 8'h27 || opcode == 8'h2F || opcode == 8'h37 || opcode == 8'h3F ||
                       opcode == 8'hD6 || opcode == 8'hD7 ||
                       (opcode >= 8'hEC && opcode <= 8'hEF) || opcode == 8'hF5 ||
                       (opcode >= 8'hF8 && opcode <= 8'hFD)) begin
            state <= EXECUTE;
          end else if (opcode == 8'h9B) begin
            wait_count <= 3'd0;
            state      <= WAITING;
          end else if (opcode == 8'hF4) begin
            retire_o         <= 1'b1;
            trap_pending     <= tf_start;
            lock_armed       <= 1'b0;
            lock_data_active <= 1'b0;
            state            <= HALTED;
          end else begin
            state <= FAULT;
          end
        end

        IMM_FETCH: begin
          transfer_addr   <= `I186_PHYS(seg[1], ip);
          transfer_be     <= ip[0] ? 2'b10 : 2'b01;
          transfer_write  <= 1'b0;
          transfer_fetch  <= 1'b1;
          transfer_first  <= 1'b0;
          transfer_io     <= 1'b0;
          transfer_intack <= 1'b0;
          transfer_data   <= 16'd0;
          continuation    <= IMM_BYTE;
          state           <= BUS;
        end

        IMM_BYTE: begin
          immediate[immediate_pos*8 +: 8] <= read_byte;
          ip <= ip + 16'd1;
          if (immediate_pos + 3'd1 == immediate_count) state <= immediate_continuation;
          else begin
            immediate_pos <= immediate_pos + 3'd1;
            state         <= IMM_FETCH;
          end
        end

        MODRM_FETCH: begin
          transfer_addr   <= `I186_PHYS(seg[1], ip);
          transfer_be     <= ip[0] ? 2'b10 : 2'b01;
          transfer_write  <= 1'b0;
          transfer_fetch  <= 1'b1;
          transfer_first  <= 1'b0;
          transfer_io     <= 1'b0;
          transfer_intack <= 1'b0;
          transfer_data   <= 16'd0;
          continuation    <= MODRM_DONE;
          state           <= BUS;
        end

        MODRM_DONE: begin
          modrm  <= read_byte;
          ip     <= ip + 16'd1;
          ea     <= effective_base;
          ea_seg <= override_valid ? override_seg : default_seg;
          if (read_byte[7:6] == 2'd3)      state <= PREPARE;
          else if (read_byte[7:6] == 2'd1) `I186_IMM(3'd1, DISP_DONE)
          else if (read_byte[7:6] == 2'd2 || read_byte[2:0] == 3'd6) `I186_IMM(3'd2, DISP_DONE)
          else state <= PREPARE;
        end

        DISP_DONE: begin
          ea    <= ea + ((modrm[7:6] == 2'd1) ? {{8{immediate[7]}}, immediate[7:0]} : immediate[15:0]);
          state <= PREPARE;
        end

        PREPARE: begin
          reg_value <= get_register(modrm[5:3], wide);
          // Unused / illegal ModR/M forms raise Type 6 (#UD) cleanly after instruction fetch.
          if (((opcode == 8'h62 || opcode == 8'h8D || opcode == 8'hC4 || opcode == 8'hC5) && modrm[7:6] == 2'd3) ||
              (opcode == 8'hFE && modrm[5:3] > 3'd1) ||
              (opcode == 8'hFF && modrm[5:3] == 3'd7) ||
              (opcode == 8'hFF && (modrm[5:3] == 3'd3 || modrm[5:3] == 3'd5) && modrm[7:6] == 2'd3) ||
              (opcode == 8'h8E && modrm[4:3] == 2'd1)) begin
            `I186_INT(VEC_UD, ip, 1'b1)
          end else if (opcode == 8'h8F) begin
            `I186_POP(POP_DONE)
          end else if (opcode == 8'h88 || opcode == 8'h89 || opcode == 8'h8C || opcode == 8'h8D ||
                       opcode == 8'hC6 || opcode == 8'hC7) begin
            state <= OPERAND_DONE;
          end else if (modrm[7:6] == 2'd3) begin
            rm_value <= get_register(modrm[2:0], wide);
            state    <= OPERAND_DONE;
          end else begin
            `I186_MEM({1'b0, ea_seg}, ea, 1'b0, wide, 16'd0, OPERAND_DONE, 1'b0)
          end
        end

        OPERAND_DONE: begin
          if (modrm[7:6] != 2'd3 && opcode != 8'h88 && opcode != 8'h89 && opcode != 8'h8C &&
              opcode != 8'h8D && opcode != 8'hC6 && opcode != 8'hC7) begin
            rm_value <= memory_result;
          end
          if ((opcode >= 8'h80 && opcode <= 8'h83) || opcode == 8'hC6 || opcode == 8'hC7 ||
              ((opcode == 8'hF6 || opcode == 8'hF7) && modrm[5:3] <= 3'd1)) begin
            `I186_IMM((opcode == 8'h81 || opcode == 8'hC7 || opcode == 8'hF7) ? 3'd2 : 3'd1, EXECUTE)
          end else if (opcode == 8'h69 || opcode == 8'h6B) begin
            `I186_IMM((opcode == 8'h69) ? 3'd2 : 3'd1, EXECUTE)
          end else if (opcode == 8'hC0 || opcode == 8'hC1) begin
            `I186_IMM(3'd1, EXECUTE)
          end else if (opcode == 8'h62) begin
            `I186_MEM({1'b0, ea_seg}, ea + 16'd2, 1'b0, 1'b1, 16'd0, BOUND_CHECK, 1'b0)
          end else begin
            state <= EXECUTE;
          end
        end

        BOUND_CHECK: begin
          if (($signed(reg_value) < $signed(rm_value)) || ($signed(reg_value) > $signed(memory_result))) begin
            `I186_INT(VEC_BR, ip, 1'b1)
          end else begin
            `I186_FINISH
          end
        end

        MEM_REQUEST: begin
          transfer_addr   <= memory_addr;
          transfer_be     <= (memory_wide && !memory_addr[0]) ? 2'b11 : (memory_addr[0] ? 2'b10 : 2'b01);
          transfer_data   <= memory_addr[0] ? {memory_data[7:0], 8'h00} : memory_data;
          transfer_write  <= memory_write;
          transfer_fetch  <= 1'b0;
          transfer_first  <= 1'b0;
          transfer_io     <= memory_io;
          transfer_intack <= 1'b0;
          continuation    <= MEM_FIRST_DONE;
          state           <= BUS;
        end

        MEM_FIRST_DONE: begin
          if (memory_wide && !memory_addr[0]) begin
            memory_result <= read_word;
            if (memory_continuation == BOUNDARY) `I186_FINISH
            else state <= memory_continuation;
          end else begin
            memory_result <= {8'h00, read_byte};
            if (memory_wide) state <= MEM_SECOND_REQUEST;
            else if (memory_continuation == BOUNDARY) `I186_FINISH
            else state <= memory_continuation;
          end
        end

        MEM_SECOND_REQUEST: begin
          transfer_addr   <= memory_next_addr;
          transfer_be     <= memory_next_addr[0] ? 2'b10 : 2'b01;
          transfer_data   <= memory_next_addr[0] ? {memory_data[15:8], 8'h00} : {8'h00, memory_data[15:8]};
          transfer_write  <= memory_write;
          transfer_fetch  <= 1'b0;
          transfer_first  <= 1'b0;
          transfer_io     <= memory_io;
          transfer_intack <= 1'b0;
          continuation    <= MEM_SECOND_DONE;
          state           <= BUS;
        end

        MEM_SECOND_DONE: begin
          memory_result[15:8] <= read_byte;
          memory_pair_active  <= 1'b0;
          if (memory_continuation == BOUNDARY) `I186_FINISH
          else state <= memory_continuation;
        end

        WRITEBACK: begin
          if (modrm[7:6] == 2'd3) begin
            gpr[wide ? modrm[2:0] : {1'b0, modrm[1:0]}] <=
                merged_register(gpr[wide ? modrm[2:0] : {1'b0, modrm[1:0]}], modrm[2], wide, write_value);
            `I186_FINISH
          end else begin
            `I186_MEM({1'b0, ea_seg}, ea, 1'b1, wide, write_value, BOUNDARY, 1'b0)
          end
        end

        POP_ADVANCE: begin
          gpr[4] <= gpr[4] + 16'd2;
          state  <= pop_continuation;
        end

        POP_DONE: begin
          if (opcode == 8'h8F) begin
            write_value <= memory_result;
            state       <= WRITEBACK;
          end else begin
            if (opcode >= 8'h58 && opcode <= 8'h5F) gpr[opcode[2:0]] <= memory_result;
            else if (opcode == 8'h9D)               flags <= (memory_result & 16'h0FD5) | 16'hF002;
            else                                    begin seg[opcode[4:3]] <= memory_result; all_shadow <= 1'b1; end
            `I186_FINISH
            if (opcode == 8'h07 || opcode == 8'h17 || opcode == 8'h1F) trap_pending <= 1'b0;
          end
        end

        PUSHA_EXEC: begin
          pusha_step <= pusha_step + 3'd1;
          `I186_PUSH(pusha_mux, (pusha_step == 3'd7) ? BOUNDARY : PUSHA_EXEC)
        end

        POPA_EXEC: begin
          `I186_POP(POPA_STORE)
        end

        POPA_STORE: begin
          case (popa_step)
            3'd0: gpr[7] <= memory_result;
            3'd1: gpr[6] <= memory_result;
            3'd2: gpr[5] <= memory_result;
            3'd3: ; // Discard pushed SP
            3'd4: gpr[3] <= memory_result;
            3'd5: gpr[2] <= memory_result;
            3'd6: gpr[1] <= memory_result;
            3'd7: gpr[0] <= memory_result;
          endcase
          if (popa_step == 3'd7) begin
            `I186_FINISH
          end else begin
            popa_step <= popa_step + 3'd1;
            state     <= POPA_EXEC;
          end
        end

        ENTER_AFTER_BP: begin
          if (enter_level == 5'd0) begin
            gpr[5] <= frame_temp;
            gpr[4] <= gpr[4] - immediate[15:0];
            `I186_FINISH
          end else if (enter_level == 5'd1) begin
            `I186_PUSH(frame_temp, ENTER_FINISH)
          end else begin
            enter_rem <= enter_level - 5'd1;
            state     <= ENTER_LOOP_RD;
          end
        end

        ENTER_LOOP_RD: begin
          gpr[5] <= gpr[5] - 16'd2;
          `I186_MEM(3'd2, gpr[5] - 16'd2, 1'b0, 1'b1, 16'd0, ENTER_LOOP_WR, 1'b0)
        end

        ENTER_LOOP_WR: begin
          enter_rem <= enter_rem - 5'd1;
          `I186_PUSH(memory_result, (enter_rem == 5'd1) ? ENTER_PUSH_FRAME : ENTER_LOOP_RD)
        end

        ENTER_PUSH_FRAME: begin
          `I186_PUSH(frame_temp, ENTER_FINISH)
        end

        ENTER_FINISH: begin
          gpr[5] <= frame_temp;
          gpr[4] <= gpr[4] - immediate[15:0];
          `I186_FINISH
        end

        LEAVE_DONE: begin
          gpr[5] <= memory_result;
          `I186_FINISH
        end

        MOFFS: begin
          if (opcode[1])
            `I186_MEM({1'b0, override_valid ? override_seg : 2'd3}, immediate[15:0], 1'b1, wide, get_register(3'd0, wide), BOUNDARY, 1'b0)
          else
            `I186_MEM({1'b0, override_valid ? override_seg : 2'd3}, immediate[15:0], 1'b0, wide, 16'd0, IO_DONE, 1'b0)
        end

        IO_DONE: begin
          if (opcode == 8'hA0 || opcode == 8'hA1 || opcode == 8'hD7 || !opcode[1])
            gpr[0] <= merged_register(gpr[0], 1'b0, wide, memory_result);
          `I186_FINISH
        end

        EXECUTE: begin
          if (opcode <= 8'h3D && opcode[2:0] <= 3'd5) begin
            flags <= alu_flags;
            if (opcode[5:3] == 3'd7) `I186_FINISH
            else if (opcode[2]) begin
              gpr[0] <= merged_register(gpr[0], 1'b0, wide, alu_value);
              `I186_FINISH
            end else if (opcode[1]) begin
              gpr[wide ? modrm[5:3] : {1'b0, modrm[4:3]}] <=
                  merged_register(gpr[wide ? modrm[5:3] : {1'b0, modrm[4:3]}], modrm[5], wide, alu_value);
              `I186_FINISH
            end else begin
              write_value <= alu_value;
              state       <= WRITEBACK;
            end
          end else if (opcode >= 8'h40 && opcode <= 8'h4F) begin
            gpr[opcode[2:0]] <= alu_value;
            flags            <= {alu_flags[15:1], flags[0]};
            `I186_FINISH
          end else if (opcode == 8'h68) begin
            `I186_PUSH(immediate[15:0], BOUNDARY)
          end else if (opcode == 8'h6A) begin
            `I186_PUSH({{8{immediate[7]}}, immediate[7:0]}, BOUNDARY)
          end else if (opcode == 8'h69 || opcode == 8'h6B) begin
            gpr[modrm[5:3]] <= mul_ax;
            flags[0]        <= mul_carry;
            flags[11]       <= mul_carry;
            `I186_FINISH
          end else if (opcode >= 8'h70 && opcode <= 8'h7F) begin
            if (cond_met(opcode[3:0])) begin
              ip         <= ip + {{8{immediate[7]}}, immediate[7:0]};
              redirect_o <= 1'b1;
            end
            `I186_FINISH
          end else if (opcode >= 8'h80 && opcode <= 8'h83) begin
            flags <= alu_flags;
            if (modrm[5:3] == 3'd7) `I186_FINISH
            else begin write_value <= alu_value; state <= WRITEBACK; end
          end else if (opcode == 8'h84 || opcode == 8'h85 || opcode == 8'hA8 || opcode == 8'hA9) begin
            flags <= alu_flags;
            `I186_FINISH
          end else if (opcode == 8'h86 || opcode == 8'h87) begin
            gpr[wide ? modrm[5:3] : {1'b0, modrm[4:3]}] <=
                merged_register(gpr[wide ? modrm[5:3] : {1'b0, modrm[4:3]}], modrm[5], wide, rm_value);
            write_value <= reg_value;
            state       <= WRITEBACK;
          end else if (opcode == 8'h88 || opcode == 8'h89) begin
            write_value <= reg_value;
            state       <= WRITEBACK;
          end else if (opcode == 8'h8A || opcode == 8'h8B) begin
            gpr[wide ? modrm[5:3] : {1'b0, modrm[4:3]}] <=
                merged_register(gpr[wide ? modrm[5:3] : {1'b0, modrm[4:3]}], modrm[5], wide, rm_value);
            `I186_FINISH
          end else if (opcode == 8'h8C) begin
            write_value <= seg[modrm[4:3]];
            state       <= WRITEBACK;
          end else if (opcode == 8'h8D) begin
            gpr[modrm[5:3]] <= ea;
            `I186_FINISH
          end else if (opcode == 8'h8E) begin
            seg[modrm[4:3]] <= rm_value;
            all_shadow      <= 1'b1;
            `I186_FINISH
            trap_pending    <= 1'b0;
          end else if (opcode >= 8'h90 && opcode <= 8'h97) begin
            gpr[0]           <= gpr[opcode[2:0]];
            gpr[opcode[2:0]] <= gpr[0];
            `I186_FINISH
          end else if (opcode == 8'h98) begin
            gpr[0][15:8] <= {8{gpr[0][7]}};
            `I186_FINISH
          end else if (opcode == 8'h99) begin
            gpr[2] <= {16{gpr[0][15]}};
            `I186_FINISH
          end else if (opcode == 8'h9E) begin
            flags[7:0] <= (gpr[0][15:8] & 8'hD5) | 8'h02;
            `I186_FINISH
          end else if (opcode == 8'h9F) begin
            gpr[0][15:8] <= flags_o[7:0];
            `I186_FINISH
          end else if (opcode >= 8'hB0 && opcode <= 8'hBF) begin
            gpr[wide ? opcode[2:0] : {1'b0, opcode[1:0]}] <=
                merged_register(gpr[wide ? opcode[2:0] : {1'b0, opcode[1:0]}], opcode[2], wide, immediate[15:0]);
            `I186_FINISH
          end else if (opcode == 8'hC6 || opcode == 8'hC7) begin
            write_value <= immediate[15:0];
            state       <= WRITEBACK;
          end else if (opcode == 8'hC4 || opcode == 8'hC5) begin
            target_ip <= rm_value;
            state     <= FAR_POINTER;
          end else if (opcode == 8'hC8) begin
            enter_level <= immediate[20:16];
            frame_temp  <= gpr[4] - 16'd2;
            `I186_PUSH(gpr[5], ENTER_AFTER_BP)
          end else if (opcode == 8'hC9) begin
            gpr[4] <= gpr[5];
            `I186_MEM(3'd2, gpr[5], 1'b0, 1'b1, 16'd0, POP_ADVANCE, 1'b0)
            pop_continuation <= LEAVE_DONE;
          end else if (opcode == 8'hC0 || opcode == 8'hC1 || (opcode >= 8'hD0 && opcode <= 8'hD3)) begin
            shift_value <= rm_value;
            shift_flags <= flags_o;
            if (opcode == 8'hC0 || opcode == 8'hC1)      shift_count <= {3'b000, immediate[4:0]};
            else if (opcode[1])                          shift_count <= {3'b000, gpr[1][4:0]};
            else                                         shift_count <= 8'd1;
            state <= SHIFT_STEP;
          end else if (opcode >= 8'hD8 && opcode <= 8'hDF) begin
            esc_valid_o <= 1'b1;
            `I186_FINISH
          end else if (opcode == 8'hF6 || opcode == 8'hF7) begin
            case (modrm[5:3])
              3'd0, 3'd1: begin flags <= alu_flags; `I186_FINISH end
              3'd2:       begin write_value <= ~rm_value; state <= WRITEBACK; end
              3'd3:       begin flags <= alu_flags; write_value <= alu_value; state <= WRITEBACK; end
              3'd6, 3'd7: begin divide_start <= 1'b1; state <= DIVIDE; end
              default: begin
                gpr[0] <= mul_ax;
                if (wide) gpr[2] <= mul_dx;
                flags[0]  <= mul_carry;
                flags[11] <= mul_carry;
                `I186_FINISH
              end
            endcase
          end else if (opcode == 8'hFE || opcode == 8'hFF) begin
            case (modrm[5:3])
              3'd0, 3'd1: begin
                flags       <= {alu_flags[15:1], flags[0]};
                write_value <= alu_value;
                state       <= WRITEBACK;
              end
              3'd2: begin
                target_ip <= rm_value;
                target_cs <= seg[1];
                `I186_PUSH(ip, TRANSFER)
              end
              3'd3, 3'd5: begin
                target_ip <= rm_value;
                state     <= FAR_POINTER;
              end
              3'd4: begin
                ip         <= rm_value;
                redirect_o <= 1'b1;
                `I186_FINISH
              end
              3'd6: begin
                `I186_PUSH((modrm[7:6] == 2'd3 && modrm[2:0] == 3'd4) ? (gpr[4] - 16'd2) : rm_value, BOUNDARY)
              end
              default: `I186_INT(VEC_UD, ip, 1'b1)
            endcase
          end else if (opcode >= 8'hE0 && opcode <= 8'hE3) begin
            if ((opcode == 8'hE3) ? (gpr[1] == 16'd0) :
                ((gpr[1] != 16'd1) && (opcode == 8'hE2 || flags[6] == opcode[0]))) begin
              ip         <= ip + {{8{immediate[7]}}, immediate[7:0]};
              redirect_o <= 1'b1;
            end
            if (opcode != 8'hE3) gpr[1] <= gpr[1] - 16'd1;
            `I186_FINISH
          end else if ((opcode >= 8'hE4 && opcode <= 8'hE7) || (opcode >= 8'hEC && opcode <= 8'hEF)) begin
            `I186_MEM(3'd4, opcode[3] ? gpr[2] : {8'h00, immediate[7:0]}, opcode[1], wide, get_register(3'd0, wide), IO_DONE, 1'b1)
          end else case (opcode)
            8'h27, 8'h2F, 8'h37, 8'h3F, 8'hD4, 8'hD5: begin
              if (decimal_error) begin
                flags <= decimal_flags;
                `I186_INT(VEC_DE, ip, 1'b1)
              end else if (opcode == 8'hD4) begin
                divide_start <= 1'b1;
                state        <= DIVIDE;
              end else begin
                gpr[0] <= decimal_ax;
                flags  <= decimal_flags;
                `I186_FINISH
              end
            end
            8'h9A: begin
              target_ip <= immediate[15:0];
              target_cs <= immediate[31:16];
              `I186_PUSH(seg[1], CALL_PUSH_IP)
            end
            8'hE8: begin
              target_ip <= ip + immediate[15:0];
              target_cs <= seg[1];
              `I186_PUSH(ip, TRANSFER)
            end
            8'hE9: begin ip <= ip + immediate[15:0]; redirect_o <= 1'b1; `I186_FINISH end
            8'hEB: begin ip <= ip + {{8{immediate[7]}}, immediate[7:0]}; redirect_o <= 1'b1; `I186_FINISH end
            8'hEA: begin
              ip         <= immediate[15:0];
              seg[1]     <= immediate[31:16];
              redirect_o <= 1'b1;
              `I186_FINISH
            end
            8'hC2, 8'hC3, 8'hCA, 8'hCB, 8'hCF: `I186_POP(RET_IP)
            8'hCC: `I186_INT(VEC_BP, ip, 1'b1)
            8'hCD: `I186_INT(immediate[7:0], ip, 1'b1)
            8'hCE: if (flags[11]) `I186_INT(VEC_OF, ip, 1'b1) else `I186_FINISH
            8'hD6: begin gpr[0][7:0] <= {8{flags[0]}}; `I186_FINISH end
            8'hD7: begin
              wide <= 1'b0;
              `I186_MEM({1'b0, override_valid ? override_seg : 2'd3}, gpr[3] + {8'h00, gpr[0][7:0]}, 1'b0, 1'b0, 16'd0, IO_DONE, 1'b0)
            end
            8'hF5: begin flags[0]  <= !flags[0]; `I186_FINISH end
            8'hF8: begin flags[0]  <= 1'b0;      `I186_FINISH end
            8'hF9: begin flags[0]  <= 1'b1;      `I186_FINISH end
            8'hFA: begin flags[9]  <= 1'b0;      `I186_FINISH end
            8'hFB: begin flags[9]  <= 1'b1; mask_shadow <= 1'b1; `I186_FINISH end
            8'hFC: begin flags[10] <= 1'b0;      `I186_FINISH end
            8'hFD: begin flags[10] <= 1'b1;      `I186_FINISH end
            default: `I186_INT(VEC_UD, ip, 1'b1)
          endcase
        end

        SHIFT_STEP: begin
          if (shift_count == 8'd0) begin
            flags       <= shift_flags;
            write_value <= shift_value;
            state       <= WRITEBACK;
          end else begin
            shift_value <= shifted_value;
            shift_flags <= shifted_flags;
            shift_count <= shift_count - 8'd1;
          end
        end

        FAR_POINTER: `I186_MEM({1'b0, ea_seg}, ea + 16'd2, 1'b0, 1'b1, 16'd0, FAR_POINTER_DONE, 1'b0)

        FAR_POINTER_DONE: begin
          if (opcode == 8'hC4 || opcode == 8'hC5) begin
            gpr[modrm[5:3]]            <= target_ip;
            seg[opcode[0] ? 2'd3 : 2'd0] <= memory_result;
            `I186_FINISH
          end else begin
            target_cs <= memory_result;
            if (modrm[5:3] == 3'd3) `I186_PUSH(seg[1], CALL_PUSH_IP)
            else state <= TRANSFER;
          end
        end

        CALL_PUSH_IP: `I186_PUSH(ip, TRANSFER)

        TRANSFER: begin
          ip         <= target_ip;
          seg[1]     <= target_cs;
          redirect_o <= 1'b1;
          `I186_FINISH
        end

        RET_IP: begin
          target_ip <= memory_result;
          if (opcode == 8'hCA || opcode == 8'hCB || opcode == 8'hCF) begin
            `I186_POP(RET_CS)
          end else begin
            ip <= memory_result;
            if (opcode == 8'hC2) gpr[4] <= gpr[4] + immediate[15:0];
            redirect_o <= 1'b1;
            `I186_FINISH
          end
        end

        RET_CS: begin
          seg[1] <= memory_result;
          if (opcode == 8'hCF) begin
            `I186_POP(RET_FLAGS)
          end else begin
            ip <= target_ip;
            if (opcode == 8'hCA) gpr[4] <= gpr[4] + immediate[15:0];
            redirect_o <= 1'b1;
            `I186_FINISH
          end
        end

        RET_FLAGS: begin
          flags       <= (memory_result & 16'h0FD5) | 16'hF002;
          ip          <= target_ip;
          mask_shadow <= 1'b1;
          redirect_o  <= 1'b1;
          `I186_FINISH
        end

        IRQ_FIRST: begin
          transfer_addr   <= 20'd0;
          transfer_be     <= 2'b11;
          transfer_data   <= 16'd0;
          transfer_write  <= 1'b0;
          transfer_fetch  <= 1'b0;
          transfer_first  <= 1'b0;
          transfer_io     <= 1'b0;
          transfer_intack <= 1'b1;
          continuation    <= IRQ_SECOND;
          state           <= BUS;
        end

        IRQ_SECOND: begin
          transfer_addr   <= 20'd0;
          transfer_be     <= 2'b01;
          transfer_data   <= 16'd0;
          transfer_write  <= 1'b0;
          transfer_fetch  <= 1'b0;
          transfer_first  <= 1'b0;
          transfer_io     <= 1'b0;
          transfer_intack <= 1'b1;
          continuation    <= IRQ_VECTOR;
          state           <= BUS;
        end

        IRQ_VECTOR: begin
          vector_number    <= read_byte;
          acknowledge_lock <= 1'b0;
          intack_pulse_o   <= 1'b1;
          state            <= INT_START;
        end

        INT_START:    state <= INT_READ_IP;
        INT_READ_IP:  `I186_MEM(3'd4, {6'b0, vector_number, 2'b00}, 1'b0, 1'b1, 16'd0, INT_READ_CS, 1'b0)
        INT_READ_CS: begin
          target_ip <= memory_result;
          `I186_MEM(3'd4, {6'b0, vector_number, 2'b00} + 16'd2, 1'b0, 1'b1, 16'd0, INT_SAVE_FLAGS, 1'b0)
        end
        INT_SAVE_FLAGS: begin
          target_cs <= memory_result;
          `I186_PUSH(flags_o, INT_PUSH_CS)
          flags[9:8] <= 2'b00;
        end
        INT_PUSH_CS: `I186_PUSH(seg[1], INT_PUSH_IP)
        INT_PUSH_IP: `I186_PUSH(interrupt_return_ip, INT_DONE)
        INT_DONE: begin
          ip               <= target_ip;
          seg[1]           <= target_cs;
          mask_shadow      <= 1'b0;
          all_shadow       <= 1'b0;
          lock_armed       <= 1'b0;
          lock_data_active <= 1'b0;
          interrupt_entry  <= 1'b0;
          state            <= BOUNDARY;
          redirect_o       <= 1'b1;
          if (interrupt_instruction) begin
            retire_o     <= 1'b1;
            trap_pending <= tf_start;
          end
        end

        STRING_START: begin
          if (repeat_kind != 2'd0 && gpr[1] == 16'd0) begin
            `I186_FINISH
          end else case (opcode)
            8'h6C, 8'h6D: `I186_MEM(3'd4, gpr[2], 1'b0, wide, 16'd0, STRING_SOURCE, 1'b1)
            8'h6E, 8'h6F,
            8'hA4, 8'hA5, 8'hA6, 8'hA7, 8'hAC, 8'hAD:
              `I186_MEM({1'b0, override_valid ? override_seg : 2'd3}, gpr[6], 1'b0, wide, 16'd0, STRING_SOURCE, 1'b0)
            8'hAA, 8'hAB:
              `I186_MEM(3'd0, gpr[7], 1'b1, wide, get_register(3'd0, wide), STRING_UPDATE, 1'b0)
            8'hAE, 8'hAF:
              `I186_MEM(3'd0, gpr[7], 1'b0, wide, 16'd0, STRING_COMPARE, 1'b0)
            default: state <= FAULT;
          endcase
        end

        STRING_SOURCE: begin
          case (opcode)
            8'h6C, 8'h6D, 8'hA4, 8'hA5:
              `I186_MEM(3'd0, gpr[7], 1'b1, wide, memory_result, STRING_UPDATE, 1'b0)
            8'h6E, 8'h6F:
              `I186_MEM(3'd4, gpr[2], 1'b1, wide, memory_result, STRING_UPDATE, 1'b1)
            8'hA6, 8'hA7: begin
              string_source <= memory_result;
              `I186_MEM(3'd0, gpr[7], 1'b0, wide, 16'd0, STRING_COMPARE, 1'b0)
            end
            8'hAC, 8'hAD: begin
              gpr[0] <= merged_register(gpr[0], 1'b0, wide, memory_result);
              state  <= STRING_UPDATE;
            end
            default: state <= FAULT;
          endcase
        end

        STRING_COMPARE: begin
          flags <= alu_flags;
          state <= STRING_UPDATE;
        end

        STRING_UPDATE: begin
          if (opcode == 8'h6E || opcode == 8'h6F ||
              opcode == 8'hA4 || opcode == 8'hA5 || opcode == 8'hA6 ||
              opcode == 8'hA7 || opcode == 8'hAC || opcode == 8'hAD) begin
            gpr[6] <= flags[10] ? (gpr[6] - string_step) : (gpr[6] + string_step);
          end
          if (opcode == 8'h6C || opcode == 8'h6D ||
              (opcode >= 8'hA4 && opcode != 8'hAC && opcode != 8'hAD)) begin
            gpr[7] <= flags[10] ? (gpr[7] - string_step) : (gpr[7] + string_step);
          end
          if (repeat_kind != 2'd0) gpr[1] <= gpr[1] - 16'd1;

          if (string_more) begin
            if ((nmi_pending || (intr_i && flags[9] && !instruction_mask_shadow) || tf_start) &&
                !instruction_all_shadow) begin
              // Intel 80186 saves the IP pointing to the first prefix byte of the repeated string.
              ip               <= instruction_ip;
              trap_pending     <= tf_start;
              lock_armed       <= 1'b0;
              lock_data_active <= 1'b0;
              redirect_o       <= 1'b1;
              intr_committed   <= intr_i && flags[9] && !instruction_mask_shadow;
              state            <= BOUNDARY;
            end else begin
              state <= STRING_START;
            end
          end else begin
            `I186_FINISH
          end
        end

        WAITING: begin
          if (!test_n_i) begin
            `I186_FINISH
          end else if (wait_count == 3'd4) begin
            wait_count <= 3'd0;
            if (nmi_pending || (intr_i && flags[9])) begin
              ip               <= instruction_ip;
              lock_armed       <= 1'b0;
              lock_data_active <= 1'b0;
              redirect_o       <= 1'b1;
              intr_committed   <= intr_i && flags[9];
              state            <= BOUNDARY;
            end
          end else begin
            wait_count <= wait_count + 3'd1;
          end
        end

        HALTED: begin
          if (nmi_pending || (intr_i && flags[9]) || trap_pending) begin
            intr_committed <= intr_i && flags[9];
            state          <= BOUNDARY;
          end
        end

        DIVIDE: if (divide_done) begin
          if (opcode == 8'hD4) begin
            gpr[0] <= decimal_ax;
            flags  <= decimal_flags;
            `I186_FINISH
          end else if (divide_error) begin
            `I186_INT(VEC_DE, ip, 1'b1)
          end else begin
            if (repeat_kind != 2'd0 && modrm[5:3] == 3'd7)
              gpr[0] <= wide ? (16'd0 - mul_ax) : {mul_ax[15:8], 8'(0 - mul_ax[7:0])};
            else
              gpr[0] <= mul_ax;
            if (wide) gpr[2] <= mul_dx;
            `I186_FINISH
          end
        end

        FAULT: begin
          lock_armed       <= 1'b0;
          lock_data_active <= 1'b0;
        end

        default: state <= FAULT;
      endcase
    end
  end

  /* verilator lint_off UNUSEDSIGNAL */
  logic unused_transfer_addr0;
  assign unused_transfer_addr0 = transfer_addr[0];
  /* verilator lint_on UNUSEDSIGNAL */

`ifdef FORMAL
  logic past_valid = 1'b0;
  always_ff @(posedge clk) begin
    past_valid <= 1'b1;
    if (!past_valid) assume (!rst_n);
    if (past_valid && !$past(rst_n)) begin
      assert (ip_o == 16'h0000);
      assert (seg[1] == 16'hFFFF);
      assert (flags_o == 16'hF002);
      assert (!halted_o && !fault_o && !bus_req_o);
    end
    if (past_valid && rst_n && $past(rst_n) && clk_en && $past(clk_en)) begin
      if ($past(bus_req_o && !bus_ready_i && !hlda_i)) begin
        if (!hlda_i) assert (bus_req_o);
        assert ($stable({bus_addr_o, bus_be_o, bus_write_o, bus_wdata_o, bus_fetch_o, bus_io_o, bus_intack_o}));
      end
      if ($past(fault_o)) assert (fault_o && !bus_req_o && !retire_o);
    end
    if (rst_n) assert (flags_o[15:12] == 4'hF);
    cover (past_valid && rst_n && retire_o);
    cover (past_valid && rst_n && state == PUSHA_EXEC && pusha_step == 3'd1);
    cover (past_valid && rst_n && state == POPA_EXEC && popa_step == 3'd1);
    cover (past_valid && rst_n && opcode == 8'hC8 && state == ENTER_AFTER_BP);
    cover (past_valid && rst_n && opcode == 8'hC9 && retire_o);
    cover (past_valid && rst_n && interrupt_entry && vector_number == VEC_BR);
    cover (past_valid && rst_n && interrupt_entry && vector_number == VEC_UD);
    cover (past_valid && rst_n && interrupt_entry && vector_number == VEC_NM);
  end
`endif
endmodule
`undef I186_SEG
`undef I186_PHYS
`undef I186_MEM
`undef I186_PUSH
`undef I186_POP
`undef I186_IMM
`undef I186_INT
`undef I186_FINISH
