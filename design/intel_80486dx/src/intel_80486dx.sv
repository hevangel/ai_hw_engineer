// Intel i486DX fetch, D1 decode, D2 address generation, EX, and WB.
module intel_80486dx #(
    parameter logic [7:0] STEPPING = 8'h00,
    // Cyrix 5x86 behaviour: a second address-calculation stage, branch
    // prediction, more instructions and load bypassing. The default is the i486.
    parameter bit CX5X86 = 1'b0
) (
    input  logic         clk,
    input  logic         rst_n,

    output logic         fetch_valid,
    output logic [31:0]  fetch_addr,
    input  logic         fetch_ready,
    input  logic         fetch_fault, fetch_fault_present,
    input  logic [31:0]  fetch_rdata,

    output logic         data_valid,
    output logic         data_write,
    output logic         data_probe, data_user, user_mode,
    output logic [31:0]  data_addr,
    output logic [2:0]   data_size,
    output logic [31:0]  data_wdata,
    output logic         data_lock,      // from a locked read to the end of its write
    input  logic         data_ready,
    input  logic         data_fault,
    input  logic         data_walk_fault,
    input  logic         data_fault_present,
    input  logic [31:0]  fault_address,
    input  logic [31:0]  data_rdata,

    output logic         io_valid,
    output logic         io_write,
    output logic [15:0]  io_port,
    output logic [2:0]   io_size,
    output logic [31:0]  io_wdata,
    input  logic         io_ready,
    input  logic [31:0]  io_rdata,

    input  logic         intr,
    output logic         irq_request,
    input  logic         irq_ready,
    input  logic [7:0]   irq_vector,

    output logic         ferr_n,     // unmasked numeric error pending
    input  logic         ignne_n,    // low: ignore numeric errors while CR0.NE is clear

    output logic         retire,
    output logic [31:0]  retire_ip,
    output logic         halted,
    output logic         unsupported,
    output logic         agi_stall,
    output logic [31:0]  eip,
    output logic [15:0]  cs,
    output logic [31:0]  eflags,
    output logic [31:0]  cr0,
    output logic [31:0]  cr2, cr3,
    output logic [31:0]  idtr_base,
    output logic [15:0]  idtr_limit,
    output logic [15:0]  ldtr, tr,
    output logic [31:0]  ldtr_base, ldtr_limit, tr_base, tr_limit,
    output logic         invalidate_translation,
    output logic         flush_cache,  // INVD and WBINVD
    output logic [255:0] registers,

    /* verilator lint_off UNUSEDSIGNAL */
    // Used only with CX5X86. Control: 0 return stack, 1 BTB, 2 loop buffer,
    // 3 load/store serialize, 4 CPUID enable, 5 lock CR0.NW, 6 the cache is
    // still flushing, so nothing new may execute.
    input  logic [6:0]   cx_ctl,
    input  logic [31:0]  cx_signature,          // EDX after reset and CPUID EAX
    input  logic         cx_line_valid,         // the whole line of this fetch
    input  logic [127:0] cx_line,
    output logic         cx_flush_writeback,    // the flush is WBINVD
    // 0 branch predicted right, 1 predicted wrong, 2 unpredicted redirect,
    // 3 loop-buffer reuse.
    output logic [3:0]   cx_events
    /* verilator lint_on UNUSEDSIGNAL */
);
    typedef enum logic [6:0] {
        INVALID, NOP, MOV_IMM, MOV_REG, LOAD, STORE, ADD, XOR_OP,
        JMP_NEAR, JMP_FAR, HALT, READ_CR0, WRITE_CR0, IO_IN, IO_OUT,
        LOAD_SEG, LGDT, OR_OP, CMP_OP, JCC, CLI, STI, CLD, LOAD_POINTER, STOS, CALL_NEAR, SUB, STD, PUSH, POP, RET_NEAR, LEA, INC, DEC, AND_OP, TEST_OP, PUSHF, POPF, READ_SEG, CMP_MEM, MOVS,
        MOV_EXTEND, CLTS, FPU, WAIT_FPU, PUSH_SEG, POP_SEG, READ_CR3, WRITE_CR3,
        SHIFT, LIDT, LLDT, LOOP_BRANCH, NOT_OP, NEG, INT_REAL, IRET_REAL,
        RET_FAR, LODS, SCAS, ADC, SBB, MUL, IMUL_IMMEDIATE, LTR, BIT_OP, LEAVE, PUSHA, POPA, XCHG, CALL_FAR, IMUL, DIV, SIGN_EXTEND, INS, OUTS, IRQ_GATE, IRET_PROT, READ_DR, WRITE_DR, CARRY_FLAG, BIT_SCAN, CMPS, READ_CR2, WRITE_CR2, JMP_FAR_MEM, XLAT, TASK_JMP, LAHF, SAHF, SETCC, SMSW, LMSW, ENTER, FETCH_FAULT, SGDT, SIDT, CALL_PROT, RET_FAR_PROT, QUERY_DESC, RAISE_UD, JMP_FAR_PROT,
        RAISE_GP, ARPL, INTO, INVLPG, CACHE_FLUSH, BSWAP, XADD, CMPXCHG, CPUID_OP, DECIMAL, BOUND_OP
    } operation_t;

    typedef struct packed {
        operation_t op;
        logic operand32, address32, byte_op, high_src, high_dst, immediate_src, memory_destination, memory_source;
        logic [2:0] src, dst, base, index, memory_segment;
        logic writes_reg, uses_base, uses_index, repeat_string, locked;
        logic [1:0] scale;
        logic [31:0] displacement, immediate, ip, next_ip;
        logic [15:0] segment;
        logic predicted;
        logic [31:0] predicted_ip;
    } decoded_t;

    typedef struct packed {
        operation_t op;
        logic operand32, address32, writes_reg, byte_op, high_dst, repeat_string, memory_destination, memory_source, hardware_irq;
        logic locked;                 // LOCK prefix, or XCHG with memory
        logic [2:0] dst;
        logic [31:0] source, destination, address, ip, next_ip, auxiliary;
        logic has_error;
        logic exception, resume;      // delivery of an exception; RF in its flags image
        logic [7:0] vector;
        logic single_step;            // TF was set when the instruction started
        logic [3:0] code_break;       // instruction breakpoints at its first byte
        logic [15:0] segment, string_port;
        logic [2:0] memory_segment;
        logic predicted;
        logic [31:0] predicted_ip;
    } execute_t;

    typedef struct packed {
        operation_t op;
        logic writes_reg, writes_flags, writes_secondary, hardware_irq;
        logic [2:0] dst, secondary_dst;
        logic [31:0] result, flags, ip, next_ip, secondary_result;
        logic [15:0] segment;
    } writeback_t;

    logic [31:0] gpr [8];
    logic [31:0] debug_register [8];
    logic [31:0] fetch_ip, cs_base, gdtr_base;
    logic task_jump, task_active, task_done, task_invalid, task_valid, task_write;
    logic task_committed, task_unsupported, task_trap, task_commit, task_nested, task_return;
    logic [7:0] task_vector;
    logic [15:0] task_error;
    logic [191:0] task_limits;
    logic [47:0] task_accesses;
    logic [5:0] task_wide;
    logic tr_32bit;
    logic task_enter, task_load_cr3, task_cr3_ready, task_code32, task_stack32;
    // A real-mode CS value retains its low bits when CR0.PE is first set.
    logic [1:0] cpl;
    logic [31:0] task_address, task_wdata, task_cr3, task_ip, task_flags;
    logic [31:0] task_tss_base, task_tss_limit, task_ldt_base, task_ldt_limit;
    logic [15:0] task_tr, task_ldtr;
    logic [2:0] task_size;
    logic [95:0] task_source_selectors, task_selectors;
    logic [191:0] task_bases;
    logic [255:0] task_gpr;
    // Hidden segment state. Index 1 of the limit and access arrays is CS, whose
    // base and size are cs_base and code32. An access byte of zero is unusable.
    logic [31:0] segment_base [6], segment_limit [6];
    logic [7:0] segment_access [6];
    logic segment_wide [6];
    logic [15:0] segment_selector [6];
    logic [15:0] gdtr_limit, pending_limit;
    logic code32, stack32;
    logic [1:0] read_step;
    logic [2:0] stack_all_step;
    logic stack_all, stack_all_access, stack_all_advance;
    logic [31:0] stack_all_offset, stack_all_final;
    logic [31:0] popa_value [8];
    logic [31:0] popa_eax;
    logic [31:0] pointer_offset;
    logic [15:0] pointer_selector, descriptor_selector;
    logic [31:0] pending_descriptor_high, new_segment_limit;
    logic [7:0] descriptor_base_high, descriptor_base_middle;
    logic [3:0] descriptor_limit_high;
    logic descriptor_granular;
    logic final_read, pointer_read, task_descriptor, null_ldt, set_busy;
    logic [15:0] descriptor_base_low;
    logic [31:0] new_segment_base;
    logic [4:0] condition_flags;
    logic [15:0] descriptor_offset;
    logic descriptor_read, sequenced_operand, bad_selector, bad_descriptor, bad_segment_type;
    logic [31:0] request_address;
    logic [2:0] request_size;
    logic [3:0] alu_op;
    logic string_op, string_access, string_write, string_source_read, string_read_once;
    logic scan_enabled, scan_repeat, scan_more, cmps_source, cmps_target;
    logic string_port_in, string_port_out, string_port_transfer, ins_probe;
    logic [15:0] d2_port;
    logic direction, push_stack, pop_stack, push_operand_read, indirect_near, indirect_read;
    logic pop_memory, pop_operand_read, pop_operand_write;
    logic rmw_access, rmw_read, loop_taken;
    logic real_transfer, real_write, real_final, bad_vector, far_pointer_read;
    logic interrupt_shadow, irq_pending, irq_accept, protected_irq, deliver_fault;
    logic gate_active, gate_done, gate_invalid, gate_valid, gate_writing;
    logic [7:0] gate_vector, gate_cs_access, gate_ss_access;
    logic [15:0] gate_error;
    logic [31:0] gate_cs_limit, gate_ss_limit;
    logic gate_task_target;
    logic [63:0] returned_vm_segments;
    logic [31:0] gate_address, gate_wdata, gate_ip, gate_flags, gate_esp, gate_cs_base, gate_ss_base;
    logic [15:0] gate_cs, gate_ss;
    logic [2:0] gate_size;
    logic gate_change_stack, gate_code32, gate_stack32, gate_current_stack;
    logic segment_store, control_operand_store, table_operand;
    logic [15:0] segment_value;
    logic [15:0] real_stack_offset, real_stack_final, transfer_cs;
    logic [9:0] real_vector_offset;
    logic [63:0] rmw_result;
    logic [31:0] loop_count;
    logic [95:0] shift_result;
    logic [31:0] shift_destination;
    logic [1:0] shift_width;
    logic [31:0] string_source_index, string_read_value, architectural_flags;
    logic [31:0] popf_mask;
    logic vm86, protected_segments;
    // Fault detection. An early fault needs no reply from memory and holds back
    // the request. The other faults arrive with the last reply.
    logic early_fault, late_fault, shutdown, ex_ready, request_write, request_checked;
    logic [7:0] early_vector, late_vector, fault_vector;
    logic [15:0] early_error, late_error, fault_error;
    logic undefined_mode, privileged, iopl_sensitive, debug_locked, selector_phase, load_fault;
    logic [7:0] load_vector;
    logic [15:0] load_error;
    logic [2:0] request_segment;
    logic [31:0] check_offset, request_base;
    logic [32:0] check_last;
    logic [6:0] check_size;
    logic check_active, check_write, limit_fault, type_fault, misaligned;
    logic [2:0] align_mask;
    logic near_branch, near_fault, return_fault;
    logic [31:0] branch_target;
    logic arpl_adjusts;
    // Debug traps wait for the pipeline to empty, like external interrupts.
    logic debug_pending, debug_accept, trap_now, string_break, string_more;
    logic [3:0] data_hits, pending_hits;
    logic buffer_ready;
    logic [6:0] fpu_bytes;
    logic fpu_store, fpu_probe, fpu_check;
    typedef enum logic [1:0] {IO_BITMAP_BASE, IO_BITMAP_BITS, IO_ALLOWED, IO_DENIED} io_check_state_t;
    io_check_state_t io_check_state;
    logic io_check_needed, io_check_pending, io_bitmap_read, io_bitmap_outside;
    logic [15:0] io_bitmap_base, io_bitmap_mask;
    logic [31:0] io_bitmap_offset;
    logic string_active;
    logic load_segment, segment_operand_read, null_data_segment;
    logic segment_query, query_operand_read, query_type_valid, query_match;
    logic fpu_valid, fpu_ready, fpu_started, fpu_done, fpu_unsupported, fpu_exception, fpu_blocked, fpu_unavailable;
    logic fpu_control, fpu_error, fpu_frozen, fpu_yield, deliver_mf;
    logic [31:0] fpu_segment_base;
    logic [15:0] fpu_operand_selector;
    logic fpu_mem_valid, fpu_mem_write, fpu_ax_write;
    logic [15:0] fpu_ax;
    logic [31:0] fpu_mem_address, request_wdata;
    logic [7:0] fpu_mem_wdata;
    logic [31:0] string_index, string_remaining, stack_pointer, next_ip;
    logic [31:0] d2_auxiliary, d2_string_base, extended_move;
    logic [15:0] extend_source;
    logic [31:0] d2_multiplier;
    logic [63:0] product;
    logic [31:0] factor_a, factor_b;
    logic multiply_overflow;
    logic divide_read, divide_started, divide_start, divide_done, divide_bad;
    logic dividend_negative, divisor_negative, quotient_negative;
    logic [63:0] dividend_value, dividend_magnitude, quotient_magnitude, quotient_limit;
    logic [31:0] divisor_value, divisor_magnitude, remainder_magnitude, quotient_value, remainder_value;
    logic [4:0] bit_index;
    logic [31:0] bit_mask, bit_old, bit_modified, scan_source, scan_index;
    logic signed [31:0] d2_bit_index;
    logic [127:0] window;
    logic [5:0] queued_bytes;
    logic [4:0] consume;
    logic [4:0] length;
    logic [7:0] opcode;
    logic operand32, address32, two_byte, has_modrm, too_long;
    logic lock_prefix;
    logic [1:0] rep_prefix, modrm_mode, scale;
    logic [2:0] reg_field, rm_field, base_reg, index_reg;
    logic base_valid, index_valid;
    logic [31:0] displacement, immediate;
    logic [15:0] immediate2;
    logic seg_override, default_ss;
    logic [2:0] override_segment;
    logic [3:0] unused_prefix_len;

    decoded_t decode, d1;
    execute_t ex;
    writeback_t wb, ex_result;
    logic d1_valid, ex_valid, wb_valid;
    logic memory_op, ex_done, ex_writes, control_retire, redirect, stop_fetch;
    logic data_request_ready, write_buffer_empty, serializing, bad_cr0, drain_fetch;
    logic advance_d1, accept_decode, fetch_blocked, blocked_present, decode_incomplete, bad_data;
    logic [31:0] redirect_addr, d2_address, d2_source, d2_destination;
    logic [63:0] alu_result;

    // Cyrix: the AC2 register, the instruction entering EX, and prediction.
    decoded_t ac2;
    /* verilator lint_off UNUSEDSIGNAL */
    decoded_t iss;                 // the address fields were used in AC1
    /* verilator lint_on UNUSEDSIGNAL */
    logic ac2_valid, issue, iss_valid, flow_stall, cx_predict, bp_predict, load_bypassed, loop_reused;
    logic [31:0] ac2_address, iss_address, bp_target, load_data, forward_data, d1_index_source;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [31:0] d1_al;
    /* verilator lint_on UNUSEDSIGNAL */
    logic cx_equal, decimal_divide, bound_fault, fast_stack;
    /* verilator lint_off UNUSEDSIGNAL */
    logic [63:0] cx_compare;
    /* verilator lint_on UNUSEDSIGNAL */
    logic [31:0] cx_old, decimal_result, decimal_flags;

    assign load_data = CX5X86 && load_bypassed ? forward_data : data_rdata;
    assign registers = {gpr[7], gpr[6], gpr[5], gpr[4], gpr[3], gpr[2], gpr[1], gpr[0]};

    if (!CX5X86) begin : sequential_queue
        intel_80486dx_prefetch prefetch (
            .enable(rst_n && !halted && !unsupported && !stop_fetch && !drain_fetch),
            .*
        );
        assign loop_reused = 1'b0;
    end else begin : cyrix_buffer
        cyrix_cx5x86_prefetch prefetch (
            .enable(rst_n && !halted && !unsupported && !stop_fetch && !drain_fetch),
            .loop_enable(cx_ctl[2]), .near_redirect(near_branch || ex.op == RET_NEAR),
            .predict(cx_predict), .predict_addr(cs_base + bp_target), .reused(loop_reused),
            .store_valid(data_valid && data_write), .store_addr(data_addr),
            .line_valid(cx_line_valid), .line(cx_line), .*
        );
    end

    // D1 determines instruction format. D2 reads registers and forms the
    // effective address independently of the execute-stage arithmetic.
    intel_80386_decode #(.I486_PROFILE(1'b1)) format_decode (
        .window_i(window), .code32_i(code32), .prefix_len_o(unused_prefix_len),
        .seg_override_o(seg_override), .seg_o(override_segment),
        .opsize32_o(operand32), .addrsize32_o(address32), .lock_o(lock_prefix),
        .rep_o(rep_prefix), .two_byte_o(two_byte), .opcode_o(opcode),
        .has_modrm_o(has_modrm), .mod_o(modrm_mode), .reg_o(reg_field), .rm_o(rm_field),
        .base_valid_o(base_valid), .base_o(base_reg), .index_valid_o(index_valid),
        .index_o(index_reg), .scale_o(scale), .disp_o(displacement),
        .default_ss_o(default_ss), .imm1_o(immediate), .imm2_o(immediate2),
        .length_o(length), .too_long_o(too_long)
    );

    assign vm86 = architectural_flags[17];
    assign protected_segments = cr0[0] && !vm86;

    always_comb begin
        decode = '0;
        decode.operand32 = operand32;
        decode.address32 = address32;
        decode.ip = fetch_ip;
        // EIP does not wrap at 64 KiB: the CS limit check stops it there.
        decode.next_ip = fetch_ip + 32'(length);
        decode.memory_segment = seg_override ? override_segment : (default_ss ? 3'd2 : 3'd3);
        decode.segment = immediate2;
        decode.immediate = immediate;
        decode.displacement = displacement;
        decode.base = base_reg;
        decode.index = index_reg;
        decode.scale = scale;
        decode.uses_base = base_valid;
        decode.uses_index = index_valid;
        if (too_long) begin
            decode.op = RAISE_GP;
        end else if (two_byte && opcode == 8'hff) begin
            decode.op = RAISE_UD;
        end else if (two_byte && rep_prefix == 0 && (opcode == 8'h08 || opcode == 8'h09)) begin
            // The cache is write-through, so INVD and WBINVD do the same.
            decode.op = CACHE_FLUSH;
        end else if (two_byte && rep_prefix == 0 && opcode == 8'h01 && reg_field == 3'd7) begin
            decode.op = modrm_mode == 2'b11 ? RAISE_UD : INVLPG;
        end else if (two_byte && rep_prefix == 0 && opcode == 8'h00 && reg_field[2:1] == 2'b00) begin
            // SLDT and STR use the selector codes after GS.
            decode.op = READ_SEG;
            decode.dst = rm_field;
            decode.segment = {13'b0, 2'b11, reg_field[0]};
            decode.memory_destination = modrm_mode != 2'b11;
            decode.writes_reg = !decode.memory_destination;
        end else if (two_byte && rep_prefix == 0 && opcode == 8'h00 && reg_field[2:1] == 2'b01 &&
                     modrm_mode != 2'b11 && !protected_segments) begin
            decode.op = RAISE_UD;
        end else if (two_byte && !too_long && rep_prefix == 0 && opcode[7:4] == 4'h9) begin
            decode.op = SETCC;
            decode.segment = {12'b0, opcode[3:0]};
            decode.byte_op = 1'b1;
            decode.memory_destination = modrm_mode != 2'b11;
            decode.dst = {1'b0, rm_field[1:0]};
            decode.high_dst = rm_field[2];
            decode.writes_reg = !decode.memory_destination;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     opcode == 8'h01 && (reg_field == 4 || reg_field == 6)) begin
            decode.op = reg_field[1] ? LMSW : SMSW;
            decode.operand32 = 1'b0;
            decode.src = rm_field;
            decode.dst = rm_field;
            decode.memory_destination = modrm_mode != 2'b11 && !reg_field[1];
            decode.memory_source = modrm_mode != 2'b11 && reg_field[1];
            decode.writes_reg = modrm_mode == 2'b11 && !reg_field[1];
        end else if (two_byte && !too_long && rep_prefix == 0 &&
            (opcode == 8'ha0 || opcode == 8'ha1 || opcode == 8'ha8 || opcode == 8'ha9)) begin
            decode.op = opcode[0] ? POP_SEG : PUSH_SEG;
            decode.segment = opcode[3] ? 16'd5 : 16'd4;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     (opcode == 8'h21 || opcode == 8'h23) && modrm_mode == 2'b11) begin
            decode.op = opcode[1] ? WRITE_DR : READ_DR;
            decode.segment = (reg_field[2:1] == 2'b10) ? 16'({2'b11, reg_field[0]}) : 16'(reg_field);
            decode.src = rm_field;
            decode.dst = rm_field;
            decode.writes_reg = !opcode[1];
            decode.operand32 = 1'b1;
        end else if (two_byte && !too_long && rep_prefix == 0 && opcode == 8'h06) begin
            decode.op = CLTS;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     (opcode == 8'ha3 || opcode == 8'hab || opcode == 8'hb3 ||
                      opcode == 8'hbb || (opcode == 8'hba && reg_field[2]))) begin
            decode.op = BIT_OP;
            decode.src = reg_field;
            decode.dst = rm_field;
            decode.segment = {14'b0, opcode == 8'hba ? reg_field[1:0] : opcode[4:3]};
            decode.immediate_src = opcode == 8'hba;
            decode.memory_destination = modrm_mode != 2'b11;
            decode.writes_reg = !decode.memory_destination && decode.segment[1:0] != 0;
        end else if (two_byte && !too_long && rep_prefix == 0 && opcode[7:4] == 4'h8) begin
            decode.op = JCC;
            decode.segment = 16'(opcode[3:0]);
            decode.immediate = decode.next_ip;
            decode.next_ip += operand32 ? immediate : {{16{immediate[15]}}, immediate[15:0]};
            if (!operand32) decode.next_ip[31:16] = 0;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
            opcode == 8'h01 && !reg_field[2] && modrm_mode != 2'b11) begin
            decode.op = reg_field[1] ? (reg_field[0] ? LIDT : LGDT) : (reg_field[0] ? SIDT : SGDT);
            decode.memory_destination = !reg_field[1];
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     (opcode == 8'h02 || opcode == 8'h03 ||
                      (opcode == 8'h00 && (reg_field == 3'd4 || reg_field == 3'd5)))) begin
            decode.op = QUERY_DESC;
            decode.segment = {14'b0, opcode == 8'h00, opcode == 8'h00 ? reg_field[0] : opcode[0]};
            decode.src = rm_field;
            decode.dst = reg_field;
            decode.memory_source = modrm_mode != 2'b11;
            decode.writes_reg = opcode != 8'h00;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     opcode == 8'h00 && (reg_field == 3'd2 || reg_field == 3'd3) &&
                     modrm_mode == 2'b11) begin
            decode.op = reg_field[0] ? LTR : LLDT;
            decode.src = rm_field;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     (opcode == 8'hb2 || opcode == 8'hb4 || opcode == 8'hb5) &&
                     modrm_mode != 2'b11) begin
            decode.op = LOAD_POINTER;
            decode.segment = 16'(opcode[2:0]);
            decode.dst = reg_field;
            decode.writes_reg = 1'b1;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     (opcode == 8'hbc || opcode == 8'hbd)) begin
            decode.op = BIT_SCAN;
            decode.segment = 16'(opcode[0]);
            decode.src = rm_field;
            decode.dst = reg_field;
            decode.memory_source = modrm_mode != 2'b11;
            decode.writes_reg = 1'b1;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     (opcode == 8'ha4 || opcode == 8'ha5 || opcode == 8'hac || opcode == 8'had)) begin
            decode.op = SHIFT;
            decode.src = reg_field;
            decode.dst = rm_field;
            decode.memory_destination = modrm_mode != 2'b11;
            decode.writes_reg = !decode.memory_destination;
            // Double shift, with direction and count source above the ordinary shift kind.
            decode.segment[5:3] = {opcode[0], !opcode[3], 1'b1};
        end else if (two_byte && !too_long && rep_prefix == 0 && opcode == 8'haf) begin
            decode.op = IMUL;
            decode.src = rm_field;
            decode.dst = reg_field;
            decode.memory_source = modrm_mode != 2'b11;
            decode.writes_reg = 1'b1;
        end else if (two_byte && !too_long && rep_prefix == 0 &&
                     (opcode == 8'hb6 || opcode == 8'hb7 || opcode == 8'hbe || opcode == 8'hbf)) begin
            decode.op = MOV_EXTEND;
            decode.dst = reg_field;
            decode.src = opcode[0] ? rm_field : {1'b0, rm_field[1:0]};
            decode.high_src = !opcode[0] && rm_field[2];
            decode.memory_source = modrm_mode != 2'b11;
            decode.segment = {14'b0, opcode[3], opcode[0]};
            decode.writes_reg = 1'b1;
        end else if (!two_byte && !too_long &&
                     (opcode == 8'ha4 || opcode == 8'ha5 || opcode == 8'haa || opcode == 8'hab) &&
                     (rep_prefix == 0 || rep_prefix == 2 || rep_prefix == 3)) begin
            decode.op = opcode[3] ? STOS : MOVS;
            decode.byte_op = !opcode[0];
            decode.repeat_string = rep_prefix != 0;
        end else if (two_byte && !too_long && !seg_override && rep_prefix == 0 &&
            modrm_mode == 2'b11 && (reg_field == 0 || reg_field == 2 || reg_field == 3)) begin
            case (opcode)
                8'h20: begin
                    decode.op = reg_field == 0 ? READ_CR0 : reg_field == 2 ? READ_CR2 : READ_CR3;
                    decode.operand32 = 1'b1;
                    decode.dst = rm_field;
                    decode.writes_reg = 1'b1;
                end
                8'h22: begin
                    decode.op = reg_field == 0 ? WRITE_CR0 : reg_field == 2 ? WRITE_CR2 : WRITE_CR3;
                    decode.operand32 = 1'b1;
                    decode.src = rm_field;
                end
                default: ;
            endcase
        end else if (!two_byte && !too_long && opcode[7:2] == 6'b011011 &&
                     (rep_prefix == 0 || rep_prefix == 2 || rep_prefix == 3)) begin
            decode.op = opcode[1] ? OUTS : INS;
            decode.byte_op = !opcode[0];
            decode.repeat_string = rep_prefix != 0;
        end else if (!two_byte && !too_long &&
                     (opcode == 8'ha6 || opcode == 8'ha7 || opcode == 8'hae || opcode == 8'haf)) begin
            decode.op = opcode[3] ? SCAS : CMPS;
            decode.byte_op = !opcode[0];
            decode.repeat_string = rep_prefix != 0;
            decode.segment = 16'(rep_prefix[0]);
            if (opcode[3]) decode.memory_segment = 3'd0;
        end else if (!two_byte && !too_long && rep_prefix == 0) begin
            casez (opcode)
                8'h9e, 8'h9f: begin
                    decode.op = opcode[0] ? LAHF : SAHF;
                    decode.byte_op = 1'b1;
                    decode.high_src = !opcode[0];
                    decode.high_dst = opcode[0];
                    decode.writes_reg = opcode[0];
                end
                8'hd7: begin
                    decode.op = XLAT;
                    decode.byte_op = 1'b1;
                    decode.writes_reg = 1'b1;
                    decode.uses_base = 1'b1;
                    decode.base = 3'd3;
                    decode.displacement = 32'b0;
                end
                8'hac, 8'had: begin
                    decode.op = LODS;
                    decode.byte_op = !opcode[0];
                    decode.writes_reg = 1'b1;
                end
                8'b11011???: begin
                    decode.op = FPU;
                    decode.segment = {opcode, modrm_mode, reg_field, rm_field};
                    decode.writes_reg = opcode == 8'hdf && modrm_mode == 3 && reg_field == 4 && rm_field == 0;
                    if (decode.writes_reg) decode.operand32 = 1'b0;
                end
                8'h9b: decode.op = WAIT_FPU;
                8'h06, 8'h0e, 8'h16, 8'h1e: begin
                    decode.op = PUSH_SEG;
                    decode.segment = 16'(opcode[4:3]);
                end
                8'h07, 8'h17, 8'h1f: begin
                    decode.op = POP_SEG;
                    decode.segment = 16'(opcode[4:3]);
                end
                8'hf5, 8'hf8, 8'hf9: begin
                    decode.op = CARRY_FLAG;
                    decode.segment = opcode == 8'hf5 ? 16'd2 : 16'(opcode[0]);
                end
                8'hfa: decode.op = CLI;
                8'hfb: decode.op = STI;
                8'hfc: decode.op = CLD;
                8'hfd: decode.op = STD;
                8'b1011????: begin
                    decode.op = MOV_IMM;
                    decode.byte_op = !opcode[3];
                    decode.high_dst = !opcode[3] && opcode[2];
                    decode.dst = opcode[3] ? opcode[2:0] : {1'b0, opcode[1:0]};
                    decode.writes_reg = 1'b1;
                end
                8'h88, 8'h89, 8'h8a, 8'h8b: begin
                    decode.src = opcode[1] ? rm_field : reg_field;
                    decode.dst = opcode[1] ? reg_field : rm_field;
                    decode.byte_op = !opcode[0];
                    decode.high_src = decode.byte_op && decode.src[2];
                    decode.high_dst = decode.byte_op && decode.dst[2];
                    if (decode.byte_op) begin
                        decode.src[2] = 1'b0;
                        decode.dst[2] = 1'b0;
                    end
                    if (has_modrm && modrm_mode == 2'b11) begin
                        decode.op = MOV_REG;
                        decode.writes_reg = 1'b1;
                    end else if (opcode[1]) begin
                        decode.op = LOAD;
                        decode.writes_reg = 1'b1;
                    end else decode.op = STORE;
                end
                8'h8d: if (modrm_mode != 2'b11) begin
                    decode.op = LEA;
                    decode.dst = reg_field;
                    decode.writes_reg = 1'b1;
                end
                8'b0100????: begin
                    decode.op = opcode[3] ? DEC : INC;
                    decode.dst = opcode[2:0];
                    decode.immediate_src = 1'b1;
                    decode.immediate = 1;
                    decode.writes_reg = 1'b1;
                end
                8'b01010???: begin
                    decode.op = PUSH;
                    decode.src = opcode[2:0];
                end
                8'hf6, 8'hf7: begin
                    if (reg_field == 0 || reg_field == 2 || reg_field == 3) begin
                        decode.op = reg_field == 0 ? TEST_OP : reg_field == 2 ? NOT_OP : NEG;
                        decode.byte_op = !opcode[0];
                        decode.dst = decode.byte_op ? {1'b0, rm_field[1:0]} : rm_field;
                        decode.high_dst = decode.byte_op && rm_field[2] && modrm_mode == 2'b11;
                        decode.writes_reg = decode.op != TEST_OP && modrm_mode == 2'b11;
                        decode.immediate_src = decode.op == TEST_OP;
                        decode.memory_source = decode.op == TEST_OP && modrm_mode != 2'b11;
                        decode.memory_destination = decode.op != TEST_OP && modrm_mode != 2'b11;
                    end else if (reg_field[2:1] == 2'b10) begin
                        decode.op = MUL;
                        decode.memory_source = modrm_mode != 2'b11;
                        decode.segment = 16'(reg_field[0]);
                        decode.byte_op = !opcode[0];
                        decode.src = decode.byte_op ? {1'b0, rm_field[1:0]} : rm_field;
                        decode.high_src = decode.byte_op && rm_field[2];
                        decode.writes_reg = 1'b1;
                    end else if (reg_field[2:1] == 2'b11) begin
                        decode.op = DIV;
                        decode.segment = 16'(reg_field[0]);
                        decode.byte_op = !opcode[0];
                        decode.src = decode.byte_op ? {1'b0, rm_field[1:0]} : rm_field;
                        decode.high_src = decode.byte_op && rm_field[2];
                        decode.memory_destination = modrm_mode != 2'b11;
                        decode.writes_reg = 1'b1;
                    end
                end
                8'hfe, 8'hff: begin
                    if (opcode[0] && reg_field == 3'd6) begin
                        decode.op = PUSH;
                        decode.src = rm_field;
                        decode.memory_destination = modrm_mode != 2'b11;
                    end else if (opcode[0] && (reg_field == 3'd2 || reg_field == 3'd4)) begin
                        decode.op = reg_field[1] ? CALL_NEAR : JMP_NEAR;
                        decode.segment = 16'h8000;
                        decode.src = rm_field;
                        decode.memory_destination = modrm_mode != 2'b11;
                    end else if (opcode[0] && reg_field == 3'd5 &&
                                 protected_segments && modrm_mode != 2'b11) begin
                        decode.op = JMP_FAR_PROT;
                        decode.memory_destination = 1'b1;
                    end else if (opcode[0] && reg_field == 3'd5 &&
                                 !protected_segments && !operand32 && modrm_mode != 2'b11) begin
                        decode.op = JMP_FAR_MEM;
                        decode.memory_destination = 1'b1;
                    end else if (opcode[0] && reg_field == 3'd3 &&
                                 (protected_segments || !operand32) && modrm_mode != 2'b11) begin
                        decode.op = protected_segments ? CALL_PROT : CALL_FAR;
                        decode.memory_destination = 1'b1;
                    end else if (reg_field < 3'd2) begin
                        decode.op = reg_field[0] ? DEC : INC;
                        decode.byte_op = !opcode[0];
                        decode.dst = decode.byte_op ? {1'b0, rm_field[1:0]} : rm_field;
                        decode.high_dst = decode.byte_op && rm_field[2] && modrm_mode == 2'b11;
                        decode.memory_destination = modrm_mode != 2'b11;
                        decode.writes_reg = !decode.memory_destination;
                        decode.immediate_src = 1'b1;
                        decode.immediate = 1;
                    end
                end
                8'hc0, 8'hc1, 8'hd0, 8'hd1, 8'hd2, 8'hd3: begin
                    decode.op = SHIFT;
                    decode.dst = opcode[0] ? rm_field : {1'b0, rm_field[1:0]};
                    decode.byte_op = !opcode[0];
                    decode.high_dst = !opcode[0] && rm_field[2] && modrm_mode == 2'b11;
                    decode.memory_destination = modrm_mode != 2'b11;
                    decode.writes_reg = !decode.memory_destination;
                    decode.src = 3'd1;
                    decode.segment = 16'(reg_field);
                    decode.immediate_src = !opcode[4] || !opcode[1];
                    if (opcode[4]) decode.immediate = 1;
                end
                8'h60, 8'h61: decode.op = opcode[0] ? POPA : PUSHA;
                8'h86, 8'h87: begin
                    decode.op = XCHG;
                    decode.byte_op = !opcode[0];
                    decode.src = opcode[0] ? reg_field : {1'b0, reg_field[1:0]};
                    decode.memory_destination = modrm_mode != 2'b11;
                    decode.dst = decode.memory_destination ? decode.src :
                                 opcode[0] ? rm_field : {1'b0, rm_field[1:0]};
                    decode.high_src = !opcode[0] && reg_field[2];
                    decode.high_dst = !opcode[0] && (decode.memory_destination ? reg_field[2] : rm_field[2]);
                    decode.segment = 16'(reg_field);
                    decode.writes_reg = 1'b1;
                end
                8'b10010???: begin
                    decode.op = opcode[2:0] == 0 ? NOP : XCHG;
                    decode.dst = opcode[2:0];
                    decode.writes_reg = opcode[2:0] != 0;
                end
                8'h69, 8'h6b: begin
                    decode.op = IMUL_IMMEDIATE;
                    decode.src = rm_field;
                    decode.dst = reg_field;
                    decode.memory_source = modrm_mode != 2'b11;
                    decode.writes_reg = 1'b1;
                    if (opcode[1]) decode.immediate = {{24{immediate[7]}}, immediate[7:0]};
                end
                8'h68, 8'h6a: begin
                    decode.op = PUSH;
                    decode.immediate_src = 1'b1;
                    if (opcode == 8'h6a) decode.immediate = {{24{immediate[7]}}, immediate[7:0]};
                end
                8'b01011???: begin
                    decode.op = POP;
                    decode.dst = opcode[2:0];
                    decode.writes_reg = 1'b1;
                end
                8'h8f: if (reg_field == 0) begin
                    decode.op = POP;
                    decode.dst = rm_field;
                    decode.memory_destination = modrm_mode != 2'b11;
                    decode.writes_reg = !decode.memory_destination;
                    // A SIB base of ESP observes the incremented stack pointer.
                    decode.segment[15] = address32 && base_valid && base_reg == 3'd4;
                end
                8'hc2, 8'hc3: begin
                    decode.op = RET_NEAR;
                    decode.segment = immediate[15:0];
                end
                8'hc8: if (immediate2[4:0] == 0) begin
                    decode.op = ENTER;
                    decode.src = 3'd5;
                    decode.dst = 3'd5;
                    decode.segment = immediate[15:0];
                    decode.writes_reg = 1'b1;
                end
                8'hc9: begin
                    decode.op = LEAVE;
                    decode.dst = 3'd5;
                    decode.writes_reg = 1'b1;
                end
                8'hca, 8'hcb: if (protected_segments || !operand32) begin
                    decode.op = protected_segments ? RET_FAR_PROT : RET_FAR;
                    decode.segment = immediate[15:0];
                end
                8'hcf: begin
                    if (!protected_segments && !operand32) decode.op = IRET_REAL;
                    if (protected_segments) decode.op = IRET_PROT;
                end
                8'h9a: if (protected_segments || !operand32) decode.op = protected_segments ? CALL_PROT : CALL_FAR;
                8'hcc, 8'hcd: begin
                    if (!cr0[0] && !operand32) decode.op = INT_REAL;
                    if (cr0[0]) decode.op = IRQ_GATE;
                    // Bit 8 marks INT n, the only form that needs IOPL 3 in V86 mode.
                    decode.segment = opcode[0] ? {8'h01, immediate[7:0]} : 16'd3;
                end
                8'hce: if (cr0[0] || !operand32) begin
                    decode.op = INTO;
                    decode.segment = 16'd4;
                end
                8'h63: begin
                    decode.op = ARPL;
                    decode.operand32 = 1'b0;
                    decode.src = reg_field;
                    decode.dst = rm_field;
                    decode.memory_destination = modrm_mode != 2'b11;
                    decode.writes_reg = !decode.memory_destination;
                end
                8'h98, 8'h99: begin
                    decode.op = SIGN_EXTEND;
                    decode.segment = 16'(opcode[0]);
                    decode.dst = opcode[0] ? 3'd2 : 3'd0;
                    decode.writes_reg = 1'b1;
                end
                8'h9c: decode.op = PUSHF;
                8'h9d: decode.op = POPF;
                8'h8c: if (reg_field < 3'd6) begin
                    decode.op = READ_SEG;
                    decode.dst = rm_field;
                    decode.segment = 16'(reg_field);
                    decode.memory_destination = modrm_mode != 2'b11;
                    decode.writes_reg = !decode.memory_destination;
                end
                8'h8e: if (reg_field < 3'd6 && reg_field != 3'd1) begin
                    decode.op = LOAD_SEG;
                    decode.memory_destination = modrm_mode != 2'b11;
                    decode.src = rm_field;
                    decode.segment = 16'(reg_field);
                end
                8'hc4, 8'hc5: if (modrm_mode != 2'b11) begin
                    decode.op = LOAD_POINTER;
                    decode.segment = opcode[0] ? 16'd3 : 16'd0;
                    decode.dst = reg_field;
                    decode.writes_reg = 1'b1;
                end
                8'hc6, 8'hc7: if (reg_field == 0 && modrm_mode != 2'b11) begin
                    decode.op = STORE;
                    decode.byte_op = !opcode[0];
                    decode.immediate_src = 1'b1;
                end
                8'b001110??: begin
                    decode.op = modrm_mode == 2'b11 ? CMP_OP : CMP_MEM;
                    decode.src = opcode[1] ? rm_field : reg_field;
                    decode.dst = opcode[1] ? reg_field : rm_field;
                    decode.memory_destination = !opcode[1] && modrm_mode != 2'b11;
                    decode.byte_op = !opcode[0];
                    decode.high_src = decode.byte_op && decode.src[2];
                    decode.high_dst = decode.byte_op && decode.dst[2];
                    if (decode.byte_op) begin
                        decode.src[2] = 1'b0;
                        decode.dst[2] = 1'b0;
                    end
                end
                8'b101000??: begin
                    decode.byte_op = !opcode[0];
                    decode.op = opcode[1] ? STORE : LOAD;
                    decode.displacement = immediate;
                    decode.writes_reg = !opcode[1];
                end
                8'b000000??, 8'b000010??, 8'b000100??, 8'b000110??,
                8'b001000??, 8'b001010??, 8'b001100??,
                8'h84, 8'h85: begin
                    if (has_modrm) begin
                        case (opcode[7:3])
                            0: decode.op = ADD;
                            1: decode.op = OR_OP;
                            2: decode.op = ADC;
                            3: decode.op = SBB;
                            4: decode.op = AND_OP;
                            5: decode.op = SUB;
                            6: decode.op = XOR_OP;
                            default: decode.op = TEST_OP;
                        endcase
                        decode.memory_source = modrm_mode != 2'b11 && (opcode[1] || opcode[7]);
                        decode.memory_destination = modrm_mode != 2'b11 && !opcode[1] && !opcode[7];
                        decode.src = opcode[1] ? rm_field : reg_field;
                        decode.dst = opcode[1] ? reg_field : rm_field;
                        decode.byte_op = !opcode[0];
                        decode.high_src = decode.byte_op && decode.src[2];
                        decode.high_dst = decode.byte_op && decode.dst[2];
                        if (decode.byte_op) begin
                            decode.src[2] = 1'b0;
                            decode.dst[2] = 1'b0;
                        end
                        decode.writes_reg = !opcode[7] && !decode.memory_destination;
                    end
                end
                8'ha8, 8'ha9: begin
                    decode.op = TEST_OP;
                    decode.byte_op = !opcode[0];
                    decode.immediate_src = 1'b1;
                end
                8'h04, 8'h05, 8'h0c, 8'h0d, 8'h14, 8'h15, 8'h1c, 8'h1d, 8'h24, 8'h25, 8'h2c, 8'h2d, 8'h34, 8'h35,
                8'h3c, 8'h3d, 8'h80, 8'h81, 8'h83: begin
                    if (opcode[7] && modrm_mode != 2'b11 && reg_field == 3'd7) begin
                        decode.op = CMP_MEM;
                        decode.byte_op = opcode == 8'h80;
                        decode.immediate_src = 1'b1;
                        decode.memory_destination = 1'b1;
                        if (opcode == 8'h83) decode.immediate = {{24{immediate[7]}}, immediate[7:0]};
                    end else begin
                        case (opcode[7] ? reg_field : opcode[5:3])
                            0: decode.op = ADD;
                            1: decode.op = OR_OP;
                            2: decode.op = ADC;
                            3: decode.op = SBB;
                            4: decode.op = AND_OP;
                            5: decode.op = SUB;
                            6: decode.op = XOR_OP;
                            7: decode.op = CMP_OP;
                            default: decode.op = INVALID;
                        endcase
                        decode.byte_op = opcode == 8'h80 || (!opcode[7] && !opcode[0]);
                        decode.immediate_src = 1'b1;
                        decode.memory_destination = opcode[7] && modrm_mode != 2'b11;
                        decode.writes_reg = decode.op != INVALID && decode.op != CMP_OP &&
                                            !decode.memory_destination;
                        if (opcode[7]) begin
                            decode.dst = decode.byte_op ? {1'b0, rm_field[1:0]} : rm_field;
                            decode.high_dst = decode.byte_op && rm_field[2] && modrm_mode == 2'b11;
                            if (opcode == 8'h83)
                                decode.immediate = {{24{immediate[7]}}, immediate[7:0]};
                        end
                    end
                end
                8'b111001??, 8'b111011??: begin
                    decode.op = opcode[1] ? IO_OUT : IO_IN;
                    decode.byte_op = !opcode[0];
                    decode.src = 3'd0;
                    decode.writes_reg = !opcode[1];
                    if (opcode[3]) begin
                        decode.uses_base = 1'b1;
                        decode.base = 3'd2;
                        decode.displacement = 0;
                    end else decode.displacement = immediate;
                    decode.address32 = 1'b0;
                end
                8'b111000??: begin
                    decode.op = LOOP_BRANCH;
                    decode.segment = 16'(opcode[1:0]);
                    decode.dst = 3'd1;
                    decode.writes_reg = opcode[1:0] != 2'd3;
                    decode.operand32 = address32;
                    decode.immediate = decode.next_ip;
                    decode.next_ip += {{24{immediate[7]}}, immediate[7:0]};
                    if (!operand32) decode.next_ip[31:16] = 0;
                end
                8'he8, 8'he9, 8'heb, 8'b0111????: begin
                    decode.op = opcode == 8'he8 ? CALL_NEAR : opcode[7] ? JMP_NEAR : JCC;
                    decode.segment = 16'(opcode[3:0]);
                    if (opcode != 8'he9 && opcode != 8'he8)
                        decode.next_ip += {{24{immediate[7]}}, immediate[7:0]};
                    else decode.next_ip += operand32 ? immediate : {{16{immediate[15]}}, immediate[15:0]};
                    if (!operand32) decode.next_ip[31:16] = 0;
                    decode.immediate = fetch_ip + 32'(length);
                end
                8'hea: decode.op = protected_segments ? JMP_FAR_PROT : JMP_FAR;
                8'hf4: decode.op = HALT;
                default: ;
            endcase
        end
        if (CX5X86 && !too_long && rep_prefix == 0) begin
            if (two_byte && opcode[7:3] == 5'b11001) begin
                decode.op = BSWAP;
                decode.src = opcode[2:0];
                decode.dst = opcode[2:0];
                decode.operand32 = 1'b1;
                decode.writes_reg = 1'b1;
            end else if (two_byte && (opcode[7:1] == 7'b1100000 || opcode[7:1] == 7'b1011000)) begin
                decode.op = opcode[6] ? XADD : CMPXCHG;
                decode.byte_op = !opcode[0];
                decode.src = opcode[0] ? reg_field : {1'b0, reg_field[1:0]};
                decode.high_src = !opcode[0] && reg_field[2];
                decode.memory_destination = modrm_mode != 2'b11;
                // XADD to memory writes only its source register.
                if (decode.op == XADD && decode.memory_destination) begin
                    decode.dst = decode.src;
                    decode.high_dst = decode.high_src;
                end else begin
                    decode.dst = opcode[0] ? rm_field : {1'b0, rm_field[1:0]};
                    decode.high_dst = !opcode[0] && rm_field[2] && !decode.memory_destination;
                end
                decode.segment = 16'(reg_field);
                decode.writes_reg = 1'b1;
            end else if (two_byte && opcode == 8'ha2) begin
                decode.op = CPUID_OP;
                decode.src = 3'd0;
                decode.operand32 = 1'b1;
            end else if (!two_byte && (opcode == 8'h27 || opcode == 8'h2f || opcode == 8'h37 ||
                                       opcode == 8'h3f || opcode == 8'hd4 || opcode == 8'hd5)) begin
                decode.op = DECIMAL;
                decode.segment = 16'(opcode);
                decode.dst = 3'd0;
                decode.operand32 = 1'b0;
                decode.immediate_src = 1'b1;
                decode.writes_reg = 1'b1;
            end else if (!two_byte && opcode == 8'h62) begin
                decode.op = modrm_mode == 2'b11 ? RAISE_UD : BOUND_OP;
                decode.dst = reg_field;
            end
        end
        if (CX5X86 && decode.op == CACHE_FLUSH) decode.segment = 16'(opcode[0]);
        // LOCK is valid only with a read-modify-write of memory.
        if (lock_prefix && decode.op != INVALID && decode.op != RAISE_GP &&
            !(decode.memory_destination &&
              (decode.op inside {ADD, OR_OP, ADC, SBB, AND_OP, SUB, XOR_OP, INC, DEC, NOT_OP, NEG, XCHG, XADD, CMPXCHG} ||
               (decode.op == BIT_OP && decode.segment[1:0] != 0)))) decode.op = RAISE_UD;
        decode.locked = lock_prefix || (decode.op == XCHG && decode.memory_destination);
        // Every byte of the instruction must lie inside the code segment.
        if ({1'b0, fetch_ip} + 33'(length) - 33'd1 > {1'b0, segment_limit[1]}) decode.op = RAISE_GP;
    end

    assign load_segment = ex.op == LOAD_SEG || ex.op == POP_SEG || ex.op == LOAD_POINTER;
    assign segment_operand_read = (ex.op == POP_SEG || (ex.op == LOAD_SEG && ex.memory_destination)) &&
                                  read_step == 0;
    assign segment_query = ex.op == QUERY_DESC;
    assign query_operand_read = segment_query && ex.memory_source && read_step == 0;
    assign descriptor_selector = (ex.op == LOAD_POINTER || ex.op == POP_SEG || ex.memory_destination ||
                                  (segment_query && ex.memory_source)) ?
                                 pointer_selector : ex.source[15:0];
    assign descriptor_offset = {descriptor_selector[15:3], 3'b000};
    assign null_data_segment = load_segment && ex.segment[2:0] != 3'd2 && descriptor_selector[15:2] == 0;
    assign null_ldt = ex.op == LLDT && ex.source[15:2] == 0;
    assign task_descriptor = ex.op == LTR || (ex.op == LLDT && !null_ldt);
    assign set_busy = ex.op == LTR && read_step == 2;
    assign bad_selector = !null_data_segment &&
                          ((task_descriptor && descriptor_selector[2]) ||
                           (load_segment && ex.segment[2:0] == 3'd2 && descriptor_selector[1:0] != cpl) ||
                           descriptor_selector[15:2] == 0 ||
                           32'(descriptor_offset | 16'd7) > (descriptor_selector[2] ? ldtr_limit : 32'(gdtr_limit)));
    assign pointer_read = (ex.op == LOAD_POINTER ||
                           ((ex.op == CALL_PROT || ex.op == JMP_FAR_PROT) && ex.memory_destination)) &&
                          !read_step[1];
    assign descriptor_read = protected_segments && !bad_selector && !null_data_segment &&
                             (task_descriptor || (load_segment && !pointer_read && !segment_operand_read) ||
                              (segment_query && !query_operand_read));
    assign table_operand = ex.op == LGDT || ex.op == LIDT || ex.op == SGDT || ex.op == SIDT;
    assign sequenced_operand = descriptor_read || pointer_read || table_operand || segment_operand_read || query_operand_read ||
                               ex.op == BOUND_OP;
    assign final_read = (ex.op == LTR || (segment_query && ex.memory_source)) ? read_step == 2 : ex.op == LOAD_POINTER ? (protected_segments ? read_step == 3 : read_step == 1) :
                         (ex.op == POP_SEG || (ex.op == LOAD_SEG && ex.memory_destination)) ?
                             (protected_segments ? read_step == 2 : read_step == 0) : read_step == 1;
    assign {descriptor_base_high, descriptor_granular, descriptor_limit_high, descriptor_base_middle} =
        set_busy ? {pending_descriptor_high[31:23], pending_descriptor_high[19:16],
                    pending_descriptor_high[7:0]} :
                   {load_data[31:23], load_data[19:16], load_data[7:0]};
    assign new_segment_base = {descriptor_base_high, descriptor_base_middle, descriptor_base_low};
    assign new_segment_limit = descriptor_granular ? {descriptor_limit_high, pending_limit, 12'hfff} :
                                                     {12'b0, descriptor_limit_high, pending_limit};
    // Descriptor type and privilege checks for stack and data segment loads.
    always_comb begin
        bad_segment_type = !load_data[12];
        if (ex.segment[2:0] == 3'd2)
            bad_segment_type |= load_data[14:13] != cpl || load_data[11] || !load_data[9];
        else
            bad_segment_type |= (load_data[11] && !load_data[9]) ||
                (!(load_data[11] && load_data[10]) &&
                 (load_data[14:13] < cpl || load_data[14:13] < descriptor_selector[1:0]));
    end

    // A failed load reports the selector: #GP for its value, type or privilege,
    // #SS for a stack segment that is not present and #NP for any other.
    always_comb begin
        bad_descriptor = 1'b0;
        if (task_descriptor)
            bad_descriptor = load_data[12] ||
                             (ex.op == LTR ? load_data[10:8] != 3'b001 : load_data[11:8] != 4'h2);
        else if (load_segment) bad_descriptor = bad_segment_type;
        selector_phase = protected_segments &&
                         (task_descriptor || (load_segment && !pointer_read && !segment_operand_read));
        load_error = {descriptor_selector[15:2], 2'b00};
        load_vector = 8'd13;
        load_fault = descriptor_read && !segment_query && (bad_descriptor || !load_data[15]) &&
                     (ex.op == LTR ? read_step == 1 : final_read);
        if (!bad_descriptor) load_vector = load_segment && ex.segment[2:0] == 3'd2 ? 8'd12 : 8'd11;
    end

    // Descriptor probes signal an invisible selector with ZF clear.
    always_comb begin
        case (ex.segment[1:0])
            0: query_type_valid = load_data[12] ||
                                 !(load_data[11:8] inside {4'h0, 4'h8, 4'ha, 4'hd});
            1: query_type_valid = load_data[12] || (load_data[11:8] inside {4'h1, 4'h2, 4'h3, 4'h9, 4'hb});
            2: query_type_valid = load_data[12] && (!load_data[11] || load_data[9]);
            default: query_type_valid = load_data[12] && !load_data[11] && load_data[9];
        endcase
    end
    assign query_match = descriptor_read && final_read && query_type_valid &&
                         ((load_data[12:10] == 3'b111) ||
                          (load_data[14:13] >= cpl && load_data[14:13] >= descriptor_selector[1:0]));

    assign rmw_access = ex.memory_destination &&
                        (ex.op == ADD || ex.op == OR_OP || ex.op == ADC || ex.op == SBB ||
                         ex.op == AND_OP || ex.op == SUB ||
                         ex.op == XOR_OP || ex.op == INC || ex.op == DEC || ex.op == NOT_OP ||
                         ex.op == NEG || ex.op == SHIFT || ex.op == XCHG || ex.op == ARPL || (ex.op == BIT_OP && ex.segment[1:0] != 0) ||
                         ex.op == XADD || ex.op == CMPXCHG);
    assign rmw_read = rmw_access && read_step == 0;
    assign rmw_result = intel_80386_pkg::alu(
        alu_op, ex.byte_op ? 2'd0 : ex.operand32 ? 2'd2 : 2'd1,
        ex.op == NEG ? 32'b0 : pointer_offset, ex.op == NEG ? pointer_offset : ex.source, condition_flags[0]
    );
    assign indirect_near = (ex.op == JMP_NEAR || ex.op == CALL_NEAR) && ex.segment[15];
    assign indirect_read = indirect_near && ex.memory_destination && read_step == 0;
    assign push_operand_read = ex.op == PUSH && ex.memory_destination && read_step == 0;
    assign push_stack = (ex.op == PUSH && !push_operand_read) ||
                        (ex.op == CALL_NEAR && !indirect_read) || ex.op == PUSHF || ex.op == PUSH_SEG || ex.op == ENTER;
    assign pop_memory = ex.op == POP && ex.memory_destination;
    assign pop_operand_read = pop_memory && read_step == 0;
    assign pop_operand_write = pop_memory && read_step != 0;
    assign pop_stack = ex.op == POP || ex.op == RET_NEAR || ex.op == POPF || ex.op == POP_SEG || ex.op == LEAVE;
    assign popf_mask = (wb.writes_flags ? 32'h0004_7fd5 : 32'h0000_7fd5) &
                       ((eflags[17] || cpl != 0) ? 32'hffff_cfff : 32'hffff_ffff) &
                       (cpl > eflags[13:12] ? 32'hffff_fdff : 32'hffff_ffff) |
                       {10'b0, CX5X86 && cx_ctl[4], 21'b0};   // EFLAGS.ID
    always_comb begin
        architectural_flags = eflags;
        if (wb_valid) begin
            // RF covers one instruction.
            if (!wb.hardware_irq) architectural_flags[16] = 1'b0;
            if (wb.op == POPF || wb.op == IRET_REAL)
                architectural_flags = (eflags & ~popf_mask & ~32'h1_0000) | (wb.result & popf_mask) | 32'h2;
            else if (wb.writes_flags)
                architectural_flags = (architectural_flags & ~intel_80386_pkg::STATUS_FLAGS) |
                                      (wb.flags & intel_80386_pkg::STATUS_FLAGS);
            if (wb.op == SAHF)
                architectural_flags = (architectural_flags & ~32'hd5) | (wb.result & 32'hd5);
            if (wb.op == CARRY_FLAG)
                architectural_flags[0] = wb.segment[1] ? !eflags[0] : wb.segment[0];
            if (wb.op == CLI || wb.op == STI) architectural_flags[9] = wb.op == STI;
            if (wb.op == CLD || wb.op == STD) architectural_flags[10] = wb.op == STD;
            if (wb.op == INT_REAL) architectural_flags[9:8] = 0;
            if (wb.op == IRQ_GATE || wb.op == IRET_PROT || wb.op == TASK_JMP) architectural_flags = wb.result;
        end
    end
    assign direction = architectural_flags[10];
    always_comb begin
        string_index = direction ? ex.destination - 32'(io_size) : ex.destination + 32'(io_size);
        string_remaining = ex.auxiliary - 1;
        string_source_index = direction ? ex.source - 32'(io_size) : ex.source + 32'(io_size);
        if (!ex.address32) begin
            string_source_index[31:16] = ex.source[31:16];
            string_index[31:16] = ex.destination[31:16];
            string_remaining[31:16] = ex.auxiliary[31:16];
        end
        stack_pointer = pop_stack ? ex.destination + 32'(io_size) : ex.destination - 32'(io_size);
        if (ex.op == RET_NEAR) stack_pointer += 32'(ex.segment);
        if (!stack32) stack_pointer[31:16] = ex.destination[31:16];
    end
    // A debug trap ends a repeated instruction after the current iteration. It
    // then resumes at its own address.
    assign string_break = ex.single_step || |data_hits;
    assign string_more = ex.repeat_string && (string_op ? string_active : scan_enabled) &&
                         (ex.op == SCAS || ex.op == CMPS ? scan_more :
                          ex.address32 ? string_remaining != 0 : string_remaining[15:0] != 0);
    assign scan_repeat = (ex.op == SCAS || ex.op == CMPS) && ex.repeat_string;
    assign scan_enabled = (ex.op == SCAS || ex.op == CMPS) && (!scan_repeat ||
                          (ex.address32 ? ex.auxiliary != 0 : ex.auxiliary[15:0] != 0));
    assign cmps_source = scan_enabled && ex.op == CMPS && read_step == 0;
    assign cmps_target = scan_enabled && ex.op == CMPS && read_step != 0;
    assign scan_more = scan_repeat && scan_enabled && alu_result[38] == ex.segment[0] &&
                       (ex.address32 ? string_remaining != 0 : string_remaining[15:0] != 0);
    assign string_read_once = ex.op == LODS || scan_enabled;
    assign string_op = ex.op == STOS || ex.op == MOVS || ex.op == INS || ex.op == OUTS;
    assign string_active = string_op &&
                           (!ex.repeat_string ||
                            (ex.address32 ? ex.auxiliary != 0 : ex.auxiliary[15:0] != 0));
    assign string_access = string_active && !io_check_pending;
    assign string_source_read = string_access && (ex.op == MOVS || ex.op == OUTS) && !read_step[0];
    // Check the destination's write translation before consuming a port value.
    assign ins_probe = string_access && ex.op == INS && cr0[31] && read_step == 0;
    assign data_probe = ex_valid && (ins_probe || fpu_probe);
    assign string_port_in = string_access && ex.op == INS && read_step == (cr0[31] ? 2'd1 : 2'd0);
    assign string_port_out = string_access && ex.op == OUTS && read_step[0];
    assign string_port_transfer = string_port_in || string_port_out;
    assign string_write = string_access && !string_source_read && !string_port_transfer && !ins_probe;
    assign real_transfer = ex.op == INT_REAL || ex.op == IRET_REAL ||
                           ex.op == RET_FAR || ex.op == CALL_FAR;
    assign far_pointer_read = ex.op == CALL_FAR && ex.memory_destination && read_step == 0;
    assign real_vector_offset = {ex.segment[7:0], 2'b00};
    assign bad_vector = ex.op == INT_REAL && (16'(real_vector_offset) | 16'd3) > idtr_limit;
    assign real_write = (ex.op == INT_REAL && read_step != 3 && !bad_vector) ||
                        (ex.op == CALL_FAR && !far_pointer_read);
    assign real_final = ex.op == INT_REAL ? read_step == 3 :
                        (ex.op == IRET_REAL || (ex.op == CALL_FAR && ex.memory_destination)) ?
                            read_step == 2 : read_step == 1;
    assign real_stack_offset = real_write ?
                              ex.destination[15:0] -
                              (16'(read_step) + 16'(ex.op == INT_REAL || !ex.memory_destination)) * 2 :
                              ex.destination[15:0] + 16'(read_step) * 2;
    always_comb begin
        case (ex.op)
            INT_REAL: real_stack_final = ex.destination[15:0] - 16'd6;
            CALL_FAR: real_stack_final = ex.destination[15:0] - 16'd4;
            IRET_REAL: real_stack_final = ex.destination[15:0] + 16'd6;
            RET_FAR: real_stack_final = ex.destination[15:0] + 16'd4 + ex.segment;
            default: real_stack_final = ex.destination[15:0] + 16'd4;
        endcase
    end
    assign transfer_cs = (ex.op == INT_REAL || ex.op == JMP_FAR_MEM) ? load_data[31:16] :
                         (ex.op == IRET_REAL || (ex.op == CALL_FAR && ex.memory_destination)) ?
                             pointer_selector :
                         ex.op == RET_FAR ? load_data[15:0] : ex.segment;
    assign bit_index = ex.operand32 ? ex.source[4:0] : {1'b0, ex.source[3:0]};
    assign bit_mask = 32'b1 << bit_index;
    assign bit_old = ex.memory_destination ? pointer_offset : ex.destination;
    always_comb begin
        case (ex.segment[1:0])
            1: bit_modified = bit_old | bit_mask;
            2: bit_modified = bit_old & ~bit_mask;
            3: bit_modified = bit_old ^ bit_mask;
            default: bit_modified = bit_old;
        endcase
    end
    assign stack_all = ex.op == PUSHA || ex.op == POPA;
    assign stack_all_access = stack_all && (ex.op != POPA || stack_all_step != 3);
    assign stack_all_advance = ex_valid && stack_all && (!stack_all_access || data_request_ready);
    assign popa_eax = ex.operand32 ? load_data : {gpr[0][31:16], load_data[15:0]};
    always_comb begin
        stack_all_offset = ex.destination +
                           (ex.op == PUSHA ? -(32'(stack_all_step) + 1) : 32'(stack_all_step)) * 32'(io_size);
        stack_all_final = ex.destination + (ex.op == PUSHA ? -32'sd8 : 32'sd8) * 32'(io_size);
        if (!stack32) begin
            stack_all_offset[31:16] = 0;
            stack_all_final[31:16] = ex.destination[31:16];
        end
    end
    assign irq_pending = intr && eflags[9] && !interrupt_shadow && !unsupported && !debug_pending;
    assign debug_accept = debug_pending && !ex_valid && !wb_valid && write_buffer_empty && !unsupported;
    assign irq_request = irq_pending && !ex_valid && !wb_valid && write_buffer_empty;
    assign irq_accept = irq_request && irq_ready;
    assign protected_irq = ex.op == IRQ_GATE || ex.op == IRET_PROT || ex.op == CALL_PROT ||
                           ex.op == RET_FAR_PROT || ex.op == JMP_FAR_PROT;
    logic [31:0] event_flags;
    assign event_flags = architectural_flags | {15'b0, ex.resume, 16'b0};
    intel_80486dx_irq_gate protected_gate (
        .clk, .rst_n, .start(ex_valid && protected_irq && !pointer_read && !gate_active && !gate_done),
        .returning(ex.op == IRET_PROT || ex.op == RET_FAR_PROT),
        .far_call(ex.op == CALL_PROT), .far_return(ex.op == RET_FAR_PROT), .far_jump(ex.op == JMP_FAR_PROT),
        .call_selector(ex.memory_destination ? pointer_selector : ex.segment),
        .call_offset(ex.memory_destination ? pointer_offset : ex.auxiliary), .discard_bytes(ex.segment),
        .operand32(ex.operand32), .stack32, .vector(ex.segment[7:0]), .tr_index(tr[15:2]),
        .has_error(ex.has_error), .error_code(ex.auxiliary), .software(!ex.hardware_irq),
        .vm_data_segments({segment_selector[5], segment_selector[4], segment_selector[3], segment_selector[0]}),
        .returned_vm_segments, .cs, .cpl, .ss(segment_selector[2]), .idtr_limit, .idtr_base, .ss_base(segment_base[2]), .esp(ex.destination),
        .gdt_base(gdtr_base), .gdt_limit(gdtr_limit), .ldt_base(ldtr_base), .ldt_limit(ldtr_limit),
        .tss_base(tr_base), .tss_limit(tr_limit), .tss_32bit(tr_32bit),
        .eip(ex.next_ip), .eflags(event_flags), .active(gate_active), .done(gate_done),
        .invalid(gate_invalid), .fault_vector(gate_vector), .fault_error(gate_error), .task_target(gate_task_target),
        .target_ip(gate_ip), .target_flags(gate_flags), .target_esp(gate_esp),
        .target_cs(gate_cs), .target_ss(gate_ss), .change_stack(gate_change_stack),
        .target_cs_base(gate_cs_base), .target_ss_base(gate_ss_base),
        .target_cs_limit(gate_cs_limit), .target_ss_limit(gate_ss_limit),
        .target_cs_access(gate_cs_access), .target_ss_access(gate_ss_access),
        .target_code32(gate_code32), .target_stack32(gate_stack32),
        .valid(gate_valid), .writing(gate_writing), .current_stack(gate_current_stack), .address(gate_address), .wdata(gate_wdata), .size(gate_size),
        .ready(data_request_ready), .abort(deliver_fault), .rdata(load_data)
    );
    assign task_jump = ex.op == TASK_JMP;
    assign user_mode = vm86 || (cr0[0] && cpl == 3);
    assign data_user = user_mode && request_checked;
    assign task_source_selectors = {segment_selector[5], segment_selector[4],
                                    segment_selector[3], segment_selector[2], cs, segment_selector[0]};
    assign task_cr3_ready = task_load_cr3 && !fetch_valid;
    intel_80486dx_task_switch task_switch (
        .clk, .rst_n, .start(ex_valid && task_jump && !task_active && !task_done && write_buffer_empty),
        .task_selector(gate_cs), .nested(task_nested), .returning(task_return), .external(ex.hardware_irq),
        .abort(deliver_fault), .committed(task_committed), .unsupported(task_unsupported), .new_trap(task_trap),
        .fault_vector(task_vector), .fault_error(task_error),
        .gdt_base(gdtr_base), .gdt_limit(gdtr_limit), .old_tss_base(tr_base),
        .old_tss_limit(tr_limit), .old_task_index(tr[15:3]), .old_next_ip(ex.next_ip), .old_flags(event_flags),
        .old_gpr(registers), .old_selectors(task_source_selectors), .active(task_active),
        .done(task_done), .invalid(task_invalid), .valid(task_valid), .write_access(task_write), .locked(task_lock),
        .address(task_address), .wdata(task_wdata), .size(task_size), .ready(data_request_ready),
        .rdata(load_data), .enter_task(task_enter), .load_cr3(task_load_cr3), .cr3_ready(task_cr3_ready),
        .new_cr3(task_cr3), .new_ip(task_ip), .new_flags(task_flags), .new_gpr(task_gpr),
        .new_selectors(task_selectors), .new_bases(task_bases), .new_limits(task_limits), .new_accesses(task_accesses), .new_wide(task_wide), .new_tr(task_tr), .new_ldtr(task_ldtr),
        .new_tss_base(task_tss_base), .new_tss_limit(task_tss_limit), .new_ldt_base(task_ldt_base),
        .new_ldt_limit(task_ldt_limit), .new_code32(task_code32), .new_stack32(task_stack32)
    );
    assign segment_store = ex.op == READ_SEG && ex.memory_destination;
    assign control_operand_store = (ex.op == SETCC || ex.op == SMSW) && ex.memory_destination;
    always_comb begin
        case (ex.segment[2:0])
            1: segment_value = cs;
            6: segment_value = ldtr;
            7: segment_value = tr;
            default: segment_value = segment_selector[ex.segment[2:0]];
        endcase
    end
    assign divide_read = ex.op == DIV && ex.memory_destination && read_step == 0;
    assign memory_op = io_bitmap_read || ex.op == LOAD || ex.op == XLAT || ex.op == STORE || ex.op == CMP_MEM ||
                       (ex.op == BIT_OP && ex.memory_destination) ||
                       (ex.memory_source && !segment_query) ||
                       push_stack || push_operand_read || indirect_read || (pop_stack && ex.op != POP_SEG) ||
                       sequenced_operand || string_source_read || string_write || fpu_mem_valid ||
                       (rmw_access && (rmw_read || !(ex.op == SHIFT || ex.op == ARPL) ||
                                       (ex.op == SHIFT ? |shift_result[95:64] : arpl_adjusts))) ||
                       (real_transfer && !bad_vector) || string_read_once || stack_all_access || divide_read || ins_probe || fpu_probe ||
                       (protected_irq && gate_valid) || segment_store || control_operand_store || ex.op == JMP_FAR_MEM || (task_jump && task_valid);
    // Address, segment and size of each request. Descriptor-table, IDT and TSS
    // accesses are linear supervisor accesses without a segment check.
    always_comb begin
        request_address = ex.address;
        request_size = io_size;
        request_segment = ex.memory_segment;
        request_checked = 1'b1;
        if (io_bitmap_read) begin
            request_address = tr_base + (io_check_state == IO_BITMAP_BASE ? 32'h66 : io_bitmap_offset);
            request_size = 3'd2;
            request_checked = 1'b0;
        end else if (task_jump) begin
            request_address = task_address;
            request_size = task_size;
            request_checked = 1'b0;
        end else if (protected_irq && !pointer_read) begin
            request_address = gate_address;
            request_size = gate_size;
            request_segment = 3'd2;
            request_checked = gate_current_stack;
        end else if (ex.op == BOUND_OP) begin
            request_address = ex.address + (read_step[0] ? 32'(io_size) : 32'd0);
        end else if (ex.op == JMP_FAR_MEM) begin
            request_size = 3'd4;
        end else if (segment_store || query_operand_read) begin
            request_size = 3'd2;
        end else if (descriptor_read) begin
            request_address = (descriptor_selector[2] ? ldtr_base : gdtr_base) + 32'(descriptor_offset) + ((ex.op == LTR ? read_step != 0 : final_read) ? 32'd4 : 32'd0);
            request_size = 3'd4;
            request_checked = 1'b0;
        end else if (table_operand) begin
            request_address = ex.address + (read_step[0] ? 32'd2 : 32'd0);
            request_size = read_step[0] ? 3'd4 : 3'd2;
        end else if (pointer_read && read_step[0]) begin
            request_address = ex.address + 32'(io_size);
            request_size = 3'd2;
        end else if (ex.op == MOV_EXTEND) begin
            request_size = ex.segment[0] ? 3'd2 : 3'd1;
        end else if (cmps_target || string_write || ins_probe) begin
            request_address = segment_base[0] + (ex.address32 ? ex.destination : 32'(ex.destination[15:0]));
            request_segment = 3'd0;
        end else if (string_source_read || string_read_once) begin
            request_address = ex.address + (ex.address32 ? ex.source : 32'(ex.source[15:0]));
        end else if (fpu_probe) begin
            request_address = ex.address + (read_step[0] ? 32'(fpu_bytes) - 1 : 32'd0);
            request_size = 3'd1;
        end else if (fpu_mem_valid) begin
            request_address = fpu_mem_address + fpu_segment_base;
            request_size = 3'd1;
        end else if (segment_operand_read && ex.op == LOAD_SEG) begin
            request_size = 3'd2;
        end else if (pop_operand_write) begin
            request_address = ex.address + (ex.segment[15] ? stack_pointer - ex.destination : 32'd0);
        end else if (stack_all) begin
            request_address = segment_base[2] + stack_all_offset;
            request_segment = 3'd2;
        end else if (real_transfer) begin
            request_address = segment_base[2] + 32'(real_stack_offset);
            request_size = 3'd2;
            request_segment = 3'd2;
            if (ex.op == INT_REAL && real_final) begin
                request_address = idtr_base + 32'(real_vector_offset);
                request_size = 3'd4;
                request_checked = 1'b0;
            end else if (far_pointer_read) begin
                request_address = ex.address;
                request_size = 3'd4;
                request_segment = ex.memory_segment;
            end
        end else if (push_stack || pop_stack) begin
            request_address = segment_base[2] + (push_stack ? stack_pointer : ex.destination);
            request_segment = 3'd2;
            if (!stack32)
                request_address = segment_base[2] + 32'(push_stack ? stack_pointer[15:0] :
                                                                    ex.destination[15:0]);
        end
    end

    // Limit, type and alignment of the operand. The numeric unit moves bytes, so
    // its whole operand is checked before it starts.
    assign fpu_check = ex.op == FPU && fpu_bytes != 0 && !fpu_started;
    assign check_active = fpu_check || (memory_op && request_checked && ex.op != FPU);
    assign check_write = fpu_check ? fpu_store : request_write;
    assign check_size = fpu_check ? fpu_bytes : 7'(request_size);
    assign request_base = request_segment == 3'd1 ? cs_base : segment_base[request_segment];
    assign check_offset = (fpu_check ? ex.address : request_address) - request_base;
    assign check_last = {1'b0, check_offset} + 33'(check_size) - 33'd1;
    always_comb begin
        if (segment_access[request_segment][3:2] == 2'b01)   // expand-down data
            limit_fault = check_offset <= segment_limit[request_segment] || check_last[32] ||
                          (!segment_wide[request_segment] && check_last[31:16] != 0);
        else limit_fault = check_last > {1'b0, segment_limit[request_segment]};
        type_fault = cr0[0] && (!segment_access[request_segment][7] ||
                                (segment_access[request_segment][3] ?
                                 check_write || !segment_access[request_segment][1] :
                                 check_write && !segment_access[request_segment][1]));
        // Table 9-6 of the i486 PRM. The numeric formats of 8 and 10 bytes need
        // an 8-byte boundary, and a save area is an array of words or dwords.
        case (check_size)
            7'd1: align_mask = 3'd0;
            7'd2: align_mask = 3'd1;
            7'd4: align_mask = 3'd3;
            7'd8, 7'd10: align_mask = 3'd7;
            default: align_mask = ex.operand32 ? 3'd3 : 3'd1;
        endcase
        misaligned = cr0[18] && architectural_flags[18] && user_mode &&
                     |(3'(fpu_check ? ex.address : request_address) & align_mask);
    end

    // Data breakpoints compare the linear bytes of each completed access.
    always_comb begin
        data_hits = pending_hits;
        for (int i = 0; i < 4; i++) begin
            logic [1:0] length_mask;
            length_mask = debug_register[7][18+4*i +: 2];
            if (|debug_register[7][2*i +: 2] && debug_register[7][16+4*i] &&
                (request_write || debug_register[7][17+4*i]) &&
                ex_valid && memory_op && request_checked && !data_probe && data_request_ready && !data_fault &&
                request_address <= (debug_register[i] | {30'b0, length_mask}) &&
                request_address + 32'(request_size) - 1 >= (debug_register[i] & ~{30'b0, length_mask}))
                data_hits[i] = 1'b1;
        end
    end
    always_comb begin
        case (ex.op)
            TASK_JMP: request_wdata = task_wdata;
            IRQ_GATE, IRET_PROT, CALL_PROT, RET_FAR_PROT, JMP_FAR_PROT: request_wdata = gate_wdata;
            READ_SEG: request_wdata = {16'b0, segment_value};
            ARPL: request_wdata = {16'b0, pointer_offset[15:2], ex.source[1:0]};
            SETCC: request_wdata = {31'b0, condition(ex.segment[3:0], condition_flags)};
            SMSW: request_wdata = cr0;
            SGDT: request_wdata = read_step[0] ? gdtr_base : {16'b0, gdtr_limit};
            SIDT: request_wdata = read_step[0] ? idtr_base : {16'b0, idtr_limit};
            CALL_NEAR: request_wdata = indirect_near ? ex.next_ip : ex.address;
            CALL_FAR: request_wdata = read_step == 2'(ex.memory_destination) ?
                                      {16'b0, cs} : ex.next_ip;
            INT_REAL: case (read_step)
                0: request_wdata = architectural_flags;
                1: request_wdata = {16'b0, cs};
                default: request_wdata = ex.next_ip;
            endcase
            PUSHF: request_wdata = architectural_flags;
            PUSH_SEG: request_wdata = {16'b0, segment_value};
            MOVS, INS: request_wdata = string_read_value;
            PUSH: request_wdata = ex.memory_destination ? pointer_offset : ex.source;
            FPU: request_wdata = {24'b0, fpu_mem_wdata};
            NOT_OP: request_wdata = ~pointer_offset;
            LTR: request_wdata = pending_descriptor_high | 32'h200;
            POP: request_wdata = pointer_offset;
            BIT_OP: request_wdata = bit_modified;
            SHIFT: request_wdata = shift_result[31:0];
            XCHG: request_wdata = ex.source;
            CMPXCHG: request_wdata = cx_equal ? ex.source : pointer_offset;
            PUSHA: request_wdata = stack_all_step == 4 ? ex.destination : read_wb(stack_all_step);
            default: request_wdata = rmw_access ? rmw_result[31:0] : ex.source;
        endcase
    end
    assign request_write = ex.op == STORE || string_write || ins_probe || push_stack || segment_store || control_operand_store || ex.op == SGDT || ex.op == SIDT ||
                           pop_operand_write ||
                           (protected_irq && gate_writing) || (task_jump && task_write) ||
                           (rmw_access && !rmw_read) || real_write || set_busy || ex.op == PUSHA || (fpu_mem_valid && fpu_mem_write) || (fpu_probe && fpu_store);
    assign data_request_ready = buffer_ready && !early_fault;
    // Locked operations wait for the posted writes, and their own write is not
    // posted (Intel 240440-002 §6.3.2). LTR and task switches lock the update of
    // the descriptor.
    logic request_lock, task_lock;
    assign request_lock = ex.locked || (ex.op == LTR && read_step != 0) || (task_jump && task_lock);
    assign data_lock = ex_valid && request_lock && write_buffer_empty && !early_fault;
    intel_80486dx_write_buffer #(.LOAD_BYPASS(CX5X86)) write_buffer (
        .allow_post(!cr0[31] && !request_lock && !protected_irq && !task_jump && !table_operand && !pop_memory &&
                    !((ex.op == XCHG || ex.op == XADD || ex.op == CMPXCHG) && ex.memory_destination)),
        .request_valid(ex_valid && memory_op && !early_fault),
        .request_write,
        .request_addr(request_address), .request_size(request_size),
        .request_wdata(request_wdata),
        .request_ready(buffer_ready), .empty(write_buffer_empty),
        .serialize(cx_ctl[3] || cr0[31] || request_lock || serializing),
        .forwarded(load_bypassed), .forward_data, .*
    );

    assign fpu_unavailable = (ex.op == FPU && (cr0[2] || cr0[3])) ||
                             (ex.op == WAIT_FPU && cr0[1] && cr0[3]);
    // Forms that do not wait for a pending numeric error: FNSTCW, FNSTENV,
    // FNSAVE, FNSTSW, FNSTSW AX, FNCLEX, FNINIT and the 8087/80287 controls.
    assign fpu_control = ex.op == FPU &&
        ((ex.segment[7:6] != 2'b11 && (ex.segment[10:8] == 3'd1 || ex.segment[10:8] == 3'd5) &&
          ex.segment[5:4] == 2'b11) ||
         ex.segment[10:0] == {3'd7, 8'he0} ||
         (ex.segment[10:3] == {3'd3, 5'b11100} && ex.segment[2:0] <= 3'd4));
    // A pending unmasked error stops the next waiting ESC or WAIT. CR0.NE set
    // raises #MF there. CR0.NE clear drives FERR# and holds the instruction
    // until an interrupt arrives, or runs it when IGNNE# is low.
    assign ferr_n = !fpu_exception;
    assign fpu_error = (ex.op == WAIT_FPU || (ex.op == FPU && !fpu_control)) &&
                       !fpu_unavailable && !fpu_started && fpu_exception;
    assign deliver_mf = fpu_error && cr0[5];
    assign fpu_frozen = ex_valid && fpu_error && !cr0[5] && ignne_n;
    // The held instruction restarts after the interrupt handler returns.
    assign fpu_yield = fpu_frozen && irq_pending && !wb_valid && write_buffer_empty;
    assign fpu_blocked = fpu_unavailable || (fpu_error && cr0[5]);
    assign fpu_valid = ex_valid && ex.op == FPU && !fpu_started && !early_fault && !fpu_frozen && !fpu_probe;
    // Size and direction of the memory operand. With paging on, its first and last
    // byte are translated before the numeric unit starts, so that a page fault
    // restarts the instruction.
    always_comb begin
        fpu_bytes = 7'd0;
        fpu_store = 1'b0;
        if (ex.segment[7:6] != 2'b11) begin
            case (ex.segment[10:8])
                3'd0, 3'd2: fpu_bytes = 7'd4;
                3'd4: fpu_bytes = 7'd8;
                3'd6: fpu_bytes = 7'd2;
                3'd1: begin
                    case (ex.segment[5:3])
                        1: fpu_bytes = 7'd0;
                        4, 6: fpu_bytes = ex.operand32 ? 7'd28 : 7'd14;
                        5, 7: fpu_bytes = 7'd2;
                        default: fpu_bytes = 7'd4;
                    endcase
                    fpu_store = ex.segment[4];
                end
                3'd3: begin
                    case (ex.segment[5:3])
                        0, 2, 3: fpu_bytes = 7'd4;
                        5, 7: fpu_bytes = 7'd10;
                        default: fpu_bytes = 7'd0;
                    endcase
                    fpu_store = ex.segment[4];
                end
                3'd5: begin
                    case (ex.segment[5:3])
                        0, 2, 3: fpu_bytes = 7'd8;
                        4, 6: fpu_bytes = ex.operand32 ? 7'd108 : 7'd94;
                        7: fpu_bytes = 7'd2;
                        default: fpu_bytes = 7'd0;
                    endcase
                    fpu_store = ex.segment[4];
                end
                default: begin
                    case (ex.segment[5:3])
                        0, 2, 3: fpu_bytes = 7'd2;
                        4, 6: fpu_bytes = 7'd10;
                        5, 7: fpu_bytes = 7'd8;
                        default: fpu_bytes = 7'd0;
                    endcase
                    fpu_store = ex.segment[4];
                end
            endcase
        end
    end
    assign fpu_probe = fpu_check && cr0[31] && !fpu_blocked && !fpu_frozen && !read_step[1];
    // The numeric unit records the address it receives as the operand pointer:
    // a linear address in real and virtual-8086 mode, a segment offset in
    // protected mode, where the base is added to its memory requests instead.
    assign fpu_segment_base = !protected_segments ? 32'b0 :
                              ex.memory_segment == 3'd1 ? cs_base : segment_base[ex.memory_segment];
    assign fpu_operand_selector = ex.memory_segment == 3'd1 ? cs : segment_selector[ex.memory_segment];
    /* verilator lint_off PINCONNECTEMPTY */
    intel_8087 #(.VARIANT(2), .AW(32)) numeric_unit (
        .clk, .rst_n, .cmd_valid_i(fpu_valid), .cmd_ready_o(fpu_ready),
        .opcode_i(ex.segment[15:8]), .modrm_i(ex.segment[7:0]),
        .address_i(ex.address - fpu_segment_base),
        .instruction_i(protected_segments ? ex.ip : cs_base + ex.ip), .cpu_wait_i(1'b0),
        .cs_sel_i(cs), .ds_sel_i(fpu_operand_selector), .protected_i(protected_segments),
        .opsize32_i(ex.operand32), .ax_write_o(fpu_ax_write), .ax_o(fpu_ax),
        .mem_valid_o(fpu_mem_valid), .mem_write_o(fpu_mem_write), .mem_address_o(fpu_mem_address),
        .mem_wdata_o(fpu_mem_wdata), .mem_ready_i(data_request_ready), .mem_rdata_i(load_data[7:0]),
        .busy_o(), .int_o(fpu_exception), .done_o(fpu_done), .unsupported_o(fpu_unsupported),
        .control_o(), .status_o(), .tags_o(), .registers_o()
    );
    /* verilator lint_on PINCONNECTEMPTY */

    always_comb begin
        divisor_value = ex.memory_destination ? pointer_offset : ex.source;
        dividend_value = {ex.auxiliary, ex.destination};
        if (ex.byte_op) begin
            divisor_value[31:8] = {24{ex.segment[0] && divisor_value[7]}};
            dividend_value = {{48{ex.segment[0] && ex.destination[15]}}, ex.destination[15:0]};
        end else if (!ex.operand32) begin
            divisor_value[31:16] = {16{ex.segment[0] && divisor_value[15]}};
            dividend_value = {{32{ex.segment[0] && ex.auxiliary[15]}},
                              ex.auxiliary[15:0], ex.destination[15:0]};
        end
        dividend_negative = ex.segment[0] && dividend_value[63];
        divisor_negative = ex.segment[0] && divisor_value[31];
        quotient_negative = dividend_negative ^ divisor_negative;
        dividend_magnitude = dividend_negative ? -dividend_value : dividend_value;
        divisor_magnitude = divisor_negative ? -divisor_value : divisor_value;
        if (ex.segment[0]) begin
            quotient_limit = ex.byte_op ? 64'h80 : ex.operand32 ? 64'h8000_0000 : 64'h8000;
            if (!quotient_negative) quotient_limit -= 1;
        end else quotient_limit = ex.byte_op ? 64'hff : ex.operand32 ? 64'hffff_ffff : 64'hffff;
    end
    assign quotient_value = quotient_negative ? -quotient_magnitude[31:0] : quotient_magnitude[31:0];
    assign remainder_value = dividend_negative ? -remainder_magnitude : remainder_magnitude;
    assign divide_bad = ex.op == DIV && !divide_read &&
                         (divisor_magnitude == 0 || (divide_done && quotient_magnitude > quotient_limit));
    assign divide_start = ex_valid && ex.op == DIV && !divide_read && !divide_started && !divide_bad;
    /* verilator lint_off PINCONNECTEMPTY */
    intel_80386_divider divider (
        .clk, .rst_n, .start_i(divide_start), .dividend_i(dividend_magnitude), .divisor_i(divisor_magnitude),
        .busy_o(), .done_o(divide_done), .quotient_o(quotient_magnitude), .remainder_o(remainder_magnitude)
    );
    /* verilator lint_on PINCONNECTEMPTY */

    // VM86 always uses the I/O bitmap. Protected mode uses it above IOPL.
    // Two map bytes are always read, so the byte after the last one used must
    // also lie inside the TSS.
    assign io_check_needed = cr0[0] && (vm86 || cpl > architectural_flags[13:12]) &&
                             (ex.op == IO_IN || ex.op == IO_OUT ||
                              (string_active && (ex.op == INS || ex.op == OUTS)));
    assign io_check_pending = io_check_needed && io_check_state != IO_ALLOWED;
    assign io_bitmap_offset = 32'(io_bitmap_base) + 32'(io_port[15:3]);
    assign io_bitmap_mask = ((16'd1 << io_size) - 1'b1) << io_port[2:0];
    assign io_bitmap_outside = !tr_32bit || tr_limit < 32'h67 ||
                               (io_check_state == IO_BITMAP_BITS &&
                                io_bitmap_offset + 32'd1 > tr_limit);
    assign io_bitmap_read = io_check_pending && !io_bitmap_outside && io_check_state != IO_DENIED;

    always_ff @(posedge clk) begin
        if (!rst_n || ex_done || deliver_fault) begin
            io_check_state <= IO_BITMAP_BASE;
            io_bitmap_base <= 0;
        end else if (ex_valid && io_bitmap_read && data_request_ready && !data_fault) begin
            if (io_check_state == IO_BITMAP_BASE) begin
                io_bitmap_base <= load_data[15:0];
                io_check_state <= IO_BITMAP_BITS;
            end else
                io_check_state <= |(load_data[15:0] & io_bitmap_mask) ? IO_DENIED : IO_ALLOWED;
        end
    end

    assign io_valid = ex_valid && !io_check_pending && !early_fault && (ex.op == IO_IN || ex.op == IO_OUT || string_port_transfer) &&
                      write_buffer_empty;
    assign io_write = ex.op == IO_OUT || string_port_out;
    assign io_port = (ex.op == INS || ex.op == OUTS) ? ex.string_port : ex.address[15:0];
    assign io_size = ex.byte_op ? 3'd1 : ex.operand32 ? 3'd4 : 3'd2;
    assign io_wdata = string_port_out ? string_read_value : ex.source;
    assign serializing = ex.op == READ_CR0 || ex.op == WRITE_CR0 || ex.op == CLTS || ex.op == LMSW ||
                         ex.op == READ_CR2 || ex.op == WRITE_CR2 || ex.op == READ_CR3 ||
                         ex.op == WRITE_CR3 || ex.op == READ_DR || ex.op == WRITE_DR ||
                         load_segment || table_operand || segment_query || ex.op == LLDT || ex.op == LTR ||
                         ((push_stack || pop_stack) && !fast_stack) || real_transfer || string_read_once || stack_all ||
                         ex.op == MUL || ex.op == XCHG || ex.op == SCAS || ex.op == CMPS || ex.op == DIV || protected_irq || ex.op == JMP_FAR_MEM || task_jump ||
                         ex.op == INVLPG || ex.op == CACHE_FLUSH ||
                         ex.op == XADD || ex.op == CMPXCHG || ex.op == CPUID_OP;
    // Finish any old fetch before changing the interpretation of physical requests.
    assign drain_fetch = ex_valid && (task_jump || ex.op == WRITE_CR3 || ex.op == INVLPG ||
                                     (ex.op == WRITE_CR0 && cr0[31] != ex.source[31]));
    // CR0.PG requires PE. Both writes serialize with the oldest memory operation.
    assign invalidate_translation = task_cr3_ready || (ex_done &&
                                    (ex.op == WRITE_CR3 || ex.op == INVLPG ||
                                     (ex.op == WRITE_CR0 && cr0[31] != ex.source[31])));
    assign bad_cr0 = ex.op == WRITE_CR0 && ((!CX5X86 && ex.source[30:29] == 2'b01) || (ex.source[31] && !ex.source[0]));
    assign bad_data = ex_valid && memory_op && data_request_ready && data_fault;

    // System instructions that exist only in protected mode.
    assign undefined_mode = !protected_segments &&
                            (ex.op == LLDT || ex.op == LTR || segment_query || ex.op == ARPL ||
                             (ex.op == READ_SEG && ex.segment[2:1] == 2'b11));
    // CPL 0 only (i486 PRM §6.6.1). V86 mode runs at CPL 3.
    assign privileged = cr0[0] && cpl != 0 &&
                        (ex.op inside {HALT, CLTS, LGDT, LIDT, LLDT, LTR, LMSW, READ_CR0, READ_CR2, READ_CR3,
                                       WRITE_CR0, WRITE_CR2, WRITE_CR3, READ_DR, WRITE_DR, INVLPG, CACHE_FLUSH});
    assign iopl_sensitive = cr0[0] && cpl > architectural_flags[13:12] &&
                            (ex.op == CLI || ex.op == STI ||
                             (vm86 && (ex.op == PUSHF || ex.op == POPF || ex.op == IRET_REAL ||
                                       (ex.op == IRQ_GATE && !ex.hardware_irq && ex.segment[8]))));
    assign debug_locked = (ex.op == READ_DR || ex.op == WRITE_DR) && debug_register[7][13];
    // A taken branch checks its target against the CS limit before it retires.
    assign near_branch = ((ex.op == JMP_NEAR || ex.op == CALL_NEAR) && !indirect_read) || ex.op == JMP_FAR ||
                         (ex.op == JCC && condition(ex.segment[3:0], condition_flags)) ||
                         (ex.op == LOOP_BRANCH && loop_taken);
    always_comb begin
        branch_target = ex.op == JMP_FAR ? ex.auxiliary : ex.next_ip;
        if (indirect_near) begin
            branch_target = ex.memory_destination ? pointer_offset : ex.source;
            if (!ex.operand32) branch_target[31:16] = 0;
        end
    end
    assign near_fault = near_branch && branch_target > (ex.op == JMP_FAR ? 32'hffff : segment_limit[1]);
    assign return_fault = ex.op == RET_NEAR &&
                          (ex.operand32 ? load_data : 32'(load_data[15:0])) > segment_limit[1];

    always_comb begin
        early_fault = ex_valid;
        early_vector = 8'd13;
        early_error = 16'b0;
        if (|ex.code_break) early_vector = 8'd1;
        else if (ex.op == FETCH_FAULT) begin
            early_vector = 8'd14;
            early_error = {13'b0, user_mode, 1'b0, ex.segment[0]};
        end else if (ex.op == RAISE_UD || undefined_mode || (ex.op == CPUID_OP && !cx_ctl[4])) early_vector = 8'd6;
        else if (ex.op == RAISE_GP || privileged || iopl_sensitive) early_vector = 8'd13;
        else if (debug_locked) early_vector = 8'd1;
        else if (fpu_unavailable) early_vector = 8'd7;
        else if (deliver_mf) early_vector = 8'd16;
        else if (bad_cr0) early_vector = 8'd13;
        else if (divide_bad || decimal_divide) early_vector = 8'd0;
        else if (io_check_pending && (io_bitmap_outside || io_check_state == IO_DENIED)) early_vector = 8'd13;
        else if (bad_vector) early_vector = 8'd8;
        else if (near_fault) early_vector = 8'd13;
        else if (selector_phase && bad_selector) early_error = load_error;
        else if (protected_irq && gate_done && gate_invalid) begin
            early_vector = gate_vector;
            early_error = gate_error;
        end else if (task_jump && task_done && task_invalid && !task_unsupported) begin
            early_vector = task_vector;
            early_error = task_error;
        end else if (check_active && (limit_fault || type_fault)) begin
            early_vector = request_segment == 3'd2 ? 8'd12 : 8'd13;
            early_error = {15'b0, ex.op == IRQ_GATE && ex.hardware_irq};
        end else if (check_active && misaligned) early_vector = 8'd17;
        else early_fault = 1'b0;
    end

    // Faults found in the reply: a failed translation, then the descriptor that
    // was read, then a near return address.
    always_comb begin
        late_fault = 1'b1;
        late_vector = 8'd13;
        late_error = 16'b0;
        if (bad_data && data_walk_fault && !fpu_started) begin
            late_vector = 8'd14;
            late_error = {13'b0, data_user, data_write, data_fault_present};
        end else if (ex_valid && data_request_ready && !bad_data && load_fault) begin
            late_vector = load_vector;
            late_error = load_error;
        end else if (ex_valid && data_request_ready && !bad_data && bound_fault) begin
            late_vector = 8'd5;
        end else if (!(ex_valid && data_request_ready && !bad_data && return_fault))
            late_fault = 1'b0;
    end

    // i486 PRM §9.9.8. A second fault while one is delivered becomes #DF when
    // both are contributory, or after a page fault. A third one shuts down.
    function automatic logic contributory(input logic [7:0] vector);
        return vector == 8'd0 || (vector >= 8'd10 && vector <= 8'd13);
    endfunction
    assign deliver_fault = early_fault || late_fault;
    always_comb begin
        fault_vector = early_fault ? early_vector : late_vector;
        fault_error = early_fault ? early_error : late_error;
        shutdown = deliver_fault && ex.exception && ex.vector == 8'd8;
        if (ex.exception && ((contributory(ex.vector) && contributory(fault_vector)) ||
                             (ex.vector == 8'd14 && (contributory(fault_vector) || fault_vector == 8'd14)))) begin
            fault_vector = 8'd8;
            fault_error = 16'b0;
        end
    end

    // Debug traps taken after an instruction completes.
    // ASSUMPTION: a load of SS takes no single-step trap, so that the following
    // ESP load stays paired with it. The trap comes after the next instruction.
    assign trap_now = ex_done && ex.op != INVALID &&
                      ((ex.single_step && !(ex.op inside {IRQ_GATE, INT_REAL, TASK_JMP}) &&
                        !((ex.op == LOAD_SEG || ex.op == POP_SEG) && ex.segment[2:0] == 3'd2)) ||
                       |data_hits || (task_jump && task_trap));

    assign ex_done = ex_ready && !deliver_fault;
    assign ex_ready = ex_valid && !(ex.op == INTO && condition_flags[4]) &&
                     (!drain_fetch || !fetch_valid) &&
                     (!memory_op || (data_request_ready && (!sequenced_operand || final_read))) &&
                     (!real_transfer || real_final) && (!stack_all || stack_all_step == 7) &&
                     (!scan_more || string_break) && !cmps_source && (ex.op != DIV || divide_done) &&
                     (!protected_irq || (gate_done && !gate_task_target)) && (!task_jump || task_done) &&
                     !string_source_read && !push_operand_read && !pop_operand_read && !indirect_read && !rmw_read && (ex.op != FPU || fpu_done) && !fpu_frozen &&
                     !string_port_in && !ins_probe && !io_check_pending &&
                     ((!string_write && !string_port_out) || !string_more || string_break) &&
                     ((ex.op != IO_IN && ex.op != IO_OUT && !string_port_out) || (io_valid && io_ready)) &&
                     ((ex.op != HALT && !serializing) || push_stack || ex.op == PUSHA || ex.op == CALL_FAR || write_buffer_empty);
    assign ex_writes = ex_done && ex.writes_reg && (!segment_query || query_match);

    assign condition_flags = {architectural_flags[11], architectural_flags[7], architectural_flags[6],
                              architectural_flags[2], architectural_flags[0]};
    function automatic logic condition(input logic [3:0] cc, input logic [4:0] flags);
        case (cc[3:1])
            0: return flags[4] ^ cc[0];                      // OF
            1: return flags[0] ^ cc[0];                       // CF
            2: return flags[2] ^ cc[0];                       // ZF
            3: return (flags[0] || flags[2]) ^ cc[0];
            4: return flags[3] ^ cc[0];                       // SF
            5: return flags[1] ^ cc[0];                       // PF
            6: return (flags[3] ^ flags[4]) ^ cc[0];
            7: return (flags[2] || (flags[3] ^ flags[4])) ^ cc[0];
        endcase
    endfunction

    assign loop_count = ex.destination - 1;
    assign loop_taken = ex.segment[1:0] == 3 ?
                        (ex.address32 ? ex.destination == 0 : ex.destination[15:0] == 0) :
                        (ex.address32 ? loop_count != 0 : loop_count[15:0] != 0) &&
                        (ex.segment[1] || architectural_flags[6] == ex.segment[0]);

    // The new task's state is loaded when the switch completes, or before a fault
    // that belongs to the new task.
    assign task_commit = ex_valid && task_jump && task_committed && (task_done || deliver_fault);
    assign fast_stack = CX5X86 && (ex.op == PUSH || ex.op == POP || ex.op == CALL_NEAR || ex.op == RET_NEAR);
    logic redirect_needed, mispredicted;
    assign redirect_needed = ex.op == JMP_NEAR || ex.op == JMP_FAR || ex.op == CALL_NEAR || ex.op == RET_NEAR ||
                             string_op || serializing ||
                             (ex.op == JCC && condition(ex.segment[3:0], condition_flags)) ||
                             (ex.op == LOOP_BRANCH && loop_taken);
    assign mispredicted = ex_result.next_ip != ex.predicted_ip;
    assign redirect = fpu_yield || (ex_done && (CX5X86 && ex.predicted ? mispredicted : redirect_needed));
    always_comb begin
        case (ex.op)
            TASK_JMP: next_ip = task_ip;
            JMP_FAR, JMP_NEAR, CALL_NEAR: next_ip = branch_target;
            IRQ_GATE, IRET_PROT, CALL_PROT, RET_FAR_PROT, JMP_FAR_PROT: next_ip = gate_ip;
            RET_NEAR: next_ip = ex.operand32 ? load_data : 32'(load_data[15:0]);
            IRET_REAL, RET_FAR: next_ip = pointer_offset;
            CALL_FAR: next_ip = ex.memory_destination ? pointer_offset : 32'(ex.auxiliary[15:0]);
            INT_REAL, JMP_FAR_MEM: next_ip = 32'(load_data[15:0]);
            default: next_ip = fpu_yield || string_more ? ex.ip : ex.next_ip;
        endcase
    end
    assign redirect_addr = (task_jump ? task_bases[63:32] : protected_irq ? gate_cs_base :
                            (real_transfer || ex.op == JMP_FAR_MEM) ? {12'b0, transfer_cs, 4'b0} :
                            ex.op == JMP_FAR ? {12'b0, ex.segment, 4'b0} :
                            cs_base) + ex_result.next_ip;
    assign stop_fetch = (ex_valid && (ex.op == HALT || ex.op == INVALID ||
                                     (ex.op == FPU && fpu_unsupported))) ||
                        (wb_valid && (wb.op == HALT || wb.op == INVALID));
    assign control_retire = redirect || stop_fetch || deliver_fault;

    // Address operands from the immediately preceding EX stage interlock.
    // Ordinary register operands forward from EX and WB.
    function automatic logic address_needs(input logic [2:0] reg_index);
        return (d1.uses_base && d1.base == reg_index) || (d1.uses_index && d1.index == reg_index) ||
               (CX5X86 && ((d1.op == XLAT && reg_index == 3'd0) ||
                           (d1.op == BIT_OP && d1.memory_destination && !d1.immediate_src && d1.src == reg_index)));
    endfunction
    assign agi_stall = d1_valid && ((ex_valid && ex.writes_reg && address_needs(ex.dst)) ||
                                    (CX5X86 && ac2_valid && ac2.writes_reg && address_needs(ac2.dst)));
    // PUSH, POP, CALL and RET do not flush, so an address that uses ESP waits
    // for them. Operand reads of ESP are forwarded from EX instead.
    function automatic logic moves_stack(input operation_t op);
        return op == PUSH || op == POP || op == CALL_NEAR || op == RET_NEAR;
    endfunction
    assign flow_stall = CX5X86 && d1_valid && address_needs(3'd4) &&
                        ((ac2_valid && moves_stack(ac2.op)) || (ex_valid && moves_stack(ex.op)));
    assign iss = CX5X86 ? ac2 : d1;
    assign iss_valid = CX5X86 ? ac2_valid : d1_valid;
    assign iss_address = CX5X86 ? ac2_address : d2_address;
    assign issue = iss_valid && (!ex_valid || ex_done) && (CX5X86 || !agi_stall) && !control_retire &&
                   !(CX5X86 && cx_ctl[6]) &&
                   !irq_pending && !debug_pending && !trap_now;
    assign advance_d1 = CX5X86 ? d1_valid && (!ac2_valid || issue) && !agi_stall && !flow_stall &&
                                 !control_retire && !irq_pending && !debug_pending && !trap_now
                               : issue;
    assign decode_incomplete = queued_bytes < {1'b0, length} || queued_bytes == 0;
    assign accept_decode = (!d1_valid || advance_d1) && !control_retire && !irq_pending && !debug_pending && !trap_now &&
                           !halted && !unsupported && (!decode_incomplete || fetch_blocked);
    assign consume = accept_decode && !decode_incomplete ? length : 5'b0;

    // Prediction is looked up as an instruction leaves decode and checked in EX.
    if (CX5X86) begin : predictor
        cyrix_cx5x86_bpu bpu (
            .clk, .rst_n, .btb_enable(cx_ctl[1]), .stack_enable(cx_ctl[0]),
            .lookup_addr(cs_base + fetch_ip),
            .lookup_accept(accept_decode && !decode_incomplete),
            .lookup_branch(decode.op == JMP_NEAR || decode.op == JCC || decode.op == LOOP_BRANCH ||
                           decode.op == CALL_NEAR),
            .lookup_conditional(decode.op == JCC || decode.op == LOOP_BRANCH),
            .lookup_call(decode.op == CALL_NEAR), .lookup_return(decode.op == RET_NEAR),
            .lookup_fall_through(fetch_ip + 32'(length)),
            .predict(bp_predict), .target(bp_target),
            .update(ex_done && (ex.op == JMP_NEAR || ex.op == CALL_NEAR || ex.op == JCC ||
                                ex.op == LOOP_BRANCH)),
            .update_addr(cs_base + ex.ip),
            .update_taken(!((ex.op == JCC && !condition(ex.segment[3:0], condition_flags)) ||
                            (ex.op == LOOP_BRANCH && !loop_taken))),
            .update_target(ex_result.next_ip)
        );
    end else begin : no_predictor
        assign bp_predict = 1'b0;
        assign bp_target = '0;
    end
    assign cx_predict = CX5X86 && accept_decode && !decode_incomplete && bp_predict;
    assign cx_events = {loop_reused,
                        CX5X86 && ex_done && !ex.predicted && near_branch,
                        CX5X86 && ex_done && ex.predicted && mispredicted,
                        CX5X86 && ex_done && ex.predicted && !mispredicted};

    // Instruction breakpoints, evaluated as an instruction enters EX. RF
    // suppresses them for the first instruction after it was loaded.
    logic [3:0] code_hits;
    always_comb begin
        for (int i = 0; i < 4; i++)
            code_hits[i] = |debug_register[7][2*i +: 2] && debug_register[7][16+4*i +: 4] == 0 &&
                           debug_register[i] == cs_base + iss.ip && !(architectural_flags[16] && !ex_valid);
    end

    function automatic logic [31:0] read_wb(input logic [2:0] reg_index);
        if (wb_valid && wb.writes_reg && wb.dst == reg_index) return wb.result;
        return gpr[reg_index];
    endfunction

    function automatic logic [31:0] read_forwarded(input logic [2:0] reg_index);
        if (ex_writes && ex.dst == reg_index) return ex_result.result;
        if (fast_stack && ex_done && reg_index == 3'd4) return stack_pointer;
        return read_wb(reg_index);
    endfunction

    always_comb begin
        d2_source = read_forwarded(iss.src);
        if (iss.high_src) d2_source = {24'b0, d2_source[15:8]};
        if (iss.immediate_src) d2_source = iss.immediate;
        d2_destination = read_forwarded(iss.dst);
        if (iss.op == XCHG || iss.op == XADD) d2_auxiliary = read_forwarded(iss.src);
        else if (iss.op == CMPXCHG) d2_auxiliary = read_forwarded(3'd0);
        else if (iss.op == SHIFT && iss.segment[3] && !iss.segment[5]) d2_auxiliary = iss.immediate;
        else d2_auxiliary = read_forwarded(iss.op == POP || iss.op == LEAVE ? iss.dst :
                                          (iss.op == MUL || iss.op == DIV) ? 3'd2 : 3'd1);
        d2_multiplier = iss.immediate;
        d2_port = 16'(read_forwarded(3'd2));
        if (iss.op == STOS || iss.op == MOVS || iss.op == INS || iss.op == CMPS)
            d2_destination = read_forwarded(3'd7);
        if (iss.op == MOVS || iss.op == LODS || iss.op == OUTS || iss.op == CMPS)
            d2_source = read_forwarded(3'd6);
        if (iss.op == SCAS) d2_source = read_forwarded(3'd7);
        if (iss.op == CALL_NEAR || iss.op == PUSH || iss.op == POP || iss.op == RET_NEAR ||
            iss.op == PUSHF || iss.op == POPF || iss.op == PUSH_SEG || iss.op == POP_SEG ||
            iss.op == INT_REAL || iss.op == IRQ_GATE || iss.op == INTO || iss.op == IRET_REAL || iss.op == IRET_PROT || iss.op == RET_FAR || iss.op == CALL_FAR ||
            iss.op == PUSHA || iss.op == POPA || iss.op == ENTER || iss.op == CALL_PROT ||
            iss.op == RET_FAR_PROT || iss.op == JMP_FAR_PROT)
            d2_destination = read_forwarded(3'd4);
        if (iss.op == LEAVE) begin
            d2_destination = read_forwarded(3'd4);
            if (stack32) d2_destination = d2_auxiliary;
            else d2_destination[15:0] = d2_auxiliary[15:0];
        end
        d2_address = d1.displacement;
        if (d1.uses_base) d2_address += read_wb(d1.base);
        if (d1.uses_index) d2_address += read_wb(d1.index) << d1.scale;
        d1_al = read_forwarded(3'd0);
        d1_index_source = d1.immediate_src ? d1.immediate : read_forwarded(d1.src);
        if (d1.op == XLAT) d2_address += {24'b0, CX5X86 ? d1_al[7:0] : d2_destination[7:0]};
        d2_bit_index = d1.operand32 ? $signed(d1_index_source) :
                                      $signed({{16{d1_index_source[15]}}, d1_index_source[15:0]});
        if (d1.op == BIT_OP && d1.memory_destination && !d1.immediate_src)
            d2_address += d1.operand32 ? 32'((d2_bit_index >>> 5) <<< 2) :
                                        32'((d2_bit_index >>> 4) <<< 1);
        if (!d1.address32) d2_address = {16'b0, d2_address[15:0]};
        d2_string_base = d1.memory_segment == 3'd1 ? cs_base : segment_base[d1.memory_segment];
        if (d1.op == LOAD || d1.op == XLAT || d1.op == STORE || d1.op == LGDT || d1.op == LIDT || d1.op == LOAD_POINTER ||
            d1.op == CMP_MEM || d1.op == INVLPG || d1.op == MOV_EXTEND || d1.op == FPU || d1.memory_source ||
            d1.op == BOUND_OP ||
            d1.memory_destination)
            d2_address += d2_string_base;
        if (d1.op == MOVS || d1.op == LODS || d1.op == SCAS || d1.op == OUTS || d1.op == CMPS)
            d2_address = d2_string_base;
    end

    always_comb begin
        case (ex.op)
            ADD, INC, XADD: alu_op = intel_80386_pkg::ALU_ADD;
            ADC: alu_op = intel_80386_pkg::ALU_ADC;
            SBB: alu_op = intel_80386_pkg::ALU_SBB;
            OR_OP: alu_op = intel_80386_pkg::ALU_OR;
            AND_OP, TEST_OP: alu_op = intel_80386_pkg::ALU_AND;
            CMP_OP, CMP_MEM, SUB, DEC, NEG, SCAS, CMPS: alu_op = intel_80386_pkg::ALU_SUB;
            default: alu_op = intel_80386_pkg::ALU_XOR;
        endcase
    end

    always_comb begin
        factor_a = ex.memory_source ? load_data : ex.source;
        factor_b = ex.op == IMUL_IMMEDIATE ? ex.auxiliary : ex.destination;
        if (ex.op == IMUL || ex.op == IMUL_IMMEDIATE) begin
            if (ex.operand32) begin
                product = $signed(factor_a) * $signed(factor_b);
                multiply_overflow = product[63:32] != {32{product[31]}};
            end else begin
                product = 64'($signed(factor_a[15:0]) * $signed(factor_b[15:0]));
                multiply_overflow = product[63:16] != {48{product[15]}};
            end
        end else if (ex.segment[0]) begin
            if (ex.byte_op) begin
                product = 64'($signed(factor_a[7:0]) * $signed(ex.destination[7:0]));
                multiply_overflow = product[15:8] != {8{product[7]}};
            end else if (ex.operand32) begin
                product = $signed(factor_a) * $signed(ex.destination);
                multiply_overflow = product[63:32] != {32{product[31]}};
            end else begin
                product = 64'($signed(factor_a[15:0]) * $signed(ex.destination[15:0]));
                multiply_overflow = product[31:16] != {16{product[15]}};
            end
        end else if (ex.byte_op) begin
            product = 64'(factor_a[7:0]) * 64'(ex.destination[7:0]);
            multiply_overflow = product[15:8] != 0;
        end else if (ex.operand32) begin
            product = 64'(factor_a) * 64'(ex.destination);
            multiply_overflow = product[63:32] != 0;
        end else begin
            product = 64'(factor_a[15:0]) * 64'(ex.destination[15:0]);
            multiply_overflow = product[31:16] != 0;
        end
    end

    assign shift_width = ex.byte_op ? 2'd0 : ex.operand32 ? 2'd2 : 2'd1;
    assign shift_destination = ex.memory_destination ? pointer_offset :
                               ex.high_dst ? {24'b0, ex.destination[15:8]} : ex.destination;
    assign shift_result = ex.segment[3] ?
        intel_80386_pkg::double_shift(ex.segment[4], shift_width, shift_destination,
                                     ex.source, ex.auxiliary[7:0], architectural_flags) :
        intel_80386_pkg::shift(ex.segment[2:0], shift_width, shift_destination,
                             ex.source[7:0], architectural_flags);

    always_comb begin
        scan_source = ex.memory_source ? load_data : ex.source;
        if (!ex.operand32) scan_source[31:16] = 0;
        scan_index = ex.destination;
        for (int i = 0; i < 32; i++) begin
            if (ex.segment[0] && scan_source[i]) scan_index = 32'(i);
            if (!ex.segment[0] && scan_source[31-i]) scan_index = 32'(31-i);
        end
    end

    logic [31:0] alu_destination;
    assign arpl_adjusts = 2'(ex.memory_destination ? pointer_offset : ex.destination) < ex.source[1:0];
    logic [31:0] old_value, base, value;
    always_comb begin
        old_value = '0;
        base = '0;
        value = '0;
        alu_destination = ex.high_dst ? {24'b0, ex.destination[15:8]} : ex.destination;
        alu_result = intel_80386_pkg::alu(
            alu_op, ex.byte_op ? 2'd0 : ex.operand32 ? 2'd2 : 2'd1,
            ex.op == NEG ? 32'b0 : ex.op == CMPS ? string_read_value :
                ex.memory_source && ex.op == TEST_OP || ex.op == CMP_MEM && ex.memory_destination ?
                load_data : alu_destination,
            ex.op == NEG ? alu_destination :
                (ex.op == CMP_MEM && !ex.memory_destination) || ex.op == SCAS || ex.op == CMPS ||
                (ex.memory_source && ex.op != TEST_OP) ? load_data : ex.source, condition_flags[0]
        );
        ex_result = '0;
        ex_result.op = (ex.op == FPU && (fpu_unsupported || bad_data)) ||
                       (task_jump && task_invalid) ? INVALID : ex.op;
        ex_result.writes_reg = ex.writes_reg && ex_result.op != INVALID &&
                               (ex.op != FPU || fpu_ax_write);
        case (ex.op)
            ADD, XOR_OP, OR_OP, CMP_OP, CMP_MEM, SUB, INC, DEC, AND_OP, TEST_OP, NEG, SCAS, CMPS, ADC, SBB, XADD:
                ex_result.writes_flags = 1'b1;
            default: ;
        endcase
        ex_result.flags = rmw_access ? rmw_result[63:32] : alu_result[63:32];
        if (ex.op == SHIFT) begin
            ex_result.writes_flags = |shift_result[95:64];
            ex_result.flags = (architectural_flags & ~shift_result[95:64]) |
                              (shift_result[63:32] & shift_result[95:64]);
        end
        if (ex.op == BIT_SCAN) begin
            ex_result.writes_flags = 1'b1;
            ex_result.flags = architectural_flags;
            ex_result.flags[6] = scan_source == 0;
        end
        if (segment_query) begin
            ex_result.writes_reg = ex.writes_reg && query_match && ex_result.op != INVALID;
            ex_result.writes_flags = 1'b1;
            ex_result.flags = architectural_flags;
            ex_result.flags[6] = query_match;
        end
        if (ex.op == BIT_OP) begin
            ex_result.writes_flags = 1'b1;
            ex_result.flags = architectural_flags;
            ex_result.flags[0] = ex.memory_destination && !rmw_access ? load_data[bit_index] :
                                                                          bit_old[bit_index];
        end
        if (CX5X86 && ex.op == CMPXCHG) begin
            ex_result.writes_flags = 1'b1;
            ex_result.flags = cx_compare[63:32];
        end
        if (CX5X86 && ex.op == DECIMAL) begin
            ex_result.writes_flags = 1'b1;
            ex_result.flags = decimal_flags;
        end
        if (ex.op == ARPL) begin
            ex_result.writes_flags = 1'b1;
            ex_result.flags = architectural_flags;
            ex_result.flags[6] = arpl_adjusts;
        end
        if (ex.op == MUL || ex.op == IMUL || ex.op == IMUL_IMMEDIATE) begin
            ex_result.writes_flags = 1'b1;
            ex_result.flags = architectural_flags;
            ex_result.flags[0] = multiply_overflow;
            ex_result.flags[11] = multiply_overflow;
        end
        if (ex.op == POPF) ex_result.writes_flags = ex.operand32;
        if (ex.op == INC || ex.op == DEC) ex_result.flags[0] = condition_flags[0];
        if (ex_result.op == INVALID || ((ex.op == SCAS || ex.op == CMPS) && !scan_enabled)) ex_result.writes_flags = 1'b0;
        ex_result.dst = ex.dst;
        ex_result.ip = ex.ip;
        ex_result.next_ip = ((ex.op == JCC && !condition(ex.segment[3:0], condition_flags)) ||
                             (ex.op == LOOP_BRANCH && !loop_taken)) ? ex.address : next_ip;
        ex_result.segment = task_jump ? task_selectors[31:16] : (real_transfer || ex.op == JMP_FAR_MEM) ? transfer_cs : ex.segment;
        ex_result.hardware_irq = ex.hardware_irq;
        case (ex.op)
            MOV_REG: ex_result.result = ex.source;
            XCHG: ex_result.result = ex.memory_destination ? pointer_offset : ex.source;
            MOV_IMM, LEA: ex_result.result = ex.address;
            LOAD, LODS, XLAT: ex_result.result = load_data;
            SHIFT: ex_result.result = shift_result[31:0];
            NOT_OP: ex_result.result = ~alu_destination;
            ARPL: ex_result.result = {ex.destination[31:2], arpl_adjusts ? ex.source[1:0] : ex.destination[1:0]};
            BIT_OP: ex_result.result = bit_modified;
            BIT_SCAN: ex_result.result = scan_index;
            MUL, IMUL, IMUL_IMMEDIATE: ex_result.result = product[31:0];
            LOOP_BRANCH: ex_result.result = loop_count;
            POP, LEAVE: ex_result.result = ex.operand32 ? load_data : {ex.auxiliary[31:16], load_data[15:0]};
            POPF, IRET_REAL: ex_result.result = load_data;
            READ_SEG: ex_result.result = {16'b0, segment_value};
            TASK_JMP: ex_result.result = task_flags;
            IRQ_GATE, IRET_PROT: ex_result.result = gate_flags;
            MOV_EXTEND: ex_result.result = extended_move;
            FPU: ex_result.result = {16'b0, fpu_ax};
            ENTER: ex_result.result = ex.operand32 ? stack_pointer :
                                      {ex.source[31:16], stack_pointer[15:0]};
            LAHF: ex_result.result = (architectural_flags & 32'hd5) | 32'h2;
            SAHF: ex_result.result = ex.source;
            SETCC: ex_result.result = {31'b0, condition(ex.segment[3:0], condition_flags)};
            BSWAP: ex_result.result = {ex.destination[7:0], ex.destination[15:8],
                                       ex.destination[23:16], ex.destination[31:24]};
            DECIMAL: ex_result.result = decimal_result;
            XADD: ex_result.result = ex.memory_destination ? pointer_offset : alu_result[31:0];
            SMSW: ex_result.result = cr0;
            QUERY_DESC: ex_result.result = ex.segment[0] ? new_segment_limit : (load_data & 32'h00f0_ff00);
            SIGN_EXTEND: begin
                if (ex.segment[0]) ex_result.result = {32{ex.operand32 ? ex.source[31] : ex.source[15]}};
                else if (ex.operand32) ex_result.result = {{16{ex.source[15]}}, ex.source[15:0]};
                else ex_result.result = {{24{ex.source[7]}}, ex.source[7:0]};
            end
            LOAD_POINTER: ex_result.result = pointer_offset;
            IO_IN: ex_result.result = io_rdata;
            READ_CR0: ex_result.result = cr0;
            READ_CR2: ex_result.result = cr2;
            READ_CR3: ex_result.result = cr3;
            READ_DR: ex_result.result = debug_register[ex.segment[2:0]];
            default: ex_result.result = alu_result[31:0];
        endcase
        if (ex.op == DIV) begin
            ex_result.writes_secondary = !ex.byte_op && ex_result.op != INVALID;
            ex_result.secondary_dst = 3'd2;
            ex_result.secondary_result = ex.operand32 ? remainder_value :
                                                         {ex.auxiliary[31:16], remainder_value[15:0]};
            if (ex.byte_op)
                ex_result.result = {ex.destination[31:16], remainder_value[7:0], quotient_value[7:0]};
            else ex_result.result = ex.operand32 ? quotient_value :
                                                  {ex.destination[31:16], quotient_value[15:0]};
        end else if (ex.op == MUL) begin
            ex_result.writes_secondary = !ex.byte_op && ex_result.op != INVALID;
            ex_result.secondary_dst = 3'd2;
            ex_result.secondary_result = ex.operand32 ? product[63:32] :
                                                         {ex.auxiliary[31:16], product[31:16]};
            if (ex.byte_op || !ex.operand32) ex_result.result[31:16] = ex.destination[31:16];
        end else if (ex.byte_op && ex.op != SAHF) begin
            if (ex.high_dst)
                ex_result.result = {ex.destination[31:16], ex_result.result[7:0], ex.destination[7:0]};
            else ex_result.result[31:8] = ex.destination[31:8];
        end else if (!ex.operand32 && ex.op != POP && ex.op != LEAVE && ex.op != ENTER &&
                     ex.op != TASK_JMP && ex.op != IRQ_GATE && ex.op != IRET_PROT)
            ex_result.result[31:16] = ex.destination[31:16];
        if (ex.op == XCHG && !ex.memory_destination) begin
            ex_result.writes_secondary = 1'b1;
            ex_result.secondary_dst = ex.segment[2:0];
            ex_result.secondary_result = ex.operand32 ? ex.destination :
                                                         {ex.source[31:16], ex.destination[15:0]};
            if (ex.byte_op) begin
                ex_result.secondary_dst = {1'b0, ex.segment[1:0]};
                if (ex_result.secondary_dst == ex.dst) begin
                    ex_result.writes_secondary = 1'b0;
                    if (ex.segment[2]) ex_result.result[15:8] = alu_destination[7:0];
                    else ex_result.result[7:0] = alu_destination[7:0];
                end else begin
                    ex_result.secondary_result = ex.auxiliary;
                    if (ex.segment[2]) ex_result.secondary_result[15:8] = alu_destination[7:0];
                    else ex_result.secondary_result[7:0] = alu_destination[7:0];
                end
            end
        end
        if (CX5X86 && ex.op == XADD && !ex.memory_destination) begin
            ex_result.secondary_dst = ex.byte_op ? {1'b0, ex.segment[1:0]} : ex.segment[2:0];
            old_value = ex.auxiliary;
            if (!ex.byte_op) old_value = ex.operand32 ? ex.destination
                                                     : {ex.auxiliary[31:16], ex.destination[15:0]};
            else if (ex.segment[2]) old_value[15:8] = alu_destination[7:0];
            else old_value[7:0] = alu_destination[7:0];
            ex_result.secondary_result = old_value;
            // The same register keeps the sum; AL with AH keeps both halves.
            ex_result.writes_secondary = ex_result.secondary_dst != ex.dst;
            if (ex.byte_op && ex_result.secondary_dst == ex.dst && ex.high_dst != ex.segment[2]) begin
                if (ex.segment[2]) ex_result.result[15:8] = alu_destination[7:0];
                else ex_result.result[7:0] = alu_destination[7:0];
            end
        end
        if (CX5X86 && ex.op == CMPXCHG) begin
            base = cx_equal ? ex.destination : ex.auxiliary;
            value = cx_equal ? ex.source : cx_old;
            ex_result.dst = cx_equal ? ex.dst : 3'd0;
            ex_result.writes_reg = !(cx_equal && ex.memory_destination);
            ex_result.result = !ex.byte_op ? (ex.operand32 ? value : {base[31:16], value[15:0]}) :
                               cx_equal && ex.high_dst ? {base[31:16], value[7:0], base[7:0]} : {base[31:8], value[7:0]};
        end
    end

    // CMPXCHG compares the accumulator with its destination operand.
    assign cx_old = ex.memory_destination ? pointer_offset :
                    ex.high_dst ? {24'b0, ex.destination[15:8]} : ex.destination;
    assign cx_compare = intel_80386_pkg::alu(
        intel_80386_pkg::ALU_SUB, ex.byte_op ? 2'd0 : ex.operand32 ? 2'd2 : 2'd1,
        ex.auxiliary, cx_old, 1'b0
    );
    assign cx_equal = cx_compare[32+6];
    // BOUND: the signed index must lie between the two signed limits.
    assign bound_fault = ex.op == BOUND_OP && final_read &&
        (ex.operand32 ? $signed(ex.destination) < $signed(pointer_offset) ||
                        $signed(ex.destination) > $signed(load_data)
                      : $signed(ex.destination[15:0]) < $signed(pointer_offset[15:0]) ||
                        $signed(ex.destination[15:0]) > $signed(load_data[15:0]));

    // DAA, DAS, AAA, AAS, AAM and AAD work on AL and AH.
    assign decimal_divide = ex.op == DECIMAL && ex.segment[7:0] == 8'hd4 && ex.source[7:0] == 0;
    always_comb begin
        logic [7:0] al, ah, adjusted;
        logic carry, adjust, low_digit, high_digit, sets_result_flags;
        al = ex.destination[7:0];
        ah = ex.destination[15:8];
        carry = architectural_flags[0];
        adjust = architectural_flags[4];
        low_digit = al[3:0] > 4'd9 || adjust;
        high_digit = al > 8'h99 || carry;
        sets_result_flags = 1'b0;
        adjusted = al;
        decimal_result = ex.destination;
        decimal_flags = architectural_flags;
        case (ex.segment[7:0])
            8'h27, 8'h2f: begin
                if (low_digit) adjusted = ex.segment[3] ? adjusted - 8'h06 : adjusted + 8'h06;
                if (high_digit) adjusted = ex.segment[3] ? adjusted - 8'h60 : adjusted + 8'h60;
                decimal_result[7:0] = adjusted;
                decimal_flags[4] = low_digit;
                decimal_flags[0] = high_digit || (ex.segment[3] && low_digit && al < 8'h06);
                sets_result_flags = 1'b1;
            end
            8'h37, 8'h3f: begin
                if (low_digit)
                    decimal_result[15:0] = ex.segment[3] ? ex.destination[15:0] - 16'h0106
                                                         : ex.destination[15:0] + 16'h0106;
                decimal_result[7:4] = 4'd0;
                decimal_flags[4] = low_digit;
                decimal_flags[0] = low_digit;
            end
            8'hd4: begin
                adjusted = al % (ex.source[7:0] == 0 ? 8'd1 : ex.source[7:0]);
                decimal_result[15:8] = al / (ex.source[7:0] == 0 ? 8'd1 : ex.source[7:0]);
                decimal_result[7:0] = adjusted;
                sets_result_flags = 1'b1;
            end
            default: begin
                adjusted = al + 8'(ah * ex.source[7:0]);
                decimal_result[15:0] = {8'd0, adjusted};
                sets_result_flags = 1'b1;
            end
        endcase
        if (sets_result_flags) begin
            decimal_flags[2] = ~^adjusted;
            decimal_flags[6] = adjusted == 0;
            decimal_flags[7] = adjusted[7];
        end
    end

    assign extend_source = ex.memory_source ? load_data[15:0] : ex.source[15:0];
    assign extended_move = ex.segment[0] ?
                           {{16{ex.segment[1] && extend_source[15]}}, extend_source[15:0]} :
                           {{24{ex.segment[1] && extend_source[7]}}, extend_source[7:0]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            d1_valid <= 1'b0;
            ac2_valid <= 1'b0;
            ac2 <= '0;
            ac2_address <= '0;
            ex_valid <= 1'b0;
            wb_valid <= 1'b0;
            d1 <= '0;
            ex <= '0;
            wb <= '0;
            fetch_ip <= 32'h0000_fff0;
            eip <= 32'h0000_fff0;
            cs <= 16'hf000;
            cs_base <= 32'hffff_0000;
            code32 <= 1'b0;
            gdtr_base <= '0;
            gdtr_limit <= 16'hffff;
            idtr_base <= '0;
            idtr_limit <= 16'h03ff;
            ldtr <= '0;
            ldtr_base <= '0;
            ldtr_limit <= '0;
            tr <= '0;
            cpl <= 2'b0;
            tr_32bit <= 1'b0;
            tr_base <= '0;
            tr_limit <= '0;
            pending_descriptor_high <= '0;
            pending_limit <= '0;
            descriptor_base_low <= '0;
            read_step <= 0;
            stack_all_step <= 0;
            pointer_offset <= '0;
            pointer_selector <= '0;
            stack32 <= 1'b0;
            for (int i = 0; i < 6; i++) begin
                segment_base[i] <= '0;
                segment_limit[i] <= 32'hffff;
                segment_access[i] <= 8'h93;
                segment_wide[i] <= 1'b0;
                segment_selector[i] <= '0;
            end
            flush_cache <= 1'b0;
            debug_pending <= 1'b0;
            pending_hits <= '0;
            task_nested <= 1'b0;
            task_return <= 1'b0;
            string_read_value <= '0;
            eflags <= 32'h0000_0002;
            cr0 <= 32'h6000_0010;
            cr2 <= '0;
            cr3 <= '0;
            fpu_started <= 1'b0;
            divide_started <= 1'b0;
            interrupt_shadow <= 1'b0;
            for (int i = 0; i < 8; i++) begin
                gpr[i] <= '0;
                debug_register[i] <= '0;
            end
            debug_register[6] <= 32'hffff_0ff0;
            debug_register[7] <= 32'h0000_0400;
            gpr[2] <= CX5X86 ? cx_signature : {24'h000004, STEPPING};
            halted <= 1'b0;
            unsupported <= 1'b0;
            retire <= 1'b0;
            retire_ip <= '0;
        end else begin
            retire <= wb_valid && wb.op != INVALID && !wb.hardware_irq;
            if (wb_valid) begin
                retire_ip <= wb.ip;
                interrupt_shadow <= wb.op == STI || (wb.op == LOAD_SEG && wb.segment[2:0] == 3'd2) ||
                                    (wb.op == POP_SEG && wb.segment[2:0] == 3'd2);
                if (wb.writes_reg) gpr[wb.dst] <= wb.result;
                if (wb.writes_secondary) gpr[wb.secondary_dst] <= wb.secondary_result;
                eflags <= architectural_flags;
                eip <= wb.op == INVALID ? wb.ip : wb.next_ip;
                if (wb.op == JMP_FAR || wb.op == RET_FAR || wb.op == INT_REAL || wb.op == IRET_REAL || wb.op == CALL_FAR || wb.op == JMP_FAR_MEM || wb.op == TASK_JMP)
                    cs <= wb.segment;
                if (wb.op == HALT) halted <= 1'b1;
                if (wb.op == INVALID) unsupported <= 1'b1;
            end

            if (ex_valid && sequenced_operand && data_request_ready) begin
                read_step <= read_step + 2'd1;
                if (descriptor_read && (ex.op == LOAD_POINTER ? read_step == 2 :
                                        (ex.op == POP_SEG || ex.memory_destination || (segment_query && ex.memory_source)) ? read_step == 1 :
                                        read_step == 0)) begin
                    descriptor_base_low <= load_data[31:16];
                    pending_limit <= load_data[15:0];
                end
                if (ex.op == LTR && read_step == 1) pending_descriptor_high <= load_data;
                if (ex.op == BOUND_OP && !read_step[0]) pointer_offset <= load_data;
                if ((ex.op == LGDT || ex.op == LIDT) && !final_read) pending_limit <= load_data[15:0];
                if (pointer_read && !read_step[0])
                    pointer_offset <= ex.operand32 ? load_data : {16'b0, load_data[15:0]};
                if ((pointer_read && read_step[0]) || segment_operand_read || query_operand_read)
                    pointer_selector <= load_data[15:0];
            end
            if (stack_all_advance) begin
                stack_all_step <= bad_data ? '0 : stack_all_step + 1;
                // Keep architectural registers intact until every stack read succeeds.
                if (ex.op == POPA && stack_all_access && !bad_data) begin
                    if (ex.operand32) popa_value[~stack_all_step] <= load_data;
                    else popa_value[~stack_all_step] <= {gpr[~stack_all_step][31:16], load_data[15:0]};
                end
            end
            if (ex_valid && real_transfer && !real_final && data_request_ready) begin
                read_step <= read_step + 1;
                if (far_pointer_read) begin
                    pointer_offset <= {16'b0, load_data[15:0]};
                    pointer_selector <= load_data[31:16];
                end else if (ex.op == IRET_REAL || ex.op == RET_FAR) begin
                    if (read_step == 0) pointer_offset <= {16'b0, load_data[15:0]};
                    else pointer_selector <= load_data[15:0];
                end
            end
            if (ex_valid && (push_operand_read || pop_operand_read || indirect_read || divide_read || rmw_read) &&
                data_request_ready) begin
                read_step <= 1;
                pointer_offset <= load_data;
            end
            if (fpu_valid && fpu_ready) fpu_started <= 1'b1;
            if (divide_start) divide_started <= 1'b1;
            if (ex_done) begin
                read_step <= 0;
                fpu_started <= 1'b0;
                divide_started <= 1'b0;
            end
            if (ex_valid && string_source_read && data_request_ready) begin
                read_step <= 1;
                string_read_value <= load_data;
            end
            if (ex_valid && fpu_probe && data_request_ready && !bad_data) read_step <= read_step + 1;
            if (ex_valid && ins_probe && data_request_ready && !bad_data)
                read_step <= 1;
            if (string_port_in && io_valid && io_ready) begin
                read_step <= read_step + 1;
                string_read_value <= io_rdata;
            end
            if (string_port_out && io_valid && io_ready) begin
                read_step <= 0;
                gpr[6] <= string_source_index;
                ex.source <= string_source_index;
                if (ex.repeat_string) begin
                    gpr[1] <= string_remaining;
                    ex.auxiliary <= string_remaining;
                end
            end
            if (ex_valid && string_write && data_request_ready && !bad_data) begin
                read_step <= 0;
                if (ex.op == MOVS) begin
                    gpr[6] <= string_source_index;
                    ex.source <= string_source_index;
                end
                gpr[7] <= string_index;
                ex.destination <= string_index;
                if (ex.repeat_string) begin
                    gpr[1] <= string_remaining;
                    ex.auxiliary <= string_remaining;
                end
            end
            if (ex_done && (push_stack || pop_stack)) begin
                gpr[4] <= stack_pointer;
                if (ex.op == ENTER) begin
                    if (stack32) gpr[4] <= stack_pointer - 32'(ex.segment);
                    else gpr[4][15:0] <= stack_pointer[15:0] - ex.segment;
                end
            end
            if (ex_done && ex.op == LODS) gpr[6] <= string_source_index;
            if (ex_valid && cmps_source && data_request_ready && !bad_data) begin
                read_step <= 1;
                string_read_value <= load_data;
            end
            if (ex_valid && scan_enabled && !cmps_source && data_request_ready && !bad_data) begin
                if (ex.op == CMPS) begin
                    read_step <= 0;
                    gpr[6] <= string_source_index;
                    gpr[7] <= string_index;
                    ex.destination <= string_index;
                end else gpr[7] <= string_source_index;
                ex.source <= string_source_index;
                if (scan_repeat) begin
                    gpr[1] <= string_remaining;
                    ex.auxiliary <= string_remaining;
                end
                if (!ex_done)
                    eflags <= (architectural_flags & ~intel_80386_pkg::STATUS_FLAGS) |
                              (ex_result.flags & intel_80386_pkg::STATUS_FLAGS);
            end
            wb_valid <= ex_done;
            if (ex_done) wb <= ex_result;
            if (ex_done || fpu_yield) ex_valid <= 1'b0;
            // ASSUMPTION: the held instruction has started, so the STI delay has expired.
            if (fpu_frozen && !wb_valid) interrupt_shadow <= 1'b0;
            if (issue) begin
                ex_valid <= 1'b1;
                ex <= '{op: iss.op, operand32: iss.operand32, writes_reg: iss.writes_reg,
                        dst: iss.dst, source: d2_source, destination: d2_destination,
                        byte_op: iss.byte_op, high_dst: iss.high_dst, address32: iss.address32,
                        repeat_string: iss.repeat_string, locked: iss.locked,
                        auxiliary: (iss.op == IMUL_IMMEDIATE || iss.op == JMP_FAR || iss.op == JMP_FAR_PROT ||
                                    iss.op == CALL_FAR || iss.op == CALL_PROT) ?
                                   d2_multiplier : d2_auxiliary,
                        memory_destination: iss.memory_destination, memory_source: iss.memory_source,
                        hardware_irq: 1'b0, has_error: 1'b0,
                        address: (iss.op == MOV_IMM || iss.op == FETCH_FAULT || iss.op == JCC || iss.op == LOOP_BRANCH ||
                                  (iss.op == CALL_NEAR && !iss.segment[15])) ? iss.immediate : iss_address,
                        ip: iss.ip, next_ip: iss.next_ip, segment: iss.segment, string_port: d2_port,
                        exception: 1'b0, resume: 1'b0, vector: 8'b0,
                        single_step: architectural_flags[8], code_break: code_hits,
                        memory_segment: iss.memory_segment,
                        predicted: iss.predicted, predicted_ip: iss.predicted_ip};
                if (CX5X86) ac2_valid <= 1'b0;
                else d1_valid <= 1'b0;
            end
            if (CX5X86 && advance_d1) begin
                ac2 <= d1;
                ac2_address <= d2_address;
                ac2_valid <= 1'b1;
                d1_valid <= 1'b0;
            end
            if (accept_decode) begin
                d1 <= decode;
                if (decode_incomplete) begin
                    d1.op <= fetch_ip + 32'(queued_bytes) > segment_limit[1] ? RAISE_GP :
                             cr0[31] ? FETCH_FAULT : INVALID;
                    d1.immediate <= cs_base + fetch_ip + 32'(queued_bytes);
                    d1.segment <= {15'b0, blocked_present};
                end
                d1_valid <= 1'b1;
                d1.predicted <= cx_predict;
                d1.predicted_ip <= bp_target;
                fetch_ip <= cx_predict ? bp_target : fetch_ip + 32'(length);
            end
            if (control_retire) begin
                d1_valid <= 1'b0;
                ac2_valid <= 1'b0;
            end
            if (ex_valid && protected_irq && gate_done && gate_task_target) begin
                ex.op <= TASK_JMP;
                task_nested <= ex.op == IRQ_GATE || ex.op == CALL_PROT;
                task_return <= ex.op == IRET_PROT;
            end
            if (ex_valid && ex.op == INTO && condition_flags[4] && !deliver_fault)
                ex.op <= cr0[0] ? IRQ_GATE : INT_REAL;
            flush_cache <= ex_done && ex.op == CACHE_FLUSH;
            cx_flush_writeback <= CX5X86 && ex_done && ex.op == CACHE_FLUSH && ex.segment[0];
            pending_hits <= data_hits;
            if (ex_done || deliver_fault) pending_hits <= '0;
            if (trap_now) begin
                debug_pending <= 1'b1;
                debug_register[6][3:0] <= data_hits;
                if (ex.single_step && !task_jump) debug_register[6][14] <= 1'b1;
                if (task_jump && task_trap) debug_register[6][15] <= 1'b1;
            end
            if (deliver_fault) begin
                if (fault_vector == 8'd14) cr2 <= ex.op == FETCH_FAULT ? ex.address : fault_address;
                if (early_fault && early_vector == 8'd1) begin
                    if (|ex.code_break) debug_register[6][3:0] <= ex.code_break;
                    else debug_register[6][13] <= 1'b1;
                    debug_register[7][13] <= 1'b0;
                end
                read_step <= '0;
                stack_all_step <= '0;
                fpu_started <= 1'b0;
                divide_started <= 1'b0;
                d1_valid <= 1'b0;
                ac2_valid <= 1'b0;
                ex_valid <= !shutdown;
                unsupported <= shutdown;
                ex <= '0;
                ex.op <= cr0[0] ? IRQ_GATE : INT_REAL;
                ex.ip <= task_commit ? task_ip : ex.ip;
                ex.next_ip <= task_commit ? task_ip : ex.ip;
                ex.operand32 <= cr0[0];
                ex.segment <= {8'b0, fault_vector};
                ex.destination <= task_commit ? task_gpr[4*32 +: 32] : read_wb(3'd4);
                ex.auxiliary <= {16'b0, fault_error};
                ex.hardware_irq <= 1'b1;
                ex.has_error <= fault_vector inside {8'd8, [8'd10:8'd14], 8'd17};
                ex.exception <= 1'b1;
                ex.vector <= fault_vector;
                // An instruction breakpoint leaves RF to its handler.
                ex.resume <= fault_vector != 8'd1 && fault_vector != 8'd8;
            end else if (irq_accept || debug_accept) begin
                d1_valid <= 1'b0;
                ac2_valid <= 1'b0;
                halted <= 1'b0;
                ex_valid <= 1'b1;
                ex <= '0;
                ex.op <= cr0[0] ? IRQ_GATE : INT_REAL;
                ex.ip <= eip;
                ex.next_ip <= eip;
                ex.operand32 <= cr0[0];
                ex.segment <= {8'b0, debug_accept ? 8'd1 : irq_vector};
                ex.destination <= gpr[4];
                ex.hardware_irq <= 1'b1;
                if (debug_accept) begin
                    debug_pending <= 1'b0;
                    debug_register[7][13] <= 1'b0;
                end
            end
            if (task_enter) begin
                tr <= task_tr;
                tr_32bit <= 1'b1;
                tr_base <= task_tss_base;
                tr_limit <= task_tss_limit;
                cr0[3] <= 1'b1;
            end
            if (task_cr3_ready) cr3 <= task_cr3;
            if (task_commit) begin
                cs <= task_selectors[31:16];
                eflags <= task_flags;
                cpl <= task_flags[17] ? 2'd3 : task_selectors[17:16];
                ldtr <= task_ldtr;
                ldtr_base <= task_ldt_base;
                ldtr_limit <= task_ldt_limit;
                code32 <= task_code32;
                stack32 <= task_stack32;
                cs_base <= task_bases[63:32];
                // Local breakpoints belong to the old task.
                debug_register[7] <= debug_register[7] & ~32'h55;
                for (int i = 0; i < 8; i++) gpr[i] <= task_gpr[32*i +: 32];
                for (int i = 0; i < 6; i++) begin
                    segment_selector[i] <= task_selectors[16*i +: 16];
                    segment_base[i] <= task_bases[32*i +: 32];
                    segment_limit[i] <= task_limits[32*i +: 32];
                    segment_access[i] <= task_accesses[8*i +: 8];
                    segment_wide[i] <= task_wide[i];
                end
                // The error code goes onto the new task's stack.
                if (task_done && !task_invalid && ex.has_error) begin
                    ex_valid <= 1'b1;
                    ex.op <= PUSH;
                    ex.memory_destination <= 1'b0;
                    ex.source <= ex.auxiliary;
                    ex.destination <= task_gpr[4*32 +: 32];
                    ex.ip <= task_ip;
                    ex.next_ip <= task_ip;
                    ex.has_error <= 1'b0;
                end
            end
            if (redirect) begin
                fetch_ip <= ex_result.next_ip;
                if (ex.op == WRITE_CR0) begin
                    cr0 <= (ex.source & 32'he005_002f) | 32'h10;
                    if (!ex.source[0]) begin
                        cpl <= 2'b0;
                        segment_access[1] <= 8'h93;
                    end
                end
                if (ex.op == WRITE_CR2) cr2 <= ex.source;
                if (ex.op == WRITE_CR3) cr3 <= ex.source & 32'hffff_f018;
                if (ex.op == WRITE_DR) begin
                    case (ex.segment[2:0])
                        6: debug_register[6] <= (ex.source & 32'h0000_e00f) | 32'hffff_0ff0;
                        7: debug_register[7] <= (ex.source & 32'hffff_23ff) | 32'h0000_0400;
                        default: debug_register[ex.segment[2:0]] <= ex.source;
                    endcase
                end
                if (ex.op == WRITE_CR0 && CX5X86 && cx_ctl[5]) cr0[29] <= cr0[29];
                if (CX5X86 && ex.op == CPUID_OP) begin
                    // Data book: vendor string, family 4 and EDX bit 0 for the FPU.
                    gpr[0] <= ex.source == 0 ? 32'd1 : cx_signature;
                    gpr[3] <= ex.source == 0 ? 32'h6972_7943 : 32'd0;   // "Cyri"
                    gpr[2] <= ex.source == 0 ? 32'h736e_4978 : 32'd1;   // "xIns"
                    gpr[1] <= ex.source == 0 ? 32'h6461_6574 : 32'd0;   // "tead"
                end
                if (ex.op == CLTS) cr0[3] <= 1'b0;
                if (ex.op == LMSW) begin
                    cr0[3:0] <= (ex.memory_source ? load_data[3:0] : ex.source[3:0]) |
                                {3'b0, cr0[0]};
                end
                if (ex.op == JMP_FAR || ex.op == JMP_FAR_MEM || real_transfer) begin
                    cs_base <= {12'b0, transfer_cs, 4'b0};
                    code32 <= 1'b0;
                    segment_limit[1] <= 32'hffff;
                    segment_access[1] <= vm86 ? 8'hf3 : 8'h93;
                end
                if (real_transfer) gpr[4][15:0] <= real_stack_final;
                if (protected_irq) begin
                    gpr[4] <= gate_esp;
                    cs <= gate_cs;
                    cpl <= gate_flags[17] && ex.op == IRET_PROT ? 2'd3 : gate_cs[1:0];
                    cs_base <= gate_cs_base;
                    code32 <= gate_code32;
                    segment_limit[1] <= gate_cs_limit;
                    segment_access[1] <= gate_cs_access;
                    for (int i = 0; i < 6; i++) if (i != 1 && i != 2) begin
                        if (ex.op == IRET_PROT && gate_flags[17]) begin
                            segment_limit[i] <= 32'hffff;
                            segment_access[i] <= 8'hf3;
                            segment_wide[i] <= 1'b0;
                        end else if (vm86 ||
                                     // An outer return drops segments that the outer level may not use.
                                     ((ex.op == IRET_PROT || ex.op == RET_FAR_PROT) && gate_change_stack &&
                                      segment_access[i][7] && segment_access[i][6:5] < gate_cs[1:0] &&
                                      segment_access[i][3:2] != 2'b11)) begin
                            segment_selector[i] <= '0;
                            segment_base[i] <= '0;
                            segment_access[i] <= '0;
                        end
                    end
                    if (ex.op == IRET_PROT && gate_flags[17]) begin
                        {segment_selector[5], segment_selector[4], segment_selector[3], segment_selector[0]} <=
                            returned_vm_segments;
                        segment_base[0] <= {12'b0, returned_vm_segments[15:0], 4'b0};
                        segment_base[3] <= {12'b0, returned_vm_segments[31:16], 4'b0};
                        segment_base[4] <= {12'b0, returned_vm_segments[47:32], 4'b0};
                        segment_base[5] <= {12'b0, returned_vm_segments[63:48], 4'b0};
                    end
                    if (gate_change_stack) begin
                        segment_selector[2] <= gate_ss;
                        segment_base[2] <= gate_ss_base;
                        segment_limit[2] <= gate_ss_limit;
                        segment_access[2] <= gate_ss_access;
                        segment_wide[2] <= gate_stack32;
                        stack32 <= gate_stack32;
                    end
                end
                if (stack_all) gpr[4] <= stack_all_final;
                if (ex.op == POPA) begin
                    gpr[0] <= popa_eax;
                    for (int i = 1; i < 8; i++)
                        if (i != 4) gpr[i] <= popa_value[i];
                end
                if (ex.op == LGDT) begin
                    gdtr_base <= ex.operand32 ? load_data : {8'b0, load_data[23:0]};
                    gdtr_limit <= pending_limit;
                end
                if (ex.op == LLDT) begin
                    ldtr <= descriptor_selector;
                    ldtr_base <= null_ldt ? 0 : new_segment_base;
                    ldtr_limit <= null_ldt ? 0 : new_segment_limit;
                end
                if (ex.op == LTR) begin
                    tr <= descriptor_selector;
                    tr_32bit <= pending_descriptor_high[11];
                    tr_base <= new_segment_base;
                    tr_limit <= new_segment_limit;
                end
                if (ex.op == LIDT) begin
                    idtr_base <= ex.operand32 ? load_data : {8'b0, load_data[23:0]};
                    idtr_limit <= pending_limit;
                end
                if (load_segment) begin
                    segment_selector[ex.segment[2:0]] <=
                        !protected_segments && (ex.op == LOAD_POINTER || segment_operand_read) ?
                        load_data[15:0] : descriptor_selector;
                    segment_base[ex.segment[2:0]] <= protected_segments ? (null_data_segment ? 0 : new_segment_base) :
                        {12'b0, (ex.op == LOAD_POINTER || segment_operand_read) ?
                                load_data[15:0] : descriptor_selector, 4'b0};
                    // Real mode changes only the base, so a limit loaded in protected
                    // mode survives.
                    segment_wide[ex.segment[2:0]] <= protected_segments && load_data[22];
                    if (null_data_segment && protected_segments) segment_access[ex.segment[2:0]] <= '0;
                    else if (protected_segments) begin
                        segment_limit[ex.segment[2:0]] <= new_segment_limit;
                        segment_access[ex.segment[2:0]] <= load_data[15:8];
                    end else segment_access[ex.segment[2:0]] <= vm86 ? 8'hf3 : 8'h93;
                    if (ex.segment[2:0] == 3'd2) stack32 <= protected_segments && load_data[22];
                end
            end
        end
    end
endmodule
