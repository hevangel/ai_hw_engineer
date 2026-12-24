// Cyrix 5x86 branch unit: a 128-entry branch target buffer with four-state
// history and an 8-entry return address stack (Cyrix 94220-00; depth of the
// stack from Microprocessor Report, 10 July 1995).
//
// Predictions are looked up as an instruction leaves decode. The execute stage
// checks every one of them, so this module can never change a program's result.
//
// ASSUMPTION B1: 32 sets of four ways with round-robin replacement, indexed by
// the low bits of the linear address of the instruction. The documents give the
// entry count only.
// ASSUMPTION B2: a branch enters the buffer when it is first taken, as weakly
// taken. A conditional branch that misses is predicted not taken.
// ASSUMPTION B3: the return stack is updated at decode and is not repaired
// after a wrong path.
module cyrix_cx5x86_bpu (
    input  logic        clk,
    input  logic        rst_n,
    input  logic        btb_enable,          // PCR0.BTB_EN
    input  logic        stack_enable,        // PCR0.RSTK_EN

    input  logic [31:0] lookup_addr,         // linear address of the instruction
    input  logic        lookup_accept,       // it leaves decode this clock
    input  logic        lookup_branch,       // near direct or indirect JMP, CALL, Jcc, LOOP
    input  logic        lookup_conditional,
    input  logic        lookup_call,
    input  logic        lookup_return,
    input  logic [31:0] lookup_fall_through, // EIP of the next instruction
    output logic        predict,
    output logic [31:0] target,              // predicted EIP

    input  logic        update,              // a branch resolves in EX
    input  logic [31:0] update_addr,
    input  logic        update_taken,
    input  logic [31:0] update_target
);
    logic [127:0] valid;
    logic [26:0] tags [128];
    logic [31:0] targets [128];
    logic [1:0] history [128];
    logic [1:0] replace [32];
    logic [31:0] stack [8];
    logic [2:0] top;
    logic [3:0] depth;

    logic hit, update_hit;
    logic [1:0] hit_way, update_way;

    always_comb begin
        hit = 1'b0;
        hit_way = '0;
        update_hit = 1'b0;
        update_way = replace[update_addr[4:0]];
        for (int way = 0; way < 4; way++) begin
            if (valid[{lookup_addr[4:0], 2'(way)}] && tags[{lookup_addr[4:0], 2'(way)}] == lookup_addr[31:5]) begin
                hit = 1'b1;
                hit_way = 2'(way);
            end
            if (valid[{update_addr[4:0], 2'(way)}] && tags[{update_addr[4:0], 2'(way)}] == update_addr[31:5]) begin
                update_hit = 1'b1;
                update_way = 2'(way);
            end
        end
    end

    always_comb begin
        predict = 1'b0;
        target = targets[{lookup_addr[4:0], hit_way}];
        if (lookup_return) begin
            predict = stack_enable && depth != 0;
            target = stack[top - 3'd1];
        end else if (lookup_branch)
            predict = btb_enable && hit &&
                      (!lookup_conditional || history[{lookup_addr[4:0], hit_way}][1]);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            valid <= '0;
            top <= '0;
            depth <= '0;
            for (int i = 0; i < 32; i++) replace[i] <= '0;
        end else begin
            if (lookup_accept && stack_enable && lookup_call) begin
                stack[top] <= lookup_fall_through;
                top <= top + 3'd1;
                if (depth != 4'd8) depth <= depth + 4'd1;
            end else if (lookup_accept && lookup_return && depth != 0) begin
                top <= top - 3'd1;
                depth <= depth - 4'd1;
            end
            if (!stack_enable) depth <= '0;
            if (update && btb_enable) begin
                if (update_hit) begin
                    if (update_taken) begin
                        targets[{update_addr[4:0], update_way}] <= update_target;
                        if (history[{update_addr[4:0], update_way}] != 2'd3)
                            history[{update_addr[4:0], update_way}] <=
                                history[{update_addr[4:0], update_way}] + 2'd1;
                    end else if (history[{update_addr[4:0], update_way}] != 2'd0)
                        history[{update_addr[4:0], update_way}] <=
                            history[{update_addr[4:0], update_way}] - 2'd1;
                end else if (update_taken) begin
                    valid[{update_addr[4:0], update_way}] <= 1'b1;
                    tags[{update_addr[4:0], update_way}] <= update_addr[31:5];
                    targets[{update_addr[4:0], update_way}] <= update_target;
                    history[{update_addr[4:0], update_way}] <= 2'd2;
                    replace[update_addr[4:0]] <= replace[update_addr[4:0]] + 2'd1;
                end
            end
        end
    end
endmodule
