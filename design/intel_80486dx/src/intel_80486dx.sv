// Intel i486DX fetch, D1 decode, D2 address generation, EX, and WB.
module intel_80486dx #(
    parameter logic [7:0] STEPPING = 8'h00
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
    output logic [255:0] registers
);
    typedef enum logic [6:0] {
        INVALID, NOP, MOV_IMM, MOV_REG, LOAD, STORE, ADD, XOR_OP,
        JMP_NEAR, JMP_FAR, HALT, READ_CR0, WRITE_CR0, IO_IN, IO_OUT,
        LOAD_SEG, LGDT, OR_OP, CMP_OP, JCC, CLI, STI, CLD, LOAD_POINTER, STOS, CALL_NEAR, SUB, STD, PUSH, POP, RET_NEAR, LEA, INC, DEC, AND_OP, TEST_OP, PUSHF, POPF, READ_SEG, CMP_MEM, MOVS,
        MOV_EXTEND, CLTS, FPU, WAIT_FPU, PUSH_SEG, POP_SEG, READ_CR3, WRITE_CR3,
        SHIFT, LIDT, LLDT, LOOP_BRANCH, NOT_OP, NEG, INT_REAL, IRET_REAL,
        RET_FAR, LODS, SCAS, ADC, SBB, MUL, IMUL_IMMEDIATE, LTR, BIT_OP, LEAVE, PUSHA, POPA, XCHG, CALL_FAR, IMUL, DIV, SIGN_EXTEND, INS, OUTS, IRQ_GATE, IRET_PROT, READ_DR, WRITE_DR, CARRY_FLAG, BIT_SCAN, CMPS, READ_CR2, WRITE_CR2, JMP_FAR_MEM, XLAT, TASK_JMP, LAHF, SAHF, SETCC, SMSW, LMSW, ENTER, FETCH_FAULT, SGDT, SIDT, CALL_PROT, RET_FAR_PROT, QUERY_DESC, RAISE_UD, JMP_FAR_PROT
    } operation_t;

    typedef struct packed {
        operation_t op;
        logic operand32, address32, byte_op, high_src, high_dst, immediate_src, memory_destination, memory_source;
        logic [2:0] src, dst, base, index, memory_segment;
        logic writes_reg, uses_base, uses_index, repeat_string;
        logic [1:0] scale;
        logic [31:0] displacement, immediate, ip, next_ip;
        logic [15:0] segment;
    } decoded_t;

    typedef struct packed {
        operation_t op;
        logic operand32, address32, writes_reg, byte_op, high_dst, repeat_string, memory_destination, memory_source, hardware_irq;
        logic [2:0] dst;
        logic [31:0] source, destination, address, ip, next_ip, auxiliary;
        logic has_error;
        logic [15:0] segment, string_port;
        logic [2:0] memory_segment;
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
    logic [31:0] segment_base [6];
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
    logic interrupt_shadow, irq_pending, irq_accept, protected_irq, deliver_page_fault, deliver_nm, deliver_ud, deliver_fault, deliver_return_gp, deliver_target_np, deliver_load_np;
    logic gate_active, gate_done, gate_invalid, gate_valid, gate_writing, gate_return_privilege_fault, gate_target_not_present;
    logic gate_task_target;
    logic [63:0] returned_vm_segments;
    logic direct_task_target;
    logic [31:0] gate_address, gate_wdata, gate_ip, gate_flags, gate_esp, gate_cs_base, gate_ss_base;
    logic [15:0] gate_cs, gate_ss;
    logic [2:0] gate_size;
    logic gate_change_code, gate_change_stack, gate_code32, gate_stack32, gate_stack_read;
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
    logic vm86, protected_segments, deliver_gp;
    typedef enum logic [1:0] {IO_BITMAP_BASE, IO_BITMAP_BITS, IO_ALLOWED, IO_DENIED} io_check_state_t;
    io_check_state_t io_check_state;
    logic io_check_needed, io_check_pending, io_bitmap_read, io_bitmap_outside;
    logic [15:0] io_bitmap_base, io_bitmap_mask;
    logic [31:0] io_bitmap_offset;
    logic [2:0] io_bitmap_size;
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

    assign registers = {gpr[7], gpr[6], gpr[5], gpr[4], gpr[3], gpr[2], gpr[1], gpr[0]};

    intel_80486dx_prefetch prefetch (
        .enable(rst_n && !halted && !unsupported && !stop_fetch && !drain_fetch),
        .*
    );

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
        decode.next_ip = code32 ? fetch_ip + 32'(length) : {16'b0, fetch_ip[15:0] + 16'(length)};
        decode.memory_segment = seg_override ? override_segment : (default_ss ? 3'd2 : 3'd3);
        decode.segment = immediate2;
        decode.immediate = immediate;
        decode.displacement = displacement;
        decode.base = base_reg;
        decode.index = index_reg;
        decode.scale = scale;
        decode.uses_base = base_valid;
        decode.uses_index = index_valid;
        if (two_byte && !too_long && opcode == 8'hff) begin
            decode.op = RAISE_UD;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 && opcode[7:4] == 4'h9) begin
            decode.op = SETCC;
            decode.segment = {12'b0, opcode[3:0]};
            decode.byte_op = 1'b1;
            decode.memory_destination = modrm_mode != 2'b11;
            decode.dst = {1'b0, rm_field[1:0]};
            decode.high_dst = rm_field[2];
            decode.writes_reg = !decode.memory_destination;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     opcode == 8'h01 && (reg_field == 4 || reg_field == 6)) begin
            decode.op = reg_field[1] ? LMSW : SMSW;
            decode.operand32 = 1'b0;
            decode.src = rm_field;
            decode.dst = rm_field;
            decode.memory_destination = modrm_mode != 2'b11 && !reg_field[1];
            decode.memory_source = modrm_mode != 2'b11 && reg_field[1];
            decode.writes_reg = modrm_mode == 2'b11 && !reg_field[1];
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
            (opcode == 8'ha0 || opcode == 8'ha1 || opcode == 8'ha8 || opcode == 8'ha9)) begin
            decode.op = opcode[0] ? POP_SEG : PUSH_SEG;
            decode.segment = opcode[3] ? 16'd5 : 16'd4;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     (opcode == 8'h21 || opcode == 8'h23) && modrm_mode == 2'b11) begin
            decode.op = opcode[1] ? WRITE_DR : READ_DR;
            decode.segment = (reg_field[2:1] == 2'b10) ? 16'({2'b11, reg_field[0]}) : 16'(reg_field);
            decode.src = rm_field;
            decode.dst = rm_field;
            decode.writes_reg = !opcode[1];
            decode.operand32 = 1'b1;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 && opcode == 8'h06) begin
            decode.op = CLTS;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     (opcode == 8'ha3 || opcode == 8'hab || opcode == 8'hb3 ||
                      opcode == 8'hbb || (opcode == 8'hba && reg_field[2]))) begin
            decode.op = BIT_OP;
            decode.src = reg_field;
            decode.dst = rm_field;
            decode.segment = {14'b0, opcode == 8'hba ? reg_field[1:0] : opcode[4:3]};
            decode.immediate_src = opcode == 8'hba;
            decode.memory_destination = modrm_mode != 2'b11;
            decode.writes_reg = !decode.memory_destination && decode.segment[1:0] != 0;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 && opcode[7:4] == 4'h8) begin
            decode.op = JCC;
            decode.segment = 16'(opcode[3:0]);
            decode.immediate = decode.next_ip;
            decode.next_ip += operand32 ? immediate : {{16{immediate[15]}}, immediate[15:0]};
            if (!operand32) decode.next_ip[31:16] = 0;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
            opcode == 8'h01 && !reg_field[2] && modrm_mode != 2'b11) begin
            decode.op = reg_field[1] ? (reg_field[0] ? LIDT : LGDT) : (reg_field[0] ? SIDT : SGDT);
            decode.memory_destination = !reg_field[1];
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 && cr0[0] &&
                     (opcode == 8'h02 || opcode == 8'h03 ||
                      (opcode == 8'h00 && (reg_field == 3'd4 || reg_field == 3'd5)))) begin
            decode.op = QUERY_DESC;
            decode.segment = {14'b0, opcode == 8'h00, opcode == 8'h00 ? reg_field[0] : opcode[0]};
            decode.src = rm_field;
            decode.dst = reg_field;
            decode.memory_source = modrm_mode != 2'b11;
            decode.writes_reg = opcode != 8'h00;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     opcode == 8'h00 && (reg_field == 3'd2 || reg_field == 3'd3) &&
                     modrm_mode == 2'b11) begin
            decode.op = reg_field[0] ? LTR : LLDT;
            decode.src = rm_field;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     (opcode == 8'hb2 || opcode == 8'hb4 || opcode == 8'hb5) &&
                     modrm_mode != 2'b11) begin
            decode.op = LOAD_POINTER;
            decode.segment = 16'(opcode[2:0]);
            decode.dst = reg_field;
            decode.writes_reg = 1'b1;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     (opcode == 8'hbc || opcode == 8'hbd)) begin
            decode.op = BIT_SCAN;
            decode.segment = 16'(opcode[0]);
            decode.src = rm_field;
            decode.dst = reg_field;
            decode.memory_source = modrm_mode != 2'b11;
            decode.writes_reg = 1'b1;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     (opcode == 8'ha4 || opcode == 8'ha5 || opcode == 8'hac || opcode == 8'had)) begin
            decode.op = SHIFT;
            decode.src = reg_field;
            decode.dst = rm_field;
            decode.memory_destination = modrm_mode != 2'b11;
            decode.writes_reg = !decode.memory_destination;
            // Double shift, with direction and count source above the ordinary shift kind.
            decode.segment[5:3] = {opcode[0], !opcode[3], 1'b1};
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 && opcode == 8'haf) begin
            decode.op = IMUL;
            decode.src = rm_field;
            decode.dst = reg_field;
            decode.memory_source = modrm_mode != 2'b11;
            decode.writes_reg = 1'b1;
        end else if (two_byte && !too_long && !lock_prefix && rep_prefix == 0 &&
                     (opcode == 8'hb6 || opcode == 8'hb7 || opcode == 8'hbe || opcode == 8'hbf)) begin
            decode.op = MOV_EXTEND;
            decode.dst = reg_field;
            decode.src = opcode[0] ? rm_field : {1'b0, rm_field[1:0]};
            decode.high_src = !opcode[0] && rm_field[2];
            decode.memory_source = modrm_mode != 2'b11;
            decode.segment = {14'b0, opcode[3], opcode[0]};
            decode.writes_reg = 1'b1;
        end else if (!two_byte && !too_long && !lock_prefix &&
                     (opcode == 8'ha4 || opcode == 8'ha5 || opcode == 8'haa || opcode == 8'hab) &&
                     (rep_prefix == 0 || rep_prefix == 2 || rep_prefix == 3)) begin
            decode.op = opcode[3] ? STOS : MOVS;
            decode.byte_op = !opcode[0];
            decode.repeat_string = rep_prefix != 0;
        end else if (two_byte && !too_long && !lock_prefix && !seg_override && rep_prefix == 0 &&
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
        end else if (!two_byte && !too_long && !lock_prefix && opcode[7:2] == 6'b011011 &&
                     (rep_prefix == 0 || rep_prefix == 2 || rep_prefix == 3)) begin
            decode.op = opcode[1] ? OUTS : INS;
            decode.byte_op = !opcode[0];
            decode.repeat_string = rep_prefix != 0;
        end else if (!two_byte && !too_long && !lock_prefix &&
                     (opcode == 8'ha6 || opcode == 8'ha7 || opcode == 8'hae || opcode == 8'haf)) begin
            decode.op = opcode[3] ? SCAS : CMPS;
            decode.byte_op = !opcode[0];
            decode.repeat_string = rep_prefix != 0;
            decode.segment = 16'(rep_prefix[0]);
            if (opcode[3]) decode.memory_segment = 3'd0;
        end else if (!two_byte && !too_long && !lock_prefix && rep_prefix == 0) begin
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
                    if (!protected_segments && !operand32) decode.op = INT_REAL;
                    if (protected_segments) decode.op = IRQ_GATE;
                    decode.segment = opcode[0] ? 16'(immediate[7:0]) : 16'd3;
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
                    if (!code32) decode.next_ip[31:16] = 0;
                end
                8'he8, 8'he9, 8'heb, 8'b0111????: begin
                    decode.op = opcode == 8'he8 ? CALL_NEAR : opcode[7] ? JMP_NEAR : JCC;
                    decode.segment = 16'(opcode[3:0]);
                    if (opcode != 8'he9 && opcode != 8'he8)
                        decode.next_ip += {{24{immediate[7]}}, immediate[7:0]};
                    else decode.next_ip += operand32 ? immediate : {{16{immediate[15]}}, immediate[15:0]};
                    if (!((opcode == 8'he9 || opcode == 8'he8) ? operand32 : code32)) decode.next_ip[31:16] = 0;
                    decode.immediate = code32 ? fetch_ip + 32'(length) :
                                               {16'b0, fetch_ip[15:0] + 16'(length)};
                end
                8'hea: decode.op = JMP_FAR;
                8'hf4: decode.op = HALT;
                default: ;
            endcase
        end
    end

    assign load_segment = ex.op == LOAD_SEG || ex.op == POP_SEG || ex.op == LOAD_POINTER;
    assign segment_operand_read = (ex.op == POP_SEG || (ex.op == LOAD_SEG && ex.memory_destination)) &&
                                  read_step == 0;
    assign segment_query = ex.op == QUERY_DESC;
    assign query_operand_read = segment_query && ex.memory_source && read_step == 0;
    assign descriptor_selector = ex.op == JMP_FAR ? ex.segment :
                                 (ex.op == LOAD_POINTER || ex.op == POP_SEG || ex.memory_destination ||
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
    assign pointer_read = (ex.op == LOAD_POINTER || ex.op == JMP_FAR_PROT ||
                           (ex.op == CALL_PROT && ex.memory_destination)) &&
                          !read_step[1];
    assign descriptor_read = protected_segments && !bad_selector && !null_data_segment &&
                             (ex.op == JMP_FAR || task_descriptor || (load_segment && !pointer_read && !segment_operand_read) ||
                              (segment_query && !query_operand_read));
    assign table_operand = ex.op == LGDT || ex.op == LIDT || ex.op == SGDT || ex.op == SIDT;
    assign sequenced_operand = descriptor_read || pointer_read || table_operand || segment_operand_read || query_operand_read;
    assign final_read = (ex.op == LTR || (segment_query && ex.memory_source)) ? read_step == 2 : ex.op == LOAD_POINTER ? (protected_segments ? read_step == 3 : read_step == 1) :
                         (ex.op == POP_SEG || (ex.op == LOAD_SEG && ex.memory_destination)) ?
                             (protected_segments ? read_step == 2 : read_step == 0) : read_step == 1;
    assign direct_task_target = ex_valid && ex.op == JMP_FAR && descriptor_read && final_read &&
                                data_request_ready && !data_fault && !descriptor_selector[2] &&
                                data_rdata[15] && data_rdata[12:8] == 5'h09 &&
                                cpl <= data_rdata[14:13] && descriptor_selector[1:0] <= data_rdata[14:13];
    assign {descriptor_base_high, descriptor_granular, descriptor_limit_high, descriptor_base_middle} =
        set_busy ? {pending_descriptor_high[31:23], pending_descriptor_high[19:16],
                    pending_descriptor_high[7:0]} :
                   {data_rdata[31:23], data_rdata[19:16], data_rdata[7:0]};
    assign new_segment_base = {descriptor_base_high, descriptor_base_middle, descriptor_base_low};
    assign new_segment_limit = descriptor_granular ? {descriptor_limit_high, pending_limit, 12'hfff} :
                                                     {12'b0, descriptor_limit_high, pending_limit};
    // Descriptor type and privilege checks for direct code, stack and data loads.
    always_comb begin
        bad_segment_type = !data_rdata[12];
        if (ex.op == JMP_FAR)
            bad_segment_type |= !data_rdata[11] ||
                (data_rdata[10] ? data_rdata[14:13] > cpl :
                                 (data_rdata[14:13] != cpl || descriptor_selector[1:0] > cpl));
        else if (ex.segment[2:0] == 3'd2)
            bad_segment_type |= data_rdata[14:13] != cpl || data_rdata[11] || !data_rdata[9];
        else
            bad_segment_type |= (data_rdata[11] && !data_rdata[9]) ||
                (!(data_rdata[11] && data_rdata[10]) &&
                 (data_rdata[14:13] < cpl || data_rdata[14:13] < descriptor_selector[1:0]));
    end

    always_comb begin
        bad_descriptor = 1'b0;
        if (descriptor_read && !segment_query && data_request_ready) begin
            if (task_descriptor && (ex.op == LTR ? read_step == 1 : final_read))
                bad_descriptor = !data_rdata[15] || data_rdata[12] ||
                                 (ex.op == LTR ? data_rdata[10:8] != 3'b001 : data_rdata[11:8] != 4'h2);
            else if (!task_descriptor && final_read && !direct_task_target)
                bad_descriptor = !data_rdata[15] || bad_segment_type;
        end
    end

    // Descriptor probes signal an invisible selector with ZF clear.
    always_comb begin
        case (ex.segment[1:0])
            0: query_type_valid = data_rdata[12] ||
                                 !(data_rdata[11:8] inside {4'h0, 4'h8, 4'ha, 4'hd});
            1: query_type_valid = data_rdata[12] || (data_rdata[11:8] inside {4'h1, 4'h2, 4'h3, 4'h9, 4'hb});
            2: query_type_valid = data_rdata[12] && (!data_rdata[11] || data_rdata[9]);
            default: query_type_valid = data_rdata[12] && !data_rdata[11] && data_rdata[9];
        endcase
    end
    assign query_match = descriptor_read && final_read && query_type_valid &&
                         ((data_rdata[12:10] == 3'b111) ||
                          (data_rdata[14:13] >= cpl && data_rdata[14:13] >= descriptor_selector[1:0]));

    assign rmw_access = ex.memory_destination &&
                        (ex.op == ADD || ex.op == OR_OP || ex.op == ADC || ex.op == SBB ||
                         ex.op == AND_OP || ex.op == SUB ||
                         ex.op == XOR_OP || ex.op == INC || ex.op == DEC || ex.op == NOT_OP ||
                         ex.op == NEG || ex.op == SHIFT || ex.op == XCHG || (ex.op == BIT_OP && ex.segment[1:0] != 0));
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
                       (eflags[17] ? 32'hffff_cfff : 32'hffff_ffff);
    always_comb begin
        architectural_flags = eflags;
        if (wb_valid) begin
            if (wb.op == POPF || wb.op == IRET_REAL)
                architectural_flags = (eflags & ~popf_mask) | (wb.result & popf_mask) | 32'h2;
            else if (wb.writes_flags)
                architectural_flags = (eflags & ~intel_80386_pkg::STATUS_FLAGS) |
                                      (wb.flags & intel_80386_pkg::STATUS_FLAGS);
            if (wb.op == SAHF)
                architectural_flags = (eflags & ~32'hd5) | (wb.result & 32'hd5);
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
    assign data_probe = ex_valid && ins_probe;
    assign string_port_in = string_access && ex.op == INS && read_step == (cr0[31] ? 2'd1 : 2'd0);
    assign string_port_out = string_access && ex.op == OUTS && read_step[0];
    assign string_port_transfer = string_port_in || string_port_out;
    assign string_write = string_access && !string_source_read && !string_port_transfer && !ins_probe;
    assign real_transfer = ex.op == INT_REAL || ex.op == IRET_REAL ||
                           ex.op == RET_FAR || ex.op == CALL_FAR;
    assign far_pointer_read = ex.op == CALL_FAR && ex.memory_destination && read_step == 0;
    assign real_vector_offset = {ex.segment[7:0], 2'b00};
    assign bad_vector = ex.op == INT_REAL && !vm86 && (16'(real_vector_offset) | 16'd3) > idtr_limit;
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
    assign transfer_cs = (ex.op == INT_REAL || ex.op == JMP_FAR_MEM) ? data_rdata[31:16] :
                         (ex.op == IRET_REAL || (ex.op == CALL_FAR && ex.memory_destination)) ?
                             pointer_selector :
                         ex.op == RET_FAR ? data_rdata[15:0] : ex.segment;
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
    assign popa_eax = ex.operand32 ? data_rdata : {gpr[0][31:16], data_rdata[15:0]};
    always_comb begin
        stack_all_offset = ex.destination +
                           (ex.op == PUSHA ? -(32'(stack_all_step) + 1) : 32'(stack_all_step)) * 32'(io_size);
        stack_all_final = ex.destination + (ex.op == PUSHA ? -32'sd8 : 32'sd8) * 32'(io_size);
        if (!stack32) begin
            stack_all_offset[31:16] = 0;
            stack_all_final[31:16] = ex.destination[31:16];
        end
    end
    assign irq_pending = intr && eflags[9] && !interrupt_shadow && !unsupported;
    assign irq_request = irq_pending && !ex_valid && !wb_valid && write_buffer_empty;
    assign irq_accept = irq_request && irq_ready;
    assign protected_irq = ex.op == IRQ_GATE || ex.op == IRET_PROT || ex.op == CALL_PROT ||
                           ex.op == RET_FAR_PROT || ex.op == JMP_FAR_PROT;
    intel_80486dx_irq_gate protected_gate (
        .clk, .rst_n, .start(ex_valid && protected_irq && !pointer_read && !gate_active && !gate_done),
        .returning(ex.op == IRET_PROT || ex.op == RET_FAR_PROT),
        .far_call(ex.op == CALL_PROT), .far_return(ex.op == RET_FAR_PROT), .far_jump(ex.op == JMP_FAR_PROT),
        .call_selector(ex.memory_destination ? pointer_selector : ex.segment),
        .call_offset(ex.memory_destination ? pointer_offset : ex.auxiliary), .discard_bytes(ex.segment),
        .operand32(ex.operand32), .stack32, .vector(ex.segment[7:0]),
        .has_error(ex.has_error), .error_code(ex.auxiliary), .software(!ex.hardware_irq),
        .vm_data_segments({segment_selector[5], segment_selector[4], segment_selector[3], segment_selector[0]}),
        .returned_vm_segments, .cs, .cpl, .ss(segment_selector[2]), .idtr_limit, .idtr_base, .ss_base(segment_base[2]), .esp(ex.destination),
        .gdt_base(gdtr_base), .gdt_limit(gdtr_limit), .ldt_base(ldtr_base), .ldt_limit(ldtr_limit),
        .tss_base(tr_base), .tss_limit(tr_limit), .tss_32bit(tr_32bit),
        .eip(ex.hardware_irq ? ex.ip : ex.next_ip), .eflags(architectural_flags), .active(gate_active), .done(gate_done),
        .invalid(gate_invalid), .return_privilege_fault(gate_return_privilege_fault),
        .target_not_present(gate_target_not_present), .task_target(gate_task_target),
        .target_ip(gate_ip), .target_flags(gate_flags), .target_esp(gate_esp),
        .target_cs(gate_cs), .target_ss(gate_ss), .change_code(gate_change_code), .change_stack(gate_change_stack),
        .target_cs_base(gate_cs_base), .target_ss_base(gate_ss_base),
        .target_code32(gate_code32), .target_stack32(gate_stack32),
        .valid(gate_valid), .writing(gate_writing), .stack_read(gate_stack_read), .address(gate_address), .wdata(gate_wdata), .size(gate_size),
        .ready(data_request_ready), .fault(data_fault), .rdata(data_rdata)
    );
    assign task_jump = ex.op == TASK_JMP;
    assign user_mode = vm86 || (cr0[0] && cpl == 3);
    assign data_user = user_mode && !io_bitmap_read && !task_jump && (!protected_irq || gate_stack_read || pointer_read) &&
                       (!(load_segment || task_descriptor || segment_query || ex.op == JMP_FAR) || pointer_read ||
                        segment_operand_read || query_operand_read);
    assign task_source_selectors = {segment_selector[5], segment_selector[4],
                                    segment_selector[3], segment_selector[2], cs, segment_selector[0]};
    assign task_cr3_ready = task_load_cr3 && !fetch_valid;
    intel_80486dx_task_switch task_switch (
        .clk, .rst_n, .start(ex_valid && task_jump && !task_active && !task_done && write_buffer_empty),
        .task_selector(ex.memory_destination ? pointer_selector : ex.segment),
        .gdt_base(gdtr_base), .gdt_limit(gdtr_limit), .old_tss_base(tr_base),
        .old_tss_limit(tr_limit), .old_task_index(tr[15:3]), .old_next_ip(ex.next_ip), .old_flags(architectural_flags),
        .old_gpr(registers), .old_selectors(task_source_selectors), .active(task_active),
        .done(task_done), .invalid(task_invalid), .valid(task_valid), .write_access(task_write),
        .address(task_address), .wdata(task_wdata), .size(task_size), .ready(data_request_ready),
        .fault(data_fault), .rdata(data_rdata), .enter_task(task_enter), .load_cr3(task_load_cr3), .cr3_ready(task_cr3_ready),
        .new_cr3(task_cr3), .new_ip(task_ip), .new_flags(task_flags), .new_gpr(task_gpr),
        .new_selectors(task_selectors), .new_bases(task_bases), .new_tr(task_tr), .new_ldtr(task_ldtr),
        .new_tss_base(task_tss_base), .new_tss_limit(task_tss_limit), .new_ldt_base(task_ldt_base),
        .new_ldt_limit(task_ldt_limit), .new_code32(task_code32), .new_stack32(task_stack32)
    );
    assign segment_store = ex.op == READ_SEG && ex.memory_destination;
    assign control_operand_store = (ex.op == SETCC || ex.op == SMSW) && ex.memory_destination;
    assign segment_value = ex.segment[2:0] == 3'd1 ? cs : segment_selector[ex.segment[2:0]];
    assign divide_read = ex.op == DIV && ex.memory_destination && read_step == 0;
    assign memory_op = io_bitmap_read || ex.op == LOAD || ex.op == XLAT || ex.op == STORE || ex.op == CMP_MEM ||
                       (ex.op == BIT_OP && ex.memory_destination) ||
                       (ex.memory_source && !segment_query) ||
                       push_stack || push_operand_read || indirect_read || (pop_stack && ex.op != POP_SEG) ||
                       sequenced_operand || string_source_read || string_write || fpu_mem_valid ||
                       (rmw_access && (rmw_read || ex.op != SHIFT || |shift_result[95:64])) ||
                       (real_transfer && !bad_vector) || string_read_once || stack_all_access || divide_read || ins_probe ||
                       (protected_irq && gate_valid) || segment_store || control_operand_store || ex.op == JMP_FAR_MEM || (task_jump && task_valid);
    always_comb begin
        request_address = ex.address;
        request_size = io_size;
        if (io_bitmap_read) begin
            request_address = tr_base + (io_check_state == IO_BITMAP_BASE ? 32'h66 : io_bitmap_offset);
            request_size = io_check_state == IO_BITMAP_BASE ? 3'd2 : io_bitmap_size;
        end else if (task_jump) begin
            request_address = task_address;
            request_size = task_size;
        end else if (protected_irq && !pointer_read) begin
            request_address = gate_address;
            request_size = gate_size;
        end else if (ex.op == JMP_FAR_MEM) begin
            request_size = 3'd4;
        end else if (segment_store) begin
            request_size = 3'd2;
        end else if (query_operand_read) begin
            request_size = 3'd2;
        end else if (descriptor_read) begin
            request_address = (descriptor_selector[2] ? ldtr_base : gdtr_base) + 32'(descriptor_offset) + ((ex.op == LTR ? read_step != 0 : final_read) ? 32'd4 : 32'd0);
            request_size = 3'd4;
        end else if (table_operand) begin
            request_address = ex.address + (read_step[0] ? 32'd2 : 32'd0);
            request_size = read_step[0] ? 3'd4 : 3'd2;
        end else if (pointer_read && read_step[0]) begin
            request_address = ex.address + 32'(io_size);
            request_size = 3'd2;
        end else if (ex.op == MOV_EXTEND) begin
            request_size = ex.segment[0] ? 3'd2 : 3'd1;
        end else if (cmps_target) begin
            request_address = segment_base[0] + (ex.address32 ? ex.destination : 32'(ex.destination[15:0]));
        end else if (string_source_read || string_read_once) begin
            request_address = ex.address + (ex.address32 ? ex.source : 32'(ex.source[15:0]));
        end else if (string_write || ins_probe) begin
            request_address = segment_base[0] + (ex.address32 ? ex.destination : 32'(ex.destination[15:0]));
        end else if (fpu_mem_valid) begin
            request_address = fpu_mem_address + fpu_segment_base;
            request_size = 3'd1;
        end else if (segment_operand_read && ex.op == LOAD_SEG) begin
            request_size = 3'd2;
        end else if (pop_operand_write) begin
            request_address = ex.address + (ex.segment[15] ? stack_pointer - ex.destination : 32'd0);
        end else if (stack_all) begin
            request_address = segment_base[2] + stack_all_offset;
        end else if (real_transfer) begin
            request_address = segment_base[2] + 32'(real_stack_offset);
            request_size = 3'd2;
            if (ex.op == INT_REAL && real_final) begin
                request_address = (vm86 ? 32'b0 : idtr_base) + 32'(real_vector_offset);
                request_size = 3'd4;
            end else if (far_pointer_read) begin
                request_address = ex.address;
                request_size = 3'd4;
            end
        end else if (push_stack || pop_stack) begin
            request_address = segment_base[2] + (push_stack ? stack_pointer : ex.destination);
            if (!stack32)
                request_address = segment_base[2] + 32'(push_stack ? stack_pointer[15:0] :
                                                                    ex.destination[15:0]);
        end
    end
    always_comb begin
        case (ex.op)
            TASK_JMP: request_wdata = task_wdata;
            IRQ_GATE, IRET_PROT, CALL_PROT, RET_FAR_PROT, JMP_FAR_PROT: request_wdata = gate_wdata;
            READ_SEG: request_wdata = {16'b0, segment_value};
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
            PUSH_SEG: request_wdata = {16'b0, ex.segment[2:0] == 3'd1 ? cs :
                                              segment_selector[ex.segment[2:0]]};
            MOVS, INS: request_wdata = string_read_value;
            PUSH: request_wdata = ex.memory_destination ? pointer_offset : ex.source;
            FPU: request_wdata = {24'b0, fpu_mem_wdata};
            NOT_OP: request_wdata = ~pointer_offset;
            LTR: request_wdata = pending_descriptor_high | 32'h200;
            POP: request_wdata = pointer_offset;
            BIT_OP: request_wdata = bit_modified;
            SHIFT: request_wdata = shift_result[31:0];
            XCHG: request_wdata = ex.source;
            PUSHA: request_wdata = stack_all_step == 4 ? ex.destination : read_wb(stack_all_step);
            default: request_wdata = rmw_access ? rmw_result[31:0] : ex.source;
        endcase
    end
    intel_80486dx_write_buffer write_buffer (
        .allow_post(!cr0[31] && !protected_irq && !task_jump && !table_operand && !pop_memory &&
                    !(ex.op == XCHG && ex.memory_destination)), .request_valid(ex_valid && memory_op && !deliver_gp),
        .request_write(ex.op == STORE || string_write || ins_probe || push_stack || segment_store || control_operand_store || ex.op == SGDT || ex.op == SIDT ||
                       pop_operand_write ||
                       (protected_irq && gate_writing) || (task_jump && task_write) ||
                       (rmw_access && !rmw_read) || real_write || set_busy || ex.op == PUSHA || (fpu_mem_valid && fpu_mem_write)),
        .request_addr(request_address), .request_size(request_size),
        .request_wdata(request_wdata),
        .request_ready(data_request_ready), .empty(write_buffer_empty), .*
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
    assign deliver_mf = ex_valid && fpu_error && cr0[5];
    assign fpu_frozen = ex_valid && fpu_error && !cr0[5] && ignne_n;
    // The held instruction restarts after the interrupt handler returns.
    assign fpu_yield = fpu_frozen && irq_pending && !wb_valid && write_buffer_empty;
    assign fpu_blocked = fpu_unavailable || (fpu_error && cr0[5]);
    assign fpu_valid = ex_valid && ex.op == FPU && !fpu_started && !fpu_blocked && !fpu_frozen;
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
        .mem_wdata_o(fpu_mem_wdata), .mem_ready_i(data_request_ready), .mem_rdata_i(data_rdata[7:0]),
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
    assign io_check_needed = cr0[0] && (vm86 || cpl > architectural_flags[13:12]) &&
                             (ex.op == IO_IN || ex.op == IO_OUT ||
                              (string_active && (ex.op == INS || ex.op == OUTS)));
    assign io_check_pending = io_check_needed && io_check_state != IO_ALLOWED;
    assign io_bitmap_offset = 32'(io_bitmap_base) + 32'(io_port[15:3]);
    assign io_bitmap_size = 5'(io_port[2:0]) + 5'(io_size) > 8 ? 3'd2 : 3'd1;
    assign io_bitmap_mask = ((16'd1 << io_size) - 1'b1) << io_port[2:0];
    assign io_bitmap_outside = !tr_32bit || tr_limit < 32'h67 ||
                               (io_check_state == IO_BITMAP_BITS &&
                                io_bitmap_offset + 32'(io_bitmap_size) - 1 > tr_limit);
    assign io_bitmap_read = io_check_pending && !io_bitmap_outside && io_check_state != IO_DENIED;

    always_ff @(posedge clk) begin
        if (!rst_n || ex_done || deliver_fault) begin
            io_check_state <= IO_BITMAP_BASE;
            io_bitmap_base <= 0;
        end else if (ex_valid && io_bitmap_read && data_request_ready && !data_fault) begin
            if (io_check_state == IO_BITMAP_BASE) begin
                io_bitmap_base <= data_rdata[15:0];
                io_check_state <= IO_BITMAP_BITS;
            end else
                io_check_state <= |(data_rdata[15:0] & io_bitmap_mask) ? IO_DENIED : IO_ALLOWED;
        end
    end

    assign io_valid = ex_valid && !io_check_pending && !deliver_gp && (ex.op == IO_IN || ex.op == IO_OUT || string_port_transfer) &&
                      write_buffer_empty;
    assign io_write = ex.op == IO_OUT || string_port_out;
    assign io_port = (ex.op == INS || ex.op == OUTS) ? ex.string_port : ex.address[15:0];
    assign io_size = ex.byte_op ? 3'd1 : ex.operand32 ? 3'd4 : 3'd2;
    assign io_wdata = string_port_out ? string_read_value : ex.source;
    assign serializing = ex.op == READ_CR0 || ex.op == WRITE_CR0 || ex.op == CLTS || ex.op == LMSW ||
                         ex.op == READ_CR2 || ex.op == WRITE_CR2 || ex.op == READ_CR3 ||
                         ex.op == WRITE_CR3 || ex.op == READ_DR || ex.op == WRITE_DR ||
                         load_segment || table_operand || segment_query || ex.op == LLDT || ex.op == LTR ||
                         push_stack || pop_stack || real_transfer || string_read_once || stack_all ||
                         ex.op == MUL || ex.op == XCHG || ex.op == SCAS || ex.op == CMPS || ex.op == DIV || protected_irq || ex.op == JMP_FAR_MEM || task_jump;
    // Finish any old fetch before changing the interpretation of physical requests.
    assign drain_fetch = ex_valid && (task_jump || ex.op == WRITE_CR3 ||
                                     (ex.op == WRITE_CR0 && cr0[31] != ex.source[31]));
    // CR0.PG requires PE. Both writes serialize with the oldest memory operation.
    assign invalidate_translation = task_cr3_ready || (ex_done && !bad_cr0 &&
                                    (ex.op == WRITE_CR3 ||
                                     (ex.op == WRITE_CR0 && cr0[31] != ex.source[31])));
    assign bad_cr0 = ex.op == WRITE_CR0 &&
                     ((ex.source & ~32'he005_003f) != 0 || ex.source[30:29] == 2'b01 ||
                      (ex.source[31] && !ex.source[0]));
    assign bad_data = ex_valid && memory_op && (!protected_irq || pointer_read) && !task_jump && data_request_ready && data_fault;
    assign deliver_page_fault = (bad_data && data_walk_fault && ex.op != FPU) ||
                                (ex_valid && ex.op == FETCH_FAULT);
    assign deliver_nm = ex_valid && fpu_unavailable;
    assign deliver_gp = ex_valid && ((io_check_pending && (io_bitmap_outside || io_check_state == IO_DENIED)) ||
                       (vm86 && (ex.op == HALT || ex.op == READ_CR0 ||
                        ex.op == READ_CR2 || ex.op == READ_CR3 || ex.op == WRITE_CR0 ||
                        ex.op == WRITE_CR2 || ex.op == WRITE_CR3 || ex.op == LGDT ||
                        ex.op == LIDT || ex.op == LLDT || ex.op == LTR || ex.op == LMSW ||
                        ex.op == CLTS || ex.op == READ_DR || ex.op == WRITE_DR ||
                        (architectural_flags[13:12] != 3 && (ex.op == CLI || ex.op == STI ||
                         ex.op == PUSHF || ex.op == POPF || ex.op == INT_REAL || ex.op == IRET_REAL)))));
    assign deliver_ud = ex_valid && ex.op == RAISE_UD;
    assign deliver_return_gp = ex_valid && ex.op == RET_FAR_PROT && gate_done && gate_return_privilege_fault;
    assign deliver_target_np = ex_valid && protected_irq && ex.op != IRQ_GATE && gate_done && gate_target_not_present;
    assign deliver_load_np = ex_valid && load_segment && descriptor_read && final_read &&
                             data_request_ready && !data_fault && !bad_segment_type && !data_rdata[15];
    assign deliver_fault = deliver_gp || deliver_page_fault || deliver_nm || deliver_mf || deliver_ud ||
                           deliver_return_gp || deliver_target_np || deliver_load_np;
    assign ex_done = bad_data || (ex_valid && bad_descriptor) || (ex_valid && !direct_task_target &&
                     (!drain_fetch || !fetch_valid) &&
                     (!memory_op || (data_request_ready && (!sequenced_operand || final_read))) &&
                     (!real_transfer || real_final || bad_vector) && (!stack_all || stack_all_step == 7) &&
                     !scan_more && !cmps_source && (ex.op != DIV || divide_done || divide_bad) &&
                     (!protected_irq || (gate_done && !gate_task_target)) && (!task_jump || task_done) &&
                     !string_source_read && !push_operand_read && !pop_operand_read && !indirect_read && !rmw_read && (ex.op != FPU || fpu_done || fpu_blocked) && !fpu_frozen &&
                     !string_port_in && !ins_probe && !io_check_pending &&
                     ((!string_write && !string_port_out) || !ex.repeat_string ||
                      (ex.address32 ? string_remaining == 0 : string_remaining[15:0] == 0)) &&
                     ((ex.op != IO_IN && ex.op != IO_OUT && !string_port_out) || (io_valid && io_ready)) &&
                     ((ex.op != HALT && !serializing) || push_stack || ex.op == PUSHA || ex.op == CALL_FAR || write_buffer_empty));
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

    logic invalid_segment, invalid_ldt;
    assign invalid_ldt = (ex.op == LLDT || ex.op == LTR) && (!cr0[0] || cpl != 0);
    assign invalid_segment = invalid_ldt || bad_vector || (task_jump && task_done && task_invalid) || (protected_irq && gate_done && gate_invalid) || (protected_segments &&
                             (ex.op == JMP_FAR || task_descriptor ||
                              (load_segment && !pointer_read && !segment_operand_read)) &&
                             (bad_selector || bad_descriptor));
    assign redirect = fpu_yield || (ex_done && !deliver_gp && !invalid_segment && !bad_cr0 && !bad_data && !divide_bad &&
                      (ex.op == JMP_NEAR || ex.op == JMP_FAR || ex.op == CALL_NEAR ||
                       string_op || serializing ||
                       (ex.op == JCC && condition(ex.segment[3:0], condition_flags)) ||
                       (ex.op == LOOP_BRANCH && loop_taken)));
    always_comb begin
        case (ex.op)
            TASK_JMP: next_ip = task_ip;
            JMP_FAR: next_ip = ex.auxiliary;
            IRQ_GATE, IRET_PROT, CALL_PROT, RET_FAR_PROT, JMP_FAR_PROT: next_ip = gate_ip;
            RET_NEAR: next_ip = ex.operand32 ? data_rdata : 32'(data_rdata[15:0]);
            IRET_REAL, RET_FAR: next_ip = pointer_offset;
            CALL_FAR: next_ip = ex.memory_destination ? pointer_offset : 32'(ex.auxiliary[15:0]);
            INT_REAL, JMP_FAR_MEM: next_ip = 32'(data_rdata[15:0]);
            default: next_ip = fpu_yield ? ex.ip : ex.next_ip;
        endcase
        if (indirect_near) begin
            next_ip = ex.memory_destination ? pointer_offset : ex.source;
            if (!ex.operand32) next_ip[31:16] = 0;
        end
    end
    assign redirect_addr = (task_jump ? task_bases[63:32] : (protected_irq && gate_change_code) ? gate_cs_base :
                            (real_transfer || ex.op == JMP_FAR_MEM) ? {12'b0, transfer_cs, 4'b0} :
                            ex.op == JMP_FAR ? (protected_segments ? new_segment_base : {12'b0, ex.segment, 4'b0}) :
                            cs_base) + next_ip;
    assign stop_fetch = (ex_valid && (ex.op == HALT || ex.op == INVALID || bad_cr0 ||
                                     fpu_blocked || (ex.op == FPU && fpu_unsupported))) ||
                        (wb_valid && (wb.op == HALT || wb.op == INVALID));
    assign control_retire = redirect || stop_fetch || bad_data || deliver_fault ||
                            (ex_valid && (invalid_segment || divide_bad));

    // Address operands from the immediately preceding EX stage interlock.
    // Ordinary register operands forward from EX and WB.
    assign agi_stall = d1_valid && ex_valid && ex.writes_reg &&
                       ((d1.uses_base && d1.base == ex.dst) || (d1.uses_index && d1.index == ex.dst));
    assign advance_d1 = d1_valid && (!ex_valid || ex_done) && !agi_stall && !control_retire &&
                        !irq_pending;
    assign decode_incomplete = queued_bytes < {1'b0, length} || queued_bytes == 0;
    assign accept_decode = (!d1_valid || advance_d1) && !control_retire && !irq_pending &&
                           !halted && !unsupported && (!decode_incomplete || fetch_blocked);
    assign consume = accept_decode && !decode_incomplete ? length : 5'b0;

    function automatic logic [31:0] read_wb(input logic [2:0] reg_index);
        if (wb_valid && wb.writes_reg && wb.dst == reg_index) return wb.result;
        return gpr[reg_index];
    endfunction

    function automatic logic [31:0] read_forwarded(input logic [2:0] reg_index);
        if (ex_writes && ex.dst == reg_index) return ex_result.result;
        return read_wb(reg_index);
    endfunction

    always_comb begin
        d2_source = read_forwarded(d1.src);
        if (d1.high_src) d2_source = {24'b0, d2_source[15:8]};
        if (d1.immediate_src) d2_source = d1.immediate;
        d2_destination = read_forwarded(d1.dst);
        if (d1.op == XCHG) d2_auxiliary = read_forwarded(d1.src);
        else if (d1.op == SHIFT && d1.segment[3] && !d1.segment[5]) d2_auxiliary = d1.immediate;
        else d2_auxiliary = read_forwarded(d1.op == POP || d1.op == LEAVE ? d1.dst :
                                          (d1.op == MUL || d1.op == DIV) ? 3'd2 : 3'd1);
        d2_multiplier = d1.immediate;
        d2_port = 16'(read_forwarded(3'd2));
        if (d1.op == STOS || d1.op == MOVS || d1.op == INS || d1.op == CMPS)
            d2_destination = read_forwarded(3'd7);
        if (d1.op == MOVS || d1.op == LODS || d1.op == OUTS || d1.op == CMPS)
            d2_source = read_forwarded(3'd6);
        if (d1.op == SCAS) d2_source = read_forwarded(3'd7);
        if (d1.op == CALL_NEAR || d1.op == PUSH || d1.op == POP || d1.op == RET_NEAR ||
            d1.op == PUSHF || d1.op == POPF || d1.op == PUSH_SEG || d1.op == POP_SEG ||
            d1.op == INT_REAL || d1.op == IRQ_GATE || d1.op == IRET_REAL || d1.op == IRET_PROT || d1.op == RET_FAR || d1.op == CALL_FAR ||
            d1.op == PUSHA || d1.op == POPA || d1.op == ENTER || d1.op == CALL_PROT ||
            d1.op == RET_FAR_PROT || d1.op == JMP_FAR_PROT)
            d2_destination = read_forwarded(3'd4);
        if (d1.op == LEAVE) begin
            d2_destination = read_forwarded(3'd4);
            if (stack32) d2_destination = d2_auxiliary;
            else d2_destination[15:0] = d2_auxiliary[15:0];
        end
        d2_address = d1.displacement;
        if (d1.uses_base) d2_address += read_wb(d1.base);
        if (d1.uses_index) d2_address += read_wb(d1.index) << d1.scale;
        if (d1.op == XLAT) d2_address += {24'b0, d2_destination[7:0]};
        d2_bit_index = d1.operand32 ? $signed(d2_source) : $signed({{16{d2_source[15]}}, d2_source[15:0]});
        if (d1.op == BIT_OP && d1.memory_destination && !d1.immediate_src)
            d2_address += d1.operand32 ? 32'((d2_bit_index >>> 5) <<< 2) :
                                        32'((d2_bit_index >>> 4) <<< 1);
        if (!d1.address32) d2_address = {16'b0, d2_address[15:0]};
        d2_string_base = d1.memory_segment == 3'd1 ? cs_base : segment_base[d1.memory_segment];
        if (d1.op == LOAD || d1.op == XLAT || d1.op == STORE || d1.op == LGDT || d1.op == LIDT || d1.op == LOAD_POINTER ||
            d1.op == CMP_MEM || d1.op == MOV_EXTEND || d1.op == FPU || d1.memory_source ||
            d1.memory_destination)
            d2_address += d2_string_base;
        if (d1.op == MOVS || d1.op == LODS || d1.op == SCAS || d1.op == OUTS || d1.op == CMPS)
            d2_address = d2_string_base;
    end

    always_comb begin
        case (ex.op)
            ADD, INC: alu_op = intel_80386_pkg::ALU_ADD;
            ADC: alu_op = intel_80386_pkg::ALU_ADC;
            SBB: alu_op = intel_80386_pkg::ALU_SBB;
            OR_OP: alu_op = intel_80386_pkg::ALU_OR;
            AND_OP, TEST_OP: alu_op = intel_80386_pkg::ALU_AND;
            CMP_OP, CMP_MEM, SUB, DEC, NEG, SCAS, CMPS: alu_op = intel_80386_pkg::ALU_SUB;
            default: alu_op = intel_80386_pkg::ALU_XOR;
        endcase
    end

    always_comb begin
        factor_a = ex.memory_source ? data_rdata : ex.source;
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
        scan_source = ex.memory_source ? data_rdata : ex.source;
        if (!ex.operand32) scan_source[31:16] = 0;
        scan_index = ex.destination;
        for (int i = 0; i < 32; i++) begin
            if (ex.segment[0] && scan_source[i]) scan_index = 32'(i);
            if (!ex.segment[0] && scan_source[31-i]) scan_index = 32'(31-i);
        end
    end

    logic [31:0] alu_destination;
    always_comb begin
        alu_destination = ex.high_dst ? {24'b0, ex.destination[15:8]} : ex.destination;
        alu_result = intel_80386_pkg::alu(
            alu_op, ex.byte_op ? 2'd0 : ex.operand32 ? 2'd2 : 2'd1,
            ex.op == NEG ? 32'b0 : ex.op == CMPS ? string_read_value :
                ex.memory_source && ex.op == TEST_OP || ex.op == CMP_MEM && ex.memory_destination ?
                data_rdata : alu_destination,
            ex.op == NEG ? alu_destination :
                (ex.op == CMP_MEM && !ex.memory_destination) || ex.op == SCAS || ex.op == CMPS ||
                (ex.memory_source && ex.op != TEST_OP) ? data_rdata : ex.source, condition_flags[0]
        );
        ex_result = '0;
        ex_result.op = bad_cr0 || invalid_segment || fpu_blocked || bad_data || divide_bad ||
                       (ex.op == FPU && fpu_unsupported) ? INVALID : ex.op;
        ex_result.writes_reg = ex.writes_reg && ex_result.op != INVALID &&
                               (ex.op != FPU || fpu_ax_write);
        case (ex.op)
            ADD, XOR_OP, OR_OP, CMP_OP, CMP_MEM, SUB, INC, DEC, AND_OP, TEST_OP, NEG, SCAS, CMPS, ADC, SBB:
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
            ex_result.flags[0] = ex.memory_destination && !rmw_access ? data_rdata[bit_index] :
                                                                          bit_old[bit_index];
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
        if (protected_segments && ex.op == JMP_FAR) ex_result.segment[1:0] = cpl;
        ex_result.hardware_irq = ex.hardware_irq;
        case (ex.op)
            MOV_REG: ex_result.result = ex.source;
            XCHG: ex_result.result = ex.memory_destination ? pointer_offset : ex.source;
            MOV_IMM, LEA: ex_result.result = ex.address;
            LOAD, LODS, XLAT: ex_result.result = data_rdata;
            SHIFT: ex_result.result = shift_result[31:0];
            NOT_OP: ex_result.result = ~alu_destination;
            BIT_OP: ex_result.result = bit_modified;
            BIT_SCAN: ex_result.result = scan_index;
            MUL, IMUL, IMUL_IMMEDIATE: ex_result.result = product[31:0];
            LOOP_BRANCH: ex_result.result = loop_count;
            POP, LEAVE: ex_result.result = ex.operand32 ? data_rdata : {ex.auxiliary[31:16], data_rdata[15:0]};
            POPF, IRET_REAL: ex_result.result = data_rdata;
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
            SMSW: ex_result.result = cr0;
            QUERY_DESC: ex_result.result = ex.segment[0] ? new_segment_limit : (data_rdata & 32'h00f0_ff00);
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
    end

    assign extend_source = ex.memory_source ? data_rdata[15:0] : ex.source[15:0];
    assign extended_move = ex.segment[0] ?
                           {{16{ex.segment[1] && extend_source[15]}}, extend_source[15:0]} :
                           {{24{ex.segment[1] && extend_source[7]}}, extend_source[7:0]};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            d1_valid <= 1'b0;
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
                segment_selector[i] <= '0;
            end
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
            gpr[2] <= {24'h000004, STEPPING};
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
                    descriptor_base_low <= data_rdata[31:16];
                    pending_limit <= data_rdata[15:0];
                end
                if (ex.op == LTR && read_step == 1) pending_descriptor_high <= data_rdata;
                if ((ex.op == LGDT || ex.op == LIDT) && !final_read) pending_limit <= data_rdata[15:0];
                if (pointer_read && !read_step[0])
                    pointer_offset <= ex.operand32 ? data_rdata : {16'b0, data_rdata[15:0]};
                if ((pointer_read && read_step[0]) || segment_operand_read || query_operand_read)
                    pointer_selector <= data_rdata[15:0];
            end
            if (stack_all_advance) begin
                stack_all_step <= bad_data ? '0 : stack_all_step + 1;
                // Keep architectural registers intact until every stack read succeeds.
                if (ex.op == POPA && stack_all_access && !bad_data) begin
                    if (ex.operand32) popa_value[~stack_all_step] <= data_rdata;
                    else popa_value[~stack_all_step] <= {gpr[~stack_all_step][31:16], data_rdata[15:0]};
                end
            end
            if (ex_valid && real_transfer && !real_final && !bad_vector && data_request_ready) begin
                read_step <= read_step + 1;
                if (far_pointer_read) begin
                    pointer_offset <= {16'b0, data_rdata[15:0]};
                    pointer_selector <= data_rdata[31:16];
                end else if (ex.op == IRET_REAL || ex.op == RET_FAR) begin
                    if (read_step == 0) pointer_offset <= {16'b0, data_rdata[15:0]};
                    else pointer_selector <= data_rdata[15:0];
                end
            end
            if (ex_valid && (push_operand_read || pop_operand_read || indirect_read || divide_read || rmw_read) &&
                data_request_ready) begin
                read_step <= 1;
                pointer_offset <= data_rdata;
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
                string_read_value <= data_rdata;
            end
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
            if (ex_done && !bad_data && !invalid_segment && (push_stack || pop_stack)) begin
                gpr[4] <= stack_pointer;
                if (ex.op == ENTER) begin
                    if (stack32) gpr[4] <= stack_pointer - 32'(ex.segment);
                    else gpr[4][15:0] <= stack_pointer[15:0] - ex.segment;
                end
            end
            if (ex_done && !bad_data && ex.op == LODS) gpr[6] <= string_source_index;
            if (ex_valid && cmps_source && data_request_ready && !bad_data) begin
                read_step <= 1;
                string_read_value <= data_rdata;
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
            wb_valid <= ex_done && !deliver_fault;
            if (ex_done && !deliver_fault) wb <= ex_result;
            if (ex_done || fpu_yield) ex_valid <= 1'b0;
            // The held instruction has started, so the STI delay has expired.
            if (fpu_frozen && !wb_valid) interrupt_shadow <= 1'b0;
            if (advance_d1) begin
                ex_valid <= 1'b1;
                ex <= '{op: d1.op, operand32: d1.operand32, writes_reg: d1.writes_reg,
                        dst: d1.dst, source: d2_source, destination: d2_destination,
                        byte_op: d1.byte_op, high_dst: d1.high_dst, address32: d1.address32,
                        repeat_string: d1.repeat_string,
                        auxiliary: (d1.op == IMUL_IMMEDIATE || d1.op == JMP_FAR || d1.op == CALL_FAR || d1.op == CALL_PROT) ?
                                   d2_multiplier : d2_auxiliary,
                        memory_destination: d1.memory_destination, memory_source: d1.memory_source,
                        hardware_irq: 1'b0, has_error: 1'b0,
                        address: (d1.op == MOV_IMM || d1.op == FETCH_FAULT || d1.op == JCC || d1.op == LOOP_BRANCH ||
                                  (d1.op == CALL_NEAR && !d1.segment[15])) ? d1.immediate : d2_address,
                        ip: d1.ip, next_ip: d1.next_ip, segment: d1.segment, string_port: d2_port,
                        memory_segment: d1.memory_segment};
                d1_valid <= 1'b0;
            end
            if (accept_decode) begin
                d1 <= decode;
                if (decode_incomplete) begin
                    d1.op <= cr0[31] ? FETCH_FAULT : INVALID;
                    d1.immediate <= cs_base + fetch_ip + 32'(queued_bytes);
                    d1.segment <= {15'b0, blocked_present};
                end
                d1_valid <= 1'b1;
                fetch_ip <= code32 ? fetch_ip + 32'(length) : {16'b0, fetch_ip[15:0] + 16'(length)};
            end
            if (control_retire) d1_valid <= 1'b0;
            if (direct_task_target || (ex_valid && protected_irq && gate_done && gate_task_target))
                ex.op <= TASK_JMP;
            if (deliver_fault) begin
                if (deliver_page_fault) cr2 <= ex.op == FETCH_FAULT ? ex.address : fault_address;
                d1_valid <= 1'b0;
                ex_valid <= 1'b1;
                ex <= '0;
                ex.op <= cr0[0] ? IRQ_GATE : INT_REAL;
                ex.ip <= ex.ip;
                ex.next_ip <= ex.ip;
                ex.operand32 <= cr0[0];
                ex.segment <= deliver_page_fault ? 16'd14 : (deliver_return_gp || deliver_gp) ? 16'd13 :
                              deliver_load_np && ex.segment[2:0] == 3'd2 ? 16'd12 :
                              (deliver_target_np || deliver_load_np) ? 16'd11 : deliver_nm ? 16'd7 :
                              deliver_mf ? 16'd16 : 16'd6;
                ex.destination <= read_wb(3'd4);
                ex.auxiliary <= deliver_gp ? 32'b0 : deliver_load_np ? {16'b0, descriptor_selector[15:2], 2'b0} :
                                (deliver_return_gp || deliver_target_np) ? {16'b0, gate_cs[15:2], 2'b0} :
                                {29'b0, ex.op == FETCH_FAULT ? (cpl == 3) : data_user,
                                 ex.op != FETCH_FAULT && data_write,
                                 ex.op == FETCH_FAULT ? ex.segment[0] : data_fault_present};
                ex.hardware_irq <= 1'b1;
                ex.has_error <= deliver_gp || deliver_page_fault || deliver_return_gp || deliver_target_np || deliver_load_np;
            end else if (irq_accept) begin
                d1_valid <= 1'b0;
                halted <= 1'b0;
                ex_valid <= 1'b1;
                ex <= '0;
                ex.op <= cr0[0] ? IRQ_GATE : INT_REAL;
                ex.ip <= eip;
                ex.next_ip <= eip;
                ex.operand32 <= cr0[0];
                ex.segment <= {8'b0, irq_vector};
                ex.destination <= gpr[4];
                ex.hardware_irq <= 1'b1;
            end
            if (task_enter) begin
                tr <= task_tr;
                tr_32bit <= 1'b1;
                tr_base <= task_tss_base;
                tr_limit <= task_tss_limit;
                cr0[3] <= 1'b1;
            end
            if (task_cr3_ready) cr3 <= task_cr3;
            if (redirect) begin
                fetch_ip <= next_ip;
                if (task_jump) begin
                    cpl <= task_flags[17] ? 2'd3 : task_selectors[17:16];
                    ldtr <= task_ldtr;
                    ldtr_base <= task_ldt_base;
                    ldtr_limit <= task_ldt_limit;
                    code32 <= task_code32;
                    stack32 <= task_stack32;
                    cs_base <= task_bases[63:32];
                    for (int i = 0; i < 8; i++) gpr[i] <= task_gpr[32*i +: 32];
                    for (int i = 0; i < 6; i++) begin
                        segment_selector[i] <= task_selectors[16*i +: 16];
                        segment_base[i] <= task_bases[32*i +: 32];
                    end
                end
                if (ex.op == WRITE_CR0) begin
                    cr0 <= ex.source | 32'h10;
                    if (!ex.source[0]) cpl <= 2'b0;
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
                if (ex.op == CLTS) cr0[3] <= 1'b0;
                if (ex.op == LMSW) begin
                    cr0[3:0] <= (ex.memory_source ? data_rdata[3:0] : ex.source[3:0]) |
                                {3'b0, cr0[0]};
                end
                if (ex.op == JMP_FAR || ex.op == JMP_FAR_MEM || real_transfer) begin
                    cs_base <= !real_transfer && protected_segments ? new_segment_base : {12'b0, transfer_cs, 4'b0};
                    code32 <= !real_transfer && protected_segments && data_rdata[22];
                end
                if (real_transfer) gpr[4][15:0] <= real_stack_final;
                if (protected_irq) begin
                    gpr[4] <= gate_esp;
                    if (gate_change_code) begin
                        cs <= gate_cs;
                        cpl <= gate_flags[17] && ex.op == IRET_PROT ? 2'd3 : gate_cs[1:0];
                        cs_base <= gate_cs_base;
                        code32 <= gate_code32;
                    end
                    if (vm86 || (ex.op == IRET_PROT && gate_flags[17])) begin
                        {segment_selector[5], segment_selector[4], segment_selector[3], segment_selector[0]} <=
                            vm86 ? 64'b0 : returned_vm_segments;
                        segment_base[0] <= vm86 ? 32'b0 : {12'b0, returned_vm_segments[15:0], 4'b0};
                        segment_base[3] <= vm86 ? 32'b0 : {12'b0, returned_vm_segments[31:16], 4'b0};
                        segment_base[4] <= vm86 ? 32'b0 : {12'b0, returned_vm_segments[47:32], 4'b0};
                        segment_base[5] <= vm86 ? 32'b0 : {12'b0, returned_vm_segments[63:48], 4'b0};
                    end
                    if (gate_change_stack) begin
                        segment_selector[2] <= gate_ss;
                        segment_base[2] <= gate_ss_base;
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
                    gdtr_base <= ex.operand32 ? data_rdata : {8'b0, data_rdata[23:0]};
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
                    idtr_base <= ex.operand32 ? data_rdata : {8'b0, data_rdata[23:0]};
                    idtr_limit <= pending_limit;
                end
                if (load_segment) begin
                    segment_selector[ex.segment[2:0]] <=
                        !protected_segments && (ex.op == LOAD_POINTER || segment_operand_read) ?
                        data_rdata[15:0] : descriptor_selector;
                    segment_base[ex.segment[2:0]] <= protected_segments ? (null_data_segment ? 0 : new_segment_base) :
                        {12'b0, (ex.op == LOAD_POINTER || segment_operand_read) ?
                                data_rdata[15:0] : descriptor_selector, 4'b0};
                    if (ex.segment[2:0] == 3'd2) stack32 <= protected_segments && data_rdata[22];
                end
            end
        end
    end
endmodule
