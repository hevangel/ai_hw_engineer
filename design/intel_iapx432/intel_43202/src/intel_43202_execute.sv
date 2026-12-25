// iAPX 43202 execution of microinstructions: takes them word by word from the 43201 and runs
// the address unit, the context registers and the arithmetic unit, which it contains.
// The interface is this project's own: 43201 spec/chip_interface.md, sections 2 to 4.
// ASSUMPTION: a reference shared by two operands is formed once, 43201 ledger A9.
//
// Built up to stage 4 of the plan: operands, data operators and branches in one context. A
// microinstruction of a later stage stops the processor with class 3.
module intel_43202_execute #(
    parameter int unsigned OBJECT_ENTRIES = 8,
    parameter int unsigned TABLE_ENTRIES  = 4
) (
    input  logic        clk,
    input  logic        rst_n,

    input  logic [15:0] ui_i,
    output logic [6:0]  is_o,

    // Registers of a new context, until the processor can start itself (stage 10). Only while
    // it is stopped. A resolution that faults leaves the register as it is.
    input  logic        load_valid_i,
    output logic        load_ready_o,
    input  logic [2:0]  load_op_i,         // Lo* below
    input  logic [3:0]  load_reg_i,
    input  logic [31:0] load_value_i,
    input  logic [15:0] load_length_i,     // LoBase: length - 1

    // Test: state after each instruction, and the fault that stopped the processor
    output logic        retire_o,          // in the clock after an instruction ended
    output logic [15:0] ip_o,
    output logic [15:0] sp_o,
    output logic        tos_valid_o,
    output logic [15:0] tos_o,
    output logic [15:0] sp_after_o,
    output logic [15:0] fault_code_o,
    output logic [15:0] fault_selector_o,
    output logic [15:0] fault_disp_o,
    output logic [79:0] exceptional_o,     // R: after a floating-point fault the exceptional result

    // To intel_43202_bus
    output logic        req_valid_o,
    input  logic        req_ready_i,
    output logic        req_other_o,
    output logic        req_write_o,
    output logic        req_rmw_o,
    output logic [2:0]  req_length_o,
    output logic [1:0]  req_modifier_o,
    output logic [23:0] req_addr_o,
    output logic [79:0] req_data_o,
    input  logic        rsp_valid_i,
    input  logic        rsp_error_i,
    input  logic [79:0] rsp_data_i
);
    localparam logic [2:0] LoBase    = 3'd0; // register := data part at a physical address
    localparam logic [2:0] LoResolve = 3'd1; // register := object of an access descriptor
    localparam logic [2:0] LoClear   = 3'd2; // register := no object
                                             // 3: empty the object caches
    localparam logic [2:0] LoSp      = 3'd4;
    localparam logic [2:0] LoMode    = 3'd6; // 4 inexact control, 3:2 rounding, 1:0 precision
                                             // 5: instruction pointer, and start

    localparam logic [4:0] ClNone = 5'd0, ClFault = 5'd1, ClBusError = 5'd2, ClStuck = 5'd3, ClCodeEnd = 5'd4;
    localparam logic [15:0] BusError = 16'h0600;

    localparam logic [2:0] StIdle  = 3'd0;
    localparam logic [2:0] StWord  = 3'd1; // second word
    localparam logic [2:0] StHead  = 3'd2; // FORM: its first extension word
    localparam logic [2:0] StField = 3'd3; // FORM: the others
    localparam logic [2:0] StRun   = 3'd4; // the steps in todo_q, lowest first
    localparam logic [2:0] StFault = 3'd5;

    // Steps
    localparam int unsigned PopBase = 0, PopIndex = 1, PopSelector = 2, FormSelector = 3, GetSelector = 4;
    localparam int unsigned FormBase = 5, GetBase = 6, FormIndex = 7, GetIndex = 8, FormOperand = 9;
    localparam int unsigned Room = 10, Fetch = 11, Store = 12, Top = 13, Code = 14, Compute = 15, Load = 16;
    localparam int unsigned Steps = 17;

    logic [2:0]       state_q;
    logic [Steps-1:0] todo_q;
    logic             wait_q;              // the step has started
    logic [4:0]       class_q;
    logic             cond_q;
    logic [15:0]      word_q;              // first word
    logic             retire_q;
    logic [4:0]       mode_q;              // inexact control, rounding control, precision control

    logic [31:0]      w_q [16];
    logic [79:0]      a_q, b_q, r_q;
    logic [1:0]       n_q;                 // operand of this microinstruction
    logic [2:0]       length_q;
    logic [1:0]       kind_q;
    logic             to_operand_q, to_r_q;     // a value goes to the operand registers, to R
    logic [3:0]       stacked_q;           // by operand: it is on the stack
    logic [2:0]       lengths_q   [4];
    logic [15:0]      selectors_q [4];
    logic [15:0]      disps_q     [4];
    // Parts of the data reference
    logic [6:0]       need_q;              // words that follow, lowest first
    logic             base_same_q, index_same_q;
    logic [15:0]      selector_q, selector_disp_q, direct_q, base_as_q, base_q, index_as_q, index_q;
    logic [13:0]      code_q;              // next byte of the instruction object to read
    logic             load_q;
    logic [2:0]       load_op_q;
    logic [3:0]       load_reg_q;
    logic [31:0]      load_value_q;
    logic [15:0]      load_length_q;
    logic [15:0]      fault_code_q, fault_selector_q, fault_disp_q;

    // ------------------------------------------------------------ the step
    logic [Steps-1:0] step;                // one bit
    logic             on_stack;            // the operand of this microinstruction
    logic             use_context, use_alu;
    logic             floating;            // DATA for the floating-point unit
    assign step        = todo_q & (~todo_q + {{(Steps-1){1'b0}}, 1'b1});
    assign on_stack    = stacked_q[n_q];
    assign use_context = step[PopBase] || step[PopIndex] || step[PopSelector] || step[Room] || step[Top]
                      || ((step[Fetch] || step[Store]) && on_stack);
    assign use_alu     = step[Compute];

    // ----------------------------------------------------------- blocks
    logic        ctx_valid, ctx_ready, ctx_done, ctx_fault, ctx_mem_fault;
    logic [1:0]  ctx_op;
    logic [2:0]  ctx_length;
    logic [79:0] ctx_result;
    logic [15:0] ctx_code;
    logic        mem_valid, mem_write;
    logic [2:0]  mem_length;
    logic [15:0] mem_disp;
    logic [79:0] mem_data;
    logic [16:0] context_length, code_length;
    logic        len, target, jump, finish, step_fault, cancel, jumped, set_sp, set_ip;
    logic [15:0] step_code, next_ip;
    logic [31:0] target_value;
    logic        early;                    // a Domain Error comes before the operation

    logic        adr_valid, adr_ready, adr_done, adr_fault;
    logic [3:0]  adr_op, adr_reg;
    logic [1:0]  adr_operand, adr_mode;
    logic [2:0]  adr_length;
    logic [15:0] adr_selector, adr_disp, adr_code, adr_fault_selector, adr_fault_disp;
    logic [31:0] adr_ad;
    logic [79:0] adr_data, adr_result, store_data;

    logic        int_ready, int_done, int_fault, fpu_ready, fpu_done, fpu_fault;
    logic [79:0] int_result, fpu_result;
    logic [1:0]  int_code, fpu_code;
    logic        alu_ready, alu_done, alu_fault;            // of the unit in use
    logic [79:0] alu_result;
    logic [1:0]  alu_code;
    logic        idle, starts;
    assign idle   = state_q == StIdle;
    assign starts = state_q == StRun && !wait_q;

    intel_43202_context u_context (
        .clk, .rst_n, .context_length_i(context_length), .code_length_i(code_length),
        .op_valid_i(ctx_valid), .op_ready_o(ctx_ready), .op_i(ctx_op), .length_i(ctx_length),
        .data_i(store_data), .done_o(ctx_done), .data_o(ctx_result), .fault_o(ctx_fault),
        .fault_code_o(ctx_code), .mem_fault_o(ctx_mem_fault),
        .mem_valid_o(mem_valid), .mem_ready_i(adr_ready), .mem_write_o(mem_write), .mem_length_o(mem_length),
        .mem_disp_o(mem_disp), .mem_data_o(mem_data), .mem_done_i(adr_done), .mem_fault_i(adr_fault),
        .mem_data_i(adr_result),
        .len_i(len), .len_flow_i(word_q[0]), .len_bits_i(ui_i), .target_i(target), .target_absolute_i(word_q[0]),
        .target_value_i(ui_i), .jump_i(jump), .jump_value_i(w_q[ui_i[7:4]]), .end_i(finish),
        .step_fault_o(step_fault), .step_code_o(step_code), .cancel_i(cancel), .cancel_early_i(early),
        .set_sp_i(set_sp), .set_ip_i(set_ip), .set_value_i(load_value_i[15:0]),
        .ip_o(ip_o), .next_ip_o(next_ip), .jumped_o(jumped), .target_o(target_value), .sp_o(sp_o),
        .sp_after_o(sp_after_o), .tos_valid_o(tos_valid_o), .tos_o(tos_o));

    intel_43202_alu u_alu (
        .clk, .rst_n, .start_i(starts && use_alu && !floating), .ready_o(int_ready), .op_i(word_q[11:6]), .type_i(word_q[5:3]),
        .a_i(a_q), .b_i(b_q[31:0]), .old_i(r_q[31:0]), .done_o(int_done), .result_o(int_result),
        .fault_o(int_fault), .fault_code_o(int_code));

    // Rounding and precision come from the context status, the trap from the process status. The
    // operators that set them follow in stages 6 to 9; until then they come from outside.
    assign floating = (word_q[5:3] >= 3'd5 && word_q[11:7] != 5'd0) || word_q[11:6] == 6'd39;
    intel_43202_fpu u_fpu (
        .clk, .rst_n, .start_i(starts && use_alu && floating), .ready_o(fpu_ready), .op_i(word_q[11:6]),
        .type_a_i(word_q[5:3]), .type_b_i(word_q[2:0] == 3'd0 ? word_q[5:3] : word_q[2:0]), .a_i(a_q), .b_i(b_q),
        .precision_i(mode_q[1:0]), .rounding_i(mode_q[3:2]), .trap_i(mode_q[4]), .done_o(fpu_done),
        .result_o(fpu_result), .fault_o(fpu_fault), .fault_code_o(fpu_code));
    assign {alu_ready, alu_done, alu_fault, alu_code, alu_result} =
        floating ? {fpu_ready, fpu_done, fpu_fault, fpu_code, fpu_result}
                 : {int_ready, int_done, int_fault, int_code, int_result};

    intel_43202_address #(.OBJECT_ENTRIES(OBJECT_ENTRIES), .TABLE_ENTRIES(TABLE_ENTRIES)) u_address (
        .clk, .rst_n, .op_valid_i(adr_valid), .op_ready_o(adr_ready), .op_i(adr_op), .reg_i(adr_reg),
        .operand_i(adr_operand), .part_i(2'd0), .length_i(adr_length), .mode_i(adr_mode), .half_i(1'b0),
        .change_i(1'b0), .test_i(1'b0), .type_i(5'd0), .base_i(1'b0), .ict_i(1'b0),
        .selector_i(adr_selector), .disp_i(adr_disp), .ad_i(adr_ad), .data_i(adr_data),
        .done_o(adr_done), .data_o(adr_result), .fault_o(adr_fault), .fault_code_o(adr_code),
        .fault_selector_o(adr_fault_selector), .fault_disp_o(adr_fault_disp),
        .context_length_o(context_length), .code_length_o(code_length),
        .req_valid_o, .req_ready_i, .req_other_o, .req_write_o, .req_rmw_o, .req_length_o,
        .req_modifier_o, .req_addr_o, .req_data_o, .rsp_valid_i, .rsp_error_i, .rsp_data_i);

    // Operations of the context registers
    assign ctx_valid  = starts && use_context;
    assign ctx_length = step[PopBase] || step[PopIndex] || step[PopSelector] ? 3'd1 : length_q;
    assign ctx_op     = step[Store] ? 2'd1 : step[Top] ? 2'd2 : step[Room] ? 2'd3 : 2'd0;
    assign store_data = to_r_q ? r_q : {48'd0, w_q[word_q[3:0]]};

    // Effective displacement: modulo 2**16 [pp.7-14, 7-15]. Elements of 10 bytes lie 16 apart.
    logic [15:0] displacement;
    assign displacement = direct_q + base_q + (index_q << length_q);

    // Reading ahead ends where the instruction object or the instruction pointer ends.
    logic [16:0] code_end, code_left;
    logic [2:0]  code_length_now;
    assign code_end        = code_length > 17'd8192 ? 17'd8192 : code_length;
    assign code_left       = code_end - {3'd0, code_q};
    assign code_length_now = code_left >= 17'd4 ? 3'd2 : code_left >= 17'd2 ? 3'd1 : 3'd0;
    logic code_done;
    assign code_done       = {3'd0, code_q} >= code_end;

    // Operations of the address unit
    always_comb begin
        adr_valid    = starts && !use_context && !use_alu && !(step[Code] && code_done);
        adr_op       = 4'd0;
        adr_reg      = 4'd0;
        adr_operand  = 2'd0;               // place of an indirect part
        adr_mode     = 2'd0;
        adr_length   = 3'd1;
        adr_selector = 16'd0;
        adr_disp     = 16'd0;
        adr_ad       = load_value_q;
        adr_data     = store_data;
        if (use_context) begin
            adr_valid  = mem_valid;
            adr_op     = mem_write ? 4'd6 : 4'd5;
            adr_mode   = 2'd2;
            adr_length = mem_length;
            adr_disp   = mem_disp;
            adr_data   = mem_data;
        end
        unique case (1'b1)
            step[FormSelector], step[GetSelector]: begin
                adr_op       = step[FormSelector] ? 4'd0 : 4'd1;
                adr_selector = selector_q;
                adr_disp     = selector_disp_q;
            end
            step[FormBase], step[GetBase]: begin
                adr_op       = step[FormBase] ? 4'd0 : 4'd1;
                adr_selector = base_same_q ? selector_q : base_as_q;
                adr_disp     = base_q;
            end
            step[FormIndex], step[GetIndex]: begin
                adr_op       = step[FormIndex] ? 4'd0 : 4'd1;
                adr_selector = index_same_q ? selector_q : index_as_q;
                adr_disp     = index_q;
            end
            step[FormOperand]: begin
                adr_operand  = n_q;
                adr_mode     = kind_q;
                adr_length   = length_q;
                adr_selector = selector_q;
                adr_disp     = displacement;
            end
            step[Fetch] && !on_stack, step[Store] && !on_stack: begin
                adr_op       = step[Fetch] ? 4'd1 : 4'd2;
                adr_operand  = n_q;
                adr_selector = selectors_q[n_q];
                adr_disp     = disps_q[n_q];
            end
            step[Code]: begin
                adr_op     = 4'd5;
                adr_reg    = 4'd6;
                adr_mode   = 2'd1;
                adr_length = code_length_now;
                adr_disp   = {2'b00, code_q};
            end
            step[Load]: begin
                adr_op   = load_op_q == LoBase ? 4'd10 : load_op_q == LoResolve ? 4'd4 : load_op_q == LoClear ? 4'd9 : 4'd8;
                adr_reg  = load_reg_q;
                adr_mode = 2'd3;
                adr_disp = load_length_q;
            end
            default: ;
        endcase
    end

    // ------------------------------------------------------------ microinstructions
    logic end_now, wrs_ip, tbit;
    assign end_now = idle && ui_i == 16'h0200;
    assign wrs_ip  = idle && ui_i[15:8] == 8'hD1 && ui_i[3:0] == 4'd1;
    assign tbit    = idle && ui_i[15:9] == 7'b0111010;
    assign len     = state_q == StWord && word_q[15:1] == 15'h7A00;
    assign target  = state_q == StWord && word_q[15:1] == 15'h7A80;
    assign jump    = wrs_ip;
    assign finish  = end_now;
    assign set_sp  = load_valid_i && load_ready_o && load_op_i == LoSp;
    assign set_ip  = load_valid_i && load_ready_o && load_op_i == LoSp + 3'd1;
    assign cancel  = state_q == StFault;
    assign early   = fault_code_q == 16'h0000;

    assign load_ready_o = idle && ui_i == 16'h0000;

    // Words of FORM that follow the first extension word, in chip_interface.md section 3
    logic [6:0] need;
    assign need = ui_i[14] || ui_i[15] ? 7'd0
                : {ui_i[7], ui_i[7:6] == 2'd3, ui_i[5], ui_i[5:4] == 2'd3, ui_i[1:0] != 2'd3, ui_i[3:2] == 2'd3,
                   ui_i[3:2] != 2'd1};

    // End of a step
    logic ended, bad;
    assign ended = wait_q && (use_context ? ctx_done : use_alu ? alu_done : adr_done);
    assign bad   = use_context ? ctx_fault || ctx_mem_fault : use_alu ? alu_fault : adr_fault;

    logic [79:0] value;                    // that the step has read
    assign value = use_context ? ctx_result : use_alu ? alu_result : adr_result;

    always_ff @(posedge clk) begin
        retire_q <= 1'b0;
        unique case (state_q)
            StIdle: begin
                word_q       <= ui_i;
                n_q          <= ui_i[7:6];
                length_q     <= lengths_q[ui_i[7:6]];
                to_operand_q <= 1'b0;
                to_r_q       <= 1'b0;
                load_q       <= 1'b0;
                todo_q       <= '0;
                if (ui_i != 16'h0000) class_q <= ClNone;
                unique casez (ui_i)
                    16'b0000_0000_0000_0000: if (load_valid_i) begin
                        load_op_q     <= load_op_i;
                        load_reg_q    <= load_reg_i;
                        load_value_q  <= load_value_i;
                        load_length_q <= load_length_i;
                        if (load_op_i < LoSp) begin
                            load_q       <= 1'b1;
                            todo_q[Load] <= 1'b1;
                            state_q      <= StRun;
                        end
                        if (load_op_i == LoMode) mode_q <= load_value_i[4:0];
                        if (set_ip) begin
                            class_q <= {1'b1, load_value_i[3:0]};
                            code_q  <= {1'b0, load_value_i[15:4], 1'b0};
                        end
                    end
                    16'b0000_0010_0000_0000: begin                   // END
                        if (step_fault) begin
                            fault_code_q     <= step_code;
                            {fault_selector_q, fault_disp_q} <= 32'd0;
                            state_q          <= StFault;
                        end else begin
                            retire_q <= 1'b1;
                            if (jumped) begin
                                class_q <= {1'b1, next_ip[3:0]};
                                code_q  <= {1'b0, next_ip[15:4], 1'b0};
                            end
                        end
                    end
                    16'b0111_010?_????_????: cond_q <= w_q[ui_i[7:4]][{ui_i[8], ui_i[3:0]}];     // TBIT
                    16'b1011_0000_00??_0000: begin                   // FORM
                        n_q     <= ui_i[5:4];
                        state_q <= StHead;
                    end
                    16'b1011_0001_??00_????: begin                   // GET
                        todo_q[Fetch] <= 1'b1;
                        state_q       <= StRun;
                    end
                    16'b1011_0010_??00_????: begin                   // PUT
                        todo_q[Store] <= 1'b1;
                        state_q       <= StRun;
                    end
                    16'b1011_0101_??00_0000: begin                   // PUTR
                        to_r_q        <= 1'b1;
                        todo_q[Store] <= 1'b1;
                        state_q       <= StRun;
                    end
                    16'b1011_0110_??00_0000: begin                   // GETR
                        to_r_q        <= 1'b1;
                        todo_q[Fetch] <= 1'b1;
                        state_q       <= StRun;
                    end
                    16'b1011_0111_??00_0000: begin                   // TOPR
                        to_r_q        <= 1'b1;
                        todo_q[Top]   <= 1'b1;
                        state_q       <= StRun;
                    end
                    16'b1100_????_????_????: begin                   // DATA
                        to_r_q          <= 1'b1;
                        todo_q[Compute] <= 1'b1;
                        state_q         <= StRun;
                    end
                    16'b1101_0000_????_0000: w_q[ui_i[7:4]] <= {16'd0, sp_o};      // RDS
                    16'b1101_0000_????_0001: w_q[ui_i[7:4]] <= {16'd0, ip_o};
                    16'b1101_0000_????_1110: w_q[ui_i[7:4]] <= target_value;
                    16'b1101_0001_????_0001: if (step_fault) begin   // WRS to the IP
                        fault_code_q     <= step_code;
                        {fault_selector_q, fault_disp_q} <= 32'd0;
                        state_q          <= StFault;
                    end
                    16'b1111_0011_0000_0000: begin                   // FETCH
                        todo_q[Code] <= 1'b1;
                        state_q      <= StRun;
                    end
                    16'b0000_0011_0000_0000,                         // FAULT, only sent if it holds
                    16'b1111_010?_0000_000?: state_q <= StWord;      // LEN, BREF
                    default: class_q <= ClStuck;
                endcase
            end

            StWord: begin
                state_q <= StIdle;
                if (len && step_fault) begin
                    fault_code_q <= step_code;
                    state_q      <= StFault;
                end
                if (word_q[15:12] == 4'd0) begin
                    fault_code_q <= ui_i;
                    state_q      <= StFault;
                end
                {fault_selector_q, fault_disp_q} <= 32'd0;
            end

            StHead: begin
                need_q       <= need;
                length_q     <= ui_i[10:8];
                kind_q       <= ui_i[13:12];
                to_operand_q <= 1'b1;
                base_same_q  <= ui_i[5:4] == 2'd2;
                index_same_q <= ui_i[7:6] == 2'd2;
                {selector_disp_q, direct_q, base_as_q, base_q, index_as_q, index_q} <= '0;
                selector_q   <= 16'd0;
                stacked_q[n_q]        <= ui_i[14];
                lengths_q[n_q]        <= ui_i[10:8];
                todo_q[Fetch]         <= ui_i[11];
                if (ui_i[14]) todo_q[Room] <= ui_i[13:12] == 2'd1;
                else begin
                    todo_q[FormOperand] <= 1'b1;
                    if (ui_i[15]) begin    // the address of an operand that was formed before
                        selector_q <= selectors_q[ui_i[1:0]];
                        direct_q   <= disps_q[ui_i[1:0]];
                    end else begin
                        todo_q[PopBase]      <= ui_i[5:4] == 2'd1;
                        todo_q[PopIndex]     <= ui_i[7:6] == 2'd1;
                        todo_q[PopSelector]  <= ui_i[3:2] == 2'd1;
                        todo_q[FormSelector] <= ui_i[3:2] == 2'd3;
                        todo_q[GetSelector]  <= ui_i[3:2] == 2'd3;
                        todo_q[FormBase]     <= ui_i[5];
                        todo_q[GetBase]      <= ui_i[5];
                        todo_q[FormIndex]    <= ui_i[7];
                        todo_q[GetIndex]     <= ui_i[7];
                    end
                end
                state_q <= need != 7'd0 ? StField
                         : ui_i[14] && !ui_i[11] && ui_i[13:12] != 2'd1 ? StIdle : StRun;
            end
            StField: begin
                need_q <= need_q & (need_q - 7'd1);
                if      (need_q[0]) selector_q      <= ui_i;
                else if (need_q[1]) selector_disp_q <= ui_i;
                else if (need_q[2]) direct_q        <= ui_i;
                else if (need_q[3]) base_as_q       <= ui_i;
                else if (need_q[4]) base_q          <= ui_i;
                else if (need_q[5]) index_as_q      <= ui_i;
                else                index_q         <= ui_i;
                if ((need_q & (need_q - 7'd1)) == 7'd0) state_q <= StRun;
            end

            StRun: begin
                if (starts) wait_q <= use_context ? ctx_ready : use_alu ? alu_ready : adr_valid && adr_ready;
                if (starts && step[Code] && code_done) begin
                    class_q <= ClCodeEnd;
                    todo_q  <= '0;
                    state_q <= StIdle;
                end
                if (ended) begin
                    wait_q <= 1'b0;
                    todo_q <= todo_q & ~step;
                    if ((todo_q & ~step) == '0) state_q <= StIdle;
                    unique case (1'b1)
                        step[PopBase],     step[GetBase]:     base_q     <= value[15:0];
                        step[PopIndex],    step[GetIndex]:    index_q    <= value[15:0];
                        step[PopSelector], step[GetSelector]: selector_q <= value[15:0];
                        step[FormOperand]: begin
                            selectors_q[n_q] <= selector_q;
                            disps_q[n_q]     <= displacement;
                        end
                        step[Fetch], step[Top], step[Compute]: begin
                            if (to_r_q) r_q <= value;
                            else if (!to_operand_q) w_q[word_q[3:0]] <= value[31:0];
                            else if (n_q == 2'd1) begin
                                a_q    <= value;
                                w_q[0] <= value[31:0];
                                w_q[1] <= value[63:32];
                            end else begin
                                b_q    <= value;
                                w_q[2] <= value[31:0];
                                w_q[3] <= value[63:32];
                            end
                        end
                        step[Code]: code_q <= code_q + (14'd1 << code_length_now);
                        default: ;
                    endcase
                    if (step[Code] && bad) begin
                        // The 43201 sees a bus error itself. The end of the object is no fault yet.
                        code_q  <= code_q;
                        class_q <= adr_code == BusError ? ClNone : ClCodeEnd;
                        state_q <= StIdle;
                    end else if (bad && !load_q) begin
                        todo_q       <= '0;
                        fault_code_q <= use_alu ? {14'd0, alu_code}
                                      : use_context && !ctx_mem_fault ? ctx_code : adr_code;
                        {fault_selector_q, fault_disp_q} <= use_alu ? 32'd0
                                      : use_context && !ctx_mem_fault ? {16'd0, sp_o}
                                      : {adr_fault_selector, adr_fault_disp};
                        state_q      <= StFault;
                    end
                end
            end

            default: begin                 // StFault: the context registers go back
                class_q <= fault_code_q == BusError ? ClBusError : ClFault;
                state_q <= StIdle;
            end
        endcase

        if (!rst_n) begin
            mode_q    <= 5'd0;
            state_q   <= StIdle;
            todo_q    <= '0;
            wait_q    <= 1'b0;
            class_q   <= ClNone;
            retire_q  <= 1'b0;
            stacked_q <= 4'd0;
        end
    end

    logic unused;
    assign unused = &{1'b0, tbit};

    assign is_o             = {idle, cond_q, class_q};
    assign retire_o         = retire_q;
    assign fault_code_o     = fault_code_q;
    assign fault_selector_o = fault_selector_q;
    assign fault_disp_o     = fault_disp_q;
    assign exceptional_o    = r_q;

endmodule
