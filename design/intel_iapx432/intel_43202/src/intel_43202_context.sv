// iAPX 43202 context registers: instruction pointer, stack pointer and the operand stack with
// its top-of-stack register. Sources: 171860-004 pp.6-3, 7-22 to 7-26, 8-22; 43201 spec/spec.md
// section 3.5. B numbers refer to the ledger in spec/spec.md.
// ASSUMPTION: limits of the stack B35, limits of the instruction pointer B36.
//
// The values before the instruction are kept until end_i. A fault (cancel_i) drops the new
// instruction pointer. The stack pointer and the register stay as they are, and the fault
// handler goes on with them; only a Domain Error comes before the operation and brings back
// the old ones [p.8-23]. ASSUMPTION: the stack that a handler finds, B44.
module intel_43202_context (
`ifdef FORMAL
    output logic [1:0]  f_state_o,
    output logic [15:0] f_sp_saved_o,
    output logic [16:0] f_tos_saved_o,
    output logic [2:0]  f_op_o,
    output logic [2:0]  f_length_o,
    output logic [16:0] f_next_o,
`endif
    input  logic        clk,
    input  logic        rst_n,

    input  logic [16:0] context_length_i,  // bytes in the data part of the context
    input  logic [16:0] code_length_i,     // bytes in the instruction object

    // Operand stack. Each accepted operation ends with one done_o.
    input  logic        op_valid_i,
    output logic        op_ready_o,
    input  logic [2:0]  op_i,              // Op* below
    input  logic [2:0]  length_i,          // 0 to 4: 1, 2, 4, 8, 10 bytes
    input  logic [79:0] data_i,
    output logic        done_o,
    output logic [79:0] data_o,
    output logic        fault_o,           // stack too short or too long
    output logic [15:0] fault_code_o,
    output logic        mem_fault_o,       // the memory access failed: see the address unit

    // Accesses to the data part of the context
    output logic        mem_valid_o,
    input  logic        mem_ready_i,
    output logic        mem_write_o,
    output logic [2:0]  mem_length_o,
    output logic [15:0] mem_disp_o,
    output logic [79:0] mem_data_o,
    input  logic        mem_done_i,
    input  logic        mem_fault_i,
    input  logic [79:0] mem_data_i,

    // Instruction pointer
    input  logic        len_i,             // length of the new instruction
    input  logic        len_flow_i,        // it can replace the instruction pointer
    input  logic [15:0] len_bits_i,
    input  logic        target_i,          // branch target: absolute, or distance from its first bit
    input  logic        target_absolute_i,
    input  logic [15:0] target_value_i,
    input  logic        jump_i,            // replace the instruction pointer
    input  logic [31:0] jump_value_i,
    input  logic        end_i,             // instruction finished
    output logic        step_fault_o,      // len_i, jump_i or end_i cannot be done
    output logic [15:0] step_code_o,
    input  logic        cancel_i,          // fault
    input  logic        cancel_early_i,    // before the operation: the old stack comes back
    input  logic        set_sp_i,          // new context, with an empty register
    input  logic        set_ip_i,
    input  logic        set_flow_i,        // with set_ip_i: the running instruction goes on there
    input  logic        change_sp_i,       // new value of this instruction; the register is empty
    input  logic [15:0] set_value_i,

    output logic [15:0] ip_o,              // of this instruction
    output logic [15:0] next_ip_o,         // after end_i in this clock
    output logic [15:0] following_o,       // of the next instruction in memory; ip_o before len_i
    output logic        jumped_o,          // the instruction pointer was replaced
    output logic [31:0] target_o,          // signed
    output logic [15:0] sp_o,
    output logic        tos_valid_o,       // the element below sp_o is in the register
    output logic [15:0] tos_o,
    output logic [15:0] sp_before_o,       // both before this instruction
    output logic        tos_valid_before_o
);
    localparam logic [2:0] OpPop   = 3'd0;
    localparam logic [2:0] OpPush  = 3'd1;
                                            // 2: read without popping
    localparam logic [2:0] OpRoom  = 3'd3;  // only check that a push of this length fits
    localparam logic [2:0] OpSpill = 3'd4;  // the register goes to memory

    localparam logic [1:0] StIdle   = 2'd0;
    localparam logic [1:0] StCheck  = 2'd1;
    localparam logic [1:0] StSpill  = 2'd2; // register to memory
    localparam logic [1:0] StAccess = 2'd3;

    localparam logic [15:0] Underflow = 16'h3880, Overflow = 16'h7880;       // [pp.12-13, 12-14]
    localparam logic [15:0] IpOverflow = 16'h0020, Displacement = 16'h0400;  // [pp.12-9, 12-30]

    // ------------------------------------------------------------ operand stack
    logic [1:0]  state_q;
    logic [2:0]  op_q;
    logic [2:0]  length_q;
    logic [79:0] data_q;
    logic        wait_q, done_q, fault_q, mem_fault_q, tos_valid_q, tos_valid_saved_q;
    logic [15:0] code_q, sp_q, sp_saved_q, tos_q, tos_saved_q;

    logic [3:0]  bytes;                    // on the stack: a byte takes a whole element
    logic        single, writes, too_short, too_long, mem_end;
    logic [16:0] above, below;
    logic [15:0] top;                      // element in the register, cut to the length
    assign single = length_q[2:1] == 2'b00;
    assign writes = op_q == OpPush || op_q == OpRoom;
    always_comb begin
        unique case (length_q)
            3'd0, 3'd1: bytes = 4'd2;
            3'd2:       bytes = 4'd4;
            3'd3:       bytes = 4'd8;
            default:    bytes = 4'd10;
        endcase
    end
    assign above     = {1'b0, sp_q} + {13'd0, bytes};
    assign below     = {1'b0, sp_q} - {13'd0, bytes};
    assign too_long  = above[16] || above > context_length_i;
    assign too_short = below[16];
    assign top       = length_q == 3'd0 ? {8'h00, tos_q[7:0]} : tos_q;
    assign mem_end   = wait_q && mem_done_i;

    assign mem_valid_o  = (state_q == StSpill || state_q == StAccess) && !wait_q;
    assign mem_write_o  = state_q == StSpill || writes;
    assign mem_length_o = state_q == StSpill ? 3'd1 : length_q;
    assign mem_disp_o   = state_q == StSpill ? sp_q - 16'd2 : writes ? sp_q : below[15:0];
    assign mem_data_o   = state_q == StSpill ? {64'd0, tos_q} : data_q;

    // ------------------------------------------------------ instruction pointer
    logic [15:0] ip_q, jump_q;
    logic [16:0] next_q;                   // bit 16: beyond the last address
    logic        jumped_q;
    logic [31:0] target_q;
    logic [16:0] after;
    assign after = {1'b0, ip_q} + {1'b0, len_bits_i};
    always_comb begin
        step_fault_o = 1'b0;
        step_code_o  = IpOverflow;
        if (len_i) step_fault_o = after[16] && !len_flow_i;
        if (jump_i) begin
            if (jump_value_i[31:16] != 16'd0) step_fault_o = 1'b1;
            else if ({4'd0, jump_value_i[15:3]} >= code_length_i) begin
                step_fault_o = 1'b1;
                step_code_o  = Displacement;
            end
        end
        if (end_i) step_fault_o = !jumped_q && next_q[16];
    end
    assign next_ip_o = jumped_q ? jump_q : next_q[15:0];

    always_ff @(posedge clk) begin
        done_q <= 1'b0;
        if (mem_valid_o && mem_ready_i) wait_q <= 1'b1;
        if (mem_end)                    wait_q <= 1'b0;

        unique case (state_q)
            StIdle: if (op_valid_i) begin
                op_q        <= op_i;
                length_q    <= length_i;
                data_q      <= data_i;
                fault_q     <= 1'b0;
                mem_fault_q <= 1'b0;
                state_q     <= StCheck;
            end
            StCheck: begin
                code_q <= writes ? Overflow : Underflow;
                if (op_q == OpSpill) begin
                    done_q  <= !tos_valid_q;
                    state_q <= tos_valid_q ? StSpill : StIdle;
                end else if (writes ? too_long : too_short) begin
                    fault_q <= 1'b1;
                    done_q  <= 1'b1;
                    state_q <= StIdle;
                end else if (op_q == OpRoom) begin
                    done_q  <= 1'b1;
                    state_q <= StIdle;
                end else if (single && !writes && tos_valid_q) begin
                    data_q <= {64'd0, top};
                    if (op_q == OpPop) begin
                        tos_valid_q <= 1'b0;
                        sp_q        <= below[15:0];
                    end
                    done_q  <= 1'b1;
                    state_q <= StIdle;
                end else if (tos_valid_q) state_q <= StSpill;
                else if (single && writes) begin
                    // The upper half of a byte is 0 (B35).
                    tos_q       <= {length_q[0] ? data_q[15:8] : 8'h00, data_q[7:0]};
                    tos_valid_q <= 1'b1;
                    sp_q        <= above[15:0];
                    done_q      <= 1'b1;
                    state_q     <= StIdle;
                end else state_q <= StAccess;
            end
            StSpill: if (mem_end) begin
                if (!mem_fault_i) tos_valid_q <= 1'b0;
                mem_fault_q <= mem_fault_i;
                done_q      <= mem_fault_i;
                state_q     <= mem_fault_i ? StIdle : StCheck;
            end
            default: if (mem_end) begin    // StAccess
                if (!writes) data_q <= mem_data_i;
                if (!mem_fault_i && op_q == OpPush) sp_q <= above[15:0];
                if (!mem_fault_i && op_q == OpPop)  sp_q <= below[15:0];
                mem_fault_q <= mem_fault_i;
                done_q      <= 1'b1;
                state_q     <= StIdle;
            end
        endcase

        if (len_i) next_q <= after;
        if (target_i) target_q <= target_absolute_i ? {16'd0, target_value_i}
                                                    : {16'd0, ip_q} + {{16{target_value_i[15]}}, target_value_i};
        if (jump_i && !step_fault_o) begin
            jump_q   <= jump_value_i[15:0];
            jumped_q <= 1'b1;
        end
        if (end_i && !step_fault_o) begin
            ip_q              <= next_ip_o;
            next_q            <= {1'b0, next_ip_o};
            jumped_q          <= 1'b0;
            sp_saved_q        <= sp_q;
            tos_saved_q       <= tos_q;
            tos_valid_saved_q <= tos_valid_q;
        end
        if (cancel_i) begin
            jumped_q <= 1'b0;
            if (cancel_early_i) begin
                sp_q        <= sp_saved_q;
                tos_q       <= tos_saved_q;
                tos_valid_q <= tos_valid_saved_q;
            end
        end
        if (set_sp_i) begin
            sp_q              <= set_value_i;
            sp_saved_q        <= set_value_i;
            tos_valid_q       <= 1'b0;
            tos_valid_saved_q <= 1'b0;
        end
        if (set_ip_i) begin
            ip_q     <= set_value_i;
            next_q   <= {1'b0, set_value_i};
            jump_q   <= set_value_i;
            jumped_q <= set_flow_i;
        end
        if (change_sp_i) sp_q <= set_value_i;

        if (!rst_n) begin
            state_q           <= StIdle;
            wait_q            <= 1'b0;
            done_q            <= 1'b0;
            jumped_q          <= 1'b0;
            tos_valid_q       <= 1'b0;
            tos_valid_saved_q <= 1'b0;
        end
    end

`ifdef FORMAL
    assign f_state_o     = state_q;
    assign f_sp_saved_o  = sp_saved_q;
    assign f_tos_saved_o = {tos_valid_saved_q, tos_saved_q};
    assign f_op_o        = op_q;
    assign f_length_o    = length_q;
    assign f_next_o      = next_q;
`endif

    assign op_ready_o   = state_q == StIdle;
    assign done_o       = done_q;
    assign data_o       = data_q;
    assign fault_o      = fault_q;
    assign fault_code_o = code_q;
    assign mem_fault_o  = mem_fault_q;
    assign ip_o         = ip_q;
    assign jumped_o     = jumped_q;
    assign target_o     = target_q;
    assign sp_o         = sp_q;
    assign following_o  = next_q[15:0];
    assign tos_valid_o  = tos_valid_q;
    assign tos_o        = tos_q;
    assign sp_before_o        = sp_saved_q;
    assign tos_valid_before_o = tos_valid_saved_q;

endmodule
