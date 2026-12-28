// Harvard Mark I / IBM ASCC — Sequence tape. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [91:0] mem [0:127];
    assign observed = 96'(mem[address[6:0]]);
    assign display = 96'(mem[67]);
    function automatic logic [91:0] add_decimal(input logic [91:0] x, y);
        logic [4:0] sum;
        logic carry;
        carry = 0;
        for (integer j=0; j<23; j=j+1) begin
            sum = {1'b0,x[j*4+:4]} + {1'b0,y[j*4+:4]} + 5'(carry);
            carry = sum >= 10;
            add_decimal[j*4+:4] = carry ? 4'(sum-10) : sum[3:0];
        end
    endfunction
    wire [23:0] row = mem[{1'b0,pc[5:0]}][23:0];
    wire [6:0] src = row[22:16], dst = row[14:8];

    // Spare instruction bits do not participate in decoding.
    wire _unused = &{1'b0, row};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;

        end else if (deposit) begin
            mem[address[6:0]] <= data[91:0];
        end else if (step && !halted && !fault) begin
            case (row[7:0])
                0: halted <= 1;
                1: begin mem[dst] <= add_decimal(mem[src],mem[dst]); pc <= pc+1; end
                2: begin mem[dst] <= mem[src]; pc <= pc+1; end
                default: fault <= 1;
            endcase
        end
    end
endmodule
