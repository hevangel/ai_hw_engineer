// Real-mode multiple-word stack instructions. Intel 241430-004 ch. 25.
// ASSUMPTION: one accepted word per step, with atomic register publication.
module p5_stack_sequence (
    input logic clk, rst_n, advance,
    input logic [7:0] op, vector,
    input logic [127:0] gpr,
    input logic [31:0] ss_base,
    input logic [15:0] cs, flags, sequential, data_in,
    input logic [31:0] ea,
    output logic last, write,
    output logic [31:0] address,
    output logic [15:0] data_out, target_ip, target_cs,
    output logic [127:0] next_gpr
);
    logic [2:0] step;
    logic [15:0] sp, offset, saved_ip, saved_cs;
    logic [127:0] restored;
    assign sp = gpr[79:64];
    assign target_ip = op == 8'h9a ? ea[15:0] : saved_ip;
    assign target_cs = op == 8'h9a ? ea[31:16] : op == 8'hcb || op == 8'hcd ? data_in : saved_cs;

    always_comb begin
        next_gpr = gpr;
        offset = sp + {12'b0, step, 1'b0};
        write = 0;
        last = 0;
        data_out = 0;
        case (op)
            8'h60: begin
                last = step == 7;
                write = 1;
                offset = sp - {12'b0, step, 1'b0} - 16'd2;
                data_out = gpr[step*16 +: 16];
                next_gpr[79:64] = sp - 16'd16;
            end
            8'h61: begin
                last = step == 7;
                next_gpr = restored;
                next_gpr[15:0] = data_in;
                next_gpr[79:64] = sp + 16'd16;
            end
            8'hcd: begin
                last = step == 4;
                write = step < 3;
                offset = sp - {12'b0, step, 1'b0} - 16'd2;
                data_out = step == 0 ? flags : step == 1 ? cs : sequential;
                next_gpr[79:64] = sp - 16'd6;
            end
            8'hcf: begin
                last = step == 2;
                next_gpr[79:64] = sp + 16'd6;
            end
            8'hcb: begin
                last = step == 1;
                next_gpr[79:64] = sp + 16'd4;
            end
            default: begin // FF /3 reads the pointer first, 9A supplies it on ea
                last = op == 8'h9a ? step == 1 : step == 3;
                write = op == 8'h9a || step[1];
                offset = sp - (step[0] ? 16'd4 : 16'd2);
                data_out = step[0] ? sequential : cs;
                next_gpr[79:64] = sp - 16'd4;
            end
        endcase
        address = ss_base + {16'b0,offset};
        if (op == 8'hcd && !write)
            address = {22'b0, vector, step == 4, 1'b0};
        if (op == 8'hff && !write) address = ea + (step[0] ? 32'd2 : 0);
    end

    always_ff @(posedge clk) begin
        if (!rst_n) step <= 0;
        else if (advance) begin
            if (last) step <= 0;
            else if (op == 8'h61 && step == 2) step <= 4;
            else step <= step + 1'b1;
            if (op == 8'h61) restored[{~step,4'b0} +: 16] <= data_in;
            if (step == 0 || (op == 8'hcd && step == 3)) saved_ip <= data_in;
            if (step == 1) saved_cs <= data_in;
        end
    end
endmodule
