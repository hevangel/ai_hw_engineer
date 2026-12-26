// ENIAC — Program cables. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [39:0] mem [0:31];
    assign observed = 96'(mem[address[4:0]]);
    assign display = 96'(mem[2]);
    function automatic logic [39:0] add_decimal(input logic [39:0] x, y);
        logic [4:0] sum;
        logic carry;
        carry = 0;
        for (integer j=0; j<10; j=j+1) begin
            sum = {1'b0,x[j*4+:4]} + {1'b0,y[j*4+:4]} + 5'(carry);
            carry = sum >= 10;
            add_decimal[j*4+:4] = carry ? 4'(sum-10) : sum[3:0];
        end
    endfunction

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;

        end else if (deposit) begin
            mem[address[4:0]] <= data[39:0];
        end else if (step && !halted && !fault) begin
            // Program pulses fan out concurrently to the two receiving accumulators.
            mem[2] <= add_decimal(mem[2],mem[1]);
            mem[1] <= add_decimal(mem[1],mem[3]);
            pc <= pc+1;
            if (pc == 4) halted <= 1;
        end
    end
endmodule
