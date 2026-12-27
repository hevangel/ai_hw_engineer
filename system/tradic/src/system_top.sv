// Bell Labs TRADIC — Pulse distributor. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [15:0] mem [0:15];
    assign observed = 96'(mem[address[3:0]]);
    assign display = 96'({carry,acc});
    logic [15:0] acc;
    logic carry;
    wire [15:0] sample_word = mem[4'd10+4'(pc[5:4])];
    wire [1:0] sum = 2'(acc[0])+2'(sample_word[pc[3:0]])+2'(carry);

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
            carry <= 0;
        end else if (deposit) begin
            mem[address[3:0]] <= data[15:0];
        end else if (step && !halted && !fault) begin
            // The partial sum recirculates as the next operand arrives low bit first.
            acc <= {sum[0],acc[15:1]};
            carry <= pc[3:0]==15 ? 0 : sum[1];
            pc <= pc+1;
            if (pc==47) begin
                mem[13] <= {sum[0],acc[15:1]};
                halted <= 1;
            end
        end
    end
endmodule
