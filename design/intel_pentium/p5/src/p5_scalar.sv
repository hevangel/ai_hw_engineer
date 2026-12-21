// First functional U-path subset. See spec/spec.md for exclusions.
module p5_scalar (
    input logic clk, rst_n,
    input logic intr,
    input logic [7:0] intr_vector,
    output logic halted, intr_ack,
    output logic ads_n, cache_n,
    output logic [31:3] addr,
    output logic [7:0] be_n,
    input logic brdy_n, ken_n,
    input logic [63:0] data_in,
    output logic io_valid, io_write,
    output logic [15:0] port,
    output logic [31:0] io_out,
    output logic [2:0] io_size,
    input logic io_ready,
    input logic [31:0] io_in,
    output logic mem_lock, mem_valid, mem_write, mem_word, mem_dword,
    output logic [31:0] mem_addr,
    output logic [31:0] mem_out,
    input logic mem_ready,
    input logic [31:0] mem_in,
    output logic [15:0] ds, es, ss,
    output logic [31:0] cr0, gdtr_base, idtr_base,
    output logic [31:0] ldtr_base, fs_base, gs_base,
    output logic [15:0] ldtr, ldtr_limit,
    output logic [15:0] gdtr_limit, idtr_limit,
    output logic retire, unsupported,
    output logic [31:0] pc, next_pc,
    output logic [15:0] cs, ip, flags,
    output logic [127:0] gpr, gpr_hi,
    output logic [7:0] op
);
    // op reports the first instruction byte; opc is the opcode after a
    // stripped segment override.
    logic [7:0] opc;
    localparam logic [31:0] RESET_CR0 = 32'h60000010;
    logic [15:0] fs, gs;
    logic smsw_mem;
    assign smsw_mem = opc == 8'h0f && operand[7:0] == 8'h01 &&
                      operand[13:11] == 4 && operand[15:14] != 3;
    logic [15:0] x87_control;
    logic x87_memory;
    assign x87_memory = opc == 8'hd9 || opc == 8'hdd;
    always_ff @(posedge clk) begin
        if (!rst_n || (retire && opc == 8'hdb && operand[7:0] == 8'he3)) x87_control <= 16'h037f;
        else if (retire && opc == 8'hd9 && src == 5) x87_control <= mem_in[15:0];
    end

    logic word_update, inc_write, dec_write, sub_word_write, ss_pointer, es_read, cmps, add_write, sub_write, byte_mem, single_stos;
    logic [31:0] unsigned_product;
    logic fault_stop, byte_div;
    logic copy_byte, cmp_byte_mem, insw, ss_inc, ss_or, div_fault, unknown_op;
    logic [31:0] incremented, wide_test, dividend;
    logic [15:0] divisor, quotient, remainder;
    logic entering, entry_done, wide_moffs, wide_inc;
    logic [7:0] saved_vector;
    logic byte_valid, byte_ready, valid, redirect;
    logic [7:0] byte_data;
    logic [31:0] byte_addr, base;
    logic [47:0] operand;
    logic [2:0] length, body_length;
    logic [15:0] sequential, next_ip, result;
    logic [8:0] diff;
    logic [15:0] add_lhs, add_rhs, segment_value, rm_word;
    logic [16:0] sum;
    logic segment_mov, direct_store, direct_load, imm_store, wide_store;
    logic id_flag, ac_flag, pushfd, popfd, wide_shr;
    logic wide_push, wide_pop, wide_in, wide_out, cmp_mem;
    logic [15:0] cmp_left, cmp_right;
    logic [16:0] difference;
    logic [15:0] byte_product;
    logic signed [31:0] word_product;
    logic [8:0] byte_left;
    logic [8:0] byte_sum, right_shift;
    logic [16:0] left_shift, word_right;
    logic [15:0] shifted_word, test_mask, test_input;
    logic [7:0] test_imm8;
    logic test_mem, read_byte, scan, adc, logic_mem, pointer_load, store_byte;
    logic [7:0] logic_result, logic_input, logic_mask;
    logic es_add_imm, single_scan, es_or_word, ss_logic, es_logic, es_and, es_div, es_adc;
    logic segment_push, memory_pop, segment_ax, es_ax_store, segment_load;
    logic ss_add_byte, es_imm, es_sub, negate;
    logic ss_imm, ss_moffs, ss_byte, ss_byte_store, es_byte, segment_cmp_reg, indirect_jump;
    logic [15:0] prefixed_imm, masked_value;
    logic segment_test, es_test_reg, code_xlat;
    logic exchange_byte, es_exchange, exchange_mem, mem_near_call, reg_call;
    logic ss_store, ss_call, code_call, code_segment, single_copy;
    logic [5:0] word_add_flags;
    logic ds_pointer, es_cmp_mem, code_or, segment_pointer, es_store, segment_cmp_rm, byte_update, single_cmps, cmps_word;
    logic [15:0] compare_step;
    logic [7:0] update_input, segment_imm8;
    logic es_mul, es_add, sbb_imm, word_logic_mem, segment_cmp_word;
    logic code_cmp, code_imm, code_moffs, segment_byte_update, code_store, segment_cmp, es_word;
    logic [5:0] word_cmp_flags;
    logic [4:0] byte_count;
    logic [5:0] byte_sub_flags, byte_add_flags;
    logic [2:0] add_target;
    logic [32:0] wide_sum;
    logic [63:0] product;
    logic signed [63:0] signed_product;
    logic signed_overflow;
    logic [2:0] wide_target;
    logic [32:0] wide_difference;
    logic [31:0] compare_a, compare_b;
    logic ss_read, ss_wide, ss_cmp_imm, ss_word_load, borrow_in, or_load;
    logic [31:0] wide_dst, wide_src, wide_result;
    logic [4:0] shift_count;
    logic [2:0] wide_index;
    logic [32:0] shifted;
    logic [15:0] step;
    logic [2:0] src, dst;
    logic [7:0] lhs, rhs;
    logic [31:0] ea;
    logic [15:0] sp, cx, di, stack_offset;
    logic push, pop, string_store, memory_mov;
    logic taken, condition, second, paired_access;
    logic [15:0] offset, saved_word, inc_input, inc_result;
    logic [7:0] logical_byte;
    logic [15:0] logical_word;
    logic [6:0] byte_index, src_index;

    logic multi, far_transfer, sequence_last, sequence_write;
    logic [31:0] sequence_addr;
    logic [15:0] sequence_data, target_ip, target_cs;
    logic [127:0] sequence_gpr;
    logic [7:0] byte_a, byte_b;
    logic [6:0] add_index;
    logic byte_load, code_load, code_jump, code_far_jump, string_copy, add_mem;
    logic [15:0] word_input, rotated_word;
    logic [16:0] carry_ring, rotated_carry;
    logic [4:0] carry_count, carry_right_count;
    logic word_group, memory_shl;
    logic [3:0] rotate_count;
    logic [4:0] word_count;
    logic [7:0] byte_inc, modrm;
    logic [15:0] displacement;
    // ASSUMPTION: vector supplied at the halted-boundary handshake.
    // Keep F4 in decode until the IVT read commits the new CS:IP.
    logic decoded, mode_stop, protected_jump, bad_selector, bad_descriptor;
    logic table_load, table32, load_idt, lmsw;
    logic [31:0] descriptor_low, descriptor_base, table_address;
    logic protected_load, null_load, lldt, descriptor_read, bad_null;
    logic [15:0] selector, ds_limit;
    logic plain_mem, seg_ds, seg_ss, seg_es;
    logic [1:0] override;
    // Segment used by a 16-bit ModR/M memory operand after a stripped override.
    assign seg_es = override == 1;
    assign seg_ss = override == 2 || (override == 0 && stack_ea);
    assign seg_ds = override == 3 || (override == 0 && !stack_ea);
    logic stack_ea, ds_access, ds_stop, ss_operand_stop, word_memory_rmw, mem_add_imm8;
    logic [16:0] ds_last;
    logic lods;
    logic [15:0] ds_offset;
    assign lods = opc[7:1] == 7'h56;
    assign ds_offset = address32 ? offset32[15:0] : lods ? gpr[111:96] :
                       (direct_load || direct_store) ? operand[15:0] : offset;
    assign ds_access = address32 ? modrm32[2:0] != 5 : direct_load || direct_store || lods ||
                       (seg_ds && modrm[7:6] != 3 && (word_memory_rmw || add_mem || opc == 8'h87 || memory_mov || cmp_mem || imm_store || test_mem ||
                        indirect_jump || far_pointer || (data_pointer && !pointer_prefix) || memory_pop || (opc == 8'hff && src == 6) || opc == 8'h0b || opc == 8'h80));
    assign ds_last = {1'b0,ds_offset} +
                     ((far_pointer || (data_pointer && !pointer_prefix) || mem_dword) ? 17'd3 : mem_word ? 17'd1 : 17'd0);
    assign ds_stop = cr0[0] && ds_access && ds_last > {1'b0,ds_limit};
    // Intel 241430-004 ADD, SUB, DEC, CMP and MOV: both bytes must fit the supported SS limit.
    assign ss_operand_stop = cr0[0] && offset == 16'hffff &&
                             (ss_cmp_imm || ss_word_load || (seg_ss && modrm[7:6] != 3 &&
                              (word_memory_rmw || (opc == 8'h81 && src == 7) || (opc == 8'h83 && src == 5))));
    logic [31:0] ds_base, ss_base, es_base, ds_cache, ss_cache, es_cache;
    logic ds_loaded, ss_loaded, es_loaded;
    assign ds_base = ds_loaded ? ds_cache : {12'b0,ds,4'b0};
    assign ss_base = ss_loaded ? ss_cache : {12'b0,ss,4'b0};
    assign es_base = es_loaded ? es_cache : {12'b0,es,4'b0};
    assign table32 = opc == 8'h66 && operand[15:0] == 16'h010f;
    assign table_load = table32 || (opc == 8'h0f && operand[7:0] == 8'h01 &&
                                   operand[13:12] == 1);
    assign load_idt = table32 ? operand[19] : operand[11];
    assign table_address = ds_base +
                           {16'b0,table32 ? operand[39:24] : operand[31:16]};
    assign lmsw = opc == 8'h0f && operand[7:0] == 8'h01 && operand[15:11] == 5'b11110;
    assign protected_jump = cr0[0] && opc == 8'hea;
    assign protected_load = cr0[0] && opc == 8'h8e && operand[7:6] == 3 && src < 6;
    assign null_load = cr0[0] && opc == 8'h8e && operand[7:6] != 3 && src[2];
    assign bad_null = valid && null_load && mem_ready && mem_in[15:0] != 0;
    assign lldt = opc == 8'h0f && operand[7:0] == 0;
    logic lar, bt, address32, address_stop;
    logic [31:0] offset32;
    assign lar = opc == 8'h66 && operand[15:0] == 16'h020f;
    assign bt = opc == 8'h66 && operand[15:0] == 16'hba0f && operand[21:19] == 4;
    logic stack_mov, stack_zx, sib_load, ss_movsd, es_flat, flat_descriptor;
    logic [31:0] esi, edi, sib_offset, copy_data, stride, es_bound;
    logic [15:0] arg_offset;
    logic [7:0] arg_disp;
    logic [2:0] arg_reg;
    assign stack_mov = opc == 8'h66 && operand[7:0] == 8'h8b && operand[15:14] == 1;
    assign stack_zx = opc == 8'h66 && operand[15:0] == 16'hb70f && operand[23:22] == 1;
    assign arg_disp = stack_zx ? operand[31:24] : operand[23:16];
    assign arg_reg = stack_zx ? operand[21:19] : operand[13:11];
    assign arg_offset = gpr[95:80] + {{8{arg_disp[7]}},arg_disp};
    assign esi = {gpr_hi[111:96],gpr[111:96]};
    assign edi = {gpr_hi[127:112],di};
    assign stride = flags[10] ? -32'd4 : 32'd4;
    assign ss_movsd = opc == 8'h67 && operand[23:0] == 24'ha53666;
    // Single MOVSD with 16-bit addressing: DS:SI to ES:DI. Intel 241430-004 MOVS.
    logic movsd16, movsd_stop;
    assign movsd16 = opc == 8'h66 && operand[7:0] == 8'ha5;
    assign movsd_stop = movsd16 && (({1'b0,gpr[111:96]} + 17'd3 > {1'b0,ds_limit} && cr0[0]) ||
                                    {17'b0,di} + 33'd3 > {1'b0,es_bound});
    assign sib_load = opc == 8'h26 && operand[15:0] == 16'h8b67;
    assign sib_offset = {gpr_hi[operand[26:24]*16 +: 16],gpr[operand[26:24]*16 +: 16]} +
                        {gpr_hi[operand[29:27]*16 +: 16],gpr[operand[29:27]*16 +: 16]} +
                        (operand[22] ? {{24{operand[39]}},operand[39:32]} : 0);
    assign address32 = opc == 8'h67 && !ss_movsd;
    logic and32_mem, and8_mem, extend_mem;
    logic [5:0] modrm32;
    logic [7:0] disp32, masked_byte;
    logic [31:0] masked_dword;
    assign and32_mem = address32 && operand[15:0] == 16'h2366;
    assign and8_mem = address32 && operand[7:0] == 8'h80;
    assign extend_mem = address32 && operand[15:0] == 16'h0f66;
    assign modrm32 = extend_mem ? operand[29:24] : and32_mem ? operand[21:16] : operand[13:8];
    assign disp32 = extend_mem ? operand[39:32] : and32_mem ? operand[31:24] : operand[23:16];
    assign offset32 = {gpr_hi[modrm32[2:0]*16 +: 16],gpr[modrm32[2:0]*16 +: 16]} +
                      {{24{disp32[7]}},disp32};
    assign es_bound = !es_loaded ? 32'hffff : es_flat ? 32'hffffffff : {16'b0,es_limit};
    assign address_stop = (address32 && offset32 > (and32_mem ? 32'hfffc : and8_mem ? 32'hffff : 32'hfffe)) ||
                          (stack_mov && arg_offset > 16'hfffc) || (stack_zx && arg_offset == 16'hffff) ||
                          (sib_load && {1'b0,sib_offset} + 33'd1 > {1'b0,es_bound}) ||
                          (ss_movsd && (esi > 32'hfffc || {1'b0,edi} + 33'd3 > {1'b0,es_bound}));
    assign masked_byte = saved_word[7:0] & operand[31:24];
    assign masked_dword = {gpr_hi[modrm32[5:3]*16 +: 16],gpr[modrm32[5:3]*16 +: 16]} & mem_in;
    logic segment_pop, segment_from_mem, staged_selector, selector_ready, es_stop, store32addr;
    logic [15:0] saved_selector, es_limit;
    logic [2:0] segment_index;
    assign store32addr = address32 && operand[7:0] == 8'h89;
    assign segment_pop = cr0[0] && (opc == 8'h07 || opc == 8'h1f);
    // Also admits CS, SS and ES overrides. ASSUMPTION: the code segment
    // is readable for a CS override; the RTL does not track the R bit.
    assign segment_from_mem = cr0[0] && (opc == 8'h8e ? operand[7:6] != 3 :
                              segment_load && operand[15:14] != 3) &&
                              (src == 0 || src == 2 || src == 3);
    logic data_pointer, set_accessed, access_pending;
    logic [15:0] pointer_offset;
    logic [31:0] descriptor_high, updated_high;
    // Protected LES/LDS, including CS, SS, ES and DS overrides.
    logic pointer_prefix, pointer_stop, pointer_ds;
    assign pointer_prefix = segment_pointer || ss_pointer;
    assign data_pointer = cr0[0] && (opc[7:1] == 7'h62 || pointer_prefix);
    assign pointer_ds = pointer_prefix ? operand[0] : opc[0];
    assign pointer_stop = cr0[0] && pointer_prefix &&
                          {17'b0,offset} + 33'd3 > (es_read ? {1'b0,es_bound} :
                                                    ds_pointer ? {17'b0,ds_limit} : 33'hffff);
    assign staged_selector = segment_pop || segment_from_mem || data_pointer;
    assign segment_index = data_pointer ? (pointer_ds ? 3'd3 : 3'd0) : segment_pop ? (opc == 8'h07 ? 3'd0 : 3'd3) : src;
    logic rep_move, rep_stos, single_movsw;
    logic [15:0] es_offset;
    assign rep_stos = opc == 8'hf3 && operand[7:1] == 7'h55;
    assign rep_move = opc == 8'hf3 && operand[7:1] == 7'h52;
    assign single_movsw = opc == 8'ha5;
    assign es_offset = es_ax_store ? operand[23:8] : offset;
    assign es_stop = cr0[0] && ((es_read && !sib_load &&
                     (segment_push ? {17'b0,es_offset} + 33'd1 > {1'b0,es_bound} :
                      // Intel 241430-004 MOV: check the last byte before issuing the store.
                      es_imm ? {17'b0,es_offset} + {32'b0,operand[0]} > {1'b0,es_bound} :
                               {1'b0,es_offset} + {16'b0,mem_word} > {1'b0,es_limit})) ||
                     ((rep_move || rep_stos) && cx != 0 &&
                      ({1'b0,di} + {16'b0,operand[0]} > {1'b0,es_limit} ||
                       (rep_move && {1'b0,gpr[111:96]} + {16'b0,operand[0]} > {1'b0,ds_limit}))) ||
                     (single_stos && {1'b0,di} + {16'b0,opc[0]} > {1'b0,es_limit}) ||
                     // Intel 241430-004 MOVS: check the whole word in both segments before the read.
                     (single_movsw && ({1'b0,gpr[111:96]} + 17'd1 > {1'b0,ds_limit} ||
                                       {17'b0,di} + 33'd1 > {1'b0,es_bound})));
    always_ff @(posedge clk) begin
        if (!rst_n || retire) selector_ready <= 0;
        else if (staged_selector && !selector_ready && mem_valid && mem_ready &&
                 (!data_pointer || second)) begin
            if (data_pointer) pointer_offset <= saved_word;
            saved_selector <= mem_in[15:0];
            selector_ready <= 1;
        end
    end
    logic protected_ret, far_pointer, staged_code, code_ready;
    assign far_pointer = cr0[0] && opc == 8'hff && src == 5;
    assign staged_code = protected_ret || far_pointer;
    logic [15:0] staged_ip, staged_cs;
    assign protected_ret = cr0[0] && opc[7:1] == 7'h65;
    always_ff @(posedge clk) begin
        if (!rst_n || retire) code_ready <= 0;
        else if (staged_code && !code_ready && mem_valid && mem_ready &&
                 (protected_ret ? sequence_last : second)) begin
            staged_ip <= protected_ret ? target_ip : saved_word;
            staged_cs <= protected_ret ? target_cs : mem_in[15:0];
            code_ready <= 1;
        end
    end
    // Intel 241430-004 MOV/POP: a null selector may be loaded into DS or ES
    // without a descriptor read. Later DS or ES references stop (null_stop).
    logic null_data, ds_null, es_null, null_stop, readable_code, ds_code, es_code, modrm_writes;
    assign null_data = cr0[0] && ((staged_selector && selector_ready) || protected_load) &&
                       selector[15:2] == 0 && (segment_index == 0 || segment_index == 3);
    assign descriptor_read = ((staged_code && code_ready) || (staged_selector && selector_ready) || lar ||
                              protected_jump || protected_load || lldt) && !null_data;
    assign selector = staged_code ? staged_cs : staged_selector ? saved_selector : protected_jump ? operand[31:16] :
                      lar ? gpr[operand[18:16]*16 +: 16] :
                      lldt ? gpr[operand[10:8]*16 +: 16] : gpr[dst*16 +: 16];
    assign bad_selector = descriptor_read && (!cr0[0] || selector[2:0] != 0 ||
                          selector == 0 || {selector[15:3],3'b111} > gdtr_limit);
    // ASSUMPTION: single bus master. Preserve all other descriptor bits
    // while setting A, and hold the high dword address through writeback.
    assign descriptor_high = access_pending ? updated_high : mem_in;
    assign set_accessed = (staged_selector || protected_load) && descriptor_read && second && !access_pending &&
                          mem_ready && !bad_descriptor && !mem_in[8];
    always_ff @(posedge clk) begin
        if (!rst_n || retire) access_pending <= 0;
        else if (mem_valid && set_accessed) begin
            updated_high <= mem_in | 32'h100;
            access_pending <= 1;
        end
    end
    // DS and ES support a reduced limit.
    assign flat_descriptor = (protected_load || staged_selector) && segment_index == 0 &&
                             descriptor_high[23:16] == 8'h8f && descriptor_low[15:0] == 16'hffff;
    // Intel 241430-004 ch. 11: present, ring-zero, nonconforming code. The
    // readable and accessed bits may be either value. ASSUMPTION: like the
    // Unicorn reference, IRET and far transfers do not set a clear Accessed bit.
    function automatic logic code_type(input logic [7:0] access);
        code_type = (access & 8'hfc) == 8'h98;
    endfunction
    assign bad_descriptor = valid && descriptor_read && second && mem_ready &&
                            (lar ? descriptor_high[14:12] != 3'b001 :
                             (descriptor_high[23:16] != 0 && !flat_descriptor) || (!lldt && !staged_selector && !staged_code && !protected_jump && !(protected_load && (src == 0 || src == 3)) && descriptor_low[15:0] != 16'hffff) ||
                             (lldt ? descriptor_high[15:8] != 8'h82 :
                              // CPL and RPL are zero. Writable expand-up data permits
                              // any DPL for DS/ES, while SS still requires DPL zero.
                              (protected_load || staged_selector) ?
                               // DS and ES also accept readable code segments.
                               (((descriptor_high[15:8] & 8'h9e) != 8'h92 && !readable_code) ||
                                ((segment_index != 0 && segment_index != 3) && descriptor_high[14:13] != 0)) :
                              !code_type(descriptor_high[15:8])));
    assign readable_code = (segment_index == 0 || segment_index == 3) &&
                           (descriptor_high[15:8] & 8'h9a) == 8'h9a;
    assign descriptor_base = {descriptor_high[31:24],descriptor_high[7:0],descriptor_low[31:16]};
    // Intel 241430-004 INT (same privilege) and PUSHAD.
    // ASSUMPTION: read both descriptors before publishing any frame writes.
    logic gate_entry, pushad, frame_active, frame_write, frame_last, bad_gate, frame_stop;
    logic [2:0] frame_step;
    logic [15:0] gate_ip, frame_offset, frame_cs, frame_base_low;
    logic [31:0] frame_base, gate_base;
    logic popad, iretd;
    logic [15:0] incoming_cs;
    logic invalid_frame_cs;
    assign incoming_cs = iretd ? mem_in[15:0] : mem_in[31:16];
    assign invalid_frame_cs = incoming_cs == 0 || incoming_cs[2:0] != 0 ||
                              {incoming_cs[15:3],3'b111} > gdtr_limit;
    assign frame_base = {mem_in[31:24],mem_in[7:0],frame_base_low};
    logic [31:0] frame_addr, frame_data;
    assign gate_entry = cr0[0] && opc == 8'hcd;
    assign pushad = opc == 8'h66 && operand[7:0] == 8'h60;
    logic [15:0] return_flags;
    logic return_ac, return_id;
    logic [95:0] restored_low, restored_high;
    assign popad = opc == 8'h66 && operand[7:0] == 8'h61;
    assign iretd = opc == 8'h66 && operand[7:0] == 8'hcf;
    assign frame_active = gate_entry || pushad || popad || iretd;
    // For word PUSH and near CALL, SP wraps before the limit check.
    // An access starting at FFFFh crosses the 64 KiB stack limit.
    logic near_ret, stack_word_stop;
    assign near_ret = opc[7:1] == 7'h61;
    assign stack_word_stop = cr0[0] && ((sp == 16'd1 && ((es_read && segment_push) ||
                                         opc == 8'he8 || opc == 8'h0e)) || (sp == 16'hffff && near_ret));
    assign frame_stop = stack_word_stop || ((far_pointer || (data_pointer && !pointer_prefix)) && stack_ea && offset > 16'hfffc) ||
                        (protected_ret && (!ss_loaded || sp > 16'hfffc)) ||
                        (segment_pop && sp == 16'hffff) ||
                        (popad && sp > 16'hffe0) ||
                        (iretd && (!cr0[0] || !ss_loaded || flags[14] || sp > 16'hfff4 ||
                         cs[2:0] != 0 || {cs[15:3],3'b111} > gdtr_limit)) ||
                        (gate_entry && (!ss_loaded || sp < 12 ||
                         {5'b0,operand[7:0],3'b111} > idtr_limit ||
                         cs[2:0] != 0 || {cs[15:3],3'b111} > gdtr_limit)) ||
                        (pushad && sp < 32) ||
                        // Intel 241430-004 PUSHA/POPA: #SS when the 16-byte frame leaves
                        // the stack limit. ASSUMPTION: stop before any SP wrap.
                        (cr0[0] && opc == 8'h60 && sp < 16) ||
                        (cr0[0] && opc == 8'h61 && sp > 16'hfff0);
    assign frame_write = pushad || (gate_entry && frame_step >= 4);
    assign frame_last = frame_step == (iretd ? 4 : (pushad || popad) ? 7 : 6);
    assign frame_offset = sp - {11'b0,frame_step,2'b0} - 16'd4 + (gate_entry ? 16'd16 : 0);
    always_comb begin
        frame_addr = ss_base + {16'b0,frame_offset};
        frame_data = {gpr_hi[frame_step*16 +: 16],gpr[frame_step*16 +: 16]};
        bad_gate = 0;
        if (popad || iretd) begin
            frame_addr = ss_base + {16'b0,sp} + {27'b0,frame_step,2'b0};
            frame_data = 0;
            if (iretd) begin
                case (frame_step)
                    0: bad_gate = mem_in[31:16] != 0;
                    1: bad_gate = invalid_frame_cs;
                    2: bad_gate = mem_in[17] || mem_in[16] || mem_in[14];
                    default: begin
                        frame_addr = gdtr_base + {16'b0,frame_cs} + (frame_step == 3 ? 0 : 4);
                        bad_gate = frame_step == 3 ? 1'b0 : !code_type(mem_in[15:8]) || mem_in[23:16] != 0;
                    end
                endcase
            end
        end else if (gate_entry) begin
            frame_data = 0;
            case (frame_step)
                0, 1: begin
                    frame_addr = idtr_base + {21'b0,operand[7:0],frame_step[0],2'b0};
                    bad_gate = frame_step[0] ? mem_in != 32'h00008e00 : invalid_frame_cs;
                end
                2, 3: begin
                    frame_addr = gdtr_base + {16'b0,frame_cs[15:3],frame_step[0],2'b0};
                    bad_gate = frame_step[0] ? !code_type(mem_in[15:8]) || mem_in[23:16] != 0 : 1'b0;
                end
                4: frame_data = {10'b0,id_flag,2'b0,ac_flag,2'b0,flags};
                5: frame_data = {16'b0,cs};
                default: frame_data = {16'b0,sequential};
            endcase
        end
    end
    logic gate_fault;
    // Protected code-segment limit. Real-mode code keeps FFFFh.
    logic [15:0] cs_limit, frame_limit;
    logic code_limit_stop;
    always_ff @(posedge clk) begin
        if (!rst_n) cs_limit <= 16'hffff;
        else if (retire) begin
            if (staged_code || protected_jump) cs_limit <= descriptor_low[15:0];
            else if (iretd || gate_entry) cs_limit <= frame_limit;
            else if (!cr0[0] && (far_transfer || code_far_jump || opc == 8'hea)) cs_limit <= 16'hffff;
        end
    end
    // Intel 241430-004 ch. 11: every instruction byte must lie within the CS limit.
    assign code_limit_stop = cr0[0] && {1'b0,ip} + {14'b0,length} > {1'b0,cs_limit} + 17'd1;
    assign gate_fault = valid && mem_ready && bad_gate;
    always_ff @(posedge clk) begin
        if (!rst_n || retire) frame_step <= 0;
        else if (frame_active && mem_valid && mem_ready) begin
            if (frame_step == 0) gate_ip <= mem_in[15:0];
            if ((gate_entry && frame_step == 0) || (iretd && frame_step == 1))
                frame_cs <= incoming_cs;
            if ((gate_entry && frame_step == 2) || (iretd && frame_step == 3))
            begin
                frame_base_low <= mem_in[31:16];
                frame_limit <= mem_in[15:0];
            end
            if (gate_entry && frame_step == 3) gate_base <= frame_base;
            if (iretd && frame_step == 2) begin
                return_flags <= (mem_in[15:0] & 16'h7fd5) | 16'h0002;
                return_ac <= mem_in[18];
                return_id <= mem_in[21];
            end
            // POPAD skips the stored ESP slot and publishes all registers together.
            if (popad && frame_step != 7) begin
                restored_low <= {restored_low[79:0],mem_in[15:0]};
                restored_high <= {restored_high[79:0],mem_in[31:16]};
            end
            frame_step <= popad && frame_step == 2 ? 3'd4 : frame_step + 1'b1;
        end
    end
    logic read_cr0, write_cr0, control_stop, btr, clts;
    logic [31:0] cr0_source;
    assign read_cr0 = opc == 8'h0f && operand[7:0] == 8'h20;
    assign write_cr0 = opc == 8'h0f && operand[7:0] == 8'h22;
    assign clts = opc == 8'h0f && operand[7:0] == 6;
    assign cr0_source = {gpr_hi[operand[10:8]*16 +: 16],gpr[operand[10:8]*16 +: 16]};
    assign control_stop = write_cr0 && cr0_source[31:1] != cr0[31:1];
    assign btr = opc == 8'h66 && operand[15:0] == 16'hba0f && operand[21:19] == 6;
    logic vector_alu;
    assign vector_alu = opc == 8'h6b || opc == 8'h2d || opc == 8'h05 ||
                        (operand[7:6] == 3 && (opc == 8'h2a || opc == 8'h2b ||
                         opc == 8'h0a || opc == 8'hd0 || (opc == 8'h80 && src == 4) ||
                         (opc == 8'h83 && src == 0)));
    // ModR/M forms without a prefix, or with an ES or SS override, use only
    // the cached segment base and the general registers, so the real-mode
    // datapath is valid at CPL0. Memory forms check the DS or ES limit, or
    // the 64 KiB SS limit, before any access. Unimplemented members still
    // stop through unknown_op. FF is limited to INC and DEC. Bit 0 of each
    // opcode selects a word. CS overrides keep their separate admission
    // because the RTL does not track whether the code segment is readable.
    function automatic logic alu_modrm(input logic [7:0] code, input logic [1:0] reg_bits);
        alu_modrm = (code[7:6] == 2'b00 && !code[2]) || code[7:2] == 6'b100000 ||
               code[7:2] == 6'b100001 || code[7:2] == 6'b100010 ||
               code[7:2] == 6'b110100 || code[7:1] == 7'h60 || code[7:1] == 7'h63 ||
               code[7:1] == 7'h7b || code == 8'hfe || (code == 8'hff && reg_bits == 0);
    endfunction
    logic register_form, plain_stop;
    assign register_form = alu_modrm(opc, operand[5:4]) && operand[7:6] == 3;
    assign plain_mem = alu_modrm(opc, operand[5:4]) && operand[7:6] != 3;
    // Intel 241430-004 ch. 11: every byte of the operand must lie within the limit.
    assign plain_stop = cr0[0] && plain_mem &&
                        {17'b0,offset} + {32'b0,opc[0]} >
                        (seg_es ? {1'b0,es_bound} : seg_ss ? 33'hffff : {17'b0,ds_limit});
    // ASSUMPTION: cover the DS and ES references used by the admitted forms.
    assign null_stop = cr0[0] && (
        (ds_null && (ds_access || (plain_mem && seg_ds) || lods || cmps || string_copy || single_movsw || movsd16 ||
                     rep_move || table_load)) ||
        (es_null && ((plain_mem && seg_es) || es_read || string_store || cmps || single_stos ||
                     single_movsw || movsd16 || rep_move || rep_stos)) ||
        // A code segment in DS or ES is read-only. Plain ModR/M forms stop
        // before any access. ASSUMPTION: other forms stop at the write.
        (plain_mem && modrm_writes && ((seg_ds && ds_code) || (seg_es && es_code))) ||
        (mem_write && ((ds_code && ds_access && !plain_mem) ||
                       (es_code && (es_read || string_store || single_stos ||
                                    single_movsw || movsd16 || rep_move || rep_stos)))));
    // ModR/M forms that store to their memory operand.
    assign modrm_writes = !((opc[7:6] == 2'b00 && (opc[1] || opc[5:3] == 3'd7)) ||
                            opc[7:1] == 7'h42 || opc[7:1] == 7'h45 ||
                            (opc[7:2] == 6'b100000 && src == 7) ||
                            (opc[7:1] == 7'h7b && src != 2 && src != 3));
    // Accumulator immediates, conversions, decimal adjusts and flag
    // operations only touch the general registers and FLAGS.
    logic register_only;
    assign register_only = (opc[7:6] == 2'b00 && opc[2:1] == 2'b10) || opc[7:3] == 5'b10010 ||
                           opc == 8'h98 || opc == 8'h99 || opc == 8'h9e || opc == 8'h9f ||
                           opc == 8'h27 || opc == 8'h2f || opc == 8'h37 || opc == 8'h3f ||
                           opc == 8'hf5 || opc == 8'hf8 || opc == 8'hf9 || opc == 8'hfc || opc == 8'hfd;
    assign mode_stop = cr0[0] && !(register_form || register_only || plain_mem || opc == 8'h87 || es_exchange || (opc == 8'hf7 && operand[7:3] == 5'b11000) ||
                       opc == 8'hfb || opc == 8'h0e || (es_read && add_write && !es_add_imm) ||
                       (opc == 8'h81 && src == 7) || (opc == 8'h83 && src == 5) ||
                       (es_read && operand[7:0] == 8'hf6 && segment_test) || negate || (opc == 8'h83 && operand[7:3] == 5'b11010) ||
                       opc == 8'h9c || opc == 8'h9d || opc == 8'he2 ||
                       word_memory_rmw || opc == 8'h03 || opc == 8'h13 || opc == 8'h39 || opc == 8'h2b || opc == 8'h1b || sib_load || ss_movsd || movsd16 || wide_pop ||
                       (opc == 8'h66 && operand[7:0] == 8'hc1) || staged_code || opc == 8'hc8 || opc == 8'hc9 ||
                       opc == 8'h68 || opc == 8'h8f || (opc == 8'hff && src == 6) ||
                       opc == 8'h99 || direct_store || rep_move || rep_stos || opc == 8'h16 || opc == 8'h9b ||
                       es_ax_store || es_imm || (es_read && (operand[7:1] == 7'h44 || segment_push)) || ss_word_load ||
                       read_cr0 || write_cr0 || clts || btr ||
                       (opc == 8'hf7 && operand[7:3] == 5'b11010) ||
                       (opc == 8'h23 && operand[7:6] == 3) || vector_alu || direct_load || lods || single_stos || imm_store ||
                       opc[7:3] == 5'b10010 || opc[7:3] == 5'b10110 || opc == 8'heb ||
                       opc == 8'hfa || opc == 8'he6 || wide_push ||
                       staged_selector || opc[7:3] == 5'b01011 ||
                       opc == 8'h0c || opc == 8'h24 || opc == 8'h25 || ss_cmp_imm || opc == 8'h3c || opc == 8'hf8 || opc == 8'hf9 || opc == 8'he3 ||
                       (es_read && (operand[7:1] == 7'h45 || segment_cmp)) ||
                       (word_group && modrm[7:6] == 3) || address32 || bt || opc[7:4] == 7 || opc == 8'h6a ||
                       (opc == 8'h66 && operand[15:0] == 16'hb70f) ||
                       opc == 8'he8 || opc == 8'hfc || (code_load && operand[7:0] == 8'h8b) ||
                       (operand[7:6] == 3 && (opc == 8'h32 || opc == 8'h33 ||
                        opc == 8'h84 || opc == 8'h3a)) ||
                       opc == 8'h3b || opc[7:2] == 6'b100010 || opc[7:4] == 4 ||
                       (opc == 8'h83 && operand[7:3] == 5'b11100) ||
                       (opc == 8'hf6 && src == 0) ||
                       (opc == 8'h1b && operand[7:6] == 3) ||
                       (opc == 8'h83 && src == 7) || frame_active || opc == 8'h06 || (opc == 8'h66 && operand[7:0] == 8'h8b) ||
                       descriptor_read || null_data || null_load || lmsw ||
                       opc == 8'he9 || code_jump || indirect_jump || opc == 8'h0b ||
                       opc[7:3] == 5'b10111 || opc[7:3] == 5'b01010 || opc == 8'h1e ||
                       opc == 8'h60 || opc == 8'h61 || near_ret || opc == 8'h8c || opc == 8'h8d ||
                       (opc == 8'h0f && (operand[7:4] == 8 ||
                        (operand[7:0] == 1 && operand[15:11] == 5'b11100))) ||
                       (opc == 8'h80 && src == 7) || single_movsw);
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            fs_base <= 0;
            gs_base <= 0;
            ds_loaded <= 0;
            ds_null <= 0;
            es_null <= 0;
            ds_code <= 0;
            es_code <= 0;
            ds_limit <= 16'hffff;
            es_limit <= 16'hffff;
            es_flat <= 0;
            es_loaded <= 0;
            ss_loaded <= 0;
            ldtr <= 0;
            ldtr_base <= 0;
            ldtr_limit <= 0;
        end else if (retire && !cr0[0]) begin
            // Real-mode segment loads always produce a usable segment.
            if (opc == 8'h8e || segment_load || opc == 8'h07 || opc == 8'h1f || opc[7:1] == 7'h62 ||
                segment_pointer || ss_pointer) begin
                ds_null <= 0;
                es_null <= 0;
                ds_code <= 0;
                es_code <= 0;
            end
            // Clearing PE does not reload the hidden segment registers.
            // A real-mode load restores the selector-derived base.
            if (opc == 8'h8e || segment_load) begin
                case (src)
                    0: es_loaded <= 0;
                    2: ss_loaded <= 0;
                    3: ds_loaded <= 0;
                    4: fs_base <= {12'b0,rm_word,4'b0};
                    5: gs_base <= {12'b0,rm_word,4'b0};
                    default: ;
                endcase
            end else if (opc == 8'h07 || opc == 8'hc4) es_loaded <= 0;
            else if (opc == 8'h1f || opc == 8'hc5) ds_loaded <= 0;
            else if (segment_pointer || ss_pointer) begin
                if (operand[0]) ds_loaded <= 0;
                else es_loaded <= 0;
            end
        end else if (retire && null_load) begin
            if (src == 4) fs_base <= 0;
            else gs_base <= 0;
        end else if (retire && lldt) begin
            ldtr <= selector;
            ldtr_base <= descriptor_base;
            ldtr_limit <= descriptor_low[15:0];
        end else if (retire && null_data) begin
            if (segment_index == 0) es_null <= 1;
            else ds_null <= 1;
        end else if (retire && (protected_load || staged_selector)) begin
            if (segment_index == 0) begin es_null <= 0; es_code <= readable_code; end
            if (segment_index == 3) begin ds_null <= 0; ds_code <= readable_code; end
            case (segment_index)
                0: begin es_loaded <= 1; es_cache <= descriptor_base; es_flat <= flat_descriptor; es_limit <= descriptor_low[15:0]; end
                4: fs_base <= descriptor_base;
                5: gs_base <= descriptor_base;
                2: begin ss_loaded <= 1; ss_cache <= descriptor_base; end
                3: begin ds_loaded <= 1; ds_cache <= descriptor_base; ds_limit <= descriptor_low[15:0]; end
                default: ;
            endcase
        end
    end
    assign valid = decoded && !mode_stop && !control_stop && !es_stop && !ds_stop && !ss_operand_stop && !address_stop && !frame_stop && !plain_stop && !null_stop && !pointer_stop && !movsd_stop && !code_limit_stop && !bad_selector;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cr0 <= RESET_CR0;
            gdtr_base <= 0;
            idtr_base <= 0;
            gdtr_limit <= 16'hffff;
            idtr_limit <= 16'h03ff;
        end else if (retire && table_load) begin
            if (load_idt) begin
                idtr_base <= table32 ? mem_in : {8'b0,mem_in[23:0]};
                idtr_limit <= saved_word;
            end else begin
                gdtr_base <= table32 ? mem_in : {8'b0,mem_in[23:0]};
                gdtr_limit <= saved_word;
            end
        end else if (retire && write_cr0) begin
            cr0[0] <= cr0_source[0];
        end else if (retire && clts) begin
            cr0[3] <= 0;
        end else if (retire && lmsw) begin
            cr0[3:0] <= gpr[operand[10:8]*16 +: 4] | {3'b0,cr0[0]};
        end
        if (mem_valid && mem_ready && !second && descriptor_read)
            descriptor_low <= mem_in;
    end

    assign intr_ack = rst_n && halted && flags[9] && intr;
    assign entry_done = entering && mem_valid && mem_ready && sequence_last;
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            halted <= 0;
            entering <= 0;
        end else if (intr_ack) begin
            halted <= 0;
            entering <= 1;
            saved_vector <= intr_vector;
        end else if (entry_done) entering <= 0;
        else if (retire && opc == 8'hf4) halted <= 1;
    end

    assign ss_call = ss_read && operand[7:0] == 8'hff && src == 3;
    assign mem_near_call = ((ss_read && operand[7:0] == 8'hff) ||
                            (opc == 8'hff && modrm[7:6] != 3)) && src == 2;
    assign exchange_byte = (opc == 8'h86 && modrm[7:6] != 3) || (ss_read || es_read) && operand[7:0] == 8'h86;
    assign es_exchange = es_read && operand[7:0] == 8'h87;
    assign exchange_mem = exchange_byte || es_exchange || (opc == 8'h87 && modrm[7:6] != 3);
    assign mem_lock = mem_valid && exchange_mem;
    assign ss_add_byte = ss_read && operand[7:0] == 8'h00;
    assign es_imm = es_read && operand[7:1] == 7'h63;
    assign es_sub = es_read && operand[7:0] == 8'h2b;
    assign negate = opc == 8'hf7 && src == 3;
    assign ss_imm = ss_read && operand[7:1] == 7'h63;
    assign ss_moffs = ss_read && operand[7:2] == 6'h28;
    assign ss_byte = ss_read && operand[7:0] == 8'h8a;
    assign ss_byte_store = ss_read && operand[7:0] == 8'h88;
    assign ss_store = ss_byte_store || ss_imm || (ss_moffs && operand[1]) || (ss_read && (operand[7:0] == 8'h89 || operand[7:0] == 8'h8c));
    assign code_call = code_load && operand[7:0] == 8'hff && src == 3;
    assign far_transfer = opc == 8'h9a || (opc[7:1] == 7'h65 && !code_ready) || ss_call || code_call || entering || (opc == 8'hcd && !gate_entry) || opc == 8'hcf || (opc == 8'hff && src == 3);
    assign multi = far_transfer || opc == 8'h60 || opc == 8'h61;
    p5_stack_sequence stack (
        .clk, .rst_n, .advance(multi && mem_valid && mem_ready),
        .op(entering ? 8'hcd : (code_call || ss_call) ? 8'hff : opc == 8'hca ? 8'hcb : opc), .vector(entering ? saved_vector : operand[7:0]),
        .gpr, .ss_base, .cs, .flags, .sequential(entering ? ip : sequential),
        .data_in(mem_in[15:0]), .ea(opc == 8'h9a ? operand[31:0] : ss_call ? ss_base + {16'b0,offset} :
           code_call ? base + {16'b0,offset} : ea),
        .last(sequence_last), .write(sequence_write), .address(sequence_addr),
        .data_out(sequence_data), .target_ip, .target_cs, .next_gpr(sequence_gpr)
    );

    logic [19:0] fetch_vpn;
    /* verilator lint_off PINCONNECTEMPTY */
    p5_fetch fetch (
        .clk, .rst_n, .redirect, .target(next_pc),
        .fill_we(1'b0), .fill_enable(1'b0),
        .byte_valid, .byte_ready, .byte_data, .byte_addr,
        .ads_n, .cache_n, .addr, .be_n, .brdy_n, .ken_n, .data_in,
        // No paging in p5_scalar: the code page translates to itself.
        .xlate_req(), .xlate_vpn(fetch_vpn), .xlate_ok(1'b1), .xlate_fault(1'b0),
        .xlate_ppn(fetch_vpn), .flush(1'b0), .fetch_fault()
    );
    /* verilator lint_on PINCONNECTEMPTY */
    // The raw packet operand is not used; the execution view replaces it.
    /* verilator lint_off PINCONNECTEMPTY */
    p5_decode decode (
        .clk, .rst_n, .byte_valid, .byte_ready, .byte_data, .byte_addr,
        .valid(decoded), .unsupported(unknown_op), .accept((retire && opc != 8'hf4) || entry_done), .pc, .op, .operand(), .exec_op(opc), .exec_operand(operand), .override, .length, .body_length
    );
    /* verilator lint_on PINCONNECTEMPTY */

    assign pushfd = opc == 8'h66 && operand[7:0] == 8'h9c;
    assign popfd = opc == 8'h66 && operand[7:0] == 8'h9d;
    // ASSUMPTION: 32-bit PUSH CS stores the zero-extended selector as a
    // dword, matching Unicorn. Intel 241430-004 permits a 16-bit write.
    logic push_cs32;
    assign push_cs32 = opc == 8'h66 && operand[7:0] == 8'h0e;
    assign wide_push = pushfd || push_cs32 || (opc == 8'h66 && operand[7:3] == 5'b01010);
    assign wide_pop = popfd || (opc == 8'h66 && operand[7:3] == 5'b01011);
    assign wide_in = opc == 8'h66 && operand[7:0] == 8'hed;
    assign wide_out = opc == 8'h66 && operand[7:0] == 8'hef;
    assign insw = string_store && operand[7:0] == 8'h6d;
    assign io_valid = rst_n && valid && ((insw && cx != 0 && !second) || opc == 8'he4 || opc == 8'he6 ||
                      opc == 8'hec || opc == 8'hed || opc == 8'hee || opc == 8'hef || wide_in || wide_out);
    assign io_write = wide_out || (!insw && !wide_in && opc[1]);
    assign port = insw || opc[3] || wide_in || wide_out ? gpr[47:32] : {8'b0, operand[7:0]};
    assign io_size = wide_in || wide_out ? 4 : (insw || opc == 8'hed || opc == 8'hef) ? 2 : 1;
    assign io_out = wide_out ? {gpr_hi[15:0], gpr[15:0]} :
                    opc == 8'hef ? {16'b0,gpr[15:0]} : {24'b0,gpr[7:0]};
    assign sp = gpr[79:64];
    assign cx = gpr[31:16];
    assign di = gpr[127:112];
    assign reg_call = opc == 8'hff && modrm[7:3] == 5'b11010;
    assign push = opc == 8'hc8 || reg_call || (mem_near_call && second) || opc == 8'h16 || opc == 8'h06 || opc == 8'h9c || opc == 8'h68 || opc == 8'h6a || wide_push || opc == 8'h0e || opc[7:3] == 5'b01010 || opc == 8'he8 || opc == 8'h1e || (opc == 8'hff && src == 6 && second);
    assign pop = opc == 8'h9d || opc == 8'h07 || wide_pop || opc == 8'hc9 || opc[7:3] == 5'b01011 || near_ret || opc == 8'h1f;
    assign stack_offset = opc == 8'hc9 ? gpr[95:80] :
                          push ? sp - (wide_push ? 16'd4 : 16'd2) : sp;
    assign single_cmps = opc[7:1] == 7'h53;
    assign cmps = single_cmps || (opc == 8'hf3 && operand[7:1] == 7'h53);
    assign cmps_word = cmps && (single_cmps ? opc[0] : operand[0]);
    assign compare_step = cmps_word ? 16'd2 : 16'd1;
    assign single_stos = opc[7:1] == 7'h55;
    assign single_copy = opc[7:1] == 7'h52;
    assign string_store = single_copy || (opc == 8'hf3 && !cmps) || (opc == 8'hf2 && operand[7:0] == 8'ha5);
    assign direct_load = opc[7:1] == 7'h50;
    assign wide_moffs = opc == 8'h66 && (operand[7:0] == 8'ha1 || operand[7:0] == 8'ha3);
    assign wide_inc = opc == 8'h66 && operand[7:3] == 5'b01000;
    assign wide_store = opc == 8'h66 && operand[7:0] == 8'h89 && operand[15:14] == 0;
    assign direct_store = opc[7:1] == 7'h51;
    assign imm_store = opc[7:1] == 7'h63;
    assign wide_index = operand[7:0] == 8'h0f ? operand[18:16] : wide_inc ? operand[2:0] : operand[10:8];
    assign wide_dst = {gpr_hi[wide_index*16 +: 16], gpr[wide_index*16 +: 16]};
    assign wide_src = {gpr_hi[operand[13:11]*16 +: 16], gpr[operand[13:11]*16 +: 16]};
    assign shift_count = operand[20:16];
    assign wide_shr = operand[7:0] == 8'hc1 && operand[11];
    assign shifted = wide_shr ? {wide_dst,1'b0} >> shift_count : {1'b0,wide_dst} << shift_count;
    assign ss_pointer = ss_read && operand[7:1] == 7'h62;
    assign es_read = opc == 8'h26;
    assign word_update = (opc == 8'hff || ((code_load || es_read || ss_read) && operand[7:0] == 8'hff)) && modrm[7:6] != 3;
    assign inc_write = word_update && src == 0;
    assign dec_write = word_update && src == 1;
    // Only unprefixed forms use the default DS/SS address checks here.
    assign word_memory_rmw = mem_add_imm8 || (opc == 8'hff && dec_write) ||
                             ((opc == 8'h01 || opc == 8'h29) && modrm[7:6] != 3);
    assign sub_word_write = dec_write || (opc == 8'h83 && src == 5 && modrm[7:6] != 3) ||
                            (opc == 8'h29 && modrm[7:6] != 3) ||
                            (code_load && operand[7:0] == 8'h29);
    assign mem_add_imm8 = opc == 8'h83 && src == 0 && modrm[7:6] != 3;
    assign es_adc = es_read && ((operand[7:0] == 8'h83 && src == 2) || operand[7:0] == 8'h11);
    assign es_add_imm = es_read && operand[7:0] == 8'h83 && (src == 0 || src == 2);
    assign add_write = es_add_imm || es_adc || mem_add_imm8 || ((opc == 8'h01 || opc == 8'h11 || (opc == 8'h81 && src == 0) ||
                         (opc == 8'h83 && src == 2)) && modrm[7:6] != 3) || ((code_load || es_read || ss_read) && operand[7:0] == 8'h01);
    assign sub_write = opc == 8'h28 && modrm[7:6] != 3;
    assign byte_mem = (opc == 8'h38 || opc == 8'h2a || opc == 8'h28) && modrm[7:6] != 3;
    assign ss_read = opc == 8'h36;
    assign ss_word_load = ss_read && operand[7:0] == 8'h8b;
    assign ss_wide = ss_read && operand[7:0] == 8'h66;
    assign ss_inc = ss_wide && operand[15:8] == 8'hff;
    assign ss_or = ss_read && operand[7:0] == 8'h0b;
    assign wide_test = wide_dst & wide_src;
    assign byte_div = opc == 8'hf6 && src == 6;
    assign dividend = byte_div ? {16'b0,gpr[15:0]} : {gpr[47:32],gpr[15:0]};
    assign divisor = byte_div ? {8'b0,gpr[byte_index +: 8]} :
                     (test_mem || es_mul || es_div) ? mem_in[15:0] : gpr[dst*16 +: 16];
    assign div_fault = valid && (byte_div ? gpr[15:8] >= divisor[7:0] :
                       ((opc == 8'hf7 && src == 6 && !test_mem) ||
                        ((es_div || (opc == 8'hf7 && src == 6)) && mem_ready)) && gpr[47:32] >= divisor);
    // A memory divisor is available only on the accepted read. Hold
    // the unsupported #DE boundary until reset without issuing it again.
    always_ff @(posedge clk) begin
        if (!rst_n) fault_stop <= 0;
        else if (div_fault || bad_descriptor || bad_null || gate_fault) fault_stop <= 1;
    end
    assign unsupported = unknown_op || div_fault || fault_stop || bad_descriptor || bad_null || gate_fault ||
                         (decoded && (mode_stop || control_stop || es_stop || ds_stop || ss_operand_stop || address_stop || frame_stop || plain_stop || null_stop || pointer_stop || movsd_stop || code_limit_stop || bad_selector));
    // ASSUMPTION: combinational division until the execution pipeline is timed.
    assign unsigned_product = gpr[15:0] * divisor;
    assign quotient = 16'(dividend / {16'b0,divisor});
    assign remainder = 16'(dividend % {16'b0,divisor});
    assign or_load = (opc == 8'h33 || opc == 8'h23 || opc == 8'h0b) && modrm[7:6] != 3;
    assign compare_a = ss_wide ? {gpr_hi[src*16 +: 16],gpr[src*16 +: 16]} :
                                 {gpr_hi[15:0],gpr[15:0]};
    assign compare_b = ss_wide ? mem_in : operand[39:8];
    assign wide_difference = {1'b0,compare_a} - {1'b0,compare_b};
    assign wide_sum = {1'b0, wide_dst} + {1'b0, wide_src};
    assign code_load = opc == 8'h2e;
    assign segment_cmp = (es_read || code_load || ss_read) && operand[7:0] == 8'h80 && src == 7;
    assign code_cmp = code_load && operand[7:0] == 8'h3b;
    assign code_or = code_load && operand[7:0] == 8'h0a;
    assign ds_pointer = opc == 8'h3e;
    assign es_cmp_mem = es_read && operand[7:0] == 8'h39;
    assign segment_pointer = (ds_pointer || es_read || code_load) && operand[7:1] == 7'h62;
    assign es_byte = es_read && operand[7:0] == 8'h88;
    assign es_ax_store = es_read && operand[7:1] == 7'h51;
    assign es_store = es_ax_store || es_imm || es_byte || (es_read && (operand[7:0] == 8'h89 || operand[7:0] == 8'h8c));
    assign segment_cmp_reg = (code_load || ss_read || es_read) && operand[7:0] == 8'h3a;
    assign indirect_jump = opc == 8'hff && src == 4;
    assign segment_cmp_rm = (es_read || ss_read) && operand[7:0] == 8'h38;
    assign es_and = es_read && operand[7:0] == 8'h22;
    assign es_div = es_read && operand[7:0] == 8'hf7 && src == 6;
    assign es_mul = es_read && operand[7:0] == 8'hf7 && src == 4;
    assign es_or_word = es_read && operand[7:0] == 8'h81 && src == 1;
    assign ss_cmp_imm = ss_read && operand[7:0] == 8'h83 && src == 7 && modrm[7:6] != 3;
    assign segment_cmp_word = ss_cmp_imm ||
                              ((es_read || code_load) && operand[7:0] == 8'h81 && src == 7) ||
                              (es_read && operand[7:0] == 8'h83 && src == 7);
    assign es_add = es_read && (operand[7:0] == 8'h03 || operand[7:0] == 8'h13);
    assign es_word = sib_load || es_read && (es_cmp_mem || es_sub || es_div || es_mul || es_add || operand[7:0] == 8'h3b || operand[7:0] == 8'h8b || segment_cmp_word);
    assign code_moffs = code_load && operand[7:1] == 7'h51;
    assign segment_byte_update = (code_load || ss_read || es_read) && operand[7:0] == 8'hfe;
    assign segment_push = (code_load || es_read || ss_read) && operand[7:0] == 8'hff && src == 6;
    assign memory_pop = opc == 8'h8f || ((code_load || es_read) && operand[7:0] == 8'h8f);
    assign code_xlat = code_load && operand[7:0] == 8'hd7;
    assign segment_ax = (code_load || es_read) && operand[7:0] == 8'ha1;
    assign segment_load = (code_load || ss_read || es_read) && operand[7:0] == 8'h8e;
    assign code_imm = code_load && operand[7:1] == 7'h63;
    assign code_segment = code_load && operand[7:0] == 8'h8c;
    assign code_store = code_segment || code_imm || code_moffs || (code_load && operand[7:1] == 7'h44);
    assign code_far_jump = (opc == 8'hff || (code_load && operand[7:0] == 8'hff)) && src == 5;
    assign code_jump = code_load && operand[7:0] == 8'hff && src == 4;
    assign string_copy = single_copy || (string_store && operand[7:1] == 7'h52);
    assign copy_byte = single_copy ? !opc[0] : string_copy && !operand[0];
    assign add_mem = (opc == 8'h03 || opc == 8'h13) && modrm[7:6] != 3;
    assign modrm = ss_wide ? operand[23:16] : (smsw_mem || code_load || ss_read || es_read || ds_pointer) ? operand[15:8] : operand[7:0];
    assign displacement = ss_wide ? operand[39:24] : (smsw_mem || code_load || ss_read || es_read || ds_pointer) ? operand[31:16] : operand[23:8];
    assign byte_update = opc == 8'hfe && modrm[7:6] != 3;
    assign update_input = (byte_update || segment_byte_update) ? saved_word[7:0] : gpr[byte_index +: 8];
    assign byte_inc = src == 1 ? update_input - 1'b1 : update_input + 1'b1;
    assign byte_load = opc == 8'h02 && operand[7:6] != 3;
    assign add_index = opc == 8'h04 ? 7'd0 : opc == 8'h02 ? src_index : byte_index;
    assign byte_a = ss_add_byte ? saved_word[7:0] : gpr[add_index +: 8];
    assign adc = opc == 8'h80 && src == 2;
    assign byte_b = opc == 8'h04 ? operand[7:0] : opc == 8'h80 ? operand[15:8] : byte_load ? mem_in[7:0] : opc == 8'h02 ?
                    gpr[byte_index +: 8] : gpr[src_index +: 8];
    assign byte_sum = {1'b0, byte_a} + {1'b0, byte_b} + {8'b0, adc && flags[0]};
    assign word_product = $signed(opc == 8'h6b ? {{8{operand[15]}},operand[15:8]} : gpr[15:0]) *
                          $signed(rm_word);
    assign byte_left = {1'b0,gpr[byte_index +: 8]} << byte_count;
    assign byte_product = gpr[7:0] * gpr[byte_index +: 8];
    assign byte_count = opc == 8'hd2 ? cx[4:0] : opc == 8'hd0 ? 5'd1 : operand[12:8];
    assign right_shift = {gpr[byte_index +: 8], 1'b0} >> byte_count;
    assign word_group = opc == 8'hc1 || opc == 8'hd1 || opc == 8'hd3;
    assign memory_shl = opc == 8'hc1 && modrm[7:6] != 3;
    assign word_count = opc == 8'hd1 ? 5'd1 : opc == 8'hd3 ? cx[4:0] : test_imm8[4:0];
    assign word_input = memory_shl ? saved_word : gpr[dst*16 +: 16];
    assign rotate_count = src == 1 ? -word_count[3:0] : word_count[3:0];
    assign rotated_word = (word_input << rotate_count) |
                          (word_input >> (5'd16 - {1'b0,rotate_count}));
    // RCL/RCR rotate the operand and CF as a 17-bit quantity.
    assign carry_ring = {flags[0], word_input};
    assign carry_count = word_count >= 17 ? word_count - 5'd17 : word_count;
    assign carry_right_count = src == 3 ? carry_count : 5'd17 - carry_count;
    assign rotated_carry = (carry_ring >> carry_right_count) |
                           (carry_ring << (5'd17 - carry_right_count));
    assign word_right = src == 7 ? $unsigned($signed({word_input, 1'b0}) >>> word_count) :
                        {word_input, 1'b0} >> word_count;
    assign shifted_word = src[0] ? word_right[16:1] : left_shift[15:0];
    assign left_shift = {1'b0, word_input} << word_count;
    // ASSUMPTION: combinational products, pending pipeline timing.
    assign product = {gpr_hi[15:0], gpr[15:0]} * wide_dst;
    assign signed_product = $signed(wide_dst) * $signed(operand[23:16]);
    assign signed_overflow = signed_product[63:32] != {32{signed_product[31]}};
    always_comb begin
        wide_target = wide_index;
        case (operand[7:0])
            8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47:
                wide_result = wide_dst + 32'd1;
            8'h25: begin
                wide_result = {gpr_hi[15:0],gpr[15:0]} & operand[39:8];
                wide_target = 0;
            end
            8'h09: wide_result = wide_dst | wide_src;
            8'h31: wide_result = wide_dst ^ wide_src;
            8'h01: wide_result = wide_sum[31:0];
            8'h89: wide_result = wide_src;
            8'hc1: wide_result = wide_shr ? shifted[32:1] : shifted[31:0];
            8'h0f: if (operand[15:8] == 8'hb7) begin
                wide_result = {16'b0,wide_dst[15:0]};
                wide_target = operand[21:19];
            end else if (btr) wide_result = wide_dst & ~(32'd1 << operand[28:24]);
            else wide_result = wide_dst ^ (32'd1 << operand[28:24]);
            8'h03: begin
                wide_result = wide_sum[31:0];
                wide_target = operand[13:11];
            end
            8'h8b, 8'h33: begin
                wide_target = operand[13:11];
                wide_result = operand[7:0] == 8'h8b ? wide_dst : wide_dst ^ wide_src;
            end
            8'h6b: begin
                wide_result = signed_product[31:0];
                wide_target = operand[13:11];
            end
            8'hf7: begin
                wide_result = product[31:0];
                wide_target = 0;
            end
            default: begin
                wide_result = operand[39:8];
                wide_target = operand[2:0];
            end
        endcase
    end
    assign segment_mov = opc == 8'h8c || opc == 8'h8e;
    assign memory_mov = (opc[7:2] == 6'b100010 || segment_mov) && operand[7:6] != 3;
    assign test_mem = (opc == 8'hf6 || opc == 8'hf7) && modrm[7:6] != 3;
    assign single_scan = opc == 8'hae;
    assign scan = single_scan || (opc == 8'hf2 && operand[7:0] == 8'hae);
    assign cmp_byte_mem = opc == 8'h80 && src == 7 && modrm[7:6] != 3;
    assign read_byte = byte_update || byte_mem || es_read || (cmps && (single_cmps || cx != 0)) || cmp_byte_mem || (scan && (single_scan || cx != 0)) || opc == 8'hac ||
                       ((opc == 8'h22 || opc == 8'h32 || opc == 8'h3a || opc == 8'h0a) && modrm[7:6] != 3) ||
                       (test_mem && opc == 8'hf6);
    // Immediate positions follow the instruction length without a stripped override.
    assign test_mask = body_length == 6 ? operand[39:24] :
                       body_length == 5 ? operand[31:16] : operand[23:8];
    assign test_imm8 = body_length == 5 ? operand[31:24] :
                       body_length == 4 ? operand[23:16] : operand[15:8];
    assign test_input = test_mem ? mem_in[15:0] : opc[0] ?
                        gpr[dst*16 +: 16] : {8'b0, gpr[byte_index +: 8]};
    assign cmp_mem = (opc == 8'h1b || opc == 8'h2b || opc == 8'h39 || opc == 8'h3b || opc == 8'h81 || opc == 8'h83) && operand[7:6] != 3;
    assign cmp_left = cmps_word ? mem_in[15:0] : negate ? 0 : (es_cmp_mem || segment_cmp_word) ? mem_in[15:0] : sub_word_write ? saved_word : (ss_read || es_word || code_cmp) ? gpr[src*16 +: 16] : (opc == 8'h3d || opc == 8'h1d || opc == 8'h2d) ? gpr[15:0] : (opc == 8'h1b || opc == 8'h2b || opc == 8'h3b) ? gpr[src*16 +: 16] :
                      cmp_mem ? mem_in[15:0] : gpr[dst*16 +: 16];
    assign cmp_right = dec_write ? 16'd1 : cmps_word ? saved_word : negate ? gpr[dst*16 +: 16] : es_cmp_mem ? gpr[src*16 +: 16] : segment_cmp_word ?
                       (operand[1] ? {{8{segment_imm8[7]}},segment_imm8} : prefixed_imm) : (ss_read || es_word || code_cmp) ? mem_in[15:0] : opc == 8'h83 ? {{8{test_imm8[7]}},test_imm8} :
                       (sub_word_write || opc == 8'h29 || opc == 8'h39) ? gpr[src*16 +: 16] :
                       (opc == 8'h3d || opc == 8'h1d || opc == 8'h2d) ? operand[15:0] :
                       (opc == 8'h1b || opc == 8'h2b || opc == 8'h3b) ? (cmp_mem ? mem_in[15:0] : gpr[dst*16 +: 16]) :
                       test_mask;
    assign sbb_imm = opc == 8'h83 && src == 3;
    assign borrow_in = (sbb_imm || opc == 8'h1d || opc == 8'h1b || (ss_read && operand[7:0] == 8'h1b)) && flags[0];
    assign difference = {1'b0,cmp_left} - {1'b0,cmp_right} - {16'b0,borrow_in};
    assign word_cmp_flags = {(cmp_left[15] ^ cmp_right[15]) && (cmp_left[15] ^ difference[15]),
                             difference[15], difference[15:0] == 0, cmp_left[4] ^ cmp_right[4] ^ difference[4],
                             ~^difference[7:0], difference[16]};
    assign rm_word = memory_mov ? mem_in[15:0] : gpr[dst*16 +: 16];
    always_comb begin
        case (src)
            0: segment_value = es;
            1: segment_value = cs;
            2: segment_value = ss;
            4: segment_value = fs;
            5: segment_value = gs;
            default: segment_value = ds;
        endcase
    end
    assign add_target = opc == 8'h05 ? 0 : (es_add || opc == 8'h03 || opc == 8'h13) ? src : dst;
    assign add_lhs = (inc_write || add_write) ? saved_word : gpr[add_target*16 +: 16];
    assign add_rhs = es_add_imm ? {{8{segment_imm8[7]}},segment_imm8} :
                     opc == 8'h83 && add_write ? {{8{test_imm8[7]}},test_imm8} :
                     opc == 8'h81 && add_write ? test_mask : es_add ? mem_in[15:0] : inc_write ? 16'd1 : (opc == 8'h03 || opc == 8'h13) ? (add_mem ? mem_in[15:0] : gpr[dst*16 +: 16]) :
                     opc == 8'h05 ? operand[15:0] : (opc == 8'h01 || opc == 8'h11 || add_write) ?
                     gpr[src*16 +: 16] : opc == 8'h81 ? operand[23:8] : {{8{operand[15]}}, operand[15:8]};
    assign sum = {1'b0, add_lhs} + {1'b0, add_rhs} +
                 {16'b0, flags[0] && (opc == 8'h11 || opc == 8'h13 || es_adc || (es_add && operand[4]) || (opc == 8'h83 && src == 2))};
    assign word_add_flags = {!(add_lhs[15] ^ add_rhs[15]) && (sum[15] ^ add_lhs[15]),
                             sum[15], sum[15:0] == 0, sum[4] ^ add_lhs[4] ^ add_rhs[4],
                             ~^sum[7:0], inc_write ? flags[0] : sum[16]};
    p5_ea16 addressing (
        .mode(modrm[7:6]), .rm(dst), .disp(displacement),
        .bx(gpr[63:48]), .bp(gpr[95:80]), .si(gpr[111:96]), .di, .ds_base, .ss_base, .es_base, .override,
        .offset, .stack(stack_ea), .address(ea)
    );

    // ASSUMPTION: retain the first read until the second access completes.
    assign pointer_load = code_far_jump || segment_pointer || ss_pointer || opc == 8'hc4 || opc == 8'hc5;
    assign store_byte = string_store && operand[7:0] == 8'haa;
    assign word_logic_mem = es_or_word || (modrm[7:6] != 3 &&
                            (opc == 8'h09 || (opc == 8'h81 && (src == 1 || src == 4))));
    assign ss_logic = ss_read && operand[7:0] == 8'h80 && src != 7;
    assign es_logic = es_read && operand[7:0] == 8'h80 && src == 1;
    assign logic_mask = (ss_logic || es_logic) ? segment_imm8 : test_imm8;
    assign logic_mem = (ss_logic || es_logic || opc == 8'h20 || opc == 8'h08 || (opc == 8'h80 && (src == 1 || src == 4))) &&
                       modrm[7:6] != 3;
    assign logic_input = logic_mem ? saved_word[7:0] : gpr[byte_index +: 8];
    assign logic_result = opc == 8'h20 ? logic_input & gpr[src_index +: 8] :
                          opc == 8'h08 ? logic_input | gpr[src_index +: 8] :
                          src == 6 ? logic_input ^ logic_mask : src == 4 ? logic_input & logic_mask : logic_input | logic_mask;
    assign paired_access = memory_shl || ss_movsd || movsd16 || and8_mem || table_load || descriptor_read || exchange_mem || mem_near_call || ss_add_byte || byte_update || word_logic_mem || segment_push || memory_pop || segment_byte_update || inc_write || sub_word_write || add_write || sub_write || ss_inc || (opc == 8'hff && src == 6) || pointer_load || logic_mem;
    always_ff @(posedge clk) begin
        if (!rst_n || retire) second <= 0;
        else if (insw && io_valid && io_ready) begin
            second <= 1;
            saved_word <= io_in[15:0];
        end else if ((paired_access || string_copy || insw || cmps) && mem_valid && mem_ready) begin
            second <= set_accessed || !second;
            saved_word <= mem_in[15:0];
            if (ss_movsd || movsd16) copy_data <= mem_in;
            if (ss_inc) incremented <= mem_in + 1;
        end
    end

    // ASSUMPTION: one outstanding logical data access, separate from fetch.
    assign es_test_reg = es_read && operand[7:0] == 8'h85;
    assign segment_test = es_test_reg || (es_read || code_load || ss_read) && operand[7:1] == 7'h7b && src == 0;
    assign masked_value = mem_in[15:0] & (es_test_reg ? gpr[src*16 +: 16] : prefixed_imm);
    assign segment_imm8 = length == 6 ? operand[39:32] : test_imm8;
    assign prefixed_imm = operand[0] ?
        (length == 7 ? operand[47:32] : length == 6 ? operand[39:24] : operand[31:16]) :
        {8'b0,segment_imm8};
    assign mem_valid = rst_n && valid && !fault_stop && !null_data &&
        (stack_mov || stack_zx || address32 || frame_active || smsw_mem || x87_memory || ds_pointer || (indirect_jump && modrm[7:6] != 3) || opc == 8'had || single_stos || ss_read || or_load || wide_moffs || add_mem || test_mem || read_byte || multi || code_load || byte_load || cmp_mem || direct_load || wide_store || direct_store || imm_store || paired_access || push || pop || memory_mov || (string_store && (single_copy || cx != 0) && (!insw || second)));
    assign mem_dword = stack_mov || ss_movsd || movsd16 || and32_mem || frame_active || descriptor_read || (table_load && second) || ss_wide || wide_moffs || wide_push || wide_pop || wide_store || (string_store && operand[7:0] == 8'h66);
    assign step = (store_byte || copy_byte) ? 16'd1 : mem_dword ? 16'd4 : 16'd2;
    assign mem_word = (and8_mem || (es_ax_store && !operand[0]) || exchange_byte || segment_cmp_rm || segment_cmp_reg || (segment_test && !operand[0]) || segment_cmp || segment_byte_update || (ss_moffs && !operand[0]) || ss_add_byte || ss_byte_store || ss_byte || es_byte || ((ss_imm || es_imm) && !operand[0])) ? 0 :
        cmps_word || segment_load || segment_push || es_or_word || (memory_pop && es_read) || es_exchange || (es_read && add_write) || inc_write || (segment_test && operand[0]) || segment_ax || segment_cmp_word || sub_word_write || segment_pointer || es_store || es_word || (single_stos ? opc[0] : code_load ?
        (code_cmp || memory_pop || segment_load || operand[7:0] == 8'hff || operand[7:0] == 8'h8b || code_segment || add_write || (code_store && operand[0])) :
         logic_mem || store_byte || copy_byte || read_byte || byte_load ? 0 : (direct_load || direct_store || imm_store) ? opc[0] : !memory_mov || segment_mov || opc[0]);
    assign mem_write = (memory_shl && second) || access_pending || ((ss_movsd || movsd16) && second) || store32addr || (and8_mem && second) || (frame_active && frame_write) || smsw_mem || (x87_memory && src == 7) || (exchange_mem && second) || (ss_add_byte && second) || ss_store || es_store || code_store || ((byte_update || segment_push || memory_pop || segment_byte_update) && second) || single_stos || ((inc_write || sub_word_write || add_write || sub_write || ss_inc) && second) || (wide_moffs && operand[1]) || ((logic_mem || word_logic_mem) && second) || (multi && sequence_write) || wide_store || direct_store || imm_store || push || (string_store && (!(string_copy || insw) || second)) || (memory_mov && !opc[1]);
    always_comb begin
        mem_out = 0;
        if (memory_shl) begin
            mem_addr = ea;
            mem_out[15:0] = shifted_word;
        end else if (stack_mov || stack_zx) mem_addr = ss_base + {16'b0,arg_offset};
        else if (sib_load) mem_addr = es_base + sib_offset;
        else if (ss_movsd) begin
            mem_addr = second ? es_base + edi : ss_base + esi;
            mem_out = copy_data;
        end else if (movsd16) begin
            mem_addr = second ? es_base + {16'b0,di} : ds_base + {16'b0,gpr[111:96]};
            mem_out = copy_data;
        end else if (address32) begin
            mem_addr = (modrm32[2:0] == 5 ? ss_base : ds_base) + offset32;
            if (store32addr) mem_out[15:0] = gpr[modrm32[5:3]*16 +: 16];
            if (and8_mem) mem_out[7:0] = masked_byte;
        end else if (frame_active) begin
            mem_addr = frame_addr;
            mem_out = frame_data;
        end else if (table_load) begin
            mem_addr = table_address + (second ? 32'd2 : 0);
        end else if (descriptor_read) begin
            if (access_pending) mem_out = updated_high;
            mem_addr = gdtr_base + {16'b0,selector} + (second ? 32'd4 : 0);
        end else if (single_stos || (cmps && !second)) begin
            mem_addr = es_base + {16'b0, di};
            if (single_stos) mem_out[15:0] = opc[0] ? gpr[15:0] : {8'b0,gpr[7:0]};
        end else if (cmps) begin
            mem_addr = ds_base + {16'b0,gpr[111:96]};
        end else if (inc_write || sub_word_write || add_write || sub_write) begin
            mem_addr = code_load ? base + {16'b0,offset} :
                       ss_read ? ss_base + {16'b0,offset} :
                       es_read ? es_base + {16'b0,offset} : ea;
            mem_out[15:0] = sub_write ? {8'b0,diff[7:0]} :
                            sub_word_write ? difference[15:0] : sum[15:0];
        end else if (ds_pointer) begin
            mem_addr = ds_base + {16'b0,offset} + (second ? 32'd2 : 0);
        end else if (es_read && !memory_pop && !(segment_push && second)) begin
            if (segment_byte_update) mem_out[7:0] = byte_inc;
            else if (es_or_word) mem_out[15:0] = logical_word;
            else if (es_logic) mem_out[7:0] = logic_result;
            else if (es_imm) mem_out[15:0] = prefixed_imm;
            else if (es_byte || exchange_byte) mem_out[7:0] = gpr[src_index +: 8];
            else if (es_ax_store) mem_out[15:0] = operand[0] ? gpr[15:0] : {8'b0,gpr[7:0]};
            else if (es_store || es_exchange) mem_out[15:0] = operand[7:0] == 8'h8c ? segment_value : gpr[src*16 +: 16];
            mem_addr = es_base + {16'b0,(segment_ax || es_ax_store) ? operand[23:8] : offset} +
                       (segment_pointer && second ? 32'd2 : 0);
        end else if (ss_read && !ss_call && !push && !(segment_push && second)) begin
            if (ss_logic) mem_out[7:0] = logic_result;
            else if (ss_add_byte) mem_out[7:0] = byte_sum[7:0];
            else if (ss_byte_store || exchange_byte) mem_out[7:0] = gpr[src_index +: 8];
            else if (ss_imm) mem_out[15:0] = prefixed_imm;
            else if (ss_moffs) mem_out[15:0] = operand[0] ? gpr[15:0] : {8'b0,gpr[7:0]};
            else if (segment_byte_update) mem_out[7:0] = byte_inc;
            else if (ss_store) mem_out[15:0] = operand[7:0] == 8'h89 ? gpr[src*16 +: 16] : segment_value;
            if (ss_inc) mem_out = incremented;
            mem_addr = ss_base + {16'b0, ss_moffs ? operand[23:8] : offset} + (ss_pointer && second ? 32'd2 : 0);
        end else if (byte_update || exchange_byte) begin
            mem_addr = ea;
            mem_out[7:0] = exchange_byte ? gpr[src_index +: 8] : byte_inc;
        end else if (word_logic_mem) begin
            mem_addr = ea;
            mem_out[15:0] = logical_word;
        end else if (logic_mem) begin
            mem_addr = ea;
            mem_out[7:0] = logic_result;
        end else if (scan) begin
            mem_addr = es_base + {16'b0, di};
        end else if (opc[7:1] == 7'h56 || (string_copy && !second)) begin
            mem_addr = ds_base + {16'b0,gpr[111:96]};
        end else if ((memory_pop && !second) || (segment_push && second)) begin
            mem_addr = ss_base + {16'b0, segment_push ? sp - 16'd2 : sp};
            mem_out[15:0] = saved_word;
        end else if (memory_pop) begin
            mem_addr = code_load ? base + {16'b0,offset} :
                       es_read ? es_base + {16'b0,offset} : ea;
            mem_out[15:0] = saved_word;
        end else if (code_xlat) begin
            mem_addr = base + {16'b0,(gpr[63:48] + {8'b0,gpr[7:0]})};
        end else if (code_load && !code_call) begin
            mem_addr = base + {16'b0, (code_moffs || segment_ax) ? operand[23:8] : offset} +
                       (pointer_load && second ? 32'd2 : 0);
            if (segment_byte_update) mem_out[7:0] = byte_inc;
            else if (code_segment) mem_out[15:0] = segment_value;
            else if (code_imm) mem_out[15:0] = prefixed_imm;
            else if (code_moffs) mem_out[15:0] = operand[0] ? gpr[15:0] : {8'b0,gpr[7:0]};
            else if (code_store) mem_out[15:0] = operand[0] ? gpr[src*16 +: 16] :
                                                   {8'b0,gpr[src_index +: 8]};
        end else if (multi) begin
            mem_addr = sequence_addr;
            mem_out[15:0] = sequence_data;
        end else if (smsw_mem) begin
            mem_addr = ea;
            mem_out[15:0] = cr0[15:0];
        end else if (x87_memory) begin
            mem_addr = ea;
            // No arithmetic or stack operations can change the initialized status yet.
            mem_out[15:0] = opc == 8'hd9 ? x87_control : 16'b0;
        end else if (opc == 8'hc7) begin
            mem_addr = ea;
            mem_out[15:0] = test_mask;
        end else if (opc == 8'hc6) begin
            mem_addr = ea;
            mem_out[7:0] = test_imm8;
        end else if (wide_moffs) begin
            mem_addr = ds_base + {16'b0, operand[23:8]};
            mem_out = {gpr_hi[15:0],gpr[15:0]};
        end else if (wide_store) begin
            mem_addr = ds_base + {16'b0, operand[31:16]};
            mem_out = wide_src;
        end else if (direct_load || direct_store || imm_store) begin
            mem_addr = ds_base + {16'b0, imm_store ? operand[23:8] : operand[15:0]};
            mem_out[15:0] = imm_store ? operand[39:24] : gpr[15:0];
            if (!opc[0]) mem_out[15:8] = 0;
        end else if (push || pop) begin
            mem_addr = ss_base + {16'b0, stack_offset};
            if (pushfd) mem_out = {10'b0,id_flag,2'b0,ac_flag,2'b0,flags};
            else if (push_cs32) mem_out = {16'b0,cs};
            else if (wide_push)
                mem_out = {gpr_hi[operand[2:0]*16 +: 16], gpr[operand[2:0]*16 +: 16]};
            else if (opc == 8'h16) mem_out[15:0] = ss;
            else if (opc == 8'h06) mem_out[15:0] = es;
            else if (opc == 8'h9c) mem_out[15:0] = flags;
            else if (opc == 8'hc8) mem_out[15:0] = gpr[95:80];
            else if (opc == 8'h68) mem_out[15:0] = operand[15:0];
            else if (opc == 8'h6a) mem_out[15:0] = {{8{operand[7]}},operand[7:0]};
            else mem_out[15:0] = opc == 8'h0e ? cs : (opc == 8'he8 || mem_near_call || reg_call) ? sequential :
                      opc == 8'hff ? saved_word : opc == 8'h1e ? ds : gpr[opc[2:0]*16 +: 16];
        end else if (string_store) begin
            mem_addr = es_base + {16'b0, di};
            mem_out = (insw || (string_copy && !copy_byte)) ? {16'b0,saved_word} : store_byte ? {24'b0,gpr[7:0]} :
                      string_copy ? {24'b0,saved_word[7:0]} : {mem_dword ? gpr_hi[15:0] : 16'b0, gpr[15:0]};
        end else begin
            mem_addr = second && pointer_load ? ea + 32'd2 : ea;
            mem_out[15:0] = segment_mov ? segment_value :
                      opc[0] ? gpr[src*16 +: 16] : {8'b0, gpr[src_index +: 8]};
        end
    end
    assign retire = rst_n && valid && !set_accessed && !fault_stop && !div_fault && !bad_descriptor && !bad_null && !gate_fault && !halted && !entering && (!io_valid || io_ready) &&
                    (!mem_valid || mem_ready) && (!staged_code || code_ready) && (!staged_selector || selector_ready) && (!frame_active || frame_last) && (!multi || sequence_last) && (!paired_access || second) && (!string_store || single_copy || cx <= 1) &&
                    (!(string_copy || insw) || (!single_copy && cx == 0) || second) &&
                    (!cmps || (!single_cmps && cx == 0) || (second && (single_cmps || cx == 1 ||
                     (cmps_word ? difference[15:0] != 0 : diff[7:0] != 0)))) &&
                    (!scan || single_scan || cx <= 1 || diff[7:0] == 0);
    p5_condition branch (
        .code(opc == 8'h0f ? operand[3:0] : opc[3:0]),
        .oflag(flags[11]), .sf(flags[7]), .zf(flags[6]), .pf(flags[2]), .cf(flags[0]),
        .take(condition)
    );
    assign sequential = ip + {13'b0, length};
    always_comb begin
        next_ip = sequential;
        taken = 1;
        if (staged_code) next_ip = staged_ip;
        else if (gate_entry || iretd) next_ip = gate_ip;
        else if (far_transfer) next_ip = target_ip;
        else case (opc)
            8'hea: next_ip = operand[15:0];
            8'h36: if (mem_near_call) next_ip = saved_word; else taken = 0;
            8'h2e: if (code_far_jump) next_ip = saved_word;
                   else if (code_jump) next_ip = mem_in[15:0];
                   else taken = 0;
            8'hff: if (mem_near_call || code_far_jump) next_ip = saved_word;
                   else if (reg_call || (indirect_jump && modrm[7:6] == 3)) next_ip = gpr[dst*16 +: 16];
                   else if (indirect_jump) next_ip = mem_in[15:0];
                   else taken = 0;
            8'hc2, 8'hc3: next_ip = mem_in[15:0];
            8'he8, 8'he9: next_ip = sequential + operand[15:0];
            8'he0, 8'he2, 8'he3: begin
                taken = opc == 8'he3 ? cx == 0 : cx != 1 && (opc != 8'he0 || !flags[6]);
                if (taken) next_ip = sequential + {{8{operand[7]}}, operand[7:0]};
            end
            8'heb: next_ip = sequential + {{8{operand[7]}}, operand[7:0]};
            default: begin
                taken = (opc[7:4] == 7 || (opc == 8'h0f && operand[7:4] == 8)) && condition;
                if (taken) next_ip = sequential + (opc == 8'h0f ? operand[23:8] :
                                                   {{8{operand[7]}}, operand[7:0]});
            end
        endcase
    end
    assign next_pc = (far_transfer ? {12'b0,target_cs,4'b0} :
                      gate_entry ? gate_base : iretd ? frame_base :
                      (protected_jump || staged_code) ? descriptor_base :
                      code_far_jump ? {12'b0,mem_in[15:0],4'b0} :
                      opc == 8'hea ? {12'b0, operand[31:16], 4'b0} : base)
                     + {16'b0, next_ip};
    assign redirect = entry_done || (retire && taken);
    assign src = modrm[5:3];
    assign dst = opc[7:4] == 4'hb ? opc[2:0] : modrm[2:0];
    assign result = gpr[dst*16 +: 16] ^ gpr[src*16 +: 16];
    assign logical_word = opc == 8'h33 ? gpr[src*16 +: 16] ^
                          (or_load ? mem_in[15:0] : gpr[dst*16 +: 16]) :
                          ss_or ? gpr[src*16 +: 16] | mem_in[15:0] :
                          opc == 8'h23 ? gpr[src*16 +: 16] &
                          (or_load ? mem_in[15:0] : gpr[dst*16 +: 16]) :
                          opc == 8'h0b ? gpr[src*16 +: 16] |
                          (or_load ? mem_in[15:0] : gpr[dst*16 +: 16]) :
                          opc == 8'hf7 ? test_input & test_mask :
                          opc == 8'h0d ? gpr[15:0] | operand[15:0] :
                          (opc == 8'h25 || opc == 8'ha9) ? gpr[15:0] & operand[15:0] :
                          opc == 8'h09 ? (word_logic_mem ? saved_word : gpr[dst*16 +: 16]) | gpr[src*16 +: 16] :
                          es_or_word ? saved_word | prefixed_imm :
                          word_logic_mem ? (src == 1 ? saved_word | test_mask : saved_word & test_mask) :
                          (opc == 8'h81 || opc == 8'h83) ? (src == 1 ? add_lhs | add_rhs : add_lhs & add_rhs) :
                          opc == 8'h85 ? gpr[dst*16 +: 16] & gpr[src*16 +: 16] : result;
    assign logical_byte = code_or ? gpr[src_index +: 8] | mem_in[7:0] :
                          (es_and || opc == 8'h22) ? gpr[src_index +: 8] &
                          (read_byte ? mem_in[7:0] : gpr[byte_index +: 8]) :
                          opc == 8'h32 ? gpr[src_index +: 8] ^
                          (read_byte ? mem_in[7:0] : gpr[byte_index +: 8]) :
                          opc == 8'h0a ? gpr[src_index +: 8] |
                          (read_byte ? mem_in[7:0] : gpr[byte_index +: 8]) :
                          opc == 8'hf6 ? test_input[7:0] & test_imm8 :
                          opc == 8'h0c ? gpr[7:0] | operand[7:0] :
                          opc == 8'ha8 ? gpr[7:0] & operand[7:0] :
                          (opc == 8'h08 || opc == 8'h20) ? logic_result :
                          opc == 8'h24 ? gpr[7:0] & operand[7:0] :
                          opc == 8'h84 ? gpr[byte_index +: 8] & gpr[src_index +: 8] :
                                        gpr[byte_index +: 8] ^ gpr[src_index +: 8];
    assign inc_input = gpr[opc[2:0]*16 +: 16];
    assign inc_result = opc[3] ? inc_input - 16'd1 : inc_input + 16'd1;
    assign lhs = segment_cmp_reg ? gpr[src_index +: 8] : sub_write ? saved_word[7:0] : segment_cmp_rm || segment_cmp || cmps || (byte_mem && opc == 8'h38) ?
                 mem_in[7:0] : opc == 8'h2a ? gpr[src_index +: 8] :
                 cmp_byte_mem ? mem_in[7:0] : opc == 8'h3a ? gpr[src_index +: 8] : opc == 8'h80 || opc == 8'h28 || opc == 8'h38 ? gpr[byte_index +: 8] : gpr[7:0];
    assign rhs = segment_cmp_reg ? mem_in[7:0] : segment_cmp_rm ? gpr[src_index +: 8] : cmps ? saved_word[7:0] : segment_cmp ? segment_imm8 :
                 opc == 8'h2a ? (byte_mem ? mem_in[7:0] : gpr[byte_index +: 8]) :
                 cmp_byte_mem ? test_imm8 : scan ? mem_in[7:0] : opc == 8'h3a ? (read_byte ? mem_in[7:0] : gpr[byte_index +: 8]) :
                 opc == 8'h28 || opc == 8'h38 ? gpr[src_index +: 8] : opc == 8'h80 ? operand[15:8] : operand[7:0];
    assign diff = {1'b0,lhs} - {1'b0,rhs};
    assign byte_sub_flags = {(lhs[7] ^ rhs[7]) && (lhs[7] ^ diff[7]), diff[7],
                             diff[7:0] == 0, lhs[3:0] < rhs[3:0], ~^diff[7:0], diff[8]};
    assign byte_add_flags = {(byte_a[7] == byte_b[7]) && (byte_sum[7] != byte_a[7]),
                             byte_sum[7], byte_sum[7:0] == 0, byte_sum[4] ^ byte_a[4] ^ byte_b[4],
                             ~^byte_sum[7:0], byte_sum[8]};
    assign byte_index = {1'b0, dst[1:0], dst[2], 3'b0};
    assign src_index = {1'b0, src[1:0], src[2], 3'b0};

    // ASSUMPTION: serialize register updates at packet acceptance.
    always_ff @(posedge clk) begin
        if (!rst_n) begin
            cs <= 16'hf000;
            base <= 32'hffff0000;
            ip <= 16'hfff0;
            flags <= 2;
            id_flag <= 0;
            ac_flag <= 0;
            fs <= 0;
            gs <= 0;
            ds <= 0;
            es <= 0;
            ss <= 0;
            gpr_hi <= 0;
            gpr <= 128'h0000_0000_0000_0000_0000_0517_0000_0000;
        end else if ((scan || (cmps && second)) && mem_valid && mem_ready) begin
            if (cmps) gpr[111:96] <= flags[10] ? gpr[111:96] - compare_step : gpr[111:96] + compare_step;
            if (!single_cmps && !single_scan) gpr[31:16] <= cx - 1'b1;
            gpr[127:112] <= flags[10] ? di - compare_step : di + compare_step;
            {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                cmps_word ? word_cmp_flags : byte_sub_flags;
            if (retire) ip <= sequential;
        end else if (string_store && mem_valid && mem_ready && mem_write) begin
            if (string_copy)
                gpr[111:96] <= flags[10] ? gpr[111:96] - step : gpr[111:96] + step;
            if (!single_copy) gpr[31:16] <= cx - 1'b1;
            gpr[127:112] <= flags[10] ? di - step : di + step;
            if (retire) ip <= sequential;
        end else if (retire || entry_done) begin
            ip <= next_ip;
            if (stack_mov || stack_zx) begin
                gpr[arg_reg*16 +: 16] <= mem_in[15:0];
                gpr_hi[arg_reg*16 +: 16] <= stack_zx ? 16'b0 : mem_in[31:16];
            end else if (sib_load) begin
                gpr[operand[21:19]*16 +: 16] <= mem_in[15:0];
            end else if (ss_movsd) begin
                {gpr_hi[111:96],gpr[111:96]} <= esi + stride;
                {gpr_hi[127:112],gpr[127:112]} <= edi + stride;
            end else if (movsd16) begin
                gpr[111:96] <= gpr[111:96] + stride[15:0];
                gpr[127:112] <= di + stride[15:0];
            end else if (address32) begin
                if (and8_mem) begin
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,masked_byte[7],masked_byte == 0,1'b0,~^masked_byte,1'b0};
                end else if (and32_mem) begin
                    gpr_hi[modrm32[5:3]*16 +: 16] <= masked_dword[31:16];
                    gpr[modrm32[5:3]*16 +: 16] <= masked_dword[15:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,masked_dword[31],masked_dword == 0,1'b0,~^masked_dword[7:0],1'b0};
                end else if (!store32addr) begin
                    gpr[modrm32[5:3]*16 +: 16] <= mem_in[15:0];
                    if (extend_mem) gpr_hi[modrm32[5:3]*16 +: 16] <= 0;
                end
            end else if (lar) begin
                gpr_hi[operand[21:19]*16 +: 16] <= mem_in[31:16] & 16'h00f0;
                gpr[operand[21:19]*16 +: 16] <= mem_in[15:0] & 16'hff00;
                flags[6] <= 1;
            end else if (bt) begin
                flags[0] <= wide_dst[operand[28:24]];
            end else if (data_pointer) begin
                gpr[src*16 +: 16] <= pointer_offset;
                if (pointer_ds) ds <= saved_selector;
                else es <= saved_selector;
            end else if (staged_code) begin
                cs <= staged_cs;
                base <= descriptor_base;
                if (protected_ret) gpr[79:64] <= sp + 16'd4 + (opc[0] ? 16'd0 : operand[15:0]);
            end else if (popad) begin
                gpr <= {restored_low[95:48],sp + 16'd32,restored_low[47:0],mem_in[15:0]};
                gpr_hi <= {restored_high[95:48],gpr_hi[79:64],restored_high[47:0],mem_in[31:16]};
            end else if (iretd) begin
                cs <= frame_cs;
                base <= frame_base;
                gpr[79:64] <= sp + 16'd12;
                flags <= return_flags;
                ac_flag <= return_ac;
                id_flag <= return_id;
            end else if (frame_active) begin
                gpr[79:64] <= frame_offset;
                if (gate_entry) begin
                    cs <= frame_cs;
                    base <= gate_base;
                    flags[9:8] <= 0;
                    flags[14] <= 0;
                end
            end else if (multi) begin
                gpr <= sequence_gpr;
                if (!entering && opc == 8'hca) gpr[79:64] <= sequence_gpr[79:64] + operand[15:0];
                if (entering || opc == 8'hcd) flags[9:8] <= 0;
                if (opc == 8'hcf) flags <= (mem_in[15:0] & 16'h7fd5) | 16'h0002;
                if (far_transfer) begin
                    cs <= target_cs;
                    base <= {12'b0,target_cs,4'b0};
                end
            end else if (table_load || lmsw) begin
                // System registers commit separately.
            end else if (dec_write) begin
                {flags[11],flags[7],flags[6],flags[4],flags[2]} <= word_cmp_flags[5:1];
            end else if (exchange_byte) begin
                gpr[src_index +: 8] <= saved_word[7:0];
            end else if (es_exchange) begin
                gpr[src*16 +: 16] <= saved_word;
            end else if (code_far_jump) begin
                cs <= mem_in[15:0];
                base <= {12'b0,mem_in[15:0],4'b0};
            end else if (segment_push || memory_pop) begin
                gpr[79:64] <= segment_push ? sp - 16'd2 : sp + 16'd2;
            end else if (code_xlat) begin
                gpr[7:0] <= mem_in[7:0];
            end else if (segment_test) begin
                {flags[11],flags[7],flags[6],flags[2],flags[0]} <=
                    {1'b0,operand[0] ? masked_value[15] : masked_value[7],
                     masked_value == 0,~^masked_value[7:0],1'b0};
            end else if (segment_load) begin
                case (src)
                    0: es <= segment_from_mem ? saved_selector : mem_in[15:0];
                    2: ss <= segment_from_mem ? saved_selector : mem_in[15:0];
                    3: ds <= segment_from_mem ? saved_selector : mem_in[15:0];
                    default: ;
                endcase
            end else if (opc == 8'hfe || segment_byte_update) begin
                if (!segment_byte_update && !byte_update) gpr[byte_index +: 8] <= byte_inc;
                flags[11] <= src == 1 ? byte_inc == 8'h7f : byte_inc == 8'h80;
                flags[7] <= byte_inc[7];
                flags[6] <= byte_inc == 0;
                flags[4] <= byte_inc[4] ^ update_input[4];
                flags[2] <= ~^byte_inc;
            end else case (opc)
                8'h0f: if (read_cr0) begin
                    gpr[operand[10:8]*16 +: 16] <= cr0[15:0];
                    gpr_hi[operand[10:8]*16 +: 16] <= cr0[31:16];
                end else if (operand[7:0] == 8'ha2) begin
                    // Intel 241430-004 pp. 25-73/74. ASSUMPTION: undefined leaves return zeros.
                    case ({gpr_hi[15:0],gpr[15:0]})
                        0: begin
                            gpr[63:0] <= 64'h6547_6e69_746e_0001;
                            gpr_hi[63:0] <= 64'h756e_4965_6c65_0000;
                        end
                        1: begin
                            gpr[63:0] <= 64'h0000_01bf_0000_0517;
                            gpr_hi[63:0] <= 0;
                        end
                        default: begin
                            gpr[63:0] <= 0;
                            gpr_hi[63:0] <= 0;
                        end
                    endcase
                end else if (operand[7:0] == 8'h01 && !lmsw && !smsw_mem)
                    gpr[operand[10:8]*16 +: 16] <= cr0[15:0];
                8'hea: begin
                    cs <= operand[31:16];
                    base <= protected_jump ? descriptor_base : {12'b0,operand[31:16],4'b0};
                end
                8'h26, 8'h2e, 8'h3e: if (operand[7:0] == 8'h8a) gpr[src_index +: 8] <= mem_in[7:0];
                else if (es_or_word)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,logical_word[15],logical_word == 0,1'b0,~^logical_word[7:0],1'b0};
                else if (es_logic)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,logic_result[7],logic_result == 0,1'b0,~^logic_result,1'b0};
                else if (es_div) {gpr[47:32],gpr[15:0]} <= {remainder,quotient};
                else if (code_or || es_and) begin
                    gpr[src_index +: 8] <= logical_byte;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,logical_byte[7],logical_byte == 0,1'b0,~^logical_byte,1'b0};
                end else if (segment_pointer) begin
                    gpr[src*16 +: 16] <= saved_word;
                    if (operand[0]) ds <= mem_in[15:0];
                    else es <= mem_in[15:0];
                end else if (segment_ax) gpr[15:0] <= mem_in[15:0];
                else if (operand[7:0] == 8'h8b) gpr[src*16 +: 16] <= mem_in[15:0];
                else if (es_sub) begin
                    gpr[src*16 +: 16] <= difference[15:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_cmp_flags;
                end else if (es_mul) begin
                    {gpr[47:32],gpr[15:0]} <= unsigned_product;
                    {flags[11],flags[0]} <= {2{|unsigned_product[31:16]}};
                end else if (es_add) begin
                    gpr[src*16 +: 16] <= sum[15:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_add_flags;
                end else if (inc_write || add_write)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_add_flags;
                else if (code_cmp || es_word || segment_cmp_word || sub_word_write || segment_cmp || segment_cmp_reg || segment_cmp_rm)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        (segment_cmp || segment_cmp_reg || segment_cmp_rm) ? byte_sub_flags : word_cmp_flags;
                8'hfa, 8'hfb: flags[9] <= opc[0];
                8'h9e: {flags[7:6],flags[4],flags[2],flags[0]} <=
                    {gpr[15:14],gpr[12],gpr[10],gpr[8]};
                8'h9f: gpr[15:8] <= {flags[7:6],1'b0,flags[4],1'b0,flags[2],1'b1,flags[0]};
                8'hf5: flags[0] <= !flags[0];
                8'hf8, 8'hf9: flags[0] <= opc[0];
                8'ha0: gpr[7:0] <= mem_in[7:0];
                8'ha1: gpr[15:0] <= mem_in[15:0];
                8'he4, 8'hec: gpr[7:0] <= io_in[7:0];
                8'hed: gpr[15:0] <= io_in[15:0];
                8'hc8: begin
                    gpr[95:80] <= stack_offset;
                    gpr[79:64] <= stack_offset - operand[15:0];
                end
                8'hc9: begin
                    gpr[79:64] <= stack_offset + 16'd2;
                    gpr[95:80] <= mem_in[15:0];
                end
                8'hfc, 8'hfd: flags[10] <= opc[0];
                8'he0, 8'he2: gpr[31:16] <= cx - 1'b1;
                8'h91, 8'h92, 8'h93, 8'h94, 8'h95, 8'h96, 8'h97: begin
                    gpr[15:0] <= gpr[opc[2:0]*16 +: 16];
                    gpr[opc[2:0]*16 +: 16] <= gpr[15:0];
                end
                8'hab: gpr[127:112] <= flags[10] ? di - 16'd2 : di + 16'd2;
                8'haa: gpr[127:112] <= flags[10] ? di - 16'd1 : di + 16'd1;
                8'h98: gpr[15:8] <= {8{gpr[7]}};
                8'h87: begin
                    gpr[src*16 +: 16] <= exchange_mem ? saved_word : gpr[dst*16 +: 16];
                    if (!exchange_mem) gpr[dst*16 +: 16] <= gpr[src*16 +: 16];
                end
                8'h86: begin
                    gpr[src_index +: 8] <= gpr[byte_index +: 8];
                    gpr[byte_index +: 8] <= gpr[src_index +: 8];
                end
                8'h99: gpr[47:32] <= {16{gpr[15]}};
                8'h66, 8'h36: if (mem_near_call) gpr[79:64] <= stack_offset;
                else if (segment_cmp || segment_cmp_word || segment_cmp_reg || segment_cmp_rm)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        segment_cmp_word ? word_cmp_flags : byte_sub_flags;
                else if (ss_byte) gpr[src_index +: 8] <= mem_in[7:0];
                else if (ss_word_load) gpr[src*16 +: 16] <= mem_in[15:0];
                else if (ss_logic)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,logic_result[7],logic_result == 0,1'b0,~^logic_result,1'b0};
                else if (inc_write || add_write)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_add_flags;
                else if (ss_add_byte)
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= byte_add_flags;
                else if (ss_store) begin
                    // The accepted memory write is the only architectural effect.
                end else if (ss_moffs) begin
                    if (operand[0]) gpr[15:0] <= mem_in[15:0];
                    else gpr[7:0] <= mem_in[7:0];
                end else if (ss_pointer) begin
                    gpr[src*16 +: 16] <= saved_word;
                    if (operand[0]) ds <= mem_in[15:0];
                    else es <= mem_in[15:0];
                end else if (ss_inc) begin
                    flags[11] <= incremented == 32'h80000000;
                    flags[7] <= incremented[31];
                    flags[6] <= incremented == 0;
                    flags[4] <= incremented[3:0] == 0;
                    flags[2] <= ~^incremented[7:0];
                end else if (ss_or) begin
                    gpr[src*16 +: 16] <= logical_word;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,logical_word[15],logical_word == 0,1'b0,~^logical_word[7:0],1'b0};
                end else if (operand[7:0] == 8'h85) begin
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,wide_test[31],wide_test == 0,1'b0,~^wide_test[7:0],1'b0};
                end else if (wide_moffs) begin
                    if (!operand[1]) {gpr_hi[15:0],gpr[15:0]} <= mem_in;
                end else if (wide_in) begin
                    gpr[15:0] <= io_in[15:0];
                    gpr_hi[15:0] <= io_in[31:16];
                end else if (wide_push) begin
                    gpr[79:64] <= stack_offset;
                end else if (popfd) begin
                    id_flag <= mem_in[21];
                    ac_flag <= mem_in[18];
                    flags <= (mem_in[15:0] & 16'h7fd5) | 16'h0002;
                    gpr[79:64] <= sp + 16'd4;
                end else if (wide_pop) begin
                    if (operand[2:0] != 4) gpr[79:64] <= sp + 16'd4;
                    gpr[operand[2:0]*16 +: 16] <= mem_in[15:0];
                    gpr_hi[operand[2:0]*16 +: 16] <= mem_in[31:16];
                end else if (ss_read && !ss_wide) begin
                    if (operand[7:0] != 8'h3b) gpr[src*16 +: 16] <= difference[15:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_cmp_flags;
                end else if (ss_wide || operand[7:0] == 8'h3d) begin
                    flags[11] <= (compare_a[31] ^ compare_b[31]) && (compare_a[31] ^ wide_difference[31]);
                    flags[7] <= wide_difference[31];
                    flags[6] <= wide_difference[31:0] == 0;
                    flags[4] <= compare_a[3:0] < compare_b[3:0];
                    flags[2] <= ~^wide_difference[7:0];
                    flags[0] <= wide_difference[32];
                end else if (!wide_store && !wide_out) begin
                    gpr[wide_target*16 +: 16] <= wide_result[15:0];
                    gpr_hi[wide_target*16 +: 16] <= wide_result[31:16];
                    case (operand[7:0])
                        8'hf7: begin
                            gpr[47:32] <= product[47:32];
                            gpr_hi[47:32] <= product[63:48];
                            {flags[11], flags[0]} <= {2{|product[63:32]}};
                        end
                        8'h40, 8'h41, 8'h42, 8'h43, 8'h44, 8'h45, 8'h46, 8'h47: begin
                            flags[11] <= wide_dst == 32'h7fffffff;
                            flags[7] <= wide_result[31];
                            flags[6] <= wide_result == 0;
                            flags[4] <= &wide_dst[3:0];
                            flags[2] <= ~^wide_result[7:0];
                        end
                        8'h6b: {flags[11], flags[0]} <= {2{signed_overflow}};
                        8'h0f: if (operand[15:8] == 8'hba) flags[0] <= wide_dst[operand[28:24]];
                        8'h03, 8'h33, 8'h09, 8'h25, 8'h01, 8'h31, 8'hc1: if (operand[7:0] != 8'hc1 || shift_count != 0) begin
                            flags[7] <= wide_result[31];
                            flags[6] <= wide_result == 0;
                            flags[2] <= ~^wide_result[7:0];
                            if (operand[7:0] == 8'h01 || operand[7:0] == 8'h03) begin
                                flags[11] <= (wide_dst[31] == wide_src[31]) &&
                                             (wide_result[31] != wide_dst[31]);
                                flags[4] <= wide_result[4] ^ wide_dst[4] ^ wide_src[4];
                                flags[0] <= wide_sum[32];
                            end else begin
                                flags[11] <= wide_shr ? wide_dst[31] : operand[7:0] == 8'hc1 && (wide_result[31] ^ shifted[32]);
                                flags[4] <= 0;
                                flags[0] <= wide_shr ? shifted[0] : operand[7:0] == 8'hc1 && shifted[32];
                            end
                        end
                        default: ;
                    endcase
                end
                8'h04, 8'h00, 8'h02: begin
                    gpr[add_index +: 8] <= byte_sum[7:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= byte_add_flags;
                end
                8'h6b: begin
                    gpr[src*16 +: 16] <= word_product[15:0];
                    {flags[11],flags[0]} <= {2{word_product[31:16] != {16{word_product[15]}}}};
                end
                8'had: begin
                    gpr[15:0] <= mem_in[15:0];
                    gpr[111:96] <= flags[10] ? gpr[111:96] - 16'd2 : gpr[111:96] + 16'd2;
                end
                8'hac: begin
                    gpr[7:0] <= mem_in[7:0];
                    gpr[111:96] <= flags[10] ? gpr[111:96] - 16'd1 : gpr[111:96] + 16'd1;
                end
                8'hf6: if (src == 2) gpr[byte_index +: 8] <= ~gpr[byte_index +: 8];
                else if (byte_div) gpr[15:0] <= {remainder[7:0],quotient[7:0]};
                else if (src == 0) begin
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]}
                        <= {1'b0,logical_byte[7],logical_byte == 0,1'b0,~^logical_byte,1'b0};
                end else begin
                    gpr[15:0] <= byte_product;
                    {flags[11], flags[0]} <= {2{|byte_product[15:8]}};
                end
                8'hd2, 8'hd0, 8'hc0: if (src == 0) begin
                    gpr[byte_index +: 8] <= {gpr[byte_index +: 7],gpr[byte_index+7]};
                    flags[0] <= gpr[byte_index+7];
                    flags[11] <= gpr[byte_index+7] ^ gpr[byte_index+6];
                end else if (src == 1) begin
                    gpr[byte_index +: 8] <= {gpr[byte_index],gpr[byte_index+1 +: 7]};
                    flags[0] <= gpr[byte_index];
                    flags[11] <= gpr[byte_index] ^ gpr[byte_index+7];
                end else if (src == 3) begin
                    gpr[byte_index +: 8] <= {flags[0],gpr[byte_index+1 +: 7]};
                    flags[0] <= gpr[byte_index];
                    flags[11] <= flags[0] ^ gpr[byte_index+7];
                end else if (byte_count != 0 && src == 4) begin
                    gpr[byte_index +: 8] <= byte_left[7:0];
                    {flags[11],flags[7],flags[6],flags[2],flags[0]} <=
                        {byte_left[8] ^ byte_left[7], byte_left[7], byte_left[7:0] == 0,
                         ~^byte_left[7:0], byte_left[8]};
                end else if (byte_count != 0) begin
                    gpr[byte_index +: 8] <= right_shift[8:1];
                    {flags[11],flags[7],flags[6],flags[2],flags[0]} <=
                        {gpr[byte_index+7], right_shift[8], right_shift[8:1] == 0,
                         ~^right_shift[8:1], right_shift[0]};
                end
                8'hc1, 8'hd1, 8'hd3: if (src <= 1) begin
                    if (word_count != 0) begin
                        gpr[dst*16 +: 16] <= rotated_word;
                        flags[0] <= src == 1 ? rotated_word[15] : rotated_word[0];
                        if (word_count == 1)
                            flags[11] <= rotated_word[15] ^ (src == 1 ? rotated_word[14] : rotated_word[0]);
                    end
                end else if (src == 2 || src == 3) begin
                    if (carry_count != 0) begin
                        gpr[dst*16 +: 16] <= rotated_carry[15:0];
                        flags[0] <= rotated_carry[16];
                        if (word_count == 1)
                            flags[11] <= rotated_carry[15] ^ (src == 2 ? rotated_carry[16] : rotated_carry[14]);
                    end
                end else if (word_count != 0) begin
                    if (!memory_shl) gpr[dst*16 +: 16] <= shifted_word;
                    if (word_count == 1)
                        flags[11] <= src == 7 ? 1'b0 : src == 5 ? word_input[15] : left_shift[16] ^ left_shift[15];
                    // ASSUMPTION: match Unicorn when INT or PUSHF exposes undefined AF.
                    flags[4] <= 1'b0;
                    flags[7] <= shifted_word[15];
                    flags[6] <= shifted_word == 0;
                    flags[2] <= ~^shifted_word[7:0];
                    flags[0] <= src[0] ? word_right[0] : left_shift[16];
                end
                8'hff: if (inc_write) begin
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_add_flags;
                end else if (!indirect_jump) gpr[79:64] <= stack_offset;
                8'h11, 8'h1d, 8'h1b, 8'h29, 8'h2b, 8'h39, 8'h2d, 8'h13, 8'h03, 8'h01, 8'h05, 8'h3b, 8'h3d, 8'h81, 8'h83:
                if ((opc == 8'h81 && src == 1) || ((opc == 8'h81 || opc == 8'h83) && src == 4)) begin
                    if (!word_logic_mem) gpr[dst*16 +: 16] <= logical_word;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,logical_word[15],logical_word == 0,1'b0,~^logical_word[7:0],1'b0};
                end else if (sbb_imm || opc == 8'h1d || opc == 8'h1b || opc == 8'h29 || opc == 8'h2b || ((opc == 8'h81 || opc == 8'h83) && src == 5) || opc == 8'h39 || opc == 8'h2d || opc == 8'h3b || opc == 8'h3d || ((opc == 8'h81 || opc == 8'h83) && src == 7)) begin
                    if (sbb_imm || (opc == 8'h29 && !sub_word_write)) gpr[dst*16 +: 16] <= difference[15:0];
                    if (opc == 8'h1b || opc == 8'h2b) gpr[src*16 +: 16] <= difference[15:0];
                    if ((opc == 8'h81 || opc == 8'h83) && src == 5 && !sub_word_write) gpr[dst*16 +: 16] <= difference[15:0];
                    if (opc == 8'h1d || opc == 8'h2d) gpr[15:0] <= difference[15:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_cmp_flags;
                end else begin
                    if (!add_write) gpr[add_target*16 +: 16] <= sum[15:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_add_flags;
                end
                8'h8d: gpr[src*16 +: 16] <= offset;
                8'hc4, 8'hc5: begin
                    gpr[src*16 +: 16] <= saved_word;
                    if (opc == 8'hc4) es <= mem_in[15:0];
                    else ds <= mem_in[15:0];
                end
                8'h9d: begin
                    flags <= (mem_in[15:0] & 16'h7fd5) | 16'h0002;
                    gpr[79:64] <= sp + 16'd2;
                end
                8'h07, 8'h1f: begin
                    if (opc == 8'h07) es <= segment_pop ? saved_selector : mem_in[15:0];
                    else ds <= segment_pop ? saved_selector : mem_in[15:0];
                    gpr[79:64] <= sp + 16'd2;
                end
                8'h8c: if (!memory_mov) gpr[dst*16 +: 16] <= segment_value;
                8'h8e: case (src)
                    0: es <= segment_from_mem ? saved_selector : rm_word;
                    2: ss <= segment_from_mem ? saved_selector : rm_word;
                    3: ds <= segment_from_mem ? saved_selector : rm_word;
                    4: fs <= rm_word;
                    5: gs <= rm_word;
                    default: ;
                endcase
                8'h88: if (!memory_mov) gpr[byte_index +: 8] <= gpr[src_index +: 8];
                8'h89: if (!memory_mov) gpr[dst*16 +: 16] <= gpr[src*16 +: 16];
                8'h8a: gpr[src_index +: 8] <= memory_mov ? mem_in[7:0] : gpr[byte_index +: 8];
                8'h8b: gpr[src*16 +: 16] <= rm_word;
                8'he8: gpr[79:64] <= stack_offset;
                8'hc2, 8'hc3: gpr[79:64] <= sp + 16'd2 + (opc[0] ? 16'd0 : operand[15:0]);
                8'h22, 8'h32, 8'h0a, 8'h0c, 8'ha8, 8'h08, 8'h20, 8'h24, 8'h30, 8'h84: begin
                    if (opc == 8'h22 || opc == 8'h0a || opc == 8'h32) gpr[src_index +: 8] <= logical_byte;
                    if (opc == 8'h0c || opc == 8'h24) gpr[7:0] <= logical_byte;
                    if (opc == 8'h30 || ((opc == 8'h08 || opc == 8'h20) && !logic_mem)) gpr[byte_index +: 8] <= logical_byte;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]}
                        <= {1'b0,logical_byte[7],logical_byte == 0,1'b0,~^logical_byte,1'b0};
                end
                8'h33, 8'h23, 8'h0b, 8'hf7, 8'h0d, 8'h09, 8'h25, 8'ha9, 8'h31, 8'h85: if (opc == 8'hf7 && src == 4) begin
                    {gpr[47:32],gpr[15:0]} <= unsigned_product;
                    {flags[11],flags[0]} <= {2{|unsigned_product[31:16]}};
                end else if (opc == 8'hf7 && src == 6) begin
                    gpr[15:0] <= quotient;
                    gpr[47:32] <= remainder;
                end else if (negate) begin
                    gpr[dst*16 +: 16] <= difference[15:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= word_cmp_flags;
                end else if (opc == 8'hf7 && src == 2) begin
                    gpr[dst*16 +: 16] <= ~rm_word;
                end else if (opc == 8'hf7 && src == 5) begin
                    {gpr[47:32],gpr[15:0]} <= word_product;
                    {flags[11],flags[0]} <= {2{word_product[31:16] != {16{word_product[15]}}}};
                end else begin
                    if (opc == 8'h33 || opc == 8'h23 || opc == 8'h0b) gpr[src*16 +: 16] <= logical_word;
                    if (opc == 8'h25 || opc == 8'h0d) gpr[15:0] <= logical_word;
                    if ((opc == 8'h09 && !word_logic_mem) || opc == 8'h31) gpr[dst*16 +: 16] <= logical_word;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]}
                        <= {1'b0,logical_word[15],logical_word == 0,1'b0,~^logical_word[7:0],1'b0};
                end
                8'h2a, 8'h28, 8'h2c, 8'h3a, 8'h38, 8'h3c, 8'h80: if (adc || (opc == 8'h80 && src == 0)) begin
                    gpr[byte_index +: 8] <= byte_sum[7:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= byte_add_flags;
                end else if (opc == 8'h80 && (src == 1 || src == 4 || src == 6)) begin
                    if (!logic_mem) gpr[byte_index +: 8] <= logic_result;
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <=
                        {1'b0,logic_result[7],logic_result == 0,1'b0,~^logic_result,1'b0};
                end else begin
                    if (opc == 8'h80 && src == 5) gpr[byte_index +: 8] <= diff[7:0];
                    if (opc == 8'h2a) gpr[src_index +: 8] <= diff[7:0];
                    if (opc == 8'h28 && !sub_write) gpr[byte_index +: 8] <= diff[7:0];
                    if (opc == 8'h2c) gpr[7:0] <= diff[7:0];
                    {flags[11],flags[7],flags[6],flags[4],flags[2],flags[0]} <= byte_sub_flags;
                end
                default: if (opc[7:4] == 4) begin
                    gpr[opc[2:0]*16 +: 16] <= inc_result;
                    flags[11] <= opc[3] ? inc_input == 16'h8000 : inc_input == 16'h7fff;
                    flags[7] <= inc_result[15];
                    flags[6] <= inc_result == 0;
                    flags[4] <= inc_result[4] ^ inc_input[4];
                    flags[2] <= ~^inc_result[7:0];
                end else if (opc[7:4] == 4'hb) begin
                    if (opc[3]) gpr[dst*16 +: 16] <= operand[15:0];
                    else gpr[byte_index +: 8] <= operand[7:0];
                end else if (push) begin
                    gpr[79:64] <= stack_offset;
                end else if (pop) begin
                    if (opc[2:0] != 4) gpr[79:64] <= sp + 16'd2;
                    gpr[opc[2:0]*16 +: 16] <= mem_in[15:0];
                end
            endcase
        end
    end
endmodule
