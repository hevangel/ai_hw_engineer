// Zuse Z3 — Film reader. See spec/spec.md for encoding limits.
module system_top(
    `include "ports.svh"
);
    logic [21:0] mem [0:63];
    assign observed = 96'(mem[address[5:0]]);
    assign display = 96'(acc);
    logic [21:0] acc;
    wire [15:0] order_word = mem[pc[5:0]][15:0];
    wire [5:0] addr = order_word[5:0];
    wire [21:0] operand = mem[addr];
    wire signed [6:0] a = acc[20:14], b = operand[20:14];
    wire signed [6:0] exponent = a > b ? a : b;
    wire [15:0] sum = ({2'b01,acc[13:0]} >> (exponent-a))
                    + ({2'b01,operand[13:0]} >> (exponent-b));

    // Spare instruction bits do not participate in decoding.
    wire _unused = &{1'b0, order_word};

    always_ff @(posedge clk) begin
        if (!rst_n) begin
            pc <= 0;
            halted <= 0;
            fault <= 0;
            acc <= 0;
        end else if (deposit) begin
            mem[address[5:0]] <= data[21:0];
        end else if (step && !halted && !fault) begin
            case (order_word[15:8])
                1: begin acc <= operand; pc <= pc+1; end
                2: begin
                    if (acc[21] || operand[21]) fault <= 1;
                    else begin
                        acc <= {1'b0, exponent + 7'(sum[15]), sum[15] ? sum[14:1] : sum[13:0]};
                        pc <= pc+1;
                    end
                end
                3: begin mem[addr] <= acc; pc <= pc+1; end
                255: halted <= 1;
                default: fault <= 1;
            endcase
        end
    end
endmodule
