module p5_decode_props (
    input logic clk, rst_n, byte_valid, accept,
    input logic [7:0] byte_data,
    input logic [31:0] byte_addr
);
    logic byte_ready, valid, unsupported;
    logic [31:0] pc;
    logic [47:0] operand;
    logic [7:0] op;
    logic [2:0] length;
    // Execution view of a stripped override; not constrained here.
    logic [7:0] exec_op;
    logic [47:0] exec_operand;
    logic [1:0] override;
    logic [2:0] body_length;
    p5_decode dut (.*);

    logic started = 0;
    logic hold, clear;
    logic [92:0] previous;
    logic [2:0] received;
    logic [31:0] first_addr;
    logic [7:0] first_op;
    always_ff @(posedge clk) begin
        started <= 1;
        hold <= rst_n && (unsupported || (valid && !accept));
        clear <= !rst_n || (valid && accept);
        previous <= {valid, unsupported, pc, operand, op, length};
        if (!rst_n || (valid && accept)) received <= 0;
        else if (byte_valid && byte_ready) begin
            received <= received + 1'b1;
            if (received == 0) begin
                first_addr <= byte_addr;
                first_op <= byte_data;
            end
        end
    end
    always_comb begin
        if (!started) assume (!rst_n);
        else begin
            if (received == 7) begin
                assert (valid || unsupported);
                assert ((((op == 8'h2e || op == 8'h36 || op == 8'h26) &&
                         (operand[7:0] == 8'hc7 || (operand[7:0] == 8'hf7 && operand[13:11] == 0))) ||
                         ((op == 8'h26 || op == 8'h2e) && operand[7:0] == 8'h81) ||
                         // ES, SS and DS overrides on stripped word immediate forms.
                         ((op == 8'h26 || op == 8'h36 || op == 8'h3e) &&
                          (operand[7:0] == 8'h81 || operand[7:0] == 8'hc7 || operand[7:0] == 8'hf7))) &&
                    (operand[15:14] == 2 || (operand[15:14] == 0 && operand[10:8] == 6)));
            end
            if (hold) assert ({valid, unsupported, pc, operand, op, length} == previous);
            if (clear) assert (byte_ready && !valid && !unsupported);
            if (valid || unsupported) begin
                assert (!byte_ready && valid != unsupported);
                assert (received == length && length != 0);
                assert (pc == first_addr && op == first_op);
            end
            if (received == 6) assert ((op == 8'h67 && operand[15:0] == 16'h0f66) ||
                (op == 8'h2e && operand[7:1] == 7'h63) ||
                (op == 8'h2e && (operand[7:1] == 7'h40 ||
                 (operand[7:1] == 7'h7b && operand[13:11] == 0)) &&
                (operand[15:14] == 2 || (operand[15:14] == 0 && operand[10:8] == 6) ||
                 (operand[0] && operand[15:14] == 1))) ||
                op == 8'h26 || op == 8'h36 || op == 8'h3e || op == 8'hc7 || op == 8'h66 || op == 8'h81 || op == 8'hf7);
        end
    end
endmodule
